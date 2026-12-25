// corex-ti: launch one command under the TrustedInstaller service token.
// Usage:
//   corex-ti.exe --check
//   corex-ti.exe [--verbose] -- <exe> [args...]
// Implementation: enable privileges, start TrustedInstaller service, open TrustedInstaller.exe,
// duplicate its token (DuplicateTokenEx) and CreateProcessAsUserW (fallback CreateProcessWithTokenW).
// The TrustedInstaller token DACL only grants SYSTEM, so an elevated administrator process
// bootstraps a one-shot SYSTEM scheduled task that runs this same binary with --system-helper.
// Exit code: child exit code, or 1 on token/launch errors, 2 on bad arguments.

use std::process::exit;

const VERSION: &str = env!("CARGO_PKG_VERSION");
const MAXIMUM_ALLOWED: u32 = 0x0200_0000;

#[derive(Debug, PartialEq, Eq)]
struct Parsed {
    verbose: bool,
    check: bool,
    helper_result: Option<String>,
    command: Vec<String>,
}

fn usage() -> String {
    format!(
        "corex-ti {VERSION}\n\
         Runs a command under the token of the TrustedInstaller service (primary token via DuplicateTokenEx + CreateProcessAsUserW).\n\
         usage:\n\
         \x20 corex-ti.exe --check\n\
         \x20 corex-ti.exe [--verbose] -- <exe> [args...]\n"
    )
}

fn parse_args(args: &[String]) -> Result<Parsed, String> {
    let mut verbose = false;
    let mut check = false;
    let mut helper_result: Option<String> = None;
    let mut command: Vec<String> = Vec::new();
    let mut after_separator = false;
    let mut i = 0usize;
    while i < args.len() {
        let a = &args[i];
        if after_separator {
            command.push(a.clone());
            i += 1;
            continue;
        }
        match a.as_str() {
            "--verbose" | "-v" => verbose = true,
            "--check" => check = true,
            "--system-helper" => {
                if i + 1 >= args.len() {
                    return Err("missing value for --system-helper".to_string());
                }
                helper_result = Some(args[i + 1].clone());
                i += 2;
                continue;
            }
            "--help" | "-h" => return Err(usage()),
            "--version" => return Err(format!("corex-ti {VERSION}")),
            "--" => after_separator = true,
            _ => {
                after_separator = true;
                command.push(a.clone());
            }
        }
        i += 1;
    }
    if check && !command.is_empty() {
        return Err("--check does not take a command".to_string());
    }
    if !check && command.is_empty() {
        return Err("missing command (use: corex-ti.exe -- <exe> [args...])".to_string());
    }
    if !command.is_empty() && command[0].is_empty() {
        return Err("empty executable name".to_string());
    }
    Ok(Parsed {
        verbose,
        check,
        helper_result,
        command,
    })
}

/// Windows command-line quoting compatible with CommandLineToArgvW / the MSVC CRT.
fn quote_arg(s: &str) -> String {
    if s.is_empty() {
        return "\"\"".to_string();
    }
    if !s.chars().any(|c| c == ' ' || c == '\t' || c == '"') {
        return s.to_string();
    }
    let mut out = String::from("\"");
    let mut backslashes = 0usize;
    for c in s.chars() {
        if c == '\\' {
            backslashes += 1;
            continue;
        }
        if c == '"' {
            out.push_str(&"\\".repeat(backslashes * 2 + 1));
            out.push('"');
        } else {
            out.push_str(&"\\".repeat(backslashes));
            out.push(c);
        }
        backslashes = 0;
    }
    out.push_str(&"\\".repeat(backslashes * 2));
    out.push('"');
    out
}

fn command_line(command: &[String]) -> String {
    command.iter().map(|a| quote_arg(a)).collect::<Vec<_>>().join(" ")
}

/// cmd.exe wrapper quoting: cmd strips the quotes and our helper rebuilds the exact argv with quote_arg.
fn cmd_quote_arg(s: &str) -> String {
    if s.is_empty() {
        return "\"\"".to_string();
    }
    if s.chars().any(|c| matches!(c, ' ' | '\t' | '"' | '&' | '|' | '<' | '>' | '(' | ')' | '^' | '%')) {
        format!("\"{}\"", s.replace('"', "\"\""))
    } else {
        s.to_string()
    }
}

#[cfg(windows)]
mod imp {
    use super::{cmd_quote_arg, command_line, MAXIMUM_ALLOWED};
    use std::ffi::c_void;
    use std::fs;
    use std::mem::{size_of, zeroed};
    use std::path::{Path, PathBuf};
    use std::ptr::{null, null_mut};
    use std::time::{Duration, Instant};
    use windows_sys::Win32::Foundation::{
        CloseHandle, GetLastError, ERROR_NOT_ALL_ASSIGNED, HANDLE, INVALID_HANDLE_VALUE, LUID,
        WAIT_OBJECT_0,
    };
    use windows_sys::Win32::Security::{
        AdjustTokenPrivileges, DuplicateTokenEx, LookupPrivilegeValueW, SecurityImpersonation,
        TokenPrimary, SE_PRIVILEGE_ENABLED, TOKEN_ADJUST_PRIVILEGES, TOKEN_DUPLICATE,
        TOKEN_PRIVILEGES, TOKEN_QUERY,
    };
    use windows_sys::Win32::System::Diagnostics::ToolHelp::{
        CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W,
        TH32CS_SNAPPROCESS,
    };
    use windows_sys::Win32::System::Services::{
        CloseServiceHandle, OpenSCManagerW, OpenServiceW, QueryServiceStatus, StartServiceW,
        SC_MANAGER_CONNECT, SERVICE_QUERY_STATUS, SERVICE_RUNNING, SERVICE_START, SERVICE_STATUS,
    };
    use windows_sys::Win32::System::Threading::{
        CreateProcessAsUserW, CreateProcessWithTokenW, GetCurrentProcess, GetExitCodeProcess,
        OpenProcess, OpenProcessToken, WaitForSingleObject, CREATE_NO_WINDOW,
        PROCESS_INFORMATION, PROCESS_QUERY_INFORMATION, PROCESS_QUERY_LIMITED_INFORMATION,
        STARTUPINFOW,
    };

    fn wide(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    fn last_err(what: &str) -> String {
        format!("{what} failed: win32={}", unsafe { GetLastError() })
    }

    fn enable_privilege(name: &str, verbose: bool) -> bool {
        unsafe {
            let mut token: HANDLE = null_mut();
            if OpenProcessToken(
                GetCurrentProcess(),
                TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY,
                &mut token,
            ) == 0
            {
                if verbose {
                    eprintln!("corex-ti: OpenProcessToken(self) failed: {}", GetLastError());
                }
                return false;
            }
            let mut luid: LUID = zeroed();
            let wname = wide(name);
            let mut ok = false;
            if LookupPrivilegeValueW(null(), wname.as_ptr(), &mut luid) != 0 {
                let mut tp: TOKEN_PRIVILEGES = zeroed();
                tp.PrivilegeCount = 1;
                tp.Privileges[0].Luid = luid;
                tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
                let adjusted = AdjustTokenPrivileges(token, 0, &tp, 0, null_mut(), null_mut());
                let err = GetLastError();
                ok = adjusted != 0 && err != ERROR_NOT_ALL_ASSIGNED;
                if verbose {
                    eprintln!("corex-ti: privilege {name}: adjust_ok={adjusted} last_error={err}");
                }
            } else if verbose {
                eprintln!("corex-ti: LookupPrivilegeValueW({name}) failed: {}", GetLastError());
            }
            CloseHandle(token);
            ok
        }
    }

    fn process_name(entry: &PROCESSENTRY32W) -> String {
        let len = entry
            .szExeFile
            .iter()
            .position(|&c| c == 0)
            .unwrap_or(entry.szExeFile.len());
        String::from_utf16_lossy(&entry.szExeFile[..len])
    }

    fn find_process(names: &[&str]) -> Option<(u32, String)> {
        unsafe {
            let snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if snap == INVALID_HANDLE_VALUE || snap.is_null() {
                return None;
            }
            let mut found = None;
            'outer: for wanted in names {
                let mut pe: PROCESSENTRY32W = zeroed();
                pe.dwSize = size_of::<PROCESSENTRY32W>() as u32;
                let mut ok = Process32FirstW(snap, &mut pe);
                while ok != 0 {
                    if process_name(&pe).eq_ignore_ascii_case(wanted) {
                        found = Some((pe.th32ProcessID, wanted.to_string()));
                        break 'outer;
                    }
                    ok = Process32NextW(snap, &mut pe);
                }
            }
            CloseHandle(snap);
            found
        }
    }

    fn ensure_service_running() -> Result<(u32, String), String> {
        unsafe {
            let scm = OpenSCManagerW(null(), null(), SC_MANAGER_CONNECT);
            if scm.is_null() {
                return Err(last_err("OpenSCManagerW"));
            }
            let svc = OpenServiceW(
                scm,
                wide("TrustedInstaller").as_ptr(),
                SERVICE_QUERY_STATUS | SERVICE_START,
            );
            if svc.is_null() {
                let e = last_err("OpenServiceW(TrustedInstaller)");
                CloseServiceHandle(scm);
                return Err(e);
            }
            let mut status: SERVICE_STATUS = zeroed();
            if QueryServiceStatus(svc, &mut status) == 0 {
                let e = last_err("QueryServiceStatus");
                CloseServiceHandle(svc);
                CloseServiceHandle(scm);
                return Err(e);
            }
            if status.dwCurrentState != SERVICE_RUNNING {
                let _ = StartServiceW(svc, 0, null());
                for _ in 0..100 {
                    if QueryServiceStatus(svc, &mut status) != 0
                        && status.dwCurrentState == SERVICE_RUNNING
                    {
                        break;
                    }
                    std::thread::sleep(Duration::from_millis(200));
                }
            }
            let running = status.dwCurrentState == SERVICE_RUNNING;
            CloseServiceHandle(svc);
            CloseServiceHandle(scm);
            if !running {
                return Err("TrustedInstaller service did not reach RUNNING state".to_string());
            }
            find_process(&["TrustedInstaller.exe", "TiWorker.exe"])
                .ok_or_else(|| "TrustedInstaller.exe/TiWorker.exe process not found".to_string())
        }
    }

    fn trust_token(pid: u32, verbose: bool) -> Result<HANDLE, String> {
        unsafe {
            let mut process = OpenProcess(PROCESS_QUERY_INFORMATION, 0, pid);
            if process.is_null() {
                if verbose {
                    eprintln!(
                        "corex-ti: OpenProcess(PROCESS_QUERY_INFORMATION) failed win32={}",
                        GetLastError()
                    );
                }
                process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
            }
            if process.is_null() {
                return Err(last_err("OpenProcess(TrustedInstaller)"));
            }
            let mut token: HANDLE = null_mut();
            if OpenProcessToken(process, TOKEN_DUPLICATE | TOKEN_QUERY, &mut token) == 0 {
                let e = last_err("OpenProcessToken");
                CloseHandle(process);
                return Err(e);
            }
            CloseHandle(process);
            let mut primary: HANDLE = null_mut();
            if DuplicateTokenEx(
                token,
                MAXIMUM_ALLOWED,
                null(),
                SecurityImpersonation,
                TokenPrimary,
                &mut primary,
            ) == 0
            {
                let e = last_err("DuplicateTokenEx");
                CloseHandle(token);
                return Err(e);
            }
            CloseHandle(token);
            Ok(primary)
        }
    }

    fn write_result(path: &Path, text: &str) {
        let _ = fs::write(path, text.as_bytes());
    }

    /// Executes under the TrustedInstaller token. When helper_result is set, writes a result marker there.
    fn execute(
        check: bool,
        verbose: bool,
        command: &[String],
        helper_result: Option<&Path>,
    ) -> Result<i32, String> {
        for p in [
            "SeDebugPrivilege",
            "SeImpersonatePrivilege",
            "SeAssignPrimaryTokenPrivilege",
            "SeIncreaseQuotaPrivilege",
        ] {
            enable_privilege(p, verbose);
        }
        let (pid, pname) = ensure_service_running()?;
        if verbose {
            eprintln!("corex-ti: TrustedInstaller service process: {pname} pid={pid}");
        }
        let token = trust_token(pid, verbose)?;
        if check {
            unsafe { CloseHandle(token) };
            let msg = format!("corex-ti: TrustedInstaller token acquired ({pname} pid {pid})");
            if let Some(path) = helper_result {
                write_result(path, &format!("CHECK {msg}"));
            } else {
                println!("{msg}");
            }
            return Ok(0);
        }
        let line = command_line(command);
        if verbose {
            eprintln!("corex-ti: launching under TrustedInstaller: {line}");
        }
        unsafe {
            let mut si: STARTUPINFOW = zeroed();
            si.cb = size_of::<STARTUPINFOW>() as u32;
            let mut pi: PROCESS_INFORMATION = zeroed();
            let mut cmd: Vec<u16> = line.encode_utf16().chain(std::iter::once(0)).collect();
            let env: *const c_void = null();
            let cwd: *const u16 = null();
            let mut ok = CreateProcessAsUserW(
                token,
                null(),
                cmd.as_mut_ptr(),
                null(),
                null(),
                0,
                CREATE_NO_WINDOW,
                env,
                cwd,
                &si,
                &mut pi,
            );
            let mut mode = "CreateProcessAsUserW";
            if ok == 0 {
                ok = CreateProcessWithTokenW(
                    token,
                    0,
                    null(),
                    cmd.as_mut_ptr(),
                    CREATE_NO_WINDOW,
                    env,
                    cwd,
                    &si,
                    &mut pi,
                );
                mode = "CreateProcessWithTokenW";
            }
            if ok == 0 {
                let code = GetLastError();
                CloseHandle(token);
                return Err(format!("{mode} failed: win32={code}"));
            }
            CloseHandle(token);
            let wait = WaitForSingleObject(pi.hProcess, 0xFFFF_FFFF);
            let mut exit_code: u32 = 1;
            if wait == WAIT_OBJECT_0 {
                GetExitCodeProcess(pi.hProcess, &mut exit_code);
            }
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
            if let Some(path) = helper_result {
                // result is written for --check above; for commands the wrapper records the exit code
                write_result(path, &format!("OK {exit_code}"));
            }
            Ok(exit_code as i32)
        }
    }

    /// Runs execute() in a one-shot SYSTEM scheduled task so the TrustedInstaller token DACL allows duplication.
    fn bootstrap_as_system(
        check: bool,
        verbose: bool,
        command: &[String],
    ) -> Result<i32, String> {
        let pid = std::process::id();
        let res = PathBuf::from(format!(r"C:\Windows\Temp\cxti_{pid}.res"));
        let out = PathBuf::from(format!(r"C:\Windows\Temp\cxti_{pid}.out"));
        let wrapper = PathBuf::from(format!(r"C:\Windows\Temp\cxti_{pid}.cmd"));
        for p in [&res, &out, &wrapper] {
            let _ = fs::remove_file(p);
        }
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let exe_s = exe.to_string_lossy();
        let mut line = format!(
            "@echo off\r\n\"{}\" --system-helper \"{}\"{}",
            exe_s,
            res.display(),
            if verbose { " --verbose" } else { "" }
        );
        if check {
            line.push_str(" --check");
        } else {
            line.push_str(" --");
            for a in command {
                line.push(' ');
                line.push_str(&cmd_quote_arg(a));
            }
        }
        line.push_str(&format!(" > \"{}\" 2>&1\r\n", out.display()));
        fs::write(&wrapper, line.as_bytes()).map_err(|e| format!("cannot write wrapper: {e}"))?;
        let task = format!("CoreXTi_{pid}");
        let tr = format!("cmd.exe /c {}", wrapper.display());
        let run = |args: &[&str]| -> Result<String, String> {
            let o = std::process::Command::new(r"C:\Windows\System32\schtasks.exe")
                .args(args)
                .output()
                .map_err(|e| e.to_string())?;
            let text = format!(
                "{}{}",
                String::from_utf8_lossy(&o.stdout),
                String::from_utf8_lossy(&o.stderr)
            );
            if !o.status.success() {
                return Err(format!("schtasks {}: {}", args.join(" "), text.trim()));
            }
            Ok(text)
        };
        let created = run(&["/create", "/tn", &task, "/tr", &tr, "/sc", "once", "/st", "00:00", "/ru", "SYSTEM", "/f"]);
        if let Err(e) = created {
            let _ = fs::remove_file(&wrapper);
            return Err(e);
        }
        let _ = run(&["/run", "/tn", &task]);
        let start = Instant::now();
        let mut result: Option<String> = None;
        while start.elapsed() < Duration::from_secs(1800) {
            if res.exists() {
                if let Ok(text) = fs::read_to_string(&res) {
                    if !text.trim().is_empty() {
                        result = Some(text);
                        break;
                    }
                }
            }
            std::thread::sleep(Duration::from_millis(250));
        }
        std::thread::sleep(Duration::from_millis(300));
        let _ = run(&["/delete", "/tn", &task, "/f"]);
        let out_text = fs::read_to_string(&out).unwrap_or_default();
        let _ = fs::remove_file(&wrapper);
        let _ = fs::remove_file(&res);
        let _ = fs::remove_file(&out);
        let text = match result {
            Some(t) => t,
            None => {
                return Err(format!(
                    "SYSTEM helper produced no result within 1800s: {}",
                    out_text.trim()
                ))
            }
        };
        let t = text.trim();
        if let Some(msg) = t.strip_prefix("CHECK ") {
            if verbose {
                eprintln!("corex-ti: system helper: {msg}");
            }
            println!("{msg}");
            return Ok(0);
        }
        if let Some(code) = t.strip_prefix("OK ") {
            let code: i32 = code.trim().parse().unwrap_or(1);
            if verbose && !out_text.trim().is_empty() {
                eprintln!("corex-ti: output: {}", out_text.trim());
            }
            return Ok(code);
        }
        if let Some(err) = t.strip_prefix("ERR ") {
            return Err(format!("SYSTEM helper error: {err}"));
        }
        Err(format!("unexpected helper result: {t}"))
    }

    pub fn run(
        check: bool,
        verbose: bool,
        helper_result: Option<&str>,
        command: &[String],
    ) -> Result<i32, String> {
        if let Some(path) = helper_result {
            let p = PathBuf::from(path);
            match execute(check, verbose, command, Some(&p)) {
                Ok(code) => return Ok(code),
                Err(e) => {
                    write_result(&p, &format!("ERR {e}"));
                    return Err(e);
                }
            }
        }
        match execute(check, verbose, command, None) {
            Ok(code) => Ok(code),
            Err(direct_err) => {
                if verbose {
                    eprintln!("corex-ti: direct token acquisition failed ({direct_err}), retrying as SYSTEM");
                }
                bootstrap_as_system(check, verbose, command).map_err(|e| {
                    format!("direct: {direct_err}; SYSTEM bootstrap: {e}")
                })
            }
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let parsed = match parse_args(&args) {
        Ok(p) => p,
        Err(e) => {
            if e.starts_with("corex-ti ") && !e.contains("usage") {
                println!("{e}");
                return;
            }
            eprintln!("{e}");
            exit(2);
        }
    };
    #[cfg(windows)]
    {
        match imp::run(
            parsed.check,
            parsed.verbose,
            parsed.helper_result.as_deref(),
            &parsed.command,
        ) {
            Ok(code) => exit(code),
            Err(e) => {
                eprintln!("corex-ti: {e}");
                exit(1);
            }
        }
    }
    #[cfg(not(windows))]
    {
        let _ = parsed;
        eprintln!("corex-ti: Windows only");
        exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_check_and_command() {
        let p = parse_args(&["--check".to_string()]).unwrap();
        assert!(p.check && !p.verbose && p.command.is_empty() && p.helper_result.is_none());
        let p = parse_args(&[
            "--verbose".to_string(),
            "--".to_string(),
            "cmd.exe".to_string(),
            "/c".to_string(),
            "whoami > C:\\x.txt".to_string(),
        ])
        .unwrap();
        assert!(p.verbose && !p.check);
        assert_eq!(p.command, vec!["cmd.exe", "/c", "whoami > C:\\x.txt"]);
        let p = parse_args(&["reg.exe".to_string(), "query".to_string()]).unwrap();
        assert_eq!(p.command, vec!["reg.exe", "query"]);
        let p = parse_args(&[
            "--system-helper".to_string(),
            "C:\\Windows\\Temp\\x.res".to_string(),
            "--".to_string(),
            "cmd.exe".to_string(),
            "/c".to_string(),
            "whoami>C:\\x.txt".to_string(),
        ])
        .unwrap();
        assert_eq!(p.helper_result.as_deref(), Some("C:\\Windows\\Temp\\x.res"));
        assert_eq!(p.command, vec!["cmd.exe", "/c", "whoami>C:\\x.txt"]);
        assert!(parse_args(&[]).is_err());
        assert!(parse_args(&["--check".to_string(), "cmd".to_string()]).is_err());
    }

    #[test]
    fn quotes_arguments_like_the_msvc_runtime() {
        assert_eq!(quote_arg("simple"), "simple");
        assert_eq!(quote_arg(""), "\"\"");
        assert_eq!(quote_arg("a b"), "\"a b\"");
        assert_eq!(quote_arg("a\"b"), "\"a\\\"b\"");
        assert_eq!(quote_arg("a\\b"), "a\\b");
        assert_eq!(quote_arg("C:\\a b\\"), "\"C:\\a b\\\\\"");
        assert_eq!(
            command_line(&["cmd.exe".into(), "/c".into(), "echo hi > C:\\x.txt".into()]),
            "cmd.exe /c \"echo hi > C:\\x.txt\""
        );
    }

    #[test]
    fn cmd_wrapper_quotes_but_keeps_command_tokens() {
        assert_eq!(cmd_quote_arg("whoami>C:\\x.txt"), "\"whoami>C:\\x.txt\"");
        assert_eq!(cmd_quote_arg("reg.exe"), "reg.exe");
        assert_eq!(cmd_quote_arg("HKLM\\SYSTEM\\ControlSet001"), "HKLM\\SYSTEM\\ControlSet001");
        assert_eq!(
            cmd_quote_arg("HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows Defender"),
            "\"HKLM\\SOFTWARE\\Policies\\Microsoft\\Windows Defender\""
        );
    }
}

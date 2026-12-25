// Engine invocation through corex-ti.exe (only on user actions) and result formatting.
use crate::util::{
    corex_root, corex_ti_path, engine_script_path, manifest_path, quote_arg, result_path, vault_path,
    wide,
};
use serde_json::Value;
use std::fs;
use std::ptr;
use windows_sys::Win32::Foundation::{CloseHandle, GetLastError, HWND};
use windows_sys::Win32::System::Com::{CoInitializeEx, CoUninitialize, COINIT_APARTMENTTHREADED};
use windows_sys::Win32::System::Threading::{GetExitCodeProcess, WaitForSingleObject};
use windows_sys::Win32::UI::Shell::{ShellExecuteExW, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW};
use windows_sys::Win32::UI::WindowsAndMessaging::SW_HIDE;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ActionKind {
    Apply,
    UndoLast,
    VerifyDrift,
    RestoreAll,
    VerifyAll,
    VerifySelection,
}

impl ActionKind {
    pub fn title(self) -> &'static str {
        match self {
            ActionKind::Apply => "Применение плана",
            ActionKind::UndoLast => "Отмена последнего изменения",
            ActionKind::VerifyDrift => "Проверка дрейфа",
            ActionKind::RestoreAll => "Возврат к заводской Windows 11",
            ActionKind::VerifyAll => "Проверка всего (baseline)",
            ActionKind::VerifySelection => "Проверка выбранного",
        }
    }
}

#[derive(Clone, Debug)]
pub struct ActionOutcome {
    pub kind: ActionKind,
    pub exit_code: i32,
    pub ok: bool,
    pub summary: String,
    pub result: Option<Value>,
}

pub fn build_engine_args(
    kind: ActionKind,
    selection_path: &str,
    result_file: &str,
    interactive_user: &str,
) -> Vec<String> {
    let root = corex_root();
    let mut a: Vec<String> = vec!["powershell.exe".into(), "-NoProfile".into(), "-ExecutionPolicy".into(), "Bypass".into(), "-WindowStyle".into(), "Hidden".into(), "-File".into(), engine_script_path().to_string_lossy().into_owned()];
    a.push("-Catalog".into());
    a.push(crate::util::catalog_path().to_string_lossy().into_owned());
    a.push("-StateDir".into());
    a.push(root.to_string_lossy().into_owned());
    a.push("-CoreXRoot".into());
    a.push(root.to_string_lossy().into_owned());
    a.push("-VaultPath".into());
    a.push(vault_path().to_string_lossy().into_owned());
    a.push("-ManifestPath".into());
    a.push(manifest_path().to_string_lossy().into_owned());
    a.push("-NoTi".into());
    match kind {
        ActionKind::Apply => {
            a.push("-ApplyPlan".into());
            a.push("-Selection".into());
            a.push(selection_path.into());
            a.push("-Phases".into());
            a.push("all".into());
            a.push("-InteractiveUser".into());
            a.push(interactive_user.into());
        }
        ActionKind::UndoLast => a.push("-UndoLast".into()),
        ActionKind::VerifyDrift => a.push("-VerifyDrift".into()),
        ActionKind::RestoreAll => a.push("-RestoreAll".into()),
        ActionKind::VerifyAll => a.push("-VerifyAll".into()),
        ActionKind::VerifySelection => {
            a.push("-VerifySelection".into());
            a.push("-Selection".into());
            a.push(selection_path.into());
        }
    }
    a.push("-OutFile".into());
    a.push(result_file.into());
    a
}

pub fn build_parameters(
    kind: ActionKind,
    selection_path: &str,
    result_file: &str,
    interactive_user: &str,
) -> String {
    let args = build_engine_args(kind, selection_path, result_file, interactive_user);
    let mut out = String::from("--");
    for a in &args {
        out.push(' ');
        out.push_str(&quote_arg(a));
    }
    out
}

pub fn describe_diff(d: &Value) -> String {
    if let Some(cond) = d.get("condition") {
        let module = d.get("module").and_then(|v| v.as_str()).unwrap_or("?");
        let desired = d.get("desired").and_then(|v| v.as_str()).unwrap_or("?");
        let op = cond.get("op").and_then(|v| v.as_str()).unwrap_or("?");
        let name = cond
            .get("name")
            .or_else(|| cond.get("path"))
            .or_else(|| cond.get("rule"))
            .or_else(|| cond.get("mode"))
            .and_then(|v| v.as_str())
            .unwrap_or("");
        return format!("{module}: {op} {name} (нужно {desired})");
    }
    if let Some(kind) = d.get("kind").and_then(|v| v.as_str()) {
        let target = d
            .get("name")
            .or_else(|| d.get("path"))
            .or_else(|| d.get("rule"))
            .and_then(|v| v.as_str())
            .unwrap_or("");
        return format!("{kind}: {target}");
    }
    let text = d.to_string();
    text.chars().take(120).collect()
}


pub fn summarize(kind: ActionKind, exit_code: i32, result: Option<&Value>, launch_error: Option<&str>) -> (bool, String) {
    let Some(v) = result else {
        let msg = launch_error.unwrap_or("движок не записал результат").to_string();
        return (false, format!("{}: ОШИБКА\n{msg}\nКод выхода: {exit_code}\nСм. engine.log и ui-result.json.", kind.title()));
    };
    let ok = v.get("ok").and_then(|x| x.as_bool()).unwrap_or(false);
    let mut lines = Vec::new();
    lines.push(format!("{}: {}", kind.title(), if ok { "OK" } else { "ОШИБКА" }));
    if let Some(e) = v.get("error").and_then(|x| x.as_str()) {
        lines.push(format!("Ошибка: {e}"));
    }
    let is_verify = matches!(kind, ActionKind::VerifyDrift | ActionKind::VerifyAll | ActionKind::VerifySelection);
    if is_verify {
        let checked = v
            .get("checkedConditions")
            .or_else(|| v.get("checked"))
            .and_then(|x| x.as_u64())
            .unwrap_or(0);
        let diffs = v.get("diffs").and_then(|x| x.as_array());
        let diffs_n = diffs.map(|a| a.len()).unwrap_or(0);
        lines.push(format!("Проверено условий: {checked}; отличий/дрейфа: {diffs_n}"));
        if let Some(mode) = v.get("mode").and_then(|x| x.as_str()) {
            lines.push(format!("Режим проверки: {mode}"));
        }
        if let Some(shell) = v.get("shellMode").and_then(|x| x.as_str()) {
            lines.push(format!("Текущий/проверяемый shellMode: {shell}"));
        }
        if let Some(arr) = diffs {
            for d in arr.iter().take(8) {
                lines.push(format!("• {}", describe_diff(d)));
            }
            if arr.len() > 8 {
                lines.push(format!("… ещё {} отличий", arr.len() - 8));
            }
        }
    } else {
        if let Some(n) = v.get("opsApplied").and_then(|x| x.as_u64()) {
            lines.push(format!("Выполнено операций: {n}"));
        }
        if let Some(arr) = v.get("changes").and_then(|x| x.as_array()) {
            lines.push(format!("Изменений: {}", arr.len()));
        }
        if let Some(id) = v.get("transactionId").and_then(|x| x.as_str()) {
            lines.push(format!("Транзакция: {id}"));
        }
        if let Some(shell) = v.get("shellMode").and_then(|x| x.as_str()) {
            lines.push(format!("shellMode: {shell}"));
        }
        if v.get("rebootScheduled").and_then(|x| x.as_bool()).unwrap_or(false) {
            lines.push("Перезагрузка запланирована движком (один запрос, 15 с).".to_string());
        }
        let errs = v.get("errors").and_then(|x| x.as_array());
        if let Some(arr) = errs {
            for e in arr.iter().take(6) {
                let s = e.as_str().map(|x| x.to_string()).unwrap_or_else(|| e.to_string());
                lines.push(format!("Ошибка: {s}"));
            }
            if arr.len() > 6 {
                lines.push(format!("… ещё {} ошибок", arr.len() - 6));
            }
        }
        let warns = v.get("warnings").and_then(|x| x.as_array());
        if let Some(arr) = warns {
            if !arr.is_empty() {
                lines.push(format!("Предупреждений: {}", arr.len()));
            }
            for w in arr.iter().take(5) {
                let s = w.as_str().map(|x| x.to_string()).unwrap_or_else(|| w.to_string());
                lines.push(format!("! {s}"));
            }
            if arr.len() > 5 {
                lines.push(format!("… ещё {} предупреждений", arr.len() - 5));
            }
        }
    }
    lines.push(format!("Код выхода: {exit_code}"));
    (ok, lines.join("\n"))
}

pub fn run_action(
    hwnd_addr: isize,
    kind: ActionKind,
    selection_file: &str,
    interactive_user: &str,
) -> ActionOutcome {
    let params = build_parameters(kind, selection_file, &result_path().to_string_lossy(), interactive_user);
    let ti = corex_ti_path();
    if !ti.exists() {
        let msg = format!("corex-ti.exe не найден: {}", ti.display());
        let (ok, summary) = summarize(kind, 1, None, Some(&msg));
        return ActionOutcome { kind, exit_code: 1, ok, summary, result: None };
    }
    let _ = fs::remove_file(result_path());
    unsafe {
        let hr = CoInitializeEx(ptr::null(), COINIT_APARTMENTTHREADED as u32);
        let verb = wide("runas");
        let file = wide(&ti.to_string_lossy());
        let p = wide(&params);
        let dir = wide(&corex_root().to_string_lossy());
        let mut info: SHELLEXECUTEINFOW = std::mem::zeroed();
        info.cbSize = std::mem::size_of::<SHELLEXECUTEINFOW>() as u32;
        info.fMask = SEE_MASK_NOCLOSEPROCESS;
        info.hwnd = hwnd_addr as HWND;
        info.lpVerb = verb.as_ptr();
        info.lpFile = file.as_ptr();
        info.lpParameters = p.as_ptr();
        info.lpDirectory = dir.as_ptr();
        info.nShow = SW_HIDE;
        let launched = ShellExecuteExW(&mut info);
        if launched == 0 {
            let err = GetLastError();
            if hr >= 0 {
                CoUninitialize();
            }
            let msg = if err == 1223 {
                "Запуск отменён в UAC.".to_string()
            } else {
                format!("ShellExecuteExW(runas corex-ti.exe) не удался, win32={err}")
            };
            let (ok, summary) = summarize(kind, 1, None, Some(&msg));
            return ActionOutcome { kind, exit_code: 1, ok, summary, result: None };
        }
        let mut exit_code: u32 = 1;
        let wait = WaitForSingleObject(info.hProcess, 1_860_000);
        if wait == 0 {
            GetExitCodeProcess(info.hProcess, &mut exit_code);
        } else {
            exit_code = 0xFFFF_FFFF;
        }
        if !info.hProcess.is_null() {
            CloseHandle(info.hProcess);
        }
        if hr >= 0 {
            CoUninitialize();
        }
        if wait != 0 {
            let msg = format!("Операция не завершилась за 31 минуту (код {exit_code}). Проверьте engine.log.");
            let (ok, summary) = summarize(kind, exit_code as i32, None, Some(&msg));
            return ActionOutcome { kind, exit_code: exit_code as i32, ok, summary, result: None };
        }
        let text = fs::read_to_string(result_path()).ok();
        let parsed: Option<Value> = text.as_deref().and_then(|t| serde_json::from_str::<Value>(t).ok());
        let (ok, summary) = if parsed.is_some() {
            summarize(kind, exit_code as i32, parsed.as_ref(), None)
        } else {
            let msg = format!("corex-ti/движок не записал ui-result.json (код выхода {exit_code}). См. engine.log.");
            summarize(kind, exit_code as i32, None, Some(&msg))
        };
        ActionOutcome { kind, exit_code: exit_code as i32, ok, summary, result: parsed }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn args_include_action_and_outfile() {
        let a = build_engine_args(ActionKind::VerifyDrift, "sel.json", "res.json", "");
        assert!(a.iter().any(|x| x == "-VerifyDrift"));
        assert!(a.iter().any(|x| x == "-OutFile"));
        assert!(a.iter().any(|x| x == "-NoTi"));
        let p = build_parameters(ActionKind::Apply, r"C:\x y\sel.json", "res.json", "COREX\\bob");
        assert!(p.starts_with("-- powershell.exe"));
        assert!(p.contains("\"C:\\x y\\sel.json\""));
        assert!(p.contains("-InteractiveUser COREX\\bob"));
    }

    #[test]
    fn summarize_verify_and_apply() {
        let v: Value = serde_json::from_str(r#"{"ok":false,"drift":true,"checkedConditions":96,"diffs":[{"module":"bluetooth","desired":"disabled","condition":{"op":"service_start_get","name":"bthserv"}}]}"#).unwrap();
        let (ok, text) = summarize(ActionKind::VerifyDrift, 1, Some(&v), None);
        assert!(!ok);
        assert!(text.contains("bthserv"));
        let v2: Value = serde_json::from_str(r#"{"ok":true,"opsApplied":3,"changes":[1,2,3],"warnings":["w"],"rebootScheduled":true,"transactionId":"tx"}"#).unwrap();
        let (ok2, text2) = summarize(ActionKind::Apply, 0, Some(&v2), None);
        assert!(ok2);
        assert!(text2.contains("Перезагрузка запланирована"));
    }
}

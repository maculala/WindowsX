// Native status readers: registry, SCM, files, Task Scheduler XML, state.json/history.json.
use crate::catalog::{Catalog, Module, Selection};
use crate::util::{corex_root, history_path, state_path, wide};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::Path;
use windows_sys::Win32::Foundation::ERROR_SUCCESS;
use windows_sys::Win32::Storage::FileSystem::GetFileAttributesW;
use windows_sys::Win32::System::Registry::{
    RegCloseKey, RegEnumKeyExW, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER,
    HKEY_LOCAL_MACHINE, KEY_READ, REG_DWORD, REG_EXPAND_SZ, REG_MULTI_SZ, REG_SZ, REG_VALUE_TYPE,
};
use windows_sys::Win32::System::Services::{
    CloseServiceHandle, OpenSCManagerW, OpenServiceW, QueryServiceConfigW, QueryServiceStatusEx,
    QUERY_SERVICE_CONFIGW, SC_MANAGER_CONNECT, SC_STATUS_PROCESS_INFO, SERVICE_QUERY_CONFIG,
    SERVICE_QUERY_STATUS, SERVICE_STATUS_PROCESS,
};

#[derive(Clone, Debug)]
pub enum RegValue {
    Missing,
    Dword(u32),
    String(String),
    Multi(Vec<String>),
    Other,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tri {
    True,
    False,
    Unknown,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ModuleState {
    Enabled,
    Disabled,
    Unknown,
}

impl ModuleState {
    pub fn label(self) -> &'static str {
        match self {
            ModuleState::Enabled => "включён",
            ModuleState::Disabled => "выключен",
            ModuleState::Unknown => "неизвестно",
        }
    }
}

#[derive(Clone, Debug)]
pub struct ModuleStatus {
    pub state: ModuleState,
    pub detail: String,
    pub source: &'static str,
}

#[derive(Clone, Debug, Default)]
pub struct StateInfo {
    pub present: bool,
    pub shell_mode: String,
    pub modules: HashMap<String, bool>,
    pub restored_all: bool,
    pub applied_phases: Vec<String>,
    pub last_transaction: String,
    pub updated_at: String,
    pub error: String,
}

#[derive(Clone, Debug)]
pub struct HistoryTx {
    pub id: String,
    pub action: String,
    pub status: String,
    pub undone: bool,
    pub changes: usize,
    pub errors: usize,
    pub target: String,
    pub started: String,
    pub finished: String,
}

impl HistoryTx {
    pub fn line(&self) -> String {
        let undone = if self.undone { " [отменена]" } else { "" };
        let target = if self.target.is_empty() {
            String::new()
        } else {
            format!(" -> {}", self.target)
        };
        let when = if self.started.is_empty() {
            String::new()
        } else if self.finished.is_empty() {
            format!(" @ {}..", self.started)
        } else {
            format!(" @ {}..{}", self.started, self.finished)
        };
        format!(
            "{} {} {} изменений={} ошибок={}{}{}{}",
            self.id, self.action, self.status, self.changes, self.errors, undone, target, when
        )
    }
}

fn reg_root(hive: &str) -> Option<HKEY> {
    match hive {
        "SYSTEM" | "SOFTWARE" => Some(HKEY_LOCAL_MACHINE),
        "HKCU" => Some(HKEY_CURRENT_USER),
        _ => None,
    }
}

fn reg_full_path(hive: &str, key: &str) -> String {
    let k = key.trim_start_matches('\\');
    match hive {
        "SYSTEM" => format!(r"SYSTEM\{k}"),
        "SOFTWARE" => format!(r"SOFTWARE\{k}"),
        "HKCU" => k.to_string(),
        _ => format!(r"{hive}\{k}"),
    }
}

pub fn control_set() -> String {
    if let RegValue::Dword(n) = query_reg("SYSTEM", "Select", "Current") {
        return format!("ControlSet{n:03}");
    }
    "ControlSet001".to_string()
}

pub fn resolve_key(key: &str) -> String {
    if key.contains("{ControlSet}") {
        key.replace("{ControlSet}", &control_set())
    } else {
        key.to_string()
    }
}

pub fn query_reg(hive: &str, key: &str, name: &str) -> RegValue {
    let Some(root) = reg_root(hive) else {
        return RegValue::Missing;
    };
    let full = reg_full_path(hive, &resolve_key(key));
    let wpath = wide(&full);
    let mut hkey: HKEY = std::ptr::null_mut();
    unsafe {
        let rc = RegOpenKeyExW(root, wpath.as_ptr(), 0, KEY_READ, &mut hkey);
        if rc != ERROR_SUCCESS || hkey.is_null() {
            return RegValue::Missing;
        }
        let wname = wide(name);
        let mut typ: REG_VALUE_TYPE = 0;
        let mut size: u32 = 0;
        let rc = RegQueryValueExW(
            hkey,
            wname.as_ptr(),
            std::ptr::null(),
            &mut typ,
            std::ptr::null_mut(),
            &mut size,
        );
        if rc != ERROR_SUCCESS {
            RegCloseKey(hkey);
            return RegValue::Missing;
        }
        let mut buf = vec![0u8; size as usize + 2];
        let mut sz = size;
        let rc = RegQueryValueExW(
            hkey,
            wname.as_ptr(),
            std::ptr::null(),
            &mut typ,
            buf.as_mut_ptr(),
            &mut sz,
        );
        RegCloseKey(hkey);
        if rc != ERROR_SUCCESS {
            return RegValue::Missing;
        }
        match typ {
            REG_DWORD if sz >= 4 => {
                RegValue::Dword(u32::from_le_bytes([buf[0], buf[1], buf[2], buf[3]]))
            }
            REG_SZ | REG_EXPAND_SZ => {
                let units: Vec<u16> = buf
                    .chunks_exact(2)
                    .map(|c| u16::from_le_bytes([c[0], c[1]]))
                    .take_while(|&c| c != 0)
                    .collect();
                RegValue::String(String::from_utf16_lossy(&units))
            }
            REG_MULTI_SZ => {
                let units: Vec<u16> = buf
                    .chunks_exact(2)
                    .map(|c| u16::from_le_bytes([c[0], c[1]]))
                    .collect();
                let mut out = Vec::new();
                let mut cur = Vec::new();
                for c in units {
                    if c == 0 {
                        if !cur.is_empty() {
                            out.push(String::from_utf16_lossy(&cur));
                            cur.clear();
                        }
                    } else {
                        cur.push(c);
                    }
                }
                if !cur.is_empty() {
                    out.push(String::from_utf16_lossy(&cur));
                }
                RegValue::Multi(out)
            }
            _ => RegValue::Other,
        }
    }
}

fn enum_subkeys(hive: &str, key: &str) -> Option<Vec<String>> {
    let root = reg_root(hive)?;
    let full = reg_full_path(hive, &resolve_key(key));
    let wpath = wide(&full);
    let mut hkey: HKEY = std::ptr::null_mut();
    unsafe {
        let rc = RegOpenKeyExW(root, wpath.as_ptr(), 0, KEY_READ, &mut hkey);
        if rc != ERROR_SUCCESS || hkey.is_null() {
            return None;
        }
        let mut out = Vec::new();
        let mut idx = 0u32;
        loop {
            let mut buf = vec![0u16; 512];
            let mut len = buf.len() as u32;
            let rc = RegEnumKeyExW(
                hkey,
                idx,
                buf.as_mut_ptr(),
                &mut len,
                std::ptr::null(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            );
            if rc != ERROR_SUCCESS {
                break;
            }
            buf.truncate(len as usize);
            out.push(String::from_utf16_lossy(&buf));
            idx += 1;
        }
        RegCloseKey(hkey);
        Some(out)
    }
}

fn reg_matches(v: &RegValue, expected: &Value) -> bool {
    match (v, expected) {
        (RegValue::Dword(cur), Value::Number(n)) => {
            if let Some(x) = n.as_u64() {
                u64::from(*cur) == x
            } else if let Some(x) = n.as_i64() {
                i64::from(*cur) == x
            } else {
                false
            }
        }
        (RegValue::Dword(cur), Value::Bool(b)) => (*cur != 0) == *b,
        (RegValue::String(cur), Value::String(s)) => cur == s,
        (RegValue::Multi(cur), Value::String(s)) => cur.iter().any(|x| x == s),
        _ => false,
    }
}

fn reg_condition_value(cond: &Value) -> Tri {
    let hive = cond.get("hive").and_then(|v| v.as_str()).unwrap_or("");
    let key = cond.get("key").and_then(|v| v.as_str()).unwrap_or("");
    let name = cond.get("name").and_then(|v| v.as_str()).unwrap_or("");
    let cur = query_reg(hive, key, name);
    let mut any = false;
    if let Some(abs) = cond.get("absent").and_then(|v| v.as_bool()) {
        any = true;
        let missing = matches!(cur, RegValue::Missing);
        if missing != abs {
            return Tri::False;
        }
    }
    if let Some(eq) = cond.get("equals") {
        any = true;
        if matches!(cur, RegValue::Missing) || !reg_matches(&cur, eq) {
            return Tri::False;
        }
    }
    if let Some(neq) = cond.get("not_equals") {
        any = true;
        if !matches!(cur, RegValue::Missing) && reg_matches(&cur, neq) {
            return Tri::False;
        }
    }
    if any {
        Tri::True
    } else {
        Tri::Unknown
    }
}

fn service_leaves(base: &str, template: bool) -> Vec<String> {
    let cs = control_set();
    let Some(names) = enum_subkeys("SYSTEM", &format!(r"{cs}\Services")) else {
        return Vec::new();
    };
    let lower = base.to_lowercase();
    let mut out = Vec::new();
    for n in names {
        let nl = n.to_lowercase();
        if nl == lower {
            out.push(n);
            continue;
        }
        if template {
            if let Some(rest) = nl.strip_prefix(&lower) {
                if let Some(hex) = rest.strip_prefix('_') {
                    if (4..=12).contains(&hex.len()) && hex.chars().all(|c| c.is_ascii_hexdigit()) {
                        out.push(n);
                    }
                }
            }
        }
    }
    out.sort_by(|a, b| a.to_lowercase().cmp(&b.to_lowercase()));
    out
}

fn service_starts(base: &str, template: bool) -> Vec<(String, Option<u32>)> {
    let cs = control_set();
    service_leaves(base, template)
        .into_iter()
        .map(|leaf| {
            let v = query_reg("SYSTEM", &format!(r"{cs}\Services\{leaf}"), "Start");
            let start = if let RegValue::Dword(n) = v { Some(n) } else { None };
            (leaf, start)
        })
        .collect()
}

pub fn service_runtime(name: &str) -> String {
    unsafe {
        let scm = OpenSCManagerW(std::ptr::null(), std::ptr::null(), SC_MANAGER_CONNECT);
        if scm.is_null() {
            return "SCM недоступен".to_string();
        }
        let wname = wide(name);
        let svc = OpenServiceW(scm, wname.as_ptr(), SERVICE_QUERY_STATUS | SERVICE_QUERY_CONFIG);
        if svc.is_null() {
            CloseServiceHandle(scm);
            return "служба не найдена".to_string();
        }
        let mut status: SERVICE_STATUS_PROCESS = std::mem::zeroed();
        let mut needed = 0u32;
        let mut state = "?".to_string();
        if QueryServiceStatusEx(
            svc,
            SC_STATUS_PROCESS_INFO,
            &mut status as *mut SERVICE_STATUS_PROCESS as *mut u8,
            std::mem::size_of::<SERVICE_STATUS_PROCESS>() as u32,
            &mut needed,
        ) != 0
        {
            state = match status.dwCurrentState {
                1 => "остановлена",
                2 => "запускается",
                3 => "останавливается",
                4 => "работает",
                5 => "продолжается",
                6 => "пауза",
                7 => "приостановлена",
                _ => "неизвестно",
            }
            .to_string();
        }
        let mut buf = [0u8; 4096];
        let mut needed2 = 0u32;
        let mut start = "?".to_string();
        if QueryServiceConfigW(
            svc,
            buf.as_mut_ptr() as *mut QUERY_SERVICE_CONFIGW,
            buf.len() as u32,
            &mut needed2,
        ) != 0
        {
            let cfg = &*(buf.as_ptr() as *const QUERY_SERVICE_CONFIGW);
            start = match cfg.dwStartType {
                0 => "0",
                1 => "1",
                2 => "2",
                3 => "3",
                4 => "4",
                _ => "?",
            }
            .to_string();
        }
        CloseServiceHandle(svc);
        CloseServiceHandle(scm);
        format!("{state}, Start={start}")
    }
}

fn condition_service(cond: &Value) -> Tri {
    let name = cond.get("name").and_then(|v| v.as_str()).unwrap_or("");
    let template = cond.get("template").and_then(|v| v.as_bool()).unwrap_or(false);
    let starts = service_starts(name, template);
    let vals: Vec<u32> = starts.iter().filter_map(|(_, s)| *s).collect();
    let mut any = false;
    if let Some(eq) = cond.get("equals").and_then(|v| v.as_u64()) {
        any = true;
        let eq = eq as u32;
        if vals.iter().any(|&s| s != eq) {
            return Tri::False;
        }
    }
    if let Some(neq) = cond.get("not_equals").and_then(|v| v.as_u64()) {
        any = true;
        let neq = neq as u32;
        if vals.iter().any(|&s| s == neq) {
            return Tri::False;
        }
    }
    if any {
        Tri::True
    } else {
        Tri::Unknown
    }
}

fn decode_text(bytes: &[u8]) -> String {
    if bytes.len() >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE {
        let units: Vec<u16> = bytes[2..]
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .collect();
        return String::from_utf16_lossy(&units);
    }
    if bytes.len() >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF {
        let units: Vec<u16> = bytes[2..]
            .chunks_exact(2)
            .map(|c| u16::from_be_bytes([c[0], c[1]]))
            .collect();
        return String::from_utf16_lossy(&units);
    }
    if bytes.len() >= 4 && bytes.len() % 2 == 0 && bytes[1] == 0 && bytes[3] == 0 {
        let units: Vec<u16> = bytes
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .collect();
        return String::from_utf16_lossy(&units);
    }
    String::from_utf8_lossy(bytes).to_string()
}

fn task_enabled_condition(cond: &Value) -> Tri {
    let path = cond.get("path").and_then(|v| v.as_str()).unwrap_or("");
    let expected = cond.get("enabled").and_then(|v| v.as_bool());
    let rel = path.trim_start_matches('\\').replace('/', "\\");
    let file = Path::new(r"C:\Windows\System32\Tasks").join(rel);
    let Ok(bytes) = fs::read(&file) else {
        // Engine treats a missing task as satisfied for both enabled values.
        return Tri::True;
    };
    let text = decode_text(&bytes).to_lowercase().replace([' ', '\r', '\n', '\t'], "");
    let enabled = !text.contains("<enabled>false</enabled>");
    match expected {
        Some(e) => {
            if enabled == e {
                Tri::True
            } else {
                Tri::False
            }
        }
        None => Tri::Unknown,
    }
}

fn appx_present(name: &str) -> Tri {
    let lower = name.to_lowercase();
    let mut opened = false;
    let mut found = false;
    let base = r"Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Applications";
    if let Some(names) = enum_subkeys("SOFTWARE", base) {
        opened = true;
        for n in names {
            let nl = n.to_lowercase();
            if nl == lower || nl.starts_with(&format!("{lower}_")) {
                found = true;
                break;
            }
        }
    }
    if !found {
        if let Ok(rd) = fs::read_dir(r"C:\Program Files\WindowsApps") {
            opened = true;
            for e in rd.flatten() {
                let n = e.file_name().to_string_lossy().to_lowercase();
                if n == lower || n.starts_with(&format!("{lower}_")) {
                    found = true;
                    break;
                }
            }
        }
    }
    if found {
        Tri::True
    } else if opened {
        Tri::False
    } else {
        Tri::Unknown
    }
}

pub fn current_shell_mode(cat: &Catalog) -> String {
    let hkcu = query_reg(
        "HKCU",
        r"Software\Microsoft\Windows NT\CurrentVersion\Winlogon",
        "Shell",
    );
    if let RegValue::String(s) = hkcu {
        if s.to_lowercase().contains("rs-shell") && cat.shells.iter().any(|x| x.id == "winrust_only") {
            return "winrust_only".to_string();
        }
    }
    let a = query_reg("SOFTWARE", r"Policies\Microsoft\Dsh", "AllowNewsAndInterests");
    let b = query_reg(
        "SOFTWARE",
        r"Policies\Microsoft\Windows\WindowsCopilot",
        "TurnOffWindowsCopilot",
    );
    let c = query_reg(
        "SOFTWARE",
        r"Policies\Microsoft\Windows\Windows Search",
        "DisableSearchBoxSuggestions",
    );
    let light = matches!(a, RegValue::Dword(0))
        && matches!(b, RegValue::Dword(1))
        && matches!(c, RegValue::Dword(1));
    if light && cat.shells.iter().any(|x| x.id == "light_explorer") {
        return "light_explorer".to_string();
    }
    if cat.shells.iter().any(|x| x.id == "stock_explorer") {
        "stock_explorer".to_string()
    } else {
        cat.shell_default.clone()
    }
}

pub fn eval_condition(cat: &Catalog, cond: &Value) -> Tri {
    let op = cond.get("op").and_then(|v| v.as_str()).unwrap_or("");
    match op {
        "registry_get" => reg_condition_value(cond),
        "service_start_get" => condition_service(cond),
        "path_exists" => {
            let path = cond.get("path").and_then(|v| v.as_str()).unwrap_or("");
            let expected = cond.get("exists").and_then(|v| v.as_bool());
            let wp = wide(path);
            let exists = unsafe { GetFileAttributesW(wp.as_ptr()) != 0xFFFF_FFFF };
            match expected {
                Some(e) => {
                    if exists == e {
                        Tri::True
                    } else {
                        Tri::False
                    }
                }
                None => Tri::Unknown,
            }
        }
        "task_enabled" => task_enabled_condition(cond),
        "appx_get" => {
            let name = cond.get("name").and_then(|v| v.as_str()).unwrap_or("");
            let present = appx_present(name);
            if present == Tri::Unknown {
                return Tri::Unknown;
            }
            match cond.get("present").and_then(|v| v.as_bool()) {
                Some(e) => {
                    if (present == Tri::True) == e {
                        Tri::True
                    } else {
                        Tri::False
                    }
                }
                None => Tri::Unknown,
            }
        }
        "shell_get" => {
            let mode = cond.get("mode").and_then(|v| v.as_str()).unwrap_or("");
            if current_shell_mode(cat) == mode {
                Tri::True
            } else {
                Tri::False
            }
        }
        "feature_get" => Tri::Unknown,
        _ => Tri::Unknown,
    }
}

fn condition_desc(cat: &Catalog, cond: &Value) -> String {
    let op = cond.get("op").and_then(|v| v.as_str()).unwrap_or("");
    match op {
        "service_start_get" => {
            let name = cond.get("name").and_then(|v| v.as_str()).unwrap_or("");
            let template = cond.get("template").and_then(|v| v.as_bool()).unwrap_or(false);
            let starts = service_starts(name, template);
            if starts.is_empty() {
                format!("{name}: служба отсутствует")
            } else {
                let list: Vec<String> = starts
                    .iter()
                    .map(|(leaf, s)| {
                        format!("{leaf} Start={}", s.map(|x| x.to_string()).unwrap_or_else(|| "?".into()))
                    })
                    .collect();
                let rt = if !template {
                    format!(" ({})", service_runtime(name))
                } else {
                    String::new()
                };
                format!("{}: {}{rt}", name, list.join(", "))
            }
        }
        "registry_get" => {
            let hive = cond.get("hive").and_then(|v| v.as_str()).unwrap_or("");
            let key = cond.get("key").and_then(|v| v.as_str()).unwrap_or("");
            let name = cond.get("name").and_then(|v| v.as_str()).unwrap_or("");
            let v = query_reg(hive, key, name);
            let shown = match v {
                RegValue::Missing => "нет".to_string(),
                RegValue::Dword(n) => n.to_string(),
                RegValue::String(s) => s,
                RegValue::Multi(a) => a.join("|"),
                RegValue::Other => "другое".to_string(),
            };
            format!("{hive}\\{}\\{} = {shown}", resolve_key(key), name)
        }
        "path_exists" => {
            let p = cond.get("path").and_then(|v| v.as_str()).unwrap_or("");
            let wp = wide(p);
            let exists = unsafe { GetFileAttributesW(wp.as_ptr()) != 0xFFFF_FFFF };
            format!("{p}: {}", if exists { "есть" } else { "нет" })
        }
        "task_enabled" => {
            let p = cond.get("path").and_then(|v| v.as_str()).unwrap_or("");
            format!("Задача {p}")
        }
        "appx_get" => {
            let name = cond.get("name").and_then(|v| v.as_str()).unwrap_or("");
            let state = match appx_present(name) {
                Tri::True => "есть",
                Tri::False => "нет",
                Tri::Unknown => "неизвестно",
            };
            format!("Appx {name}: {state}")
        }
        "feature_get" => {
            let name = cond.get("name").and_then(|v| v.as_str()).unwrap_or("");
            format!("Компонент Windows {name} (проверка по state.json)")
        }
        "shell_get" => format!("Оболочка = {}", current_shell_mode(cat)),
        _ => format!("{op} (нет нативной проверки)"),
    }
}

pub fn compute_module_status(cat: &Catalog, m: &Module, state: &StateInfo) -> ModuleStatus {
    if let Some(so) = cat.shell_for_module(&m.id) {
        let cur = current_shell_mode(cat);
        let enabled = cur == so.id;
        return ModuleStatus {
            state: if enabled { ModuleState::Enabled } else { ModuleState::Disabled },
            detail: format!(
                "Текущий режим оболочки: {} ({})\nИсточник: HKCU Winlogon + политики Windows",
                cat.shell_name(&cur),
                cur
            ),
            source: "Win32/реестр",
        };
    }
    let tris: Vec<Tri> = m.detect.iter().map(|c| eval_condition(cat, c)).collect();
    let any_false = tris.iter().any(|t| *t == Tri::False);
    let all_true = !tris.is_empty() && tris.iter().all(|t| *t == Tri::True);
    let (state_now, source) = if any_false {
        (ModuleState::Disabled, "Win32")
    } else if all_true {
        (ModuleState::Enabled, "Win32")
    } else if let Some(&v) = state.modules.get(&m.id) {
        (if v { ModuleState::Enabled } else { ModuleState::Disabled }, "state.json")
    } else {
        (ModuleState::Unknown, "—")
    };
    let mut lines = Vec::new();
    for c in m.detect.iter().take(6) {
        let tri = eval_condition(cat, c);
        let mark = match tri {
            Tri::True => "✓",
            Tri::False => "✗",
            Tri::Unknown => "?",
        };
        lines.push(format!("{mark} {}", condition_desc(cat, c)));
    }
    if m.detect.len() > 6 {
        lines.push(format!("… ещё {} условий", m.detect.len() - 6));
    }
    ModuleStatus {
        state: state_now,
        detail: lines.join("\n"),
        source,
    }
}

pub fn compute_statuses(cat: &Catalog, state: &StateInfo) -> HashMap<String, ModuleStatus> {
    let mut out = HashMap::new();
    for m in &cat.modules {
        out.insert(m.id.clone(), compute_module_status(cat, m, state));
    }
    out
}

pub fn current_states_map(
    cat: &Catalog,
    statuses: &HashMap<String, ModuleStatus>,
    state: &StateInfo,
) -> HashMap<String, bool> {
    let mut out = HashMap::new();
    for m in &cat.modules {
        if let Some(st) = statuses.get(&m.id) {
            match st.state {
                ModuleState::Enabled => {
                    out.insert(m.id.clone(), true);
                }
                ModuleState::Disabled => {
                    out.insert(m.id.clone(), false);
                }
                ModuleState::Unknown => {
                    if let Some(&v) = state.modules.get(&m.id) {
                        out.insert(m.id.clone(), v);
                    }
                }
            }
        } else if let Some(&v) = state.modules.get(&m.id) {
            out.insert(m.id.clone(), v);
        }
    }
    out
}

pub fn load_state(path: &Path) -> StateInfo {
    let mut out = StateInfo::default();
    let Ok(text) = fs::read_to_string(path) else {
        return out;
    };
    match serde_json::from_str::<Value>(&text) {
        Ok(v) => {
            out.present = true;
            out.shell_mode = v.get("shellMode").and_then(|x| x.as_str()).unwrap_or("").to_string();
            out.restored_all = v.get("restoredAll").and_then(|x| x.as_bool()).unwrap_or(false);
            out.last_transaction = v.get("lastTransaction").and_then(|x| x.as_str()).unwrap_or("").to_string();
            out.updated_at = v.get("updatedAtUtc").and_then(|x| x.as_str()).unwrap_or("").to_string();
            if let Some(a) = v.get("appliedPhases").and_then(|x| x.as_array()) {
                out.applied_phases = a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect();
            }
            if let Some(m) = v.get("modules").and_then(|x| x.as_object()) {
                for (k, val) in m {
                    if let Some(b) = val.as_bool() {
                        out.modules.insert(k.clone(), b);
                    }
                }
            }
        }
        Err(e) => out.error = format!("state.json: {e}"),
    }
    out
}

pub fn load_history(path: &Path) -> Vec<HistoryTx> {
    let Ok(text) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let Ok(v) = serde_json::from_str::<Value>(&text) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    if let Some(arr) = v.get("transactions").and_then(|x| x.as_array()) {
        for t in arr {
            out.push(HistoryTx {
                id: t.get("id").and_then(|x| x.as_str()).unwrap_or("").to_string(),
                action: t.get("action").and_then(|x| x.as_str()).unwrap_or("").to_string(),
                status: t.get("status").and_then(|x| x.as_str()).unwrap_or("").to_string(),
                undone: t.get("undone").and_then(|x| x.as_bool()).unwrap_or(false),
                changes: t.get("changes").and_then(|x| x.as_array()).map(|a| a.len()).unwrap_or(0),
                errors: t.get("errors").and_then(|x| x.as_array()).map(|a| a.len()).unwrap_or(0),
                target: t.get("targetTransaction").and_then(|x| x.as_str()).unwrap_or("").to_string(),
                started: t
                    .get("startedAtUtc")
                    .or_else(|| t.get("createdAtUtc"))
                    .and_then(|x| x.as_str())
                    .unwrap_or("")
                    .to_string(),
                finished: t.get("finishedAtUtc").and_then(|x| x.as_str()).unwrap_or("").to_string(),
            });
        }
    }
    out
}

pub fn tail_text(path: &Path, max_chars: usize) -> String {
    let Ok(text) = fs::read_to_string(path) else {
        return String::new();
    };
    let chars: Vec<char> = text.chars().collect();
    if chars.len() <= max_chars {
        text
    } else {
        chars[chars.len() - max_chars..].iter().collect()
    }
}

pub fn selection_from_state(cat: &Catalog, state: &StateInfo) -> Option<Selection> {
    if !state.present {
        return None;
    }
    let mut enabled = HashSet::new();
    if state.restored_all {
        // Factory state: all components present, optimizations off, stock shell.
        for m in &cat.modules {
            if m.kind == "component" && !cat.is_shell(m) {
                enabled.insert(m.id.clone());
            }
        }
    } else {
        for m in &cat.modules {
            if *state.modules.get(&m.id).unwrap_or(&false) {
                enabled.insert(m.id.clone());
            }
        }
    }
    let shell_mode = if cat.shells.iter().any(|s| s.id == state.shell_mode) {
        state.shell_mode.clone()
    } else if state.restored_all && cat.shells.iter().any(|s| s.id == "stock_explorer") {
        "stock_explorer".to_string()
    } else {
        cat.shell_default.clone()
    };
    for s in &cat.shells {
        enabled.remove(&s.module);
    }
    if let Some(so) = cat.shell_module(&shell_mode) {
        enabled.insert(so);
    }
    let profile = crate::catalog::match_profile(cat, &enabled, &shell_mode);
    Some(Selection {
        enabled,
        shell_mode,
        profile,
        selected: None,
        query: String::new(),
    })
}

pub fn load_initial_selection(cat: &Catalog) -> Selection {
    let st = load_state(&state_path());
    if st.present && st.restored_all {
        let statuses = compute_statuses(cat, &st);
        return selection_from_statuses(cat, &st, &statuses);
    }
    if let Some(sel) = selection_from_state(cat, &st) {
        return sel;
    }
    let path = crate::util::selection_path();
    if let Ok(text) = fs::read_to_string(&path) {
        if let Ok(v) = serde_json::from_str::<Value>(&text) {
            if let Ok((enabled, shell, profile)) = crate::catalog::selection_from_json(&v) {
                if cat.shells.iter().any(|s| s.id == shell) {
                    return Selection {
                        enabled,
                        shell_mode: shell,
                        profile,
                        selected: None,
                        query: String::new(),
                    };
                }
            }
        }
    }
    let install_sel = corex_root().join("selection.json");
    if let Ok(text) = fs::read_to_string(&install_sel) {
        if let Ok(v) = serde_json::from_str::<Value>(&text) {
            if let Ok((enabled, shell, profile)) = crate::catalog::selection_from_json(&v) {
                if cat.shells.iter().any(|s| s.id == shell) {
                    return Selection {
                        enabled,
                        shell_mode: shell,
                        profile,
                        selected: None,
                        query: String::new(),
                    };
                }
            }
        }
    }
    crate::catalog::resolve_profile(cat, &cat.default_profile().id).unwrap_or_else(|_| Selection {
        enabled: HashSet::new(),
        shell_mode: cat.shell_default.clone(),
        profile: "custom".to_string(),
        selected: None,
        query: String::new(),
    })
}

/// Builds a selection from the actually detected module states (used after RestoreAll, when
/// state.modules is intentionally empty and the baseline may legitimately lack optional
/// components such as Store apps, OneDrive, hibernation or features).
pub fn selection_from_statuses(
    cat: &Catalog,
    state: &StateInfo,
    statuses: &HashMap<String, ModuleStatus>,
) -> Selection {
    let mut enabled = HashSet::new();
    let shell_mode = if state.present && cat.shells.iter().any(|s| s.id == state.shell_mode) {
        state.shell_mode.clone()
    } else {
        let cur = current_shell_mode(cat);
        if cat.shells.iter().any(|s| s.id == cur) {
            cur
        } else {
            cat.shell_default.clone()
        }
    };
    for m in &cat.modules {
        if cat.is_shell(m) {
            continue;
        }
        let on = match statuses.get(&m.id).map(|s| s.state) {
            Some(ModuleState::Enabled) => true,
            Some(ModuleState::Disabled) => false,
            _ => *state.modules.get(&m.id).unwrap_or(&false),
        };
        if on {
            enabled.insert(m.id.clone());
        }
    }
    if let Some(so) = cat.shell_module(&shell_mode) {
        for s in &cat.shells {
            enabled.remove(&s.module);
        }
        enabled.insert(so);
    }
    let profile = crate::catalog::match_profile(cat, &enabled, &shell_mode);
    Selection {
        enabled,
        shell_mode,
        profile,
        selected: None,
        query: String::new(),
    }
}

pub fn load_catalog_default() -> Result<Catalog, String> {
    let p = crate::util::catalog_path();
    if p.exists() {
        return Catalog::load(&p);
    }
    // Development fallback next to the executable.
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    if let Some(dir) = exe.parent() {
        let alt = dir.join(r"..\..\catalog\components.json");
        if alt.exists() {
            return Catalog::load(&alt);
        }
        let alt2 = dir.join(r"catalog\components.json");
        if alt2.exists() {
            return Catalog::load(&alt2);
        }
    }
    Catalog::load(&p)
}

#[allow(dead_code)]
pub fn history_path_for_tests() -> std::path::PathBuf {
    history_path()
}

#[allow(dead_code)]
pub fn state_path_for_tests() -> std::path::PathBuf {
    state_path()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    #[test]
    fn parse_history_and_state() {
        let mut p = std::env::temp_dir();
        p.push(format!("cx-state-{}.json", std::process::id()));
        fs::write(
            &p,
            r#"{"schema":"corex/state.v1","shellMode":"winrust_only","restoredAll":false,"modules":{"store":true,"wsl2":false},"appliedPhases":["offline"]}"#,
        )
        .unwrap();
        let st = load_state(&p);
        assert!(st.present);
        assert_eq!(st.shell_mode, "winrust_only");
        assert_eq!(st.modules.get("store"), Some(&true));
        let _ = fs::remove_file(&p);
        let hp: PathBuf = std::env::temp_dir().join(format!("cx-hist-{}.json", std::process::id()));
        fs::write(&hp, r#"{"transactions":[{"id":"t1","action":"apply","status":"applied","changes":[1,2],"errors":[]},{"id":"t2","action":"undo","status":"applied","undone":false,"targetTransaction":"t1"}]}"#).unwrap();
        let h = load_history(&hp);
        assert_eq!(h.len(), 2);
        assert_eq!(h[0].changes, 2);
        assert_eq!(h[1].target, "t1");
        let _ = fs::remove_file(&hp);
    }

    #[test]
    fn task_xml_enabled_detection() {
        let bytes = "<Task><Settings><Enabled>false</Enabled></Settings></Task>".as_bytes();
        let s = decode_text(bytes).to_lowercase().replace([' ', '\r', '\n', '\t'], "");
        assert!(s.contains("<enabled>false</enabled>"));
    }

    #[test]
    fn shell_mode_reads_native_registry() {
        let p = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../catalog/components.json");
        let cat = Catalog::load(&p).unwrap();
        let m = current_shell_mode(&cat);
        assert!(cat.shells.iter().any(|s| s.id == m));
    }
}

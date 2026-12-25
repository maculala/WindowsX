// Shared small helpers (UTF-16, command-line quoting, environment paths).
use std::path::PathBuf;

pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

pub fn quote_arg(s: &str) -> String {
    if s.is_empty() {
        return "\"\"".to_string();
    }
    if !s.chars().any(|c| c.is_whitespace() || c == '"') {
        return s.to_string();
    }
    let mut out = String::from("\"");
    let mut backslashes = 0usize;
    for c in s.chars() {
        match c {
            '\\' => backslashes += 1,
            '"' => {
                out.push_str(&"\\".repeat(backslashes * 2 + 1));
                out.push('"');
                backslashes = 0;
            }
            _ => {
                if backslashes > 0 {
                    out.push_str(&"\\".repeat(backslashes));
                    backslashes = 0;
                }
                out.push(c);
            }
        }
    }
    if backslashes > 0 {
        out.push_str(&"\\".repeat(backslashes * 2));
    }
    out.push('"');
    out
}

pub fn corex_root() -> PathBuf {
    if let Ok(v) = std::env::var("COREX_ROOT") {
        if !v.trim().is_empty() {
            return PathBuf::from(v);
        }
    }
    PathBuf::from(r"C:\Windows\CoreX")
}

pub fn local_app_data() -> PathBuf {
    if let Ok(v) = std::env::var("LOCALAPPDATA") {
        if !v.trim().is_empty() {
            return PathBuf::from(v);
        }
    }
    PathBuf::from(r"C:\Users\Public\AppData\Local")
}

pub fn ui_dir() -> PathBuf {
    local_app_data().join("CoreX")
}

pub fn selection_path() -> PathBuf {
    ui_dir().join("selection.json")
}

pub fn result_path() -> PathBuf {
    ui_dir().join("ui-result.json")
}

pub fn catalog_path() -> PathBuf {
    corex_root().join(r"catalog\components.json")
}

pub fn state_path() -> PathBuf {
    corex_root().join("state.json")
}

pub fn history_path() -> PathBuf {
    corex_root().join("history.json")
}

pub fn engine_log_path() -> PathBuf {
    corex_root().join("engine.log")
}

pub fn engine_script_path() -> PathBuf {
    corex_root().join(r"system\engine\CoreXEngine.ps1")
}

pub fn corex_ti_path() -> PathBuf {
    corex_root().join(r"bin\corex-ti.exe")
}

pub fn vault_path() -> PathBuf {
    corex_root().join("vault.wim")
}

pub fn manifest_path() -> PathBuf {
    corex_root().join(r"catalog\vault.manifest.json")
}

pub fn interactive_user() -> String {
    let user = std::env::var("USERNAME").unwrap_or_default();
    let domain = std::env::var("USERDOMAIN").unwrap_or_default();
    if user.is_empty() {
        return String::new();
    }
    if domain.is_empty() {
        user
    } else {
        format!("{domain}\\{user}")
    }
}


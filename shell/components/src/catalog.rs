// Core X Components — catalog, selection resolution, dependency/conflict graph, RAM deltas.
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::Path;

#[derive(Clone, Debug, Default)]
pub struct RamCost {
    pub value: Option<f64>,
    pub kind: String,
    pub source: String,
    pub note: String,
}

#[derive(Clone, Debug)]
pub struct Module {
    pub id: String,
    pub name: String,
    pub description: String,
    pub category: String,
    pub kind: String,
    pub tier: i64,
    pub phase: String,
    pub reversible: bool,
    pub default: bool,
    pub requires: Vec<String>,
    pub conflicts: Vec<String>,
    pub group: Option<String>,
    pub tags: Vec<String>,
    pub ram: RamCost,
    pub reboot_required: bool,
    pub restore_source: String,
    pub detect: Vec<Value>,
}

#[derive(Clone, Debug)]
pub struct Profile {
    pub id: String,
    pub name: String,
    pub shell_mode: String,
    pub keep: Vec<String>,
    pub default: bool,
}

#[derive(Clone, Debug)]
pub struct ShellOption {
    pub id: String,
    pub module: String,
    pub name: String,
}

#[derive(Clone, Debug)]
pub struct Catalog {
    pub version: String,
    pub base: String,
    pub shell_group: String,
    pub shell_default: String,
    pub profiles: Vec<Profile>,
    pub shells: Vec<ShellOption>,
    pub modules: Vec<Module>,
}

#[derive(Clone, Debug, Default)]
pub struct Selection {
    pub enabled: HashSet<String>,
    pub shell_mode: String,
    pub profile: String,
    pub selected: Option<String>,
    pub query: String,
}

fn jstr(v: &Value, key: &str) -> String {
    v.get(key).and_then(|x| x.as_str()).unwrap_or("").to_string()
}

fn jstr_default(v: &Value, key: &str, default: &str) -> String {
    v.get(key).and_then(|x| x.as_str()).unwrap_or(default).to_string()
}

fn jbool(v: &Value, key: &str, default: bool) -> bool {
    v.get(key).and_then(|x| x.as_bool()).unwrap_or(default)
}

fn jarr(v: &Value, key: &str) -> Vec<String> {
    v.get(key)
        .and_then(|x| x.as_array())
        .map(|a| {
            a.iter()
                .filter_map(|x| x.as_str().map(|s| s.to_string()))
                .collect()
        })
        .unwrap_or_default()
}

impl Catalog {
    pub fn load(path: &Path) -> Result<Catalog, String> {
        let text = fs::read_to_string(path)
            .map_err(|e| format!("не удалось прочитать каталог {}: {e}", path.display()))?;
        let root: Value = serde_json::from_str(&text)
            .map_err(|e| format!("ошибка JSON каталога {}: {e}", path.display()))?;
        if root.get("modules").and_then(|v| v.as_array()).is_none() {
            return Err("в каталоге нет массива modules".to_string());
        }
        let sm = root.get("shellModes").cloned().unwrap_or(Value::Null);
        let mut shells = Vec::new();
        if let Some(opts) = sm.get("options").and_then(|v| v.as_array()) {
            for o in opts {
                let so = ShellOption {
                    id: jstr(o, "id"),
                    module: jstr(o, "module"),
                    name: jstr(o, "name"),
                };
                if !so.id.is_empty() && !so.module.is_empty() {
                    shells.push(so);
                }
            }
        }
        if shells.is_empty() {
            return Err("в каталоге нет shellModes.options".to_string());
        }
        let mut profiles = Vec::new();
        if let Some(pv) = root.get("profiles").and_then(|v| v.as_array()) {
            for p in pv {
                profiles.push(Profile {
                    id: jstr(p, "id"),
                    name: jstr(p, "name"),
                    shell_mode: jstr(p, "shellMode"),
                    keep: jarr(p, "keep"),
                    default: jbool(p, "default", false),
                });
            }
        }
        if profiles.is_empty() {
            return Err("в каталоге нет профилей".to_string());
        }
        let mut modules = Vec::new();
        for m in root.get("modules").and_then(|v| v.as_array()).unwrap() {
            let ram_v = m.get("ramCostMb").cloned().unwrap_or(Value::Null);
            let ram = RamCost {
                value: ram_v.get("value").and_then(|v| v.as_f64()),
                kind: jstr_default(&ram_v, "kind", ""),
                source: jstr_default(&ram_v, "source", ""),
                note: jstr_default(&ram_v, "note", ""),
            };
            modules.push(Module {
                id: jstr(m, "id"),
                name: jstr(m, "name"),
                description: jstr(m, "description"),
                category: jstr(m, "category"),
                kind: jstr(m, "kind"),
                tier: m.get("tier").and_then(|v| v.as_i64()).unwrap_or(0),
                phase: jstr(m, "phase"),
                reversible: jbool(m, "reversible", true),
                default: jbool(m, "default", false),
                requires: jarr(m, "requires"),
                conflicts: jarr(m, "conflicts"),
                group: m.get("group").and_then(|v| v.as_str()).map(|s| s.to_string()),
                tags: jarr(m, "tags"),
                ram,
                reboot_required: jbool(m, "rebootRequired", false),
                restore_source: jstr(m, "restoreSource"),
                detect: m
                    .get("detect")
                    .and_then(|v| v.as_array())
                    .cloned()
                    .unwrap_or_default(),
            });
        }
        if modules.is_empty() {
            return Err("в каталоге нет модулей".to_string());
        }
        let shell_default = jstr(&sm, "default");
        let mut cat = Catalog {
            version: jstr(&root, "catalogVersion"),
            base: jstr(&root, "base"),
            shell_group: jstr(&sm, "group"),
            shell_default: if shells.iter().any(|s| s.id == shell_default) {
                shell_default
            } else {
                shells[0].id.clone()
            },
            profiles,
            shells,
            modules,
        };
        // Validate basic references; do not silently accept a broken catalog.
        for m in &cat.modules {
            for r in &m.requires {
                if cat.module(r).is_none() {
                    return Err(format!("модуль {} требует неизвестный {}", m.id, r));
                }
            }
            for c in &m.conflicts {
                if cat.module(c).is_none() {
                    return Err(format!("модуль {} конфликтует с неизвестным {}", m.id, c));
                }
            }
        }
        for s in &cat.shells {
            if cat.module(&s.module).is_none() {
                return Err(format!("shellMode {} ссылается на неизвестный модуль {}", s.id, s.module));
            }
        }
        // Shell group defaults: shell modules are radio-controlled, not profile defaults.
        let _ = &mut cat;
        Ok(cat)
    }

    pub fn module(&self, id: &str) -> Option<&Module> {
        self.modules.iter().find(|m| m.id == id)
    }


    pub fn is_shell(&self, m: &Module) -> bool {
        m.group.as_deref() == Some(self.shell_group.as_str())
            || self.shells.iter().any(|s| s.module == m.id)
    }

    pub fn module_name(&self, id: &str) -> String {
        self.module(id).map(|m| m.name.clone()).unwrap_or_else(|| id.to_string())
    }

    pub fn shell_name(&self, id: &str) -> String {
        self.shells
            .iter()
            .find(|s| s.id == id)
            .map(|s| s.name.clone())
            .unwrap_or_else(|| id.to_string())
    }

    pub fn shell_module(&self, shell_id: &str) -> Option<String> {
        self.shells
            .iter()
            .find(|s| s.id == shell_id)
            .map(|s| s.module.clone())
    }

    pub fn shell_for_module(&self, module_id: &str) -> Option<&ShellOption> {
        self.shells.iter().find(|s| s.module == module_id)
    }

    pub fn default_profile(&self) -> &Profile {
        self.profiles
            .iter()
            .find(|p| p.default)
            .unwrap_or(&self.profiles[0])
    }

    pub fn find_profile(&self, id: &str) -> Option<&Profile> {
        self.profiles.iter().find(|p| p.id == id)
    }
}

impl Module {
    pub fn requires_iso(&self) -> bool {
        self.restore_source == "feature"
    }

    pub fn restore_label(&self) -> String {
        match self.restore_source.as_str() {
            "baseline" => "baseline".to_string(),
            "vault" => "vault.wim".to_string(),
            "feature" => "Требуется ISO".to_string(),
            "quarantine" => "карантин".to_string(),
            other => other.to_string(),
        }
    }

    pub fn signed_ram_mb(&self) -> Option<f64> {
        self.ram.value.map(|v| if self.ram.kind == "saving" { -v } else { v })
    }

    pub fn matches_query(&self, query: &str) -> bool {
        let q = query.trim().to_lowercase();
        if q.is_empty() {
            return true;
        }
        let hay = format!(
            "{} {} {} {} {}",
            self.name, self.id, self.description, self.category,
            self.tags.join(" ")
        )
        .to_lowercase();
        q.split_whitespace().all(|term| hay.contains(term))
    }
}

pub fn required_by_any(cat: &Catalog, id: &str, enabled: &HashSet<String>) -> bool {
    enabled.iter().any(|e| {
        if e == id {
            return false;
        }
        cat.module(e)
            .map(|m| m.requires.iter().any(|r| r == id))
            .unwrap_or(false)
    })
}

fn droppable_optimization(cat: &Catalog, id: &str, enabled: &HashSet<String>) -> bool {
    cat.module(id)
        .map(|m| {
            m.kind == "optimization"
                && m.default
                && !required_by_any(cat, id, enabled)
        })
        .unwrap_or(false)
}

fn find_conflict(cat: &Catalog, enabled: &HashSet<String>) -> Option<(String, String)> {
    for m in &cat.modules {
        if !enabled.contains(&m.id) {
            continue;
        }
        for c in &m.conflicts {
            if enabled.contains(c) {
                return Some((m.id.clone(), c.clone()));
            }
        }
    }
    None
}

fn close_requires(cat: &Catalog, enabled: &mut HashSet<String>, start: &str) -> Result<Vec<String>, String> {
    let mut added = Vec::new();
    let mut queue = vec![start.to_string()];
    while let Some(cur) = queue.pop() {
        let reqs = match cat.module(&cur) {
            Some(m) => m.requires.clone(),
            None => return Err(format!("неизвестный модуль: {cur}")),
        };
        for r in reqs {
            if !enabled.contains(&r) {
                if cat.module(&r).is_none() {
                    return Err(format!("requires ссылается на неизвестный модуль: {r}"));
                }
                enabled.insert(r.clone());
                added.push(r.clone());
                queue.push(r);
            }
        }
    }
    added.sort();
    Ok(added)
}

fn resolve_conflicts(cat: &Catalog, trial: &mut HashSet<String>, keep_protected: Option<&str>) -> Result<Vec<String>, String> {
    let mut warnings = Vec::new();
    loop {
        let Some((a, b)) = find_conflict(cat, trial) else {
            break;
        };
        let a_drop = keep_protected != Some(a.as_str()) && droppable_optimization(cat, &a, trial);
        let b_drop = keep_protected != Some(b.as_str()) && droppable_optimization(cat, &b, trial);
        if a_drop {
            trial.remove(&a);
            warnings.push(format!(
                "Снят конфликт: «{}» (конфликтует с «{}»)",
                cat.module_name(&a),
                cat.module_name(&b)
            ));
        } else if b_drop {
            trial.remove(&b);
            warnings.push(format!(
                "Снят конфликт: «{}» (конфликтует с «{}»)",
                cat.module_name(&b),
                cat.module_name(&a)
            ));
        } else {
            return Err(format!(
                "Конфликт: «{}» ↔ «{}» — снимите один из модулей",
                cat.module_name(&a),
                cat.module_name(&b)
            ));
        }
    }
    Ok(warnings)
}

/// Resolves a profile the same way as corex-offline/cx-setup:
/// defaults + keep + shell radio, requires closure, drop conflicting default optimizations.
pub fn resolve_profile(cat: &Catalog, profile_id: &str) -> Result<Selection, String> {
    let prof = cat
        .find_profile(profile_id)
        .ok_or_else(|| format!("неизвестный профиль: {profile_id}"))?;
    let shell_id = if cat.shells.iter().any(|s| s.id == prof.shell_mode) {
        prof.shell_mode.clone()
    } else {
        cat.shell_default.clone()
    };
    let shell_mod = cat
        .shell_module(&shell_id)
        .ok_or_else(|| format!("неизвестный shellMode: {shell_id}"))?;
    let mut enabled = HashSet::new();
    for m in &cat.modules {
        if m.default && !cat.is_shell(m) {
            enabled.insert(m.id.clone());
        }
    }
    for k in &prof.keep {
        if cat.module(k).is_none() {
            return Err(format!("профиль {} ссылается на неизвестный модуль {}", prof.id, k));
        }
        enabled.insert(k.clone());
    }
    enabled.insert(shell_mod.clone());
    let mut added = Vec::new();
    for k in &prof.keep {
        added.extend(close_requires(cat, &mut enabled, k)?);
    }
    // Shell module requires (usually none).
    added.extend(close_requires(cat, &mut enabled, &shell_mod)?);
    added.sort();
    added.dedup();
    // Resolve conflicts, protecting explicitly kept modules and the selected shell.
    let mut warnings = Vec::new();
    loop {
        let Some((a, b)) = find_conflict(cat, &enabled) else {
            break;
        };
        let explicit = |id: &str| prof.keep.iter().any(|k| k == id) || id == shell_mod;
        let a_opt = droppable_optimization(cat, &a, &enabled) && !explicit(&a);
        let b_opt = droppable_optimization(cat, &b, &enabled) && !explicit(&b);
        if a_opt {
            enabled.remove(&a);
            warnings.push(format!("Снят конфликт: «{}» ↔ «{}»", cat.module_name(&a), cat.module_name(&b)));
        } else if b_opt {
            enabled.remove(&b);
            warnings.push(format!("Снят конфликт: «{}» ↔ «{}»", cat.module_name(&b), cat.module_name(&a)));
        } else {
            return Err(format!(
                "Конфликт профиля: «{}» ↔ «{}»",
                cat.module_name(&a),
                cat.module_name(&b)
            ));
        }
    }
    Ok(Selection {
        enabled,
        shell_mode: shell_id,
        profile: prof.id.clone(),
        selected: None,
        query: String::new(),
    })
}

/// Returns the profile id matching the selection, or "custom".
pub fn match_profile(cat: &Catalog, enabled: &HashSet<String>, shell_mode: &str) -> String {
    for p in &cat.profiles {
        if let Ok(sel) = resolve_profile(cat, &p.id) {
            if sel.shell_mode == shell_mode && sel.enabled == *enabled {
                return p.id.clone();
            }
        }
    }
    "custom".to_string()
}

/// Toggles a non-shell module with requires closure and conflict warnings.
pub fn apply_toggle(cat: &Catalog, sel: &mut Selection, id: &str, enable: bool) -> Result<Vec<String>, String> {
    let m = cat.module(id).ok_or_else(|| format!("неизвестный модуль: {id}"))?;
    if cat.is_shell(m) {
        return Err("режим оболочки переключается отдельно".to_string());
    }
    let mut warnings = Vec::new();
    if enable {
        if sel.enabled.contains(id) {
            return Ok(warnings);
        }
        let mut trial = sel.enabled.clone();
        trial.insert(id.to_string());
        for dep in close_requires(cat, &mut trial, id)? {
            warnings.push(format!("Добавлена зависимость: «{}»", cat.module_name(&dep)));
        }
        let resolved = resolve_conflicts(cat, &mut trial, Some(id))?;
        warnings.extend(resolved);
        sel.enabled = trial;
        sel.profile = "custom".to_string();
    } else {
        if !sel.enabled.contains(id) {
            return Ok(warnings);
        }
        for e in &sel.enabled {
            if e == id {
                continue;
            }
            if let Some(other) = cat.module(e) {
                if other.requires.iter().any(|r| r == id) {
                    return Err(format!(
                        "«{}» требуется для «{}» — сначала снимите «{}»",
                        m.name, other.name, other.name
                    ));
                }
            }
        }
        sel.enabled.remove(id);
        sel.profile = "custom".to_string();
    }
    Ok(warnings)
}

/// Selects a shell radio mode, keeping exactly one shell module enabled.
pub fn set_shell(cat: &Catalog, sel: &mut Selection, shell_id: &str) -> Result<(), String> {
    let so = cat
        .shells
        .iter()
        .find(|s| s.id == shell_id)
        .ok_or_else(|| format!("неизвестный режим оболочки: {shell_id}"))?;
    for s in &cat.shells {
        sel.enabled.remove(&s.module);
    }
    sel.enabled.insert(so.module.clone());
    let mut added = close_requires(cat, &mut sel.enabled, &so.module)?;
    if !added.is_empty() {
        added.sort();
    }
    resolve_conflicts(cat, &mut sel.enabled, Some(&so.module))?;
    sel.shell_mode = so.id.clone();
    sel.profile = "custom".to_string();
    Ok(())
}

pub fn selection_ram_total(cat: &Catalog, enabled: &HashSet<String>) -> (f64, usize) {
    let mut sum = 0.0;
    let mut n = 0usize;
    for id in enabled {
        if let Some(m) = cat.module(id) {
            if let Some(v) = m.signed_ram_mb() {
                sum += v;
                n += 1;
            }
        }
    }
    (sum, n)
}

/// Delta of measured RAM between desired selection and known current states.
/// `current` maps module id -> enabled (must include shell modules if known).
pub fn pending_ram_delta(
    cat: &Catalog,
    enabled: &HashSet<String>,
    current: &HashMap<String, bool>,
) -> (f64, usize) {
    let mut sum = 0.0;
    let mut n = 0usize;
    for m in &cat.modules {
        let Some(v) = m.signed_ram_mb() else { continue };
        let Some(&cur) = current.get(&m.id) else { continue };
        let desired = enabled.contains(&m.id);
        if desired == cur {
            continue;
        }
        sum += if desired { v } else { -v };
        n += 1;
    }
    (sum, n)
}

pub fn format_ram(v: f64) -> String {
    let s = format!("{:+.1} МБ", v).replace('-', "−");
    s
}

pub fn selection_to_json(cat: &Catalog, sel: &Selection) -> Value {
    let mut ids: Vec<&str> = cat
        .modules
        .iter()
        .filter(|m| sel.enabled.contains(&m.id))
        .map(|m| m.id.as_str())
        .collect();
    ids.sort_unstable();
    json!({
        "schema": "corex/selection.v1",
        "profile": sel.profile,
        "shellMode": sel.shell_mode,
        "enabled": ids
    })
}

pub fn selection_from_json(v: &Value) -> Result<(HashSet<String>, String, String), String> {
    let shell = jstr(v, "shellMode");
    if shell.is_empty() {
        return Err("в selection.json нет shellMode".to_string());
    }
    let profile = jstr_default(v, "profile", "");
    let mut enabled = HashSet::new();
    if let Some(arr) = v.get("enabled").and_then(|x| x.as_array()) {
        for x in arr {
            if let Some(s) = x.as_str() {
                enabled.insert(s.to_string());
            }
        }
    }
    Ok((enabled, shell, profile))
}

pub fn write_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("{}: {e}", parent.display()))?;
    }
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, bytes).map_err(|e| format!("{}: {e}", tmp.display()))?;
    match fs::rename(&tmp, path) {
        Ok(()) => Ok(()),
        Err(_) => {
            // Windows rename cannot replace an existing file: use MoveFileExW via std fallback.
            let _ = fs::remove_file(path);
            fs::rename(&tmp, path).map_err(|e| format!("{}: {e}", path.display()))
        }
    }
}

pub fn write_selection_file(cat: &Catalog, sel: &Selection, path: &Path) -> Result<(), String> {
    let text = serde_json::to_string_pretty(&selection_to_json(cat, sel))
        .map_err(|e| format!("selection JSON: {e}"))?;
    write_atomic(path, text.as_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn catalog() -> Catalog {
        let p = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../catalog/components.json");
        Catalog::load(&p).expect("catalog load")
    }

    #[test]
    fn profiles_resolve_like_installer() {
        let cat = catalog();
        let ultra = resolve_profile(&cat, "ultra_light").unwrap();
        assert_eq!(ultra.enabled.len(), 6);
        assert!(ultra.enabled.contains("shell_winrust_only"));
        assert!(ultra.enabled.contains("svchost_split_threshold"));
        assert!(!ultra.enabled.contains("store"));
        let gaming = resolve_profile(&cat, "gaming").unwrap();
        assert_eq!(gaming.enabled.len(), 11);
        assert!(gaming.enabled.contains("store"));
        assert!(!gaming.enabled.contains("app_user_services"));
        let office = resolve_profile(&cat, "laptop_office").unwrap();
        assert_eq!(office.enabled.len(), 11);
        assert_eq!(office.shell_mode, "light_explorer");
        assert!(office.enabled.contains("print_spooler"));
        assert!(!office.enabled.contains("app_user_services"));
    }

    #[test]
    fn toggle_pulls_requires_and_resolves_conflicts() {
        let cat = catalog();
        let mut sel = resolve_profile(&cat, "ultra_light").unwrap();
        let warnings = apply_toggle(&cat, &mut sel, "wsl2", true).unwrap();
        assert!(sel.enabled.contains("wsl2"));
        assert!(sel.enabled.contains("virtual_machine_platform"));
        assert!(warnings.iter().any(|w| w.contains("виртуальн") || w.contains("Virtual") || w.contains("VMP") || w.contains("зависимость")));
        let w = apply_toggle(&cat, &mut sel, "store", true).unwrap();
        assert!(sel.enabled.contains("store"));
        assert!(!sel.enabled.contains("app_user_services"));
        assert!(w.iter().any(|x| x.contains("Снят конфликт")));
        assert_eq!(sel.profile, "custom");
        let err = apply_toggle(&cat, &mut sel, "app_user_services", true).unwrap_err();
        assert!(err.contains("Конфликт"));
        let err = apply_toggle(&cat, &mut sel, "virtual_machine_platform", false).unwrap_err();
        assert!(err.contains("требуется"));
    }

    #[test]
    fn shell_radio_keeps_one_shell_and_requires() {
        let cat = catalog();
        let mut sel = resolve_profile(&cat, "ultra_light").unwrap();
        set_shell(&cat, &mut sel, "light_explorer").unwrap();
        assert_eq!(sel.shell_mode, "light_explorer");
        assert!(sel.enabled.contains("shell_light_explorer"));
        assert!(!sel.enabled.contains("shell_winrust_only"));
        assert!(!sel.enabled.contains("shell_stock_explorer"));
    }

    #[test]
    fn search_tags_and_iso_markers() {
        let cat = catalog();
        let find = |q: &str| -> Vec<String> {
            cat.modules
                .iter()
                .filter(|m| !cat.is_shell(m) && m.matches_query(q))
                .map(|m| m.id.clone())
                .collect()
        };
        assert!(find("принтер").contains(&"print_spooler".to_string()));
        assert!(find("wifi").contains(&"wifi".to_string()));
        assert!(find("pin").contains(&"hello_biometrics".to_string()));
        assert!(cat.module("wsl2").unwrap().requires_iso());
        assert_eq!(cat.module("wsl2").unwrap().restore_label(), "Требуется ISO");
        assert!(!cat.module("store").unwrap().requires_iso());
    }

    #[test]
    fn ram_delta_is_signed_and_counts_measured_only() {
        let cat = catalog();
        let ultra = resolve_profile(&cat, "ultra_light").unwrap();
        let (sum, n) = selection_ram_total(&cat, &ultra.enabled);
        assert_eq!(n, 3);
        assert!((sum - (-83.4)).abs() < 0.001, "sum={sum}");
        let mut current = HashMap::new();
        for m in &cat.modules {
            if m.ram.value.is_some() {
                current.insert(m.id.clone(), ultra.enabled.contains(&m.id));
            }
        }
        let (delta, changed) = pending_ram_delta(&cat, &ultra.enabled, &current);
        assert_eq!(changed, 0);
        assert_eq!(delta, 0.0);
        let mut sel = ultra.clone();
        set_shell(&cat, &mut sel, "stock_explorer").unwrap();
        let (delta, changed) = pending_ram_delta(&cat, &sel.enabled, &current);
        assert_eq!(changed, 1);
        assert!((delta - (-133.1)).abs() < 0.001, "delta={delta}");
    }

    #[test]
    fn selection_json_roundtrip() {
        let cat = catalog();
        let mut sel = resolve_profile(&cat, "ultra_light").unwrap();
        apply_toggle(&cat, &mut sel, "store", true).unwrap();
        let v = selection_to_json(&cat, &sel);
        let (ids, shell, profile) = selection_from_json(&v).unwrap();
        assert_eq!(ids, sel.enabled);
        assert_eq!(shell, "winrust_only");
        assert_eq!(profile, "custom");
        assert_eq!(match_profile(&cat, &sel.enabled, &shell), "custom");
    }
}

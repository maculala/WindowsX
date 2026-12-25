//! Offline engine: active ControlSet resolution, baseline-offline snapshot and Phase 0 application.
//! Semantics: a module is ENABLED when its feature/optimization is present/active:
//!   enabled  -> execute ops from `restore` (for an optimization this applies it; for a component this brings it back)
//!   disabled -> execute ops from `remove`  (for a component this removes/disables it; for an optimization this reverts it)
//! Only ops whose effective phase (op.phase or module.phase) is `offline` are executed here.

use crate::model::*;
use crate::registry::RegistryBackend;
use crate::util::{unix_timestamp, write_atomic};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::path::Path;

pub const BASELINE_SCHEMA: &str = "corex/baseline-offline.v1";
pub const REPORT_SCHEMA: &str = "corex/offline-report.v1";
pub const VERIFY_SCHEMA: &str = "corex/offline-verify.v1";
pub const CONTROL_SET_TOKEN: &str = "{ControlSet}";
const SERVICES_KEY_SUFFIX: &str = "\\Services";

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BaselineService {
    /// Full key relative to the SYSTEM hive, e.g. ControlSet001\Services\WinDefend.
    pub key: String,
    /// Service key leaf name (concrete, may contain a per-user _<hex> suffix).
    pub name: String,
    /// Template/base name from the catalog (without suffix).
    pub base_name: String,
    pub template: bool,
    pub existed: bool,
    pub start: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BaselineRegistryValue {
    pub hive: Hive,
    /// Full key relative to the hive, with {ControlSet} already resolved.
    pub key: String,
    pub name: String,
    pub existed: bool,
    pub value: Option<RegValue>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Baseline {
    pub schema: String,
    pub created_at_unix: u64,
    pub active_control_set: String,
    pub select_current: u32,
    #[serde(default)]
    pub services: Vec<BaselineService>,
    #[serde(default)]
    pub registry: Vec<BaselineRegistryValue>,
    #[serde(default)]
    pub notes: Vec<String>,
}

impl Baseline {
    fn new(active_control_set: &str, select_current: u32) -> Self {
        Baseline {
            schema: BASELINE_SCHEMA.to_string(),
            created_at_unix: unix_timestamp(),
            active_control_set: active_control_set.to_string(),
            select_current,
            services: Vec::new(),
            registry: Vec::new(),
            notes: Vec::new(),
        }
    }

    fn has_service(&self, key: &str) -> bool {
        self.services.iter().any(|s| s.key.eq_ignore_ascii_case(key))
    }

    fn service_entries(&self, base_name: &str, template: bool) -> Vec<&BaselineService> {
        self.services
            .iter()
            .filter(|s| s.template == template && s.base_name.eq_ignore_ascii_case(base_name))
            .collect()
    }

    fn has_registry(&self, hive: Hive, key: &str, name: &str) -> bool {
        self.registry
            .iter()
            .any(|r| r.hive == hive && r.key.eq_ignore_ascii_case(key) && r.name.eq_ignore_ascii_case(name))
    }

    fn find_registry(&self, hive: Hive, key: &str, name: &str) -> Option<&BaselineRegistryValue> {
        self.registry
            .iter()
            .find(|r| r.hive == hive && r.key.eq_ignore_ascii_case(key) && r.name.eq_ignore_ascii_case(name))
    }

    fn record_registry(&mut self, backend: &dyn RegistryBackend, hive: Hive, key: &str, name: &str) -> Result<bool, String> {
        if self.has_registry(hive, key, name) {
            return Ok(false);
        }
        let value = backend.read_value(hive, key, name)?;
        self.registry.push(BaselineRegistryValue {
            hive,
            key: key.to_string(),
            name: name.to_string(),
            existed: value.is_some(),
            value,
        });
        Ok(true)
    }

    fn record_service(&mut self, backend: &dyn RegistryBackend, cs: &str, name: &str, template: bool) -> Result<usize, String> {
        let keys = concrete_service_keys(backend, cs, name, template)?;
        if keys.is_empty() {
            let key = format!("{cs}{SERVICES_KEY_SUFFIX}\\{name}");
            if !self.has_service(&key) {
                self.services.push(BaselineService {
                    key,
                    name: name.to_string(),
                    base_name: name.to_string(),
                    template,
                    existed: false,
                    start: None,
                });
                return Ok(1);
            }
            return Ok(0);
        }
        let mut added = 0;
        for key in keys {
            if self.has_service(&key) {
                continue;
            }
            let start_val = backend.read_value(Hive::System, &key, "Start")?;
            let start = match start_val {
                Some(RegValue::Dword(n)) => Some(n),
                Some(other) => return Err(format!("{key}\\Start is not a dword: {other:?}")),
                None => None,
            };
            let leaf = key.rsplit('\\').next().unwrap_or(&key).to_string();
            self.services.push(BaselineService {
                key,
                name: leaf,
                base_name: name.to_string(),
                template,
                existed: true,
                start,
            });
            added += 1;
        }
        Ok(added)
    }
}

/// Resolve the active ControlSet from Select\Current in the mounted SYSTEM hive.
/// Offline hives have no CurrentControlSet symlink; ControlSet001 is not assumed.
pub fn resolve_control_set(backend: &dyn RegistryBackend) -> Result<(String, u32), String> {
    match backend.read_value(Hive::System, "Select", "Current")? {
        Some(RegValue::Dword(n)) => Ok((format!("ControlSet{n:03}"), n)),
        Some(other) => Err(format!("SYSTEM\\Select\\Current must be REG_DWORD, got {other:?}")),
        None => Err("SYSTEM\\Select\\Current not found: cannot determine the active ControlSet".to_string()),
    }
}

pub fn resolve_key(key: &str, cs: &str) -> String {
    key.replace(CONTROL_SET_TOKEN, cs)
}

fn effective_phase(module: &Module, op: &Op) -> Phase {
    op.phase().unwrap_or(module.phase)
}

/// Per-user service names use a random _<hex> suffix at runtime. The catalog only carries base names.
fn is_template_match(base: &str, candidate: &str) -> bool {
    let head = match candidate.get(..base.len()) {
        Some(h) => h,
        None => return false,
    };
    if !head.eq_ignore_ascii_case(base) {
        return false;
    }
    let rest = match candidate.get(base.len()..) {
        Some(r) => r,
        None => return false,
    };
    let suffix = match rest.strip_prefix('_') {
        Some(s) => s,
        None => return false,
    };
    (4..=12).contains(&suffix.len()) && suffix.chars().all(|c| c.is_ascii_hexdigit())
}

fn concrete_service_keys(backend: &dyn RegistryBackend, cs: &str, name: &str, template: bool) -> Result<Vec<String>, String> {
    let services_key = format!("{cs}{SERVICES_KEY_SUFFIX}");
    let subkeys = backend.subkey_names(Hive::System, &services_key)?;
    let mut keys: Vec<String> = Vec::new();
    for sub in subkeys {
        let exact = sub.eq_ignore_ascii_case(name);
        let templ = template && is_template_match(name, &sub);
        if exact || templ {
            keys.push(format!("{services_key}\\{sub}"));
        }
    }
    keys.sort_by(|a, b| a.to_ascii_lowercase().cmp(&b.to_ascii_lowercase()));
    keys.dedup_by(|a, b| a.eq_ignore_ascii_case(b));
    Ok(keys)
}

fn capture_targets(catalog: &Catalog, backend: &dyn RegistryBackend, cs: &str, baseline: &mut Baseline) -> Result<usize, String> {
    let mut added = 0usize;
    for m in &catalog.modules {
        for op in m.remove.iter().chain(m.restore.iter()) {
            if effective_phase(m, op) != Phase::Offline {
                continue;
            }
            match op {
                Op::RegistrySet { hive, key, name, .. }
                | Op::RegistryDelete { hive, key, name, .. }
                | Op::RegistryRestoreBaseline { hive, key, name, .. } => {
                    if *hive == Hive::Hkcu {
                        return Err(format!("module {}: HKCU registry op cannot run in offline phase", m.id));
                    }
                    let resolved = resolve_key(key, cs);
                    if baseline.record_registry(backend, *hive, &resolved, name)? {
                        added += 1;
                    }
                }
                Op::ServiceStartSet { name, template, .. } | Op::ServiceRestoreBaseline { name, template, .. } => {
                    added += baseline.record_service(backend, cs, name, *template)?;
                }
                _ => {}
            }
        }
    }
    Ok(added)
}

fn execute_op(
    module_id: &str,
    op: &Op,
    backend: &mut dyn RegistryBackend,
    cs: &str,
    baseline: &Baseline,
    log: &mut Vec<String>,
    warnings: &mut Vec<String>,
) -> Result<(), String> {
    match op {
        Op::RegistrySet { hive, key, name, value_type, value, .. } => {
            if *hive == Hive::Hkcu {
                return Err("HKCU is not available offline".to_string());
            }
            let resolved = resolve_key(key, cs);
            let val = make_value(*value_type, value)?;
            backend.write_value(*hive, &resolved, name, &val)?;
            log.push(format!("{module_id}: registry_set {hive}\\{resolved}\\{name} = {val:?}"));
        }
        Op::RegistryDelete { hive, key, name, .. } => {
            if *hive == Hive::Hkcu {
                return Err("HKCU is not available offline".to_string());
            }
            let resolved = resolve_key(key, cs);
            backend.delete_value(*hive, &resolved, name)?;
            log.push(format!("{module_id}: registry_delete {hive}\\{resolved}\\{name}"));
        }
        Op::RegistryRestoreBaseline { hive, key, name, .. } => {
            let resolved = resolve_key(key, cs);
            let entry = baseline.find_registry(*hive, &resolved, name).ok_or_else(|| {
                format!("{module_id}: baseline has no entry for {hive}\\{resolved}\\{name}")
            })?;
            match (&entry.existed, &entry.value) {
                (true, Some(value)) => {
                    backend.write_value(*hive, &resolved, name, value)?;
                    log.push(format!("{module_id}: registry_restore_baseline {hive}\\{resolved}\\{name} = {value:?}"));
                }
                _ => {
                    backend.delete_value(*hive, &resolved, name)?;
                    log.push(format!("{module_id}: registry_restore_baseline {hive}\\{resolved}\\{name} (absent in baseline -> deleted)"));
                }
            }
        }
        Op::ServiceStartSet { name, start, template, .. } => {
            let keys = concrete_service_keys(backend, cs, name, *template)?;
            if keys.is_empty() {
                warnings.push(format!("{module_id}: service template not found offline: {name}"));
                return Ok(());
            }
            for key in keys {
                backend.write_value(Hive::System, &key, "Start", &RegValue::Dword(*start))?;
                log.push(format!("{module_id}: service_start_set {key}\\Start = {start}"));
            }
        }
        Op::ServiceRestoreBaseline { name, template, .. } => {
            let entries: Vec<BaselineService> = baseline
                .service_entries(name, *template)
                .into_iter()
                .cloned()
                .collect();
            if entries.is_empty() {
                warnings.push(format!("{module_id}: baseline has no service entries for {name}"));
                return Ok(());
            }
            for e in entries {
                if !e.existed {
                    continue;
                }
                if let Some(start) = e.start {
                    backend.write_value(Hive::System, &e.key, "Start", &RegValue::Dword(start))?;
                    log.push(format!("{module_id}: service_restore_baseline {}\\Start = {start}", e.key));
                }
            }
        }
        other => {
            return Err(format!(
                "{module_id}: op {} is not executable in the offline phase",
                other.op_name()
            ));
        }
    }
    Ok(())
}

fn evaluate_condition(
    cond: &Condition,
    backend: &dyn RegistryBackend,
    cs: &str,
    baseline: &Baseline,
) -> Result<bool, String> {
    match cond {
        Condition::RegistryGet { hive, key, name, equals, not_equals, absent, .. } => {
            if *hive == Hive::Hkcu {
                return Err("HKCU condition cannot be evaluated offline".to_string());
            }
            let resolved = resolve_key(key, cs);
            let current = backend.read_value(*hive, &resolved, name)?;
            let mut any = false;
            let mut ok = true;
            if let Some(a) = absent {
                any = true;
                ok &= current.is_none() == *a;
            }
            if let Some(eq) = equals {
                any = true;
                let expected = value_from_json(eq)?;
                ok &= current.as_ref() == Some(&expected);
            }
            if let Some(neq) = not_equals {
                any = true;
                let expected = value_from_json(neq)?;
                ok &= current.as_ref() != Some(&expected);
            }
            if !any {
                return Err(format!("registry_get {name} has no predicate"));
            }
            Ok(ok)
        }
        Condition::ServiceStartGet { name, template, equals, not_equals, .. } => {
            let keys = concrete_service_keys(backend, cs, name, *template)?;
            let mut starts: Vec<Option<u32>> = Vec::new();
            for key in &keys {
                starts.push(match backend.read_value(Hive::System, key, "Start")? {
                    Some(RegValue::Dword(n)) => Some(n),
                    Some(other) => return Err(format!("{key}\\Start is not a dword: {other:?}")),
                    None => None,
                });
            }
            let mut any = false;
            let mut ok = true;
            if let Some(eq) = equals {
                any = true;
                if starts.is_empty() {
                    // A per-user template may not be instantiated in this hive yet: nothing to check.
                    ok &= *template;
                } else {
                    ok &= starts.iter().all(|s| *s == Some(*eq));
                }
            }
            if let Some(neq) = not_equals {
                any = true;
                if starts.is_empty() {
                    ok &= true;
                } else {
                    ok &= starts.iter().all(|s| *s != Some(*neq));
                }
            }
            if !any {
                return Err(format!("service_start_get {name} has no predicate"));
            }
            Ok(ok)
        }
        Condition::BaselineEquals { hive, key, name, .. } => {
            let resolved = resolve_key(key, cs);
            let entry = baseline
                .find_registry(*hive, &resolved, name)
                .ok_or_else(|| format!("baseline has no entry for {hive}\\{resolved}\\{name}"))?;
            let current = backend.read_value(*hive, &resolved, name)?;
            if entry.existed {
                Ok(current.as_ref() == entry.value.as_ref())
            } else {
                Ok(current.is_none())
            }
        }
        Condition::ServiceBaselineEquals { name, template, .. } => {
            let entries = baseline.service_entries(name, *template);
            if entries.is_empty() {
                return Ok(false);
            }
            for e in entries {
                if e.existed {
                    let current = backend.read_value(Hive::System, &e.key, "Start")?;
                    match current {
                        Some(RegValue::Dword(n)) if Some(n) == e.start => {}
                        _ => return Ok(false),
                    }
                } else if backend.key_exists(Hive::System, &e.key)? {
                    return Ok(false);
                }
            }
            Ok(true)
        }
        other => Err(format!(
            "condition {} cannot be evaluated in the offline phase",
            other.op_name()
        )),
    }
}

#[derive(Debug, Clone)]
pub struct ApplyOptions {
    pub dry_run: bool,
}

impl Default for ApplyOptions {
    fn default() -> Self {
        ApplyOptions { dry_run: false }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ApplyReport {
    pub schema: String,
    pub active_control_set: String,
    pub select_current: u32,
    pub selection_shell_mode: String,
    pub enabled_modules: usize,
    pub disabled_modules: usize,
    pub baseline_path: String,
    pub baseline_entries_added: usize,
    pub dry_run: bool,
    pub ops: Vec<String>,
    pub warnings: Vec<String>,
    pub errors: Vec<String>,
}

pub fn load_baseline(path: &Path) -> Result<Baseline, String> {
    let baseline: Baseline = crate::util::read_json_file(path)?;
    if baseline.schema != BASELINE_SCHEMA {
        return Err(format!(
            "baseline schema must be {BASELINE_SCHEMA}, got {}",
            baseline.schema
        ));
    }
    Ok(baseline)
}

pub fn apply(
    catalog: &Catalog,
    selection: &Selection,
    backend: &mut dyn RegistryBackend,
    baseline_path: &Path,
    options: ApplyOptions,
) -> Result<ApplyReport, String> {
    catalog.validate().map_err(|e| format!("invalid catalog: {}", e.join("; ")))?;
    selection.validate(catalog).map_err(|e| format!("invalid selection: {}", e.join("; ")))?;

    let (cs, select_current) = resolve_control_set(backend)?;
    let mut baseline = if baseline_path.exists() {
        let existing = load_baseline(baseline_path)?;
        if existing.active_control_set != cs {
            return Err(format!(
                "existing baseline uses {}, current SYSTEM hive resolves to {cs}",
                existing.active_control_set
            ));
        }
        existing
    } else {
        Baseline::new(&cs, select_current)
    };

    let added = capture_targets(catalog, backend, &cs, &mut baseline)?;

    let enabled: BTreeSet<&str> = selection.enabled.iter().map(|s| s.as_str()).collect();
    let mut report = ApplyReport {
        schema: REPORT_SCHEMA.to_string(),
        active_control_set: cs.clone(),
        select_current,
        selection_shell_mode: selection.shell_mode.clone().unwrap_or_default(),
        enabled_modules: catalog.modules.iter().filter(|m| enabled.contains(m.id.as_str())).count(),
        disabled_modules: catalog.modules.iter().filter(|m| !enabled.contains(m.id.as_str())).count(),
        baseline_path: baseline_path.display().to_string(),
        baseline_entries_added: added,
        dry_run: options.dry_run,
        ops: Vec::new(),
        warnings: Vec::new(),
        errors: Vec::new(),
    };

    // Baseline is persisted before any modification so a partial apply is always reversible.
    if !options.dry_run {
        crate::util::write_json_atomic(baseline_path, &baseline)?;
    }

    for m in &catalog.modules {
        let is_enabled = enabled.contains(m.id.as_str());
        let ops = if is_enabled { &m.restore } else { &m.remove };
        for op in ops {
            if effective_phase(m, op) != Phase::Offline {
                continue;
            }
            if options.dry_run {
                report.ops.push(format!(
                    "{}{}: {}",
                    if is_enabled { "restore " } else { "remove " },
                    m.id,
                    op.op_name()
                ));
                continue;
            }
            match execute_op(&m.id, op, backend, &cs, &baseline, &mut report.ops, &mut report.warnings) {
                Ok(()) => {}
                Err(e) => report.errors.push(e),
            }
        }
    }
    Ok(report)
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Mismatch {
    pub module: String,
    pub condition: serde_json::Value,
    pub detail: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VerifyReport {
    pub schema: String,
    pub active_control_set: String,
    pub checked_conditions: usize,
    pub skipped_modules: Vec<String>,
    pub mismatches: Vec<Mismatch>,
    pub ok: bool,
}

pub fn verify(
    catalog: &Catalog,
    selection: &Selection,
    backend: &dyn RegistryBackend,
    baseline_path: &Path,
) -> Result<VerifyReport, String> {
    catalog.validate().map_err(|e| format!("invalid catalog: {}", e.join("; ")))?;
    selection.validate(catalog).map_err(|e| format!("invalid selection: {}", e.join("; ")))?;
    let (cs, _) = resolve_control_set(backend)?;
    let baseline = load_baseline(baseline_path)?;
    if baseline.active_control_set != cs {
        return Err(format!(
            "baseline uses {}, current SYSTEM hive resolves to {cs}",
            baseline.active_control_set
        ));
    }
    let enabled: BTreeSet<&str> = selection.enabled.iter().map(|s| s.as_str()).collect();
    let mut report = VerifyReport {
        schema: VERIFY_SCHEMA.to_string(),
        active_control_set: cs.clone(),
        checked_conditions: 0,
        skipped_modules: Vec::new(),
        mismatches: Vec::new(),
        ok: true,
    };
    for m in &catalog.modules {
        if m.phase != Phase::Offline {
            report.skipped_modules.push(m.id.clone());
            continue;
        }
        let desired = if enabled.contains(m.id.as_str()) { State::Enabled } else { State::Disabled };
        for cond in &m.verify {
            if let Some(w) = cond.when() {
                if w != desired {
                    continue;
                }
            }
            report.checked_conditions += 1;
            match evaluate_condition(cond, backend, &cs, &baseline) {
                Ok(true) => {}
                Ok(false) => {
                    report.ok = false;
                    report.mismatches.push(Mismatch {
                        module: m.id.clone(),
                        condition: serde_json::to_value(cond).unwrap_or(serde_json::Value::Null),
                        detail: "condition is false".to_string(),
                    });
                }
                Err(e) => {
                    report.ok = false;
                    report.mismatches.push(Mismatch {
                        module: m.id.clone(),
                        condition: serde_json::to_value(cond).unwrap_or(serde_json::Value::Null),
                        detail: format!("error: {e}"),
                    });
                }
            }
        }
    }
    Ok(report)
}

/// Detect whether an offline module is in its enabled state (all detect conditions true).
pub fn detect_module(
    module: &Module,
    backend: &dyn RegistryBackend,
    cs: &str,
    baseline: &Baseline,
) -> Result<bool, String> {
    if module.phase != Phase::Offline {
        return Err(format!("module {} is not an offline-phase module", module.id));
    }
    if module.detect.is_empty() {
        return Err(format!("module {} has no detect conditions", module.id));
    }
    for cond in &module.detect {
        if !evaluate_condition(cond, backend, cs, baseline)? {
            return Ok(false);
        }
    }
    Ok(true)
}

/// Helper used by tests/CLI: write bytes atomically (re-exported for convenience).
pub fn write_bytes_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    write_atomic(path, bytes)
}

use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::collections::{BTreeMap, BTreeSet};

pub const CATALOG_SCHEMA: &str = "corex/components.v2";
pub const SELECTION_SCHEMA: &str = "corex/selection.v1";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RegValue {
    Dword(u32),
    Sz(String),
    MultiSz(Vec<String>),
}

impl RegValue {
    pub fn kind(&self) -> &'static str {
        match self {
            RegValue::Dword(_) => "dword",
            RegValue::Sz(_) => "sz",
            RegValue::MultiSz(_) => "multi_sz",
        }
    }
}

impl Serialize for RegValue {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        use serde::ser::SerializeStruct;
        let mut st = serializer.serialize_struct("RegValue", 2)?;
        match self {
            RegValue::Dword(v) => {
                st.serialize_field("type", "dword")?;
                st.serialize_field("value", v)?;
            }
            RegValue::Sz(s) => {
                st.serialize_field("type", "sz")?;
                st.serialize_field("value", s)?;
            }
            RegValue::MultiSz(a) => {
                st.serialize_field("type", "multi_sz")?;
                st.serialize_field("value", a)?;
            }
        }
        st.end()
    }
}

impl<'de> Deserialize<'de> for RegValue {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let v = serde_json::Value::deserialize(deserializer)?;
        let ty = v
            .get("type")
            .and_then(|x| x.as_str())
            .ok_or_else(|| serde::de::Error::custom("registry value needs string field 'type'"))?;
        match ty {
            "dword" => {
                let n = v.get("value").and_then(|x| x.as_u64()).ok_or_else(|| {
                    serde::de::Error::custom("dword registry value must be a non-negative integer")
                })?;
                if n > u32::MAX as u64 {
                    return Err(serde::de::Error::custom("dword registry value exceeds u32"));
                }
                Ok(RegValue::Dword(n as u32))
            }
            "sz" => {
                let s = v
                    .get("value")
                    .and_then(|x| x.as_str())
                    .ok_or_else(|| serde::de::Error::custom("sz registry value must be a string"))?;
                Ok(RegValue::Sz(s.to_string()))
            }
            "multi_sz" => {
                let arr = v
                    .get("value")
                    .and_then(|x| x.as_array())
                    .ok_or_else(|| serde::de::Error::custom("multi_sz registry value must be an array"))?;
                let mut out = Vec::with_capacity(arr.len());
                for item in arr {
                    out.push(
                        item.as_str()
                            .ok_or_else(|| serde::de::Error::custom("multi_sz entries must be strings"))?
                            .to_string(),
                    );
                }
                Ok(RegValue::MultiSz(out))
            }
            other => Err(serde::de::Error::custom(format!(
                "unsupported registry value type: {other}"
            ))),
        }
    }
}

/// Convert a JSON scalar/array from catalog ops/conditions into a typed registry value.
pub fn value_from_json(v: &serde_json::Value) -> Result<RegValue, String> {
    match v {
        serde_json::Value::Number(n) => {
            let u = n
                .as_u64()
                .ok_or_else(|| "registry number must be a non-negative integer".to_string())?;
            if u > u32::MAX as u64 {
                return Err("registry number exceeds u32".to_string());
            }
            Ok(RegValue::Dword(u as u32))
        }
        serde_json::Value::String(s) => Ok(RegValue::Sz(s.clone())),
        serde_json::Value::Array(a) => {
            let mut out = Vec::with_capacity(a.len());
            for item in a {
                let s = item
                    .as_str()
                    .ok_or_else(|| "multi_sz entries must be strings".to_string())?;
                out.push(s.to_string());
            }
            Ok(RegValue::MultiSz(out))
        }
        _ => Err("registry value must be a number, string or array of strings".to_string()),
    }
}

pub fn make_value(kind: crate::model::RegType, raw: &serde_json::Value) -> Result<RegValue, String> {
    let v = value_from_json(raw)?;
    match (kind, &v) {
        (RegType::Dword, RegValue::Dword(_)) => Ok(v),
        (RegType::Sz, RegValue::Sz(_)) => Ok(v),
        (RegType::MultiSz, RegValue::MultiSz(_)) => Ok(v),
        _ => Err(format!(
            "registry value does not match declared type {:?}",
            kind
        )),
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    Offline,
    Specialize,
    Postsetup,
    Runtime,
}

impl Phase {
    pub fn as_str(&self) -> &'static str {
        match self {
            Phase::Offline => "offline",
            Phase::Specialize => "specialize",
            Phase::Postsetup => "postsetup",
            Phase::Runtime => "runtime",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Deserialize, Serialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum Hive {
    System,
    Software,
    Hkcu,
}

impl Hive {
    pub fn as_str(&self) -> &'static str {
        match self {
            Hive::System => "SYSTEM",
            Hive::Software => "SOFTWARE",
            Hive::Hkcu => "HKCU",
        }
    }
}

impl std::fmt::Display for Hive {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.as_str())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum RegType {
    Dword,
    Sz,
    MultiSz,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum State {
    Enabled,
    Disabled,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum RamKind {
    Cost,
    Saving,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct RamCost {
    pub value: Option<f64>,
    pub kind: RamKind,
    pub source: String,
    #[serde(default)]
    pub note: String,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Profile {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub description: String,
    pub shell_mode: String,
    #[serde(default)]
    pub keep: Vec<String>,
    #[serde(default)]
    pub default: bool,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct ShellOption {
    pub id: String,
    pub module: String,
    pub name: String,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct ShellModes {
    pub group: String,
    pub default: String,
    pub options: Vec<ShellOption>,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Catalog {
    pub schema: String,
    #[serde(rename = "catalogVersion")]
    pub catalog_version: String,
    pub base: String,
    #[serde(rename = "perUserServiceTemplates", default)]
    pub per_user_service_templates: Vec<String>,
    #[serde(default)]
    pub profiles: Vec<Profile>,
    #[serde(rename = "shellModes")]
    pub shell_modes: ShellModes,
    pub modules: Vec<Module>,
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Module {
    pub id: String,
    pub name: String,
    pub description: String,
    pub category: String,
    #[serde(default = "default_kind")]
    pub kind: String,
    pub tier: u8,
    pub phase: Phase,
    pub reversible: bool,
    pub default: bool,
    #[serde(default)]
    pub requires: Vec<String>,
    #[serde(default)]
    pub conflicts: Vec<String>,
    #[serde(default)]
    pub group: Option<String>,
    #[serde(default)]
    pub tags: Vec<String>,
    pub ram_cost_mb: RamCost,
    pub reboot_required: bool,
    pub restore_source: String,
    #[serde(default)]
    pub detect: Vec<Condition>,
    #[serde(default)]
    pub remove: Vec<Op>,
    #[serde(default)]
    pub restore: Vec<Op>,
    #[serde(default)]
    pub verify: Vec<Condition>,
}

fn default_kind() -> String {
    "component".to_string()
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Op {
    RegistrySet {
        hive: Hive,
        key: String,
        name: String,
        #[serde(rename = "type")]
        value_type: RegType,
        value: serde_json::Value,
        #[serde(default)]
        phase: Option<Phase>,
    },
    RegistryDelete {
        hive: Hive,
        key: String,
        name: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    RegistryRestoreBaseline {
        hive: Hive,
        key: String,
        name: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    ServiceStartSet {
        name: String,
        start: u32,
        #[serde(default)]
        template: bool,
        #[serde(default)]
        phase: Option<Phase>,
    },
    ServiceRestoreBaseline {
        name: String,
        #[serde(default)]
        template: bool,
        #[serde(default)]
        phase: Option<Phase>,
    },
    TaskDisable {
        path: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    TaskRestoreBaseline {
        path: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    HostsBlock {
        marker: String,
        domains: Vec<String>,
        #[serde(default)]
        phase: Option<Phase>,
    },
    HostsUnblock {
        marker: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    FirewallBlock {
        rule: String,
        service: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    FirewallUnblock {
        rule: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    FeatureDisable {
        name: String,
        #[serde(default)]
        remove: bool,
        #[serde(default)]
        phase: Option<Phase>,
    },
    FeatureEnable {
        name: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    AppxRemove {
        names: Vec<String>,
        #[serde(default)]
        phase: Option<Phase>,
    },
    AppxRestoreVault {
        names: Vec<String>,
        #[serde(default)]
        phase: Option<Phase>,
    },
    OnedriveUninstall {
        #[serde(default)]
        phase: Option<Phase>,
    },
    OnedriveRestoreVault {
        #[serde(default)]
        phase: Option<Phase>,
    },
    MsiUninstall {
        name: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    MsiInstallVault {
        file: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    EdgeQuarantine {
        dirs: Vec<String>,
        quarantine: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    EdgeRestore {
        dirs: Vec<String>,
        quarantine: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    HibernateOff {
        #[serde(default)]
        phase: Option<Phase>,
    },
    HibernateOn {
        #[serde(default)]
        phase: Option<Phase>,
    },
    WinrustInstall {
        plugins: Vec<String>,
        explorer_plugin: String,
        #[serde(default)]
        exclude: Vec<String>,
        #[serde(default)]
        preseed_autorestart: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    WinrustRemove {
        plugins: Vec<String>,
        #[serde(default)]
        phase: Option<Phase>,
    },
    WinrustShell {
        action: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
    ShellExplorer {
        #[serde(default)]
        auto_restart_shell: u32,
        #[serde(default)]
        start_explorer: bool,
        #[serde(default)]
        phase: Option<Phase>,
    },
    WinlogonShell {
        /// "explorer" or "winrust" (WinRust's rs-shell --enable sets HKCU Winlogon\Shell).
        shell: String,
        #[serde(default)]
        phase: Option<Phase>,
    },
}

impl Op {
    pub fn phase(&self) -> Option<Phase> {
        match self {
            Op::RegistrySet { phase, .. }
            | Op::RegistryDelete { phase, .. }
            | Op::RegistryRestoreBaseline { phase, .. }
            | Op::ServiceStartSet { phase, .. }
            | Op::ServiceRestoreBaseline { phase, .. }
            | Op::TaskDisable { phase, .. }
            | Op::TaskRestoreBaseline { phase, .. }
            | Op::HostsBlock { phase, .. }
            | Op::HostsUnblock { phase, .. }
            | Op::FirewallBlock { phase, .. }
            | Op::FirewallUnblock { phase, .. }
            | Op::FeatureDisable { phase, .. }
            | Op::FeatureEnable { phase, .. }
            | Op::AppxRemove { phase, .. }
            | Op::AppxRestoreVault { phase, .. }
            | Op::OnedriveUninstall { phase }
            | Op::OnedriveRestoreVault { phase }
            | Op::MsiUninstall { phase, .. }
            | Op::MsiInstallVault { phase, .. }
            | Op::EdgeQuarantine { phase, .. }
            | Op::EdgeRestore { phase, .. }
            | Op::HibernateOff { phase }
            | Op::HibernateOn { phase }
            | Op::WinrustInstall { phase, .. }
            | Op::WinrustRemove { phase, .. }
            | Op::WinrustShell { phase, .. }
            | Op::ShellExplorer { phase, .. }
            | Op::WinlogonShell { phase, .. } => *phase,
        }
    }

    pub fn op_name(&self) -> &'static str {
        match self {
            Op::RegistrySet { .. } => "registry_set",
            Op::RegistryDelete { .. } => "registry_delete",
            Op::RegistryRestoreBaseline { .. } => "registry_restore_baseline",
            Op::ServiceStartSet { .. } => "service_start_set",
            Op::ServiceRestoreBaseline { .. } => "service_restore_baseline",
            Op::TaskDisable { .. } => "task_disable",
            Op::TaskRestoreBaseline { .. } => "task_restore_baseline",
            Op::HostsBlock { .. } => "hosts_block",
            Op::HostsUnblock { .. } => "hosts_unblock",
            Op::FirewallBlock { .. } => "firewall_block",
            Op::FirewallUnblock { .. } => "firewall_unblock",
            Op::FeatureDisable { .. } => "feature_disable",
            Op::FeatureEnable { .. } => "feature_enable",
            Op::AppxRemove { .. } => "appx_remove",
            Op::AppxRestoreVault { .. } => "appx_restore_vault",
            Op::OnedriveUninstall { .. } => "onedrive_uninstall",
            Op::OnedriveRestoreVault { .. } => "onedrive_restore_vault",
            Op::MsiUninstall { .. } => "msi_uninstall",
            Op::MsiInstallVault { .. } => "msi_install_vault",
            Op::EdgeQuarantine { .. } => "edge_quarantine",
            Op::EdgeRestore { .. } => "edge_restore",
            Op::HibernateOff { .. } => "hibernate_off",
            Op::HibernateOn { .. } => "hibernate_on",
            Op::WinrustInstall { .. } => "winrust_install",
            Op::WinrustRemove { .. } => "winrust_remove",
            Op::WinrustShell { .. } => "winrust_shell",
            Op::ShellExplorer { .. } => "shell_explorer",
            Op::WinlogonShell { .. } => "winlogon_shell",
        }
    }

    pub fn is_offline_executable(&self) -> bool {
        matches!(
            self,
            Op::RegistrySet { .. }
                | Op::RegistryDelete { .. }
                | Op::RegistryRestoreBaseline { .. }
                | Op::ServiceStartSet { .. }
                | Op::ServiceRestoreBaseline { .. }
        )
    }
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Condition {
    RegistryGet {
        hive: Hive,
        key: String,
        name: String,
        #[serde(default)]
        equals: Option<serde_json::Value>,
        #[serde(default)]
        not_equals: Option<serde_json::Value>,
        #[serde(default)]
        absent: Option<bool>,
        #[serde(default)]
        when: Option<State>,
    },
    ServiceStartGet {
        name: String,
        #[serde(default)]
        template: bool,
        #[serde(default)]
        equals: Option<u32>,
        #[serde(default)]
        not_equals: Option<u32>,
        #[serde(default)]
        when: Option<State>,
    },
    BaselineEquals {
        hive: Hive,
        key: String,
        name: String,
        #[serde(default)]
        when: Option<State>,
    },
    ServiceBaselineEquals {
        name: String,
        #[serde(default)]
        template: bool,
        #[serde(default)]
        when: Option<State>,
    },
    AppxGet {
        name: String,
        present: bool,
        #[serde(default)]
        when: Option<State>,
    },
    FeatureGet {
        name: String,
        enabled: bool,
        #[serde(default)]
        when: Option<State>,
    },
    PathExists {
        path: String,
        exists: bool,
        #[serde(default)]
        when: Option<State>,
    },
    TaskEnabled {
        path: String,
        enabled: bool,
        #[serde(default)]
        when: Option<State>,
    },
    ShellGet {
        mode: String,
        #[serde(default)]
        when: Option<State>,
    },
}

impl Condition {
    pub fn when(&self) -> Option<State> {
        match self {
            Condition::RegistryGet { when, .. }
            | Condition::ServiceStartGet { when, .. }
            | Condition::BaselineEquals { when, .. }
            | Condition::ServiceBaselineEquals { when, .. }
            | Condition::AppxGet { when, .. }
            | Condition::FeatureGet { when, .. }
            | Condition::PathExists { when, .. }
            | Condition::TaskEnabled { when, .. }
            | Condition::ShellGet { when, .. } => *when,
        }
    }

    pub fn op_name(&self) -> &'static str {
        match self {
            Condition::RegistryGet { .. } => "registry_get",
            Condition::ServiceStartGet { .. } => "service_start_get",
            Condition::BaselineEquals { .. } => "baseline_equals",
            Condition::ServiceBaselineEquals { .. } => "service_baseline_equals",
            Condition::AppxGet { .. } => "appx_get",
            Condition::FeatureGet { .. } => "feature_get",
            Condition::PathExists { .. } => "path_exists",
            Condition::TaskEnabled { .. } => "task_enabled",
            Condition::ShellGet { .. } => "shell_get",
        }
    }

    pub fn is_offline_evaluable(&self) -> bool {
        matches!(
            self,
            Condition::RegistryGet { .. }
                | Condition::ServiceStartGet { .. }
                | Condition::BaselineEquals { .. }
                | Condition::ServiceBaselineEquals { .. }
        )
    }
}

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Selection {
    pub schema: String,
    #[serde(default)]
    pub profile: Option<String>,
    #[serde(default)]
    pub shell_mode: Option<String>,
    pub enabled: Vec<String>,
}

impl Catalog {
    pub fn module(&self, id: &str) -> Option<&Module> {
        self.modules.iter().find(|m| m.id == id)
    }

    pub fn profile(&self, id: &str) -> Option<&Profile> {
        self.profiles.iter().find(|p| p.id == id)
    }

    pub fn shell_option(&self, id: &str) -> Option<&ShellOption> {
        self.shell_modes.options.iter().find(|o| o.id == id)
    }

    pub fn shell_option_for_module(&self, module_id: &str) -> Option<&ShellOption> {
        self.shell_modes.options.iter().find(|o| o.module == module_id)
    }

    pub fn default_shell_option(&self) -> Option<&ShellOption> {
        self.shell_option(&self.shell_modes.default)
    }

    /// Resolve profile id into a complete, validated selection.
    pub fn selection_from_profile(&self, profile_id: &str) -> Result<Selection, String> {
        let profile = self
            .profile(profile_id)
            .ok_or_else(|| format!("unknown profile: {profile_id}"))?;
        self.resolve_selection(&profile.shell_mode, &profile.keep, true, Some(profile.id.clone()))
    }

    /// Resolve an explicit shell mode + keep list (and optionally the catalog defaults) into a validated selection.
    /// Used by `build-selection` (WinPE hook / installer) and by profile resolution.
    pub fn resolve_selection(
        &self,
        shell_mode: &str,
        keep: &[String],
        include_defaults: bool,
        profile_id: Option<String>,
    ) -> Result<Selection, String> {
        let shell_opt = self
            .shell_option(shell_mode)
            .ok_or_else(|| format!("unknown shell mode: {shell_mode}"))?;
        let label = profile_id.clone().unwrap_or_else(|| "selection".to_string());

        let mut enabled: BTreeSet<String> = if include_defaults {
            self.modules
                .iter()
                .filter(|m| m.default && m.group.as_deref() != Some(self.shell_modes.group.as_str()))
                .map(|m| m.id.clone())
                .collect()
        } else {
            BTreeSet::new()
        };
        enabled.insert(shell_opt.module.clone());
        for k in keep {
            if self.module(k).is_none() {
                return Err(format!("{label} keeps unknown module: {k}"));
            }
            enabled.insert(k.clone());
        }
        // Transitive requires closure.
        loop {
            let mut added = Vec::new();
            for id in &enabled {
                if let Some(m) = self.module(id) {
                    for r in &m.requires {
                        if !enabled.contains(r) {
                            added.push(r.clone());
                        }
                    }
                }
            }
            if added.is_empty() {
                break;
            }
            for r in added {
                if self.module(&r).is_none() {
                    return Err(format!("requires references unknown module: {r}"));
                }
                enabled.insert(r);
            }
        }
        // Drop default optimizations that conflict with explicitly kept modules.
        let explicit: BTreeSet<String> = keep
            .iter()
            .cloned()
            .chain(std::iter::once(shell_opt.module.clone()))
            .collect();
        loop {
            let mut to_remove: Option<String> = None;
            let mut hard_conflict: Option<(String, String)> = None;
            for a in &enabled {
                let ma = match self.module(a) { Some(m) => m, None => return Err(format!("unknown enabled module: {a}")) };
                for b in &ma.conflicts {
                    if !enabled.contains(b) {
                        continue;
                    }
                    if self.module(b).is_none() {
                        return Err(format!("conflicts references unknown module: {b}"));
                    }
                    let required_by_enabled = |candidate: &str, set: &BTreeSet<String>| {
                        set.iter().any(|id| self.module(id).map(|m| m.requires.iter().any(|r| r == candidate)).unwrap_or(false))
                    };
                    let droppable = |candidate: &str| -> bool {
                        let m = self.module(candidate).unwrap();
                        !explicit.contains(candidate) && m.kind == "optimization" && m.default && !required_by_enabled(candidate, &enabled)
                    };
                    if droppable(b) {
                        to_remove = Some(b.clone());
                        break;
                    } else if droppable(a) {
                        to_remove = Some(a.clone());
                        break;
                    } else {
                        hard_conflict = Some((a.clone(), b.clone()));
                        break;
                    }
                }
                if to_remove.is_some() || hard_conflict.is_some() {
                    break;
                }
            }
            if let Some((a, b)) = hard_conflict {
                return Err(format!("{label} has conflicting modules: {a} and {b}"));
            }
            match to_remove {
                Some(id) => {
                    enabled.remove(&id);
                }
                None => break,
            }
        }
        let enabled: Vec<String> = self
            .modules
            .iter()
            .filter(|m| enabled.contains(&m.id))
            .map(|m| m.id.clone())
            .collect();
        let sel = Selection {
            schema: SELECTION_SCHEMA.to_string(),
            profile: profile_id,
            shell_mode: Some(shell_mode.to_string()),
            enabled,
        };
        sel.validate(self).map_err(|e| e.join("; "))?;
        Ok(sel)
    }

    pub fn validate(&self) -> Result<(), Vec<String>> {
        let mut errors = Vec::new();
        if self.schema != CATALOG_SCHEMA {
            errors.push(format!("catalog schema must be {CATALOG_SCHEMA}, got {}", self.schema));
        }
        if self.shell_modes.options.len() != 3 {
            errors.push(format!(
                "shellModes must have exactly 3 options, got {}",
                self.shell_modes.options.len()
            ));
        }
        let shell_ids: BTreeSet<&str> = self.shell_modes.options.iter().map(|o| o.id.as_str()).collect();
        for required in ["stock_explorer", "light_explorer", "winrust_only"] {
            if !shell_ids.contains(required) {
                errors.push(format!("shellModes is missing option {required}"));
            }
        }
        if !shell_ids.contains(self.shell_modes.default.as_str()) {
            errors.push(format!("shellModes.default {} is not an option", self.shell_modes.default));
        }
        for o in &self.shell_modes.options {
            match self.module(&o.module) {
                None => errors.push(format!("shell option {} references unknown module {}", o.id, o.module)),
                Some(m) => {
                    if m.group.as_deref() != Some(self.shell_modes.group.as_str()) {
                        errors.push(format!(
                            "shell option module {} must have group {}",
                            o.module, self.shell_modes.group
                        ));
                    }
                    if m.tier != 4 {
                        errors.push(format!("shell option module {} must be tier 4", o.module));
                    }
                }
            }
        }
        let mut ids: BTreeSet<&str> = BTreeSet::new();
        for m in &self.modules {
            if !ids.insert(m.id.as_str()) {
                errors.push(format!("duplicate module id: {}", m.id));
            }
        }
        let templates: BTreeSet<&str> = self.per_user_service_templates.iter().map(|s| s.as_str()).collect();
        for t in &self.per_user_service_templates {
            if has_hex_suffix(t) {
                errors.push(format!("perUserServiceTemplates must not contain _<hex> suffix: {t}"));
            }
        }
        let valid_sources = ["baseline", "vault", "feature", "quarantine", "iso"];
        let mut group_counts: BTreeMap<&str, usize> = BTreeMap::new();
        for m in &self.modules {
            if m.tier < 1 || m.tier > 4 {
                errors.push(format!("module {} has invalid tier {}", m.id, m.tier));
            }
            if !valid_sources.contains(&m.restore_source.as_str()) {
                errors.push(format!(
                    "module {} has invalid restoreSource {}",
                    m.id, m.restore_source
                ));
            }
            if !["component", "optimization"].contains(&m.kind.as_str()) {
                errors.push(format!("module {} has invalid kind {}", m.id, m.kind));
            }
            match m.ram_cost_mb.source.as_str() {
                "m0-single" => {
                    if m.ram_cost_mb.value.is_none() {
                        errors.push(format!("module {}: ramCostMb.source=m0-single requires value", m.id));
                    }
                }
                "unmeasured" => {
                    if m.ram_cost_mb.value.is_some() {
                        errors.push(format!("module {}: ramCostMb.source=unmeasured must have value=null", m.id));
                    }
                }
                other => errors.push(format!("module {}: invalid ramCostMb.source {other}", m.id)),
            }
            for r in &m.requires {
                if r == &m.id {
                    errors.push(format!("module {} requires itself", m.id));
                } else if self.module(r).is_none() {
                    errors.push(format!("module {} requires unknown module {}", m.id, r));
                }
            }
            for c in &m.conflicts {
                if c == &m.id {
                    errors.push(format!("module {} conflicts with itself", m.id));
                } else if self.module(c).is_none() {
                    errors.push(format!("module {} conflicts with unknown module {}", m.id, c));
                }
            }
            if let Some(g) = &m.group {
                *group_counts.entry(g.as_str()).or_insert(0) += 1;
                if g != &self.shell_modes.group {
                    errors.push(format!("module {} has unknown group {g}", m.id));
                }
            }
            if m.phase == Phase::Offline && m.detect.is_empty() {
                errors.push(format!("offline module {} must declare detect conditions", m.id));
            }
            if m.phase == Phase::Offline && m.verify.is_empty() {
                errors.push(format!("offline module {} must declare verify conditions", m.id));
            }
            for (list_name, ops) in [("remove", &m.remove), ("restore", &m.restore)] {
                for op in ops {
                    let eff = op.phase().unwrap_or(m.phase);
                    if eff == Phase::Offline && !op.is_offline_executable() {
                        errors.push(format!(
                            "module {} {list_name} op {} cannot run in offline phase",
                            m.id,
                            op.op_name()
                        ));
                    }
                    check_service_op(self, m, &m.id, op, &templates, &mut errors);
                }
            }
            for (list_name, conds) in [("detect", &m.detect), ("verify", &m.verify)] {
                for cond in conds {
                    if m.phase == Phase::Offline && !cond.is_offline_evaluable() {
                        errors.push(format!(
                            "offline module {} {list_name} condition {} is not evaluable offline",
                            m.id,
                            cond.op_name()
                        ));
                    }
                    check_service_condition(self, m, &m.id, list_name, cond, &templates, &mut errors);
                }
            }
        }
        if group_counts.get(self.shell_modes.group.as_str()).copied().unwrap_or(0) != 3 {
            errors.push(format!(
                "exactly 3 modules must have group {}",
                self.shell_modes.group
            ));
        }
        // Profiles.
        let mut profile_ids: BTreeSet<&str> = BTreeSet::new();
        let mut has_default = false;
        for p in &self.profiles {
            if !profile_ids.insert(p.id.as_str()) {
                errors.push(format!("duplicate profile id: {}", p.id));
            }
            if p.default {
                has_default = true;
            }
            if self.shell_option(&p.shell_mode).is_none() {
                errors.push(format!("profile {} uses unknown shellMode {}", p.id, p.shell_mode));
            }
            for k in &p.keep {
                if self.module(k).is_none() {
                    errors.push(format!("profile {} keeps unknown module {}", p.id, k));
                }
            }
        }
        if !has_default {
            errors.push("catalog must have a default profile".to_string());
        }
        for t in &self.per_user_service_templates {
            if !self.modules.iter().any(|m| module_mentions_service(m, t)) {
                errors.push(format!("perUserServiceTemplates entry {t} is not referenced by any module"));
            }
        }
        if errors.is_empty() {
            Ok(())
        } else {
            Err(errors)
        }
    }
}

fn has_hex_suffix(name: &str) -> bool {
    match name.rsplit_once('_') {
        Some((base, suffix)) => {
            !base.is_empty()
                && (4..=12).contains(&suffix.len())
                && suffix.chars().all(|c| c.is_ascii_hexdigit())
        }
        None => false,
    }
}

fn module_mentions_service(m: &Module, template: &str) -> bool {
    let op_match = m.remove.iter().chain(m.restore.iter()).any(|op| match op {
        Op::ServiceStartSet { name, template: t, .. } | Op::ServiceRestoreBaseline { name, template: t, .. } => {
            *t && name == template
        }
        _ => false,
    });
    let cond_match = m.detect.iter().chain(m.verify.iter()).any(|c| match c {
        Condition::ServiceStartGet { name, template: t, .. } | Condition::ServiceBaselineEquals { name, template: t, .. } => {
            *t && name == template
        }
        _ => false,
    });
    op_match || cond_match
}

fn check_service_name(
    _catalog: &Catalog,
    module_id: &str,
    context: &str,
    name: &str,
    template: bool,
    templates: &BTreeSet<&str>,
    errors: &mut Vec<String>,
) {
    if has_hex_suffix(name) {
        errors.push(format!(
            "module {module_id} {context}: service name {name} contains a per-user _<hex> suffix; use the base template"
        ));
    }
    if template && !templates.contains(name) {
        errors.push(format!(
            "module {module_id} {context}: template=true for {name}, which is not in perUserServiceTemplates"
        ));
    }
}

fn check_service_op(
    catalog: &Catalog,
    _m: &Module,
    module_id: &str,
    op: &Op,
    templates: &BTreeSet<&str>,
    errors: &mut Vec<String>,
) {
    match op {
        Op::ServiceStartSet { name, template, .. } | Op::ServiceRestoreBaseline { name, template, .. } => {
            check_service_name(catalog, module_id, op.op_name(), name, *template, templates, errors);
        }
        _ => {}
    }
}

fn check_service_condition(
    catalog: &Catalog,
    _m: &Module,
    module_id: &str,
    list_name: &str,
    cond: &Condition,
    templates: &BTreeSet<&str>,
    errors: &mut Vec<String>,
) {
    match cond {
        Condition::ServiceStartGet { name, template, .. }
        | Condition::ServiceBaselineEquals { name, template, .. } => {
            check_service_name(catalog, module_id, list_name, name, *template, templates, errors);
        }
        _ => {}
    }
}

impl Selection {
    pub fn validate(&self, catalog: &Catalog) -> Result<(), Vec<String>> {
        let mut errors = Vec::new();
        if self.schema != SELECTION_SCHEMA {
            errors.push(format!("selection schema must be {SELECTION_SCHEMA}, got {}", self.schema));
        }
        let mut enabled: BTreeSet<&str> = BTreeSet::new();
        for id in &self.enabled {
            if !enabled.insert(id.as_str()) {
                errors.push(format!("enabled list contains duplicate module: {id}"));
            }
            if catalog.module(id).is_none() {
                errors.push(format!("enabled list contains unknown module: {id}"));
            }
        }
        for id in &self.enabled {
            if let Some(m) = catalog.module(id) {
                for r in &m.requires {
                    if !enabled.contains(r.as_str()) {
                        errors.push(format!("module {id} requires {r}, which is not enabled"));
                    }
                }
                for c in &m.conflicts {
                    if enabled.contains(c.as_str()) {
                        errors.push(format!("conflicting modules enabled: {id} and {c}"));
                    }
                }
            }
        }
        let shell_modules: Vec<&str> = self
            .enabled
            .iter()
            .filter_map(|id| catalog.module(id))
            .filter(|m| m.group.as_deref() == Some(catalog.shell_modes.group.as_str()))
            .map(|m| m.id.as_str())
            .collect();
        if shell_modules.len() != 1 {
            errors.push(format!(
                "selection must enable exactly one shell mode module, got {}",
                shell_modules.len()
            ));
        } else if let Some(sm) = &self.shell_mode {
            match catalog.shell_option(sm) {
                None => errors.push(format!("selection shellMode is unknown: {sm}")),
                Some(opt) if opt.module != shell_modules[0] => errors.push(format!(
                    "selection shellMode {sm} expects module {}, but enabled shell module is {}",
                    opt.module, shell_modules[0]
                )),
                _ => {}
            }
        } else {
            errors.push("selection is missing shellMode".to_string());
        }
        if errors.is_empty() {
            Ok(())
        } else {
            Err(errors)
        }
    }
}

use corex_offline::engine::{apply, detect_module, load_baseline, resolve_control_set, verify, ApplyOptions};
use corex_offline::model::*;
use corex_offline::registry::{MemoryRegistry, RegistryBackend};
use std::path::{Path, PathBuf};

const CATALOG_JSON: &str = include_str!("../../../catalog/components.json");

fn catalog() -> Catalog {
    let c: Catalog = serde_json::from_str(CATALOG_JSON).expect("catalog parses as JSON");
    c.validate().expect("catalog validates");
    c
}

fn fixture_path() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/registry-mini.json")
}

fn fixture() -> MemoryRegistry {
    MemoryRegistry::from_fixture_file(&fixture_path()).expect("fixture loads")
}

fn temp_dir(name: &str) -> PathBuf {
    let d = std::env::temp_dir().join(format!("corex-offline-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&d);
    std::fs::create_dir_all(&d).unwrap();
    d
}

fn dword(reg: &MemoryRegistry, hive: Hive, key: &str, name: &str) -> Option<u32> {
    match reg.read_value(hive, key, name).unwrap() {
        Some(RegValue::Dword(n)) => Some(n),
        _ => None,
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

#[test]
fn catalog_has_required_shape() {
    let c = catalog();
    assert_eq!(c.schema, "corex/components.v2");
    for tier in 1..=4u8 {
        assert!(c.modules.iter().any(|m| m.tier == tier), "tier {tier} missing");
    }
    assert_eq!(c.shell_modes.options.len(), 3);
    let shell_ids: Vec<&str> = c.shell_modes.options.iter().map(|o| o.id.as_str()).collect();
    assert!(shell_ids.contains(&"stock_explorer"));
    assert!(shell_ids.contains(&"light_explorer"));
    assert!(shell_ids.contains(&"winrust_only"));
    for t in &c.per_user_service_templates {
        assert!(!has_hex_suffix(t), "per-user template contains a suffix: {t}");
    }
    let m0: Vec<&str> = c
        .modules
        .iter()
        .filter(|m| m.ram_cost_mb.source == "m0-single")
        .map(|m| m.id.as_str())
        .collect();
    for id in ["svchost_split_threshold", "vbs_hvci_off", "windows_search", "shell_winrust_only"] {
        assert!(m0.contains(&id), "m0-single ramCost missing for {id}");
    }
    let th = c.module("svchost_split_threshold").unwrap();
    assert!(th.default);
    assert_eq!(th.tier, 1);
    assert_eq!(th.phase, Phase::Offline);
    assert_eq!(th.kind, "optimization");
    assert!((th.ram_cost_mb.value.unwrap() - 216.5).abs() < 0.01);
    for m in &c.modules {
        assert!(!m.tags.is_empty(), "{} has no tags", m.id);
        assert!(!m.description.is_empty(), "{} has no description", m.id);
        if m.ram_cost_mb.source == "m0-single" {
            assert!(m.ram_cost_mb.value.is_some(), "{} m0-single without value", m.id);
        }
        if m.ram_cost_mb.source == "unmeasured" {
            assert!(m.ram_cost_mb.value.is_none(), "{} unmeasured with value", m.id);
        }
        assert!(m.requires.iter().all(|r| r != &m.id));
        assert!(m.conflicts.iter().all(|r| r != &m.id));
    }
    assert!(c.profiles.iter().any(|p| p.id == "ultra_light" && p.default));
    assert!(c.profiles.iter().any(|p| p.id == "gaming"));
    assert!(c.profiles.iter().any(|p| p.id == "laptop_office"));
    assert!(c.profiles.iter().any(|p| p.id == "custom"));
}

#[test]
fn defender_module_never_deletes_binaries() {
    let c = catalog();
    let m = c.module("defender").unwrap();
    assert_eq!(m.tier, 4);
    assert_eq!(m.phase, Phase::Offline);
    assert!(m.reversible);
    for op in m.remove.iter().chain(m.restore.iter()) {
        assert!(
            matches!(op, Op::ServiceStartSet { .. } | Op::ServiceRestoreBaseline { .. } | Op::RegistrySet { .. } | Op::RegistryRestoreBaseline { .. }),
            "defender op must only touch services/registry, got {}",
            op.op_name()
        );
    }
    // no file deletion op exists anywhere in the catalog
    let raw = CATALOG_JSON.to_ascii_lowercase();
    assert!(!raw.contains("file_delete"));
    assert!(!raw.contains("delete_file"));
    assert!(!raw.contains("msmpeng"));
    // all defender service/policy targets are present
    for name in ["WinDefend", "WdFilter", "WdNisDrv", "WdNisSvc", "Sense", "MDCoreSvc", "SecurityHealthService"] {
        assert!(
            m.remove.iter().any(|op| matches!(op, Op::ServiceStartSet { name: n, start: 4, .. } if n == name)),
            "defender service {name} not disabled with Start=4"
        );
    }
    let policy_sets = m
        .remove
        .iter()
        .filter(|op| matches!(op, Op::RegistrySet { .. }))
        .count();
    assert_eq!(policy_sets, 7);
}

#[test]
fn ultra_light_selection_defaults() {
    let c = catalog();
    let sel = c.selection_from_profile("ultra_light").unwrap();
    for id in [
        "svchost_split_threshold",
        "vbs_hvci_off",
        "background_services",
        "app_user_services",
        "winrust_update_off",
        "shell_winrust_only",
    ] {
        assert!(sel.enabled.contains(&id.to_string()), "expected enabled {id}: {:?}", sel.enabled);
    }
    for id in [
        "store",
        "xbox",
        "defender",
        "windows_update",
        "windows_search",
        "shell_stock_explorer",
        "shell_light_explorer",
    ] {
        assert!(!sel.enabled.contains(&id.to_string()), "did not expect enabled {id}");
    }
    assert_eq!(sel.shell_mode.as_deref(), Some("winrust_only"));
    sel.validate(&c).unwrap();
}

#[test]
fn gaming_and_office_profiles_resolve_dependencies_and_conflicts() {
    let c = catalog();
    let gaming = c.selection_from_profile("gaming").unwrap();
    for id in ["store", "gaming_services", "gameinput", "xbox", "base_uwp", "audio", "shell_winrust_only"] {
        assert!(gaming.enabled.contains(&id.to_string()), "gaming missing {id}");
    }
    assert!(!gaming.enabled.contains(&"app_user_services".to_string()));
    assert!(gaming.enabled.contains(&"background_services".to_string()));
    assert!(!gaming.enabled.contains(&"defender".to_string()));
    gaming.validate(&c).unwrap();

    let office = c.selection_from_profile("laptop_office").unwrap();
    for id in ["audio", "bluetooth", "wifi", "print_spooler", "base_uwp", "store", "shell_light_explorer"] {
        assert!(office.enabled.contains(&id.to_string()), "office missing {id}");
    }
    assert!(!office.enabled.contains(&"shell_winrust_only".to_string()));
    assert!(!office.enabled.contains(&"app_user_services".to_string()));
    office.validate(&c).unwrap();
}

#[test]
fn selection_validation_rejects_missing_requires_conflicts_and_two_shells() {
    let c = catalog();
    let base = c.selection_from_profile("ultra_light").unwrap().enabled;

    let mut missing = base.clone();
    missing.push("xbox".into());
    let sel = Selection {
        schema: "corex/selection.v1".into(),
        profile: None,
        shell_mode: Some("winrust_only".into()),
        enabled: missing,
    };
    let err = sel.validate(&c).unwrap_err();
    assert!(err.iter().any(|e| e.contains("requires")), "{err:?}");

    let mut conflict = base.clone();
    conflict.push("store".into());
    let sel2 = Selection {
        schema: "corex/selection.v1".into(),
        profile: None,
        shell_mode: Some("winrust_only".into()),
        enabled: conflict,
    };
    let err2 = sel2.validate(&c).unwrap_err();
    assert!(err2.iter().any(|e| e.contains("conflicting")), "{err2:?}");

    let mut two = base.clone();
    two.push("shell_light_explorer".into());
    let sel3 = Selection {
        schema: "corex/selection.v1".into(),
        profile: None,
        shell_mode: Some("winrust_only".into()),
        enabled: two,
    };
    let err3 = sel3.validate(&c).unwrap_err();
    assert!(err3.iter().any(|e| e.contains("exactly one shell mode")), "{err3:?}");
}

#[test]
fn control_set_is_resolved_from_select_current() {
    let reg = fixture();
    let (cs, n) = resolve_control_set(&reg).unwrap();
    assert_eq!((cs.as_str(), n), ("ControlSet002", 2));

    let mut empty = MemoryRegistry::new();
    empty.insert_key(Hive::System, "ControlSet001\\Control");
    let err = resolve_control_set(&empty).unwrap_err();
    assert!(err.contains("Select\\Current"), "{err}");
}

#[test]
fn apply_ultra_light_phase0_on_fixture() {
    let c = catalog();
    let sel = c.selection_from_profile("ultra_light").unwrap();
    let mut reg = fixture();
    let dir = temp_dir("apply-ultra");
    let baseline_path = dir.join("baseline-offline.json");
    let report = apply(&c, &sel, &mut reg, &baseline_path, ApplyOptions::default()).unwrap();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    assert_eq!(report.active_control_set, "ControlSet002");
    assert_eq!(report.select_current, 2);
    assert!(!report.dry_run);
    assert!(report.baseline_entries_added > 50);

    // threshold goes into the active ControlSet; the decoy ControlSet001 is untouched
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Control", "SvcHostSplitThresholdInKB"), Some(67108864));
    assert_eq!(dword(&reg, Hive::System, "ControlSet001\\Control", "SvcHostSplitThresholdInKB"), Some(11111111));
    assert_eq!(dword(&reg, Hive::System, "ControlSet001\\Services\\WinDefend", "Start"), Some(1));

    // Defender: Start=4 + policies, no file operations (binaries stay on disk)
    for n in ["WinDefend", "WdFilter", "WdNisDrv", "WdNisSvc", "Sense", "MDCoreSvc", "SecurityHealthService"] {
        assert_eq!(dword(&reg, Hive::System, &format!("ControlSet002\\Services\\{n}"), "Start"), Some(4), "defender {n}");
    }
    for (k, n) in [
        ("Policies\\Microsoft\\Windows Defender", "DisableAntiSpyware"),
        ("Policies\\Microsoft\\Windows Defender", "DisableRealtimeMonitoring"),
        ("Policies\\Microsoft\\Windows Defender", "DisableBehaviorMonitoring"),
        ("Policies\\Microsoft\\Windows Defender", "DisableIOAVProtection"),
        ("Policies\\Microsoft\\Windows Defender", "DisableScriptScanning"),
        ("Policies\\Microsoft\\Windows Defender\\Real-Time Protection", "DisableRealtimeMonitoring"),
        ("Policies\\Microsoft\\Windows\\Windows Defender", "DisableAntiSpyware"),
    ] {
        assert_eq!(dword(&reg, Hive::Software, k, n), Some(1), "{k}\\{n}");
    }

    // VBS/HVCI optimization applied
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Control\\DeviceGuard", "EnableVirtualizationBasedSecurity"), Some(0));
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Control\\DeviceGuard\\Scenarios\\HypervisorEnforcedCodeIntegrity", "Enabled"), Some(0));
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Control\\DeviceGuard\\Scenarios\\CredentialGuard", "Enabled"), Some(0));

    // background services and per-user templates (exact base and suffixed instances)
    for n in ["CDPSvc", "WpnService", "diagtrack", "MapsBroker", "WpnUserService", "WpnUserService_4e87f", "CDPUserSvc_4e87f", "cbdhsvc_4e87f", "UdkUserSvc_4e87f"] {
        assert_eq!(dword(&reg, Hive::System, &format!("ControlSet002\\Services\\{n}"), "Start"), Some(4), "{n}");
    }
    // app_user_services (default on, no Store/Xbox/UWP)
    for n in ["UnistoreSvc_4e87f", "UserDataSvc_4e87f", "OneSyncSvc_4e87f", "PimIndexMaintenanceSvc_4e87f", "BcastDVRUserService_4e87f"] {
        assert_eq!(dword(&reg, Hive::System, &format!("ControlSet002\\Services\\{n}"), "Start"), Some(4), "{n}");
    }
    // optional components are off by default -> their offline services are Start=4
    for n in ["WSearch", "Spooler", "Audiosrv", "AudioEndpointBuilder", "bthserv", "BTAGService", "BthAvctpSvc", "BluetoothUserService_4e87f",
              "PrintNotify", "PrintWorkflowUserSvc_4e87f", "WerSvc", "RemoteRegistry", "WMPNetworkSvc", "BDESVC", "WbioSrvc",
              "wuauserv", "UsoSvc", "WaaSMedicSvc", "DoSvc"] {
        assert_eq!(dword(&reg, Hive::System, &format!("ControlSet002\\Services\\{n}"), "Start"), Some(4), "{n}");
    }
    assert_eq!(dword(&reg, Hive::Software, "Policies\\Microsoft\\FVE", "DisableFVE"), Some(1));
    assert_eq!(dword(&reg, Hive::Software, "Policies\\Microsoft\\Windows\\WindowsUpdate\\AU", "NoAutoUpdate"), Some(1));
    assert_eq!(dword(&reg, Hive::Software, "Policies\\Microsoft\\Windows\\CloudContent", "DisableCloudOptimizedContent"), Some(1));
    assert_eq!(dword(&reg, Hive::Software, "Policies\\Microsoft\\Windows\\System", "EnableSmartScreen"), Some(0));
    assert_eq!(reg.read_value(Hive::Software, "Policies\\Microsoft\\Windows\\System", "SmartScreenEnabled").unwrap(), Some(RegValue::Sz("Off".into())));

    // baseline holds originals, including absent policy values
    let baseline = load_baseline(&baseline_path).unwrap();
    assert_eq!(baseline.active_control_set, "ControlSet002");
    assert!(baseline.services.iter().any(|s| s.key == "ControlSet002\\Services\\WinDefend" && s.existed && s.start == Some(2)));
    assert!(baseline.services.iter().any(|s| s.key == "ControlSet002\\Services\\WpnUserService_4e87f" && s.base_name == "WpnUserService" && s.template && s.start == Some(3)));
    assert!(baseline.services.iter().any(|s| s.key == "ControlSet002\\Services\\WpnUserService" && s.template && s.start == Some(3)));
    let th = baseline.registry.iter().find(|r| r.name == "SvcHostSplitThresholdInKB").unwrap();
    assert!(th.existed);
    assert_eq!(th.value, Some(RegValue::Dword(3670016)));
    let noauto = baseline.registry.iter().find(|r| r.name == "NoAutoUpdate").unwrap();
    assert!(!noauto.existed);
    assert_eq!(noauto.value, None);

    // verify and detect
    let v = verify(&c, &sel, &reg, &baseline_path).unwrap();
    assert!(v.ok, "verify mismatches: {:?}", v.mismatches);
    assert!(v.checked_conditions > 50, "checked {}", v.checked_conditions);
    assert!(v.skipped_modules.contains(&"shell_winrust_only".to_string()));
    assert!(!v.skipped_modules.contains(&"svchost_split_threshold".to_string()));
    let (cs, _) = resolve_control_set(&reg).unwrap();
    assert!(detect_module(c.module("svchost_split_threshold").unwrap(), &reg, &cs, &baseline).unwrap());
    assert!(detect_module(c.module("background_services").unwrap(), &reg, &cs, &baseline).unwrap());
    assert!(!detect_module(c.module("defender").unwrap(), &reg, &cs, &baseline).unwrap());
    assert!(!detect_module(c.module("windows_search").unwrap(), &reg, &cs, &baseline).unwrap());
}

#[test]
fn verify_detects_drift_and_reapply_is_idempotent() {
    let c = catalog();
    let sel = c.selection_from_profile("ultra_light").unwrap();
    let mut reg = fixture();
    let dir = temp_dir("drift");
    let bp = dir.join("baseline-offline.json");
    apply(&c, &sel, &mut reg, &bp, ApplyOptions::default()).unwrap();
    let b1: serde_json::Value = serde_json::from_slice(&std::fs::read(&bp).unwrap()).unwrap();

    // simulate drift (Windows Update / user changed the threshold back)
    reg.write_value(Hive::System, "ControlSet002\\Control", "SvcHostSplitThresholdInKB", &RegValue::Dword(3670016)).unwrap();
    let v = verify(&c, &sel, &reg, &bp).unwrap();
    assert!(!v.ok);
    assert!(v.mismatches.iter().any(|m| m.module == "svchost_split_threshold"));

    // re-apply repairs drift, adds no baseline entries and does not overwrite originals
    let r2 = apply(&c, &sel, &mut reg, &bp, ApplyOptions::default()).unwrap();
    assert!(r2.errors.is_empty(), "{:?}", r2.errors);
    assert_eq!(r2.baseline_entries_added, 0);
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Control", "SvcHostSplitThresholdInKB"), Some(67108864));
    let b2: serde_json::Value = serde_json::from_slice(&std::fs::read(&bp).unwrap()).unwrap();
    assert_eq!(b1["createdAtUnix"], b2["createdAtUnix"]);
    assert_eq!(b1["services"], b2["services"]);
    assert_eq!(b1["registry"], b2["registry"]);
    let v = verify(&c, &sel, &reg, &bp).unwrap();
    assert!(v.ok, "verify mismatches: {:?}", v.mismatches);
}

#[test]
fn threshold_module_can_be_disabled_and_keeps_baseline() {
    let c = catalog();
    let mut sel = c.selection_from_profile("ultra_light").unwrap();
    sel.enabled.retain(|id| id != "svchost_split_threshold");
    sel.validate(&c).unwrap();
    let mut reg = fixture();
    let dir = temp_dir("no-threshold");
    let bp = dir.join("baseline-offline.json");
    let report = apply(&c, &sel, &mut reg, &bp, ApplyOptions::default()).unwrap();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Control", "SvcHostSplitThresholdInKB"), Some(3670016));
    let v = verify(&c, &sel, &reg, &bp).unwrap();
    assert!(v.ok, "verify mismatches: {:?}", v.mismatches);
}

#[test]
fn gaming_profile_keeps_audio_and_drops_app_user_trim_in_phase0() {
    let c = catalog();
    let sel = c.selection_from_profile("gaming").unwrap();
    let mut reg = fixture();
    let dir = temp_dir("gaming");
    let bp = dir.join("baseline-offline.json");
    let report = apply(&c, &sel, &mut reg, &bp, ApplyOptions::default()).unwrap();
    assert!(report.errors.is_empty(), "{:?}", report.errors);
    // app_user_services disabled -> optimization reverted -> baseline starts (3)
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Services\\UnistoreSvc_4e87f", "Start"), Some(3));
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Services\\OneSyncSvc_4e87f", "Start"), Some(3));
    // background_services enabled -> 4
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Services\\CDPSvc", "Start"), Some(4));
    // audio kept -> baseline restore (3)
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Services\\Audiosrv", "Start"), Some(3));
    // WSearch still disabled by default
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Services\\WSearch", "Start"), Some(4));
    // shell module is postsetup, no WinRust ops in offline phase
    assert!(report.ops.iter().all(|o| !o.contains("winrust_install")));
    let v = verify(&c, &sel, &reg, &bp).unwrap();
    assert!(v.ok, "verify mismatches: {:?}", v.mismatches);
}

#[test]
fn dry_run_does_not_modify_registry_or_write_baseline() {
    let c = catalog();
    let sel = c.selection_from_profile("ultra_light").unwrap();
    let mut reg = fixture();
    let dir = temp_dir("dry");
    let bp = dir.join("baseline-offline.json");
    let report = apply(&c, &sel, &mut reg, &bp, ApplyOptions { dry_run: true }).unwrap();
    assert!(report.dry_run);
    assert!(!report.ops.is_empty());
    assert!(report.errors.is_empty());
    assert!(!bp.exists());
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Control", "SvcHostSplitThresholdInKB"), Some(3670016));
    assert_eq!(dword(&reg, Hive::System, "ControlSet002\\Services\\WinDefend", "Start"), Some(2));
    assert_eq!(reg.read_value(Hive::Software, "Policies\\Microsoft\\Windows Defender", "DisableAntiSpyware").unwrap(), None);
}

#[test]
fn fixture_roundtrip_and_case_insensitive_access() {
    let mut reg = fixture();
    assert_eq!(dword(&reg, Hive::System, "controlset002\\control", "svchostsplitthresholdinkb"), Some(3670016));
    let subs = reg.subkey_names(Hive::System, "ControlSet002\\Services").unwrap();
    assert!(subs.iter().any(|s| s == "WpnUserService_4e87f"));
    assert!(subs.iter().any(|s| s == "WinDefend"));
    let dir = temp_dir("roundtrip");
    let out = dir.join("out.json");
    reg.write_fixture_file(&out).unwrap();
    let reg2 = MemoryRegistry::from_fixture_file(&out).unwrap();
    assert_eq!(dword(&reg2, Hive::System, "ControlSet002\\Control", "SvcHostSplitThresholdInKB"), Some(3670016));
    reg.write_value(Hive::Software, "New\\Key", "Sz", &RegValue::Sz("x".into())).unwrap();
    assert_eq!(reg.read_value(Hive::Software, "new\\key", "sz").unwrap(), Some(RegValue::Sz("x".into())));
}

#[test]
fn resolve_selection_from_keep_flags() {
    let c = catalog();
    let keep = vec!["store".to_string(), "xbox".to_string(), "audio".to_string()];
    let sel = c.resolve_selection("winrust_only", &keep, true, None).unwrap();
    for id in ["store", "gaming_services", "gameinput", "xbox", "audio", "shell_winrust_only", "svchost_split_threshold", "background_services"] {
        assert!(sel.enabled.contains(&id.to_string()), "missing {id}: {:?}", sel.enabled);
    }
    assert!(!sel.enabled.contains(&"app_user_services".to_string()));
    let none = c.resolve_selection("stock_explorer", &[], false, None).unwrap();
    assert_eq!(none.enabled, vec!["shell_stock_explorer".to_string()]);
    let winrust_none = c.resolve_selection("winrust_only", &[], false, None).unwrap();
    assert_eq!(winrust_none.enabled, vec!["shell_winrust_only".to_string()]);
}

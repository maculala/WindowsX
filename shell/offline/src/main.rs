// Core X offline CLI (WinPE). No PowerShell, no .NET: native Rust + Win32 registry APIs.
//   corex-offline validate --catalog <components.json> [--selection <selection.json>] [--profile <id>]
//   corex-offline resolve-profile --catalog <components.json> --profile <id> [--out <selection.json>]
//   corex-offline build-selection --catalog <components.json> [--profile <id>] [--shell <id>] [--keep a,b,c] [--no-defaults] --out <selection.json>
//   corex-offline apply --catalog <components.json> (--selection <file> | --profile <id>) --baseline <file>
//                        [--system-hive <file> --software-hive <file> | --registry-fixture <in.json> [--registry-fixture-out <out.json>]]
//                        [--dry-run] [--report <file>]
//   corex-offline verify --catalog <components.json> (--selection <file> | --profile <id>) --baseline <file> (same registry args)
use corex_offline::engine::{self, ApplyOptions};
use corex_offline::model::{Catalog, Selection};
use corex_offline::registry::{MemoryRegistry, RegistryBackend};
use corex_offline::util::{read_json_file, write_atomic, write_json_atomic};
use std::path::{Path, PathBuf};
use std::process::exit;

const VERSION: &str = env!("CARGO_PKG_VERSION");

fn usage() -> String {
    format!(
        "corex-offline {VERSION}\n\
         commands:\n\
         \x20 validate        --catalog <components.json> [--selection <file>] [--profile <id>]\n\
         \x20 resolve-profile --catalog <components.json> --profile <id> [--out <selection.json>]\n\
         \x20 build-selection --catalog <components.json> [--profile <id>] [--shell <id>] [--keep a,b,c] [--no-defaults] --out <selection.json>\n\
         \x20 apply           --catalog <components.json> (--selection <file> | --profile <id>) --baseline <file>\n\
         \x20                 [--system-hive <file> --software-hive <file> | --registry-fixture <in.json> [--registry-fixture-out <out.json>]]\n\
         \x20                 [--dry-run] [--report <file>]\n\
         \x20 verify          --catalog <components.json> (--selection <file> | --profile <id>) --baseline <file> (same registry args)\n\
         options:\n\
         \x20 --dry-run       plan only, do not write baseline or registry\n\
         \x20 --version       print version\n"
    )
}

fn parse_args(args: &[String]) -> Result<Vec<(String, Option<String>)>, String> {
    let mut out = Vec::new();
    let mut i = 0usize;
    while i < args.len() {
        let a = &args[i];
        let key = match a.strip_prefix("--") {
            Some(k) if !k.is_empty() => k.to_string(),
            _ => return Err(format!("unexpected argument: {a}")),
        };
        let flag = matches!(key.as_str(), "dry-run" | "help" | "no-defaults");
        if flag {
            out.push((key, None));
            i += 1;
        } else {
            if i + 1 >= args.len() {
                return Err(format!("missing value for --{key}"));
            }
            out.push((key, Some(args[i + 1].clone())));
            i += 2;
        }
    }
    Ok(out)
}

fn get(args: &[(String, Option<String>)], key: &str) -> Option<String> {
    args.iter().find(|(k, _)| k == key).and_then(|(_, v)| v.clone())
}

fn has(args: &[(String, Option<String>)], key: &str) -> bool {
    args.iter().any(|(k, _)| k == key)
}

fn load_catalog(path: &str) -> Result<Catalog, String> {
    let catalog: Catalog = read_json_file(Path::new(path))?;
    catalog.validate().map_err(|e| format!("catalog validation failed:\n  - {}", e.join("\n  - ")))?;
    Ok(catalog)
}

fn load_selection(catalog: &Catalog, args: &[(String, Option<String>)]) -> Result<Selection, String> {
    if let Some(path) = get(args, "selection") {
        let sel: Selection = read_json_file(Path::new(&path))?;
        sel.validate(catalog)
            .map_err(|e| format!("selection validation failed:\n  - {}", e.join("\n  - ")))?;
        Ok(sel)
    } else if let Some(profile) = get(args, "profile") {
        catalog.selection_from_profile(&profile)
    } else {
        Err("either --selection <file> or --profile <id> is required".to_string())
    }
}

fn cmd_validate(args: &[String]) -> i32 {
    let parsed = match parse_args(args) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("{e}");
            return 2;
        }
    };
    let catalog_path = match get(&parsed, "catalog") {
        Some(p) => p,
        None => {
            eprintln!("--catalog is required");
            return 2;
        }
    };
    let catalog = match load_catalog(&catalog_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let mut tier_counts = [0usize; 5];
    for m in &catalog.modules {
        if (1..=4).contains(&m.tier) {
            tier_counts[m.tier as usize] += 1;
        }
    }
    let measured = catalog
        .modules
        .iter()
        .filter(|m| m.ram_cost_mb.source == "m0-single")
        .count();
    let templates_with_suffix = catalog.per_user_service_templates.iter().filter(|t| t.contains('_')).count();
    println!(
        "catalog ok: schema={} version={} modules={} tiers=[{}, {}, {}, {}] profiles={} shellModes={} perUserTemplates={} (with '_' : {}) ramCostM0={}",
        catalog.schema,
        catalog.catalog_version,
        catalog.modules.len(),
        tier_counts[1],
        tier_counts[2],
        tier_counts[3],
        tier_counts[4],
        catalog.profiles.len(),
        catalog.shell_modes.options.len(),
        catalog.per_user_service_templates.len(),
        templates_with_suffix,
        measured
    );
    if let Some(path) = get(&parsed, "selection") {
        match read_json_file::<Selection>(Path::new(&path)) {
            Ok(sel) => match sel.validate(&catalog) {
                Ok(()) => println!("selection ok: {} enabled modules, shellMode={}", sel.enabled.len(), sel.shell_mode.clone().unwrap_or_default()),
                Err(e) => {
                    eprintln!("selection validation failed:\n  - {}", e.join("\n  - "));
                    return 1;
                }
            },
            Err(e) => {
                eprintln!("{e}");
                return 1;
            }
        }
    }
    if let Some(profile) = get(&parsed, "profile") {
        match catalog.selection_from_profile(&profile) {
            Ok(sel) => println!("profile {profile} ok: {} enabled modules, shellMode={}", sel.enabled.len(), sel.shell_mode.clone().unwrap_or_default()),
            Err(e) => {
                eprintln!("profile {profile} failed: {e}");
                return 1;
            }
        }
    }
    0
}

fn cmd_resolve(args: &[String]) -> i32 {
    let parsed = match parse_args(args) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("{e}");
            return 2;
        }
    };
    let catalog_path = match get(&parsed, "catalog") {
        Some(p) => p,
        None => {
            eprintln!("--catalog is required");
            return 2;
        }
    };
    let profile = match get(&parsed, "profile") {
        Some(p) => p,
        None => {
            eprintln!("--profile is required");
            return 2;
        }
    };
    let catalog = match load_catalog(&catalog_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let selection = match catalog.selection_from_profile(&profile) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("profile {profile} failed: {e}");
            return 1;
        }
    };
    if let Some(out) = get(&parsed, "out") {
        if let Err(e) = write_json_atomic(Path::new(&out), &selection) {
            eprintln!("{e}");
            return 1;
        }
        println!("selection written: {} ({} enabled modules)", out, selection.enabled.len());
    } else {
        println!("{}", serde_json::to_string_pretty(&selection).unwrap_or_default());
    }
    0
}

fn cmd_build_selection(args: &[String]) -> i32 {
    let parsed = match parse_args(args) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("{e}");
            return 2;
        }
    };
    let catalog_path = match get(&parsed, "catalog") {
        Some(p) => p,
        None => {
            eprintln!("--catalog is required");
            return 2;
        }
    };
    let catalog = match load_catalog(&catalog_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let profile = get(&parsed, "profile");
    let shell = match get(&parsed, "shell") {
        Some(s) => s,
        None => match profile.as_deref().and_then(|p| catalog.profile(p)) {
            Some(p) => p.shell_mode.clone(),
            None => catalog.shell_modes.default.clone(),
        },
    };
    let mut keep: Vec<String> = Vec::new();
    if let Some(p) = profile.as_deref().and_then(|p| catalog.profile(p)) {
        keep.extend(p.keep.iter().cloned());
    }
    if let Some(list) = get(&parsed, "keep") {
        for item in list.split(',') {
            let t = item.trim();
            if !t.is_empty() && !keep.iter().any(|k| k == t) {
                keep.push(t.to_string());
            }
        }
    }
    let include_defaults = !has(&parsed, "no-defaults");
    let selection = match catalog.resolve_selection(&shell, &keep, include_defaults, profile) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("build-selection failed: {e}");
            return 1;
        }
    };
    if let Some(out) = get(&parsed, "out") {
        if let Err(e) = write_json_atomic(Path::new(&out), &selection) {
            eprintln!("{e}");
            return 1;
        }
        println!(
            "selection written: {} ({} enabled modules, shellMode={})",
            out,
            selection.enabled.len(),
            selection.shell_mode.clone().unwrap_or_default()
        );
    } else {
        println!("{}", serde_json::to_string_pretty(&selection).unwrap_or_default());
    }
    0
}

enum Backend {
    Fixture(MemoryRegistry),
    #[cfg(windows)]
    Hives(corex_offline::winreg::WinHiveRegistry),
}

impl Backend {
    fn as_backend(&mut self) -> &mut dyn RegistryBackend {
        match self {
            Backend::Fixture(m) => m,
            #[cfg(windows)]
            Backend::Hives(h) => h,
        }
    }
}

struct RegistrySource {
    backend: Backend,
    fixture_write: Option<PathBuf>,
}

fn open_registry(parsed: &[(String, Option<String>)]) -> Result<RegistrySource, String> {
    if let Some(fixture) = get(parsed, "registry-fixture") {
        let reg = MemoryRegistry::from_fixture_file(Path::new(&fixture))?;
        let out = get(parsed, "registry-fixture-out").unwrap_or(fixture);
        return Ok(RegistrySource {
            backend: Backend::Fixture(reg),
            fixture_write: Some(PathBuf::from(out)),
        });
    }
    if let (Some(sys), Some(sw)) = (get(parsed, "system-hive"), get(parsed, "software-hive")) {
        #[cfg(windows)]
        {
            let h = corex_offline::winreg::WinHiveRegistry::mount(Path::new(&sys), Path::new(&sw))?;
            Ok(RegistrySource {
                backend: Backend::Hives(h),
                fixture_write: None,
            })
        }
        #[cfg(not(windows))]
        {
            let _ = (sys, sw);
            Err("hive mounting is only supported on Windows; use --registry-fixture on this host".to_string())
        }
    } else {
        Err("specify --registry-fixture <json> or --system-hive <file> --software-hive <file>".to_string())
    }
}

fn cmd_apply(args: &[String]) -> i32 {
    let parsed = match parse_args(args) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("{e}");
            return 2;
        }
    };
    let catalog_path = match get(&parsed, "catalog") {
        Some(p) => p,
        None => {
            eprintln!("--catalog is required");
            return 2;
        }
    };
    let baseline_path = match get(&parsed, "baseline") {
        Some(p) => p,
        None => {
            eprintln!("--baseline is required");
            return 2;
        }
    };
    let catalog = match load_catalog(&catalog_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let selection = match load_selection(&catalog, &parsed) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let mut source = match open_registry(&parsed) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let dry_run = has(&parsed, "dry-run");
    let report = match engine::apply(
        &catalog,
        &selection,
        source.backend.as_backend(),
        Path::new(&baseline_path),
        ApplyOptions { dry_run },
    ) {
        Ok(r) => r,
        Err(e) => {
            eprintln!("apply failed: {e}");
            return 1;
        }
    };
    if !dry_run {
        if let Some(out) = &source.fixture_write {
            if let Backend::Fixture(reg) = &source.backend {
                if let Err(e) = reg.write_fixture_file(out) {
                    eprintln!("cannot write fixture output {}: {e}", out.display());
                    return 1;
                }
            }
        }
    }
    let json = serde_json::to_string_pretty(&report).unwrap_or_default();
    println!("{json}");
    if let Some(path) = get(&parsed, "report") {
        if let Err(e) = write_atomic(Path::new(&path), format!("{json}\n").as_bytes()) {
            eprintln!("{e}");
            return 1;
        }
    }
    if report.errors.is_empty() {
        0
    } else {
        1
    }
}

fn cmd_verify(args: &[String]) -> i32 {
    let parsed = match parse_args(args) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("{e}");
            return 2;
        }
    };
    let catalog_path = match get(&parsed, "catalog") {
        Some(p) => p,
        None => {
            eprintln!("--catalog is required");
            return 2;
        }
    };
    let baseline_path = match get(&parsed, "baseline") {
        Some(p) => p,
        None => {
            eprintln!("--baseline is required");
            return 2;
        }
    };
    let catalog = match load_catalog(&catalog_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let selection = match load_selection(&catalog, &parsed) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let source = match open_registry(&parsed) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let reg: &dyn RegistryBackend = match &source.backend {
        Backend::Fixture(m) => m,
        #[cfg(windows)]
        Backend::Hives(h) => h,
    };
    let report = match engine::verify(&catalog, &selection, reg, Path::new(&baseline_path)) {
        Ok(r) => r,
        Err(e) => {
            eprintln!("verify failed: {e}");
            return 1;
        }
    };
    let json = serde_json::to_string_pretty(&report).unwrap_or_default();
    println!("{json}");
    if report.ok {
        0
    } else {
        1
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        eprintln!("{}", usage());
        exit(2);
    }
    if args[0] == "--version" || args[0] == "-V" {
        println!("corex-offline {VERSION}");
        return;
    }
    if args[0] == "--help" || args[0] == "-h" {
        println!("{}", usage());
        return;
    }
    let code = match args[0].as_str() {
        "validate" => cmd_validate(&args[1..]),
        "resolve-profile" => cmd_resolve(&args[1..]),
        "build-selection" => cmd_build_selection(&args[1..]),
        "apply" => cmd_apply(&args[1..]),
        "verify" => cmd_verify(&args[1..]),
        other => {
            eprintln!("unknown command: {other}\n{}", usage());
            2
        }
    };
    exit(code);
}

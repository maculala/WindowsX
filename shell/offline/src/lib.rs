//! Core X offline CLI library: catalog model, offline registry abstraction,
//! baseline snapshot and Phase 0 application. No PowerShell/.NET dependency.

pub mod engine;
pub mod model;
pub mod registry;
pub mod util;
#[cfg(windows)]
pub mod winreg;

pub use engine::{
    apply, detect_module, resolve_control_set, verify, ApplyOptions, ApplyReport, Baseline,
    BaselineRegistryValue, BaselineService, VerifyReport,
};
pub use model::{
    Catalog, Condition, Hive, Module, Op, Phase, Profile, RamCost, RegType, RegValue, Selection,
    ShellModes, ShellOption, State,
};

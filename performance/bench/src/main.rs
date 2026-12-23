//! cx-bench: Core X benchmark suite.
//!
//! Collects counter snapshots from the active backend (the NT backend on
//! Windows) and computes frame-time statistics from externally captured logs.
//! It never fabricates values: counters that the backend does not expose are
//! written as `{"available": false, "error": ...}`.

#![forbid(unsafe_code)]

#[cfg(windows)]
mod bench;
#[cfg(windows)]
mod budget;
#[cfg(windows)]
mod frames;
#[cfg(windows)]
mod json;
#[cfg(windows)]
mod inventory;

#[cfg(windows)]
fn main() -> std::process::ExitCode {
    bench::cli(std::env::args().skip(1).collect())
}

#[cfg(not(windows))]
fn main() -> std::process::ExitCode {
    eprintln!("cx-bench needs the Windows NT backend; no backend is available on this target");
    std::process::ExitCode::from(2)
}

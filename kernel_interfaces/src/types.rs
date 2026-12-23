//! Platform-neutral value types returned by contracts.
//!
//! Units are explicit in every field name (`_bytes`, `_ms`, `_100ns`).

/// Contract semantic version. Bumped on any breaking change of a trait, type layout
/// visible to callers, or capability identifier; minor bumps add new contracts.
pub const CONTRACT_VERSION: ApiVersion = ApiVersion { major: 0, minor: 4 };

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct ApiVersion {
    pub major: u16,
    pub minor: u16,
}

impl core::fmt::Display for ApiVersion {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        write!(f, "{}.{}", self.major, self.minor)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PriorityClass {
    Idle,
    BelowNormal,
    Normal,
    AboveNormal,
    High,
    Realtime,
}

#[derive(Debug, Clone)]
pub struct ProcessInfo {
    pub pid: u32,
    pub parent_pid: Option<u32>,
    pub name: String,
    /// Resident set size at query time.
    pub working_set_bytes: u64,
    /// Private committed bytes attributable to the process.
    pub private_bytes: u64,
    pub thread_count: u32,
    /// Win32 base priority class value (e.g. 8 = Normal). NT-specific scale.
    pub base_priority: i32,
    /// True when the backend could not open the process for memory queries.
    pub restricted: bool,
}

#[derive(Debug, Clone)]
pub struct ThreadInfo {
    pub tid: u32,
    pub owner_pid: u32,
    pub base_priority: i32,
}

#[derive(Debug, Clone, Copy)]
pub struct ProcessMemory {
    pub working_set_bytes: u64,
    pub private_bytes: u64,
}

#[derive(Debug, Clone, Copy)]
pub struct MemoryStatus {
    pub total_bytes: u64,
    pub available_bytes: u64,
    pub commit_limit_bytes: u64,
    pub commit_used_bytes: u64,
    /// System cache / standby contribution, when the backend exposes it.
    pub cached_bytes: u64,
    /// OS page size, from which cached_bytes was derived (kept explicit for auditing).
    pub page_size_bytes: u64,
}

/// Cumulative CPU times, 100 ns units (NT FILETIME scale).
#[derive(Debug, Clone, Copy, Default)]
pub struct CpuTimes {
    pub idle_100ns: u64,
    pub kernel_100ns: u64,
    pub user_100ns: u64,
}

impl CpuTimes {
    pub fn total_100ns(&self) -> u64 {
        self.kernel_100ns.saturating_add(self.user_100ns)
    }
}

#[derive(Debug, Clone)]
pub struct VolumeInfo {
    /// Mount root as exposed by the backend (e.g. `C:\` on NT).
    pub root: String,
    pub total_bytes: u64,
    pub free_bytes: u64,
}

#[derive(Debug, Clone, Copy)]
pub struct PowerStatus {
    pub ac_online: bool,
    pub battery_present: bool,
    /// `None` when the platform does not report a percentage.
    pub battery_percent: Option<u8>,
    pub charging: Option<bool>,
}

#[derive(Debug, Clone)]
pub struct HardwareProfile {
    pub logical_cpus: u32,
    pub page_size_bytes: u32,
    pub allocation_granularity_bytes: u32,
    /// Free-form architecture label: `x86_64`, `aarch64`, `unknown`.
    pub architecture: &'static str,
    pub machine_name: String,
}

/// GPU counters as reported by the backend.
///
/// `utilization_percent` is the busiest graphics engine (`0..=100`), matching how
/// Windows Task Manager reports GPU utilisation. Memory figures are aggregated
/// across adapters; fields the driver does not expose stay `None` rather than zero.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct GpuStatus {
    pub utilization_percent: f32,
    /// Dedicated video memory currently in use, in bytes.
    pub dedicated_used_bytes: Option<u64>,
    /// Dedicated video memory budget, when the driver exposes it.
    pub dedicated_limit_bytes: Option<u64>,
    /// Shared system memory currently used by GPU adapters, in bytes.
    pub shared_used_bytes: Option<u64>,
}

/// Physical disk throughput and service time.
///
/// Rates are averaged over the interval between the backend's last two samples;
/// a backend that cannot form a rate returns an error instead of zero.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct StorageStatus {
    pub read_bytes_per_sec: f64,
    pub write_bytes_per_sec: f64,
    /// Average service time in seconds, when the backend exposes it.
    pub avg_read_seconds: Option<f64>,
    pub avg_write_seconds: Option<f64>,
    pub queue_length: Option<f64>,
}

/// Deferred-procedure-call and interrupt overhead.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct LatencyStatus {
    /// Percentage of wall time spent in deferred procedure calls.
    pub dpc_percent: f32,
    /// Percentage of wall time spent servicing hardware interrupts.
    pub interrupt_percent: f32,
    /// DPCs per second, when the backend exposes the rate counter.
    pub dpc_rate_per_sec: Option<f64>,
}

#[derive(Debug, Clone)]
pub struct DeviceInfo {
    pub id: String,
    pub name: String,
    pub category: &'static str,
}

#[derive(Debug, Clone)]
pub struct UserIdentity {
    pub name: String,
    pub elevated: bool,
}

#[derive(Debug, Clone)]
pub struct NetworkInterfaceInfo {
    pub name: String,
    pub mac: String,
    pub up: bool,
}

#[derive(Debug, Clone)]
pub struct ServiceInfo {
    pub name: String,
    pub display_name: String,
    pub running: bool,
    /// None for stopped services or services without a visible process.
    pub pid: Option<u32>,
}

#[derive(Debug, Clone, Copy)]
pub struct BackendInfo {
    pub name: &'static str,
    pub contract: ApiVersion,
    pub capabilities: crate::capability::CapabilitySet,
}

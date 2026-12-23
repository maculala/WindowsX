//! # cx-contracts
//!
//! Platform-neutral contracts between the Core X user layer and a system backend.
//!
//! Two backends are planned:
//! - `cx-nt-backend` (current): Windows NT/Win32 implementation, maximum compatibility.
//! - `cx-native` (future): Core X Kernel, Rust `no_std`.
//!
//! ## Rules
//! 1. No backend type, handle or NT constant appears in this crate.
//! 2. A default trait method returns [`CxError::NotSupported`] with the matching
//!    capability. Backends override only what they truly implement, and must advertise
//!    exactly the overridden capabilities in [`types::BackendInfo::capabilities`].
//! 3. Callers must probe capabilities before relying on a subsystem.

#![deny(unsafe_code)]

pub mod capability;
pub mod error;
pub mod types;

pub use capability::{Capability, CapabilitySet};
pub use error::{CxError, CxResult};
pub use types::*;

/// Process lifecycle and inspection.
pub trait ProcessManager {
    fn list_processes(&self) -> CxResult<Vec<ProcessInfo>> {
        Err(CxError::NotSupported(Capability::ProcessList))
    }

    fn process_info(&self, _pid: u32) -> CxResult<ProcessInfo> {
        Err(CxError::NotSupported(Capability::ProcessList))
    }

    fn set_priority(&self, _pid: u32, _class: PriorityClass) -> CxResult<()> {
        Err(CxError::NotSupported(Capability::ProcessPriority))
    }

    /// Affinity mask is a bit set; bit i = logical CPU i.
    fn set_affinity(&self, _pid: u32, _mask: u64) -> CxResult<()> {
        Err(CxError::NotSupported(Capability::ProcessAffinity))
    }
}

/// Thread inspection and control.
pub trait ThreadManager {
    fn list_threads(&self, _pid: u32) -> CxResult<Vec<ThreadInfo>> {
        Err(CxError::NotSupported(Capability::ThreadList))
    }
}

/// System and per-process memory accounting.
pub trait MemoryManager {
    fn memory_status(&self) -> CxResult<MemoryStatus> {
        Err(CxError::NotSupported(Capability::MemorySystemStatus))
    }

    fn process_memory(&self, _pid: u32) -> CxResult<ProcessMemory> {
        Err(CxError::NotSupported(Capability::MemoryProcessWorkingSet))
    }
}

/// CPU scheduling observation and control.
pub trait Scheduler {
    fn cpu_times(&self) -> CxResult<CpuTimes> {
        Err(CxError::NotSupported(Capability::SchedulerCpuTimes))
    }
}

/// Filesystem namespace and capacity.
pub trait FileSystem {
    fn volumes(&self) -> CxResult<Vec<VolumeInfo>> {
        Err(CxError::NotSupported(Capability::FileSystemVolumes))
    }
}

/// Power source and battery state.
pub trait PowerManagement {
    fn power_status(&self) -> CxResult<PowerStatus> {
        Err(CxError::NotSupported(Capability::PowerStatus))
    }
}

/// Static hardware description.
pub trait HardwareInfoProvider {
    fn hardware(&self) -> CxResult<HardwareProfile> {
        Err(CxError::NotSupported(Capability::HardwareInfo))
    }
}

/// A unidirectional blocking byte stream. Ownership closes the ends on drop.
/// A writer may be passed as a child's stdout. No globally named endpoints.
pub trait Ipc {
    fn pipe(&self) -> CxResult<(std::io::PipeReader, std::io::PipeWriter)> {
        Err(CxError::NotSupported(Capability::Ipc))
    }
}

/// Positioned file I/O. Short reads (including EOF) are normal.
/// Writes require a new path and never replace an existing file.
pub trait IoManager {
    fn read_at(&self, _path: &std::path::Path, _buf: &mut [u8], _offset: u64) -> CxResult<usize> {
        Err(CxError::NotSupported(Capability::Io))
    }

    fn create_file(&self, _path: &std::path::Path, _bytes: &[u8]) -> CxResult<()> {
        Err(CxError::NotSupported(Capability::Io))
    }
}

/// Currently present device instances, not historical driver packages.
pub trait DeviceManager {
    fn list_devices(&self) -> CxResult<Vec<DeviceInfo>> {
        Err(CxError::NotSupported(Capability::DeviceEnumeration))
    }
}

/// Identity and privilege information.
pub trait SecurityManager {
    fn current_identity(&self) -> CxResult<UserIdentity> {
        Err(CxError::NotSupported(Capability::SecurityIdentity))
    }
}

/// Network interface state.
pub trait Networking {
    fn interfaces(&self) -> CxResult<Vec<NetworkInterfaceInfo>> {
        Err(CxError::NotSupported(Capability::NetworkInterfaces))
    }
}

/// Enumeration and control of services visible to this account.
///
/// `list_services` is read-only and needs `ServiceList`; start/stop/restart need
/// `ServiceControl` and may return `AccessDenied` without the required rights.
pub trait SystemServices {
    fn list_services(&self) -> CxResult<Vec<ServiceInfo>> {
        Err(CxError::NotSupported(Capability::ServiceList))
    }

    fn start_service(&self, _name: &str) -> CxResult<()> {
        Err(CxError::NotSupported(Capability::ServiceControl))
    }

    fn stop_service(&self, _name: &str) -> CxResult<()> {
        Err(CxError::NotSupported(Capability::ServiceControl))
    }

    fn restart_service(&self, _name: &str) -> CxResult<()> {
        Err(CxError::NotSupported(Capability::ServiceControl))
    }
}

/// Performance counters that require kernel or GPU driver cooperation.
///
/// Every method is backed by a real counter or returns [`CxError::NotSupported`].
/// Rate counters need two collections; a backend that cannot form a rate yet must
/// return an error, never a fabricated zero.
pub trait PerformanceCounters {
    fn gpu_utilization_percent(&self) -> CxResult<f32> {
        Err(CxError::NotSupported(Capability::GpuCounters))
    }

    fn gpu_status(&self) -> CxResult<GpuStatus> {
        Err(CxError::NotSupported(Capability::GpuCounters))
    }

    fn storage_status(&self) -> CxResult<StorageStatus> {
        Err(CxError::NotSupported(Capability::StorageCounters))
    }

    fn latency_status(&self) -> CxResult<LatencyStatus> {
        Err(CxError::NotSupported(Capability::LatencyCounters))
    }

    /// Percentage of wall time spent in deferred procedure calls.
    fn dpc_percent(&self) -> CxResult<f32> {
        Err(CxError::NotSupported(Capability::LatencyCounters))
    }
}

/// Aggregate backend handle passed to the user layer.
///
/// The user layer only ever sees `&dyn` trait objects; it never knows which backend runs.
pub struct SystemBackend {
    pub info: BackendInfo,
    pub processes: &'static dyn ProcessManager,
    pub threads: &'static dyn ThreadManager,
    pub memory: &'static dyn MemoryManager,
    pub scheduler: &'static dyn Scheduler,
    pub filesystem: &'static dyn FileSystem,
    pub power: &'static dyn PowerManagement,
    pub hardware: &'static dyn HardwareInfoProvider,
    pub ipc: &'static dyn Ipc,
    pub io: &'static dyn IoManager,
    pub devices: &'static dyn DeviceManager,
    pub security: &'static dyn SecurityManager,
    pub networking: &'static dyn Networking,
    pub services: &'static dyn SystemServices,
    pub counters: &'static dyn PerformanceCounters,
}

impl SystemBackend {
    pub fn supports(&self, capability: Capability) -> bool {
        self.info.capabilities.contains(capability)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct EmptyBackend;

    impl ProcessManager for EmptyBackend {}
    impl ThreadManager for EmptyBackend {}
    impl MemoryManager for EmptyBackend {}
    impl Scheduler for EmptyBackend {}
    impl FileSystem for EmptyBackend {}
    impl PowerManagement for EmptyBackend {}
    impl HardwareInfoProvider for EmptyBackend {}
    impl Ipc for EmptyBackend {}
    impl IoManager for EmptyBackend {}
    impl DeviceManager for EmptyBackend {}
    impl SecurityManager for EmptyBackend {}
    impl Networking for EmptyBackend {}
    impl SystemServices for EmptyBackend {}
    impl PerformanceCounters for EmptyBackend {}

    #[test]
    fn defaults_are_explicitly_not_supported() {
        let b = EmptyBackend;
        assert_eq!(
            b.memory_status().unwrap_err(),
            CxError::NotSupported(Capability::MemorySystemStatus)
        );
        assert_eq!(
            b.list_services().unwrap_err(),
            CxError::NotSupported(Capability::ServiceList)
        );
        assert_eq!(
            b.gpu_utilization_percent().unwrap_err(),
            CxError::NotSupported(Capability::GpuCounters)
        );
        assert_eq!(
            b.gpu_status().unwrap_err(),
            CxError::NotSupported(Capability::GpuCounters)
        );
        assert_eq!(
            b.storage_status().unwrap_err(),
            CxError::NotSupported(Capability::StorageCounters)
        );
        assert_eq!(
            b.latency_status().unwrap_err(),
            CxError::NotSupported(Capability::LatencyCounters)
        );
    }

    #[test]
    fn contract_version_is_stable() {
        assert_eq!(CONTRACT_VERSION.major, 0);
        assert_eq!(CONTRACT_VERSION.minor, 4);
        assert_eq!(CONTRACT_VERSION.to_string(), "0.4");
    }
}

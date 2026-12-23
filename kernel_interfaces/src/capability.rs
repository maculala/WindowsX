//! Capability model.
//!
//! A backend is never assumed to implement everything. Every operation that a backend
//! cannot provide must be excluded from its [`CapabilitySet`] and must return
//! [`crate::CxError::NotSupported`]. This is enforced by tests, not by convention.

use core::fmt;

/// Stable identifiers for optional backend capabilities.
///
/// Adding a variant is a compatible change (new bit). Removing or renumbering one is a
/// breaking contract change and requires a `CONTRACT_VERSION` bump.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum Capability {
    ProcessList = 0,
    ProcessPriority = 1,
    ProcessAffinity = 2,
    ThreadList = 3,
    MemorySystemStatus = 4,
    MemoryProcessWorkingSet = 5,
    SchedulerCpuTimes = 6,
    FileSystemVolumes = 7,
    PowerStatus = 8,
    HardwareInfo = 9,
    Ipc = 10,
    Io = 11,
    DeviceEnumeration = 12,
    SecurityIdentity = 13,
    NetworkInterfaces = 14,
    ServiceControl = 15,
    GpuCounters = 16,
    StorageCounters = 17,
    LatencyCounters = 18,
    ServiceList = 19,
}

impl Capability {
    /// Every capability known to this contract version, in bit order.
    pub const ALL: [Capability; 20] = [
        Capability::ProcessList,
        Capability::ProcessPriority,
        Capability::ProcessAffinity,
        Capability::ThreadList,
        Capability::MemorySystemStatus,
        Capability::MemoryProcessWorkingSet,
        Capability::SchedulerCpuTimes,
        Capability::FileSystemVolumes,
        Capability::PowerStatus,
        Capability::HardwareInfo,
        Capability::Ipc,
        Capability::Io,
        Capability::DeviceEnumeration,
        Capability::SecurityIdentity,
        Capability::NetworkInterfaces,
        Capability::ServiceControl,
        Capability::GpuCounters,
        Capability::StorageCounters,
        Capability::LatencyCounters,
        Capability::ServiceList,
    ];

    pub const fn bit(self) -> u64 {
        1u64 << (self as u8)
    }

    pub const fn as_str(self) -> &'static str {
        match self {
            Capability::ProcessList => "process.list",
            Capability::ProcessPriority => "process.priority",
            Capability::ProcessAffinity => "process.affinity",
            Capability::ThreadList => "thread.list",
            Capability::MemorySystemStatus => "memory.system_status",
            Capability::MemoryProcessWorkingSet => "memory.process_working_set",
            Capability::SchedulerCpuTimes => "scheduler.cpu_times",
            Capability::FileSystemVolumes => "fs.volumes",
            Capability::PowerStatus => "power.status",
            Capability::HardwareInfo => "hardware.info",
            Capability::Ipc => "ipc",
            Capability::Io => "io",
            Capability::DeviceEnumeration => "device.enumeration",
            Capability::SecurityIdentity => "security.identity",
            Capability::NetworkInterfaces => "network.interfaces",
            Capability::ServiceControl => "service.control",
            Capability::GpuCounters => "gpu.counters",
            Capability::StorageCounters => "storage.counters",
            Capability::ServiceList => "service.list",
            Capability::LatencyCounters => "latency.counters",
        }
    }
}

impl fmt::Display for Capability {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// Bitset of advertised capabilities.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct CapabilitySet(u64);

impl CapabilitySet {
    pub const fn empty() -> Self {
        Self(0)
    }

    pub const fn from_bits(bits: u64) -> Self {
        Self(bits)
    }

    pub const fn bits(self) -> u64 {
        self.0
    }

    pub const fn union(self, other: CapabilitySet) -> CapabilitySet {
        CapabilitySet(self.0 | other.0)
    }

    pub fn insert(&mut self, capability: Capability) {
        self.0 |= capability.bit();
    }

    pub fn contains(self, capability: Capability) -> bool {
        self.0 & capability.bit() != 0
    }

    pub fn is_empty(self) -> bool {
        self.0 == 0
    }

    pub fn iter(self) -> impl Iterator<Item = Capability> {
        Capability::ALL
            .into_iter()
            .filter(move |cap| self.contains(*cap))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bits_are_unique_and_round_trip() {
        let mut seen = 0u64;
        for cap in Capability::ALL {
            assert_eq!(seen & cap.bit(), 0, "duplicate bit for {cap}");
            seen |= cap.bit();
        }
        let mut set = CapabilitySet::empty();
        for cap in Capability::ALL {
            set.insert(cap);
        }
        assert_eq!(set.iter().count(), Capability::ALL.len());
        assert_eq!(set.bits(), seen);
    }

    #[test]
    fn absent_capability_is_reported() {
        let set = CapabilitySet::empty();
        assert!(!set.contains(Capability::GpuCounters));
    }
}

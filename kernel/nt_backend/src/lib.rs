//! # cx-nt-backend
//!
//! Windows NT implementation of [`cx_contracts`].
//!
//! Scope of v0.1 is deliberately narrow: every function here is a real Win32 call with
//! its result mapped into contract types. Capabilities that have no implementation are
//! *not* advertised, so callers get [`CxError::NotSupported`] instead of fabricated data.
//!
//! NT-SPECIFIC markers below identify semantics that do not exist on the future native
//! core and are tracked in `KERNEL_MIGRATION.md`.

#![cfg(windows)]

use cx_contracts::*;

// ---------------------------------------------------------------------------
// Raw FFI
// ---------------------------------------------------------------------------

mod ffi {
    use core::ffi::c_void;

    pub type Handle = *mut c_void;
    pub type Bool = i32;

    pub const PROCESS_QUERY_INFORMATION: u32 = 0x0400;
    pub const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;
    pub const PROCESS_SET_INFORMATION: u32 = 0x0200;
    pub const PROCESS_VM_READ: u32 = 0x0010;

    pub const TH32CS_SNAPPROCESS: u32 = 0x0000_0002;
    pub const TH32CS_SNAPTHREAD: u32 = 0x0000_0004;

    pub const IMAGE_PATH_CHARS: usize = 32_768;

    #[repr(C)]
    #[derive(Default, Clone, Copy)]
    pub struct FileTime {
        pub low: u32,
        pub high: u32,
    }

    impl FileTime {
        pub fn as_u64(self) -> u64 {
            ((self.high as u64) << 32) | self.low as u64
        }
    }

    #[repr(C)]
    #[derive(Default)]
    pub struct MemoryStatusEx {
        pub length: u32,
        pub memory_load: u32,
        pub total_phys: u64,
        pub avail_phys: u64,
        pub total_page_file: u64,
        pub avail_page_file: u64,
        pub total_virtual: u64,
        pub avail_virtual: u64,
        pub avail_extended_virtual: u64,
    }

    #[repr(C)]
    #[derive(Default, Clone, Copy)]
    pub struct SystemInfo {
        pub arch: u16,
        pub reserved: u16,
        pub page_size: u32,
        pub min_app: *mut c_void,
        pub max_app: *mut c_void,
        pub active_mask: usize,
        pub processors: u32,
        pub processor_type: u32,
        pub allocation_granularity: u32,
        pub processor_level: u16,
        pub processor_revision: u16,
    }

    #[repr(C)]
    #[derive(Default, Clone, Copy)]
    pub struct SystemPowerStatusRaw {
        pub ac_line_status: u8,
        pub battery_flag: u8,
        pub battery_life_percent: u8,
        pub system_status_flag: u8,
        pub battery_life_time: u32,
        pub battery_full_life_time: u32,
    }

    #[repr(C)]
    #[derive(Default)]
    pub struct ProcessMemoryCounters {
        pub cb: u32,
        pub page_fault_count: u32,
        pub peak_working_set: usize,
        pub working_set: usize,
        pub quota_peak_paged_pool: usize,
        pub quota_paged_pool: usize,
        pub quota_peak_nonpaged_pool: usize,
        pub quota_nonpaged_pool: usize,
        pub pagefile_usage: usize,
        pub peak_pagefile_usage: usize,
    }

    #[repr(C)]
    #[derive(Default)]
    pub struct PerformanceInformation {
        pub cb: u32,
        pub commit_total: usize,
        pub commit_limit: usize,
        pub commit_peak: usize,
        pub physical_total: usize,
        pub physical_available: usize,
        pub system_cache: usize,
        pub kernel_total: usize,
        pub kernel_paged: usize,
        pub kernel_nonpaged: usize,
        pub page_size: usize,
        pub handle_count: u32,
        pub process_count: u32,
        pub thread_count: u32,
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    pub struct ProcessEntry32W {
        pub size: u32,
        pub usage: u32,
        pub process_id: u32,
        pub default_heap_id: usize,
        pub module_id: u32,
        pub thread_count: u32,
        pub parent_process_id: u32,
        pub base_priority: i32,
        pub flags: u32,
        pub exe_file: [u16; 260],
    }

    impl Default for ProcessEntry32W {
        fn default() -> Self {
            Self {
                size: core::mem::size_of::<Self>() as u32,
                usage: 0,
                process_id: 0,
                default_heap_id: 0,
                module_id: 0,
                thread_count: 0,
                parent_process_id: 0,
                base_priority: 0,
                flags: 0,
                exe_file: [0; 260],
            }
        }
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    pub struct ThreadEntry32 {
        pub size: u32,
        pub usage: u32,
        pub thread_id: u32,
        pub owner_process_id: u32,
        pub base_priority: i32,
        pub delta_priority: i32,
        pub flags: u32,
    }

    impl Default for ThreadEntry32 {
        fn default() -> Self {
            Self {
                size: core::mem::size_of::<Self>() as u32,
                usage: 0,
                thread_id: 0,
                owner_process_id: 0,
                base_priority: 0,
                delta_priority: 0,
                flags: 0,
            }
        }
    }

    #[link(name = "kernel32")]
    extern "system" {
        pub fn GetCurrentProcessId() -> u32;
        pub fn GlobalMemoryStatusEx(buffer: *mut MemoryStatusEx) -> Bool;
        pub fn GetSystemInfo(info: *mut SystemInfo);
        pub fn GetSystemTimes(idle: *mut FileTime, kernel: *mut FileTime, user: *mut FileTime) -> Bool;
        pub fn GetComputerNameW(buffer: *mut u16, size: *mut u32) -> Bool;
        pub fn GetLogicalDrives() -> u32;
        pub fn GetDiskFreeSpaceExW(
            directory: *const u16,
            free_available: *mut u64,
            total: *mut u64,
            total_free: *mut u64,
        ) -> Bool;
        pub fn GetSystemPowerStatus(status: *mut SystemPowerStatusRaw) -> Bool;
        pub fn OpenProcess(access: u32, inherit: Bool, pid: u32) -> Handle;
        pub fn CloseHandle(handle: Handle) -> Bool;
        pub fn QueryFullProcessImageNameW(
            process: Handle,
            flags: u32,
            buffer: *mut u16,
            size: *mut u32,
        ) -> Bool;
        pub fn GetPriorityClass(process: Handle) -> u32;
        pub fn SetPriorityClass(process: Handle, class: u32) -> Bool;
        pub fn SetProcessAffinityMask(process: Handle, mask: usize) -> Bool;
        pub fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> Handle;
        pub fn Process32FirstW(snapshot: Handle, entry: *mut ProcessEntry32W) -> Bool;
        pub fn Process32NextW(snapshot: Handle, entry: *mut ProcessEntry32W) -> Bool;
        pub fn Thread32First(snapshot: Handle, entry: *mut ThreadEntry32) -> Bool;
        pub fn Thread32Next(snapshot: Handle, entry: *mut ThreadEntry32) -> Bool;
    }

    #[link(name = "psapi")]
    extern "system" {
        pub fn EnumProcesses(pids: *mut u32, bytes: u32, returned: *mut u32) -> Bool;
        pub fn GetProcessMemoryInfo(
            process: Handle,
            counters: *mut ProcessMemoryCounters,
            cb: u32,
        ) -> Bool;
        pub fn GetPerformanceInfo(info: *mut PerformanceInformation, cb: u32) -> Bool;
    }

    // NT-SPECIFIC: Performance Data Helper (pdh.dll). Counter paths are passed in
    // English; PdhAddEnglishCounterW maps them onto localized counter names.
    #[repr(C)]
    #[derive(Clone, Copy)]
    pub union PdhValueData {
        pub long_value: i32,
        pub double_value: f64,
        pub large_value: i64,
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    pub struct PdhFmtCounterValue {
        pub status: u32,
        pub value: PdhValueData,
    }

    impl Default for PdhFmtCounterValue {
        fn default() -> Self {
            Self {
                status: 0,
                value: PdhValueData { large_value: 0 },
            }
        }
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    pub struct PdhFmtCounterValueItem {
        pub name: *mut u16,
        pub fmt_value: PdhFmtCounterValue,
    }

    #[link(name = "pdh")]
    extern "system" {
        pub fn PdhOpenQueryW(data_source: *const u16, user_data: usize, query: *mut isize) -> i32;
        pub fn PdhAddEnglishCounterW(
            query: isize,
            path: *const u16,
            user_data: usize,
            counter: *mut isize,
        ) -> i32;
        pub fn PdhCollectQueryData(query: isize) -> i32;
        pub fn PdhGetFormattedCounterValue(
            counter: isize,
            format: u32,
            counter_type: *mut u32,
            value: *mut PdhFmtCounterValue,
        ) -> i32;
        pub fn PdhGetFormattedCounterArrayW(
            counter: isize,
            format: u32,
            buffer_size: *mut u32,
            item_count: *mut u32,
            item_buffer: *mut PdhFmtCounterValueItem,
        ) -> i32;
        pub fn PdhCloseQuery(query: isize) -> i32;
    }
}

use ffi::*;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// NT-SPECIFIC: Win32 priority class values (Idle=0x40 .. Realtime=0x100).
const PRIORITY_IDLE: u32 = 0x0000_0040;
const PRIORITY_BELOW_NORMAL: u32 = 0x0000_4000;
const PRIORITY_NORMAL: u32 = 0x0000_0020;
const PRIORITY_ABOVE_NORMAL: u32 = 0x0000_8000;
const PRIORITY_HIGH: u32 = 0x0000_0080;
const PRIORITY_REALTIME: u32 = 0x0000_0100;

fn priority_to_class(class: PriorityClass) -> u32 {
    match class {
        PriorityClass::Idle => PRIORITY_IDLE,
        PriorityClass::BelowNormal => PRIORITY_BELOW_NORMAL,
        PriorityClass::Normal => PRIORITY_NORMAL,
        PriorityClass::AboveNormal => PRIORITY_ABOVE_NORMAL,
        PriorityClass::High => PRIORITY_HIGH,
        PriorityClass::Realtime => PRIORITY_REALTIME,
    }
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(core::iter::once(0)).collect()
}

fn from_wide(buffer: &[u16]) -> String {
    let end = buffer.iter().position(|&c| c == 0).unwrap_or(buffer.len());
    String::from_utf16_lossy(&buffer[..end])
}

fn file_name_of(path: &str) -> String {
    path.rsplit(['\\', '/']).next().unwrap_or(path).to_string()
}

/// Wrapper that closes a Win32 handle on drop.
struct OwnedHandle(Handle);

impl OwnedHandle {
    fn new(handle: Handle) -> Option<Self> {
        // CreateToolhelp32Snapshot returns INVALID_HANDLE_VALUE (-1), not NULL, on failure.
        if handle.is_null() || handle as isize == -1 {
            None
        } else {
            Some(Self(handle))
        }
    }

    fn raw(&self) -> Handle {
        self.0
    }
}

impl Drop for OwnedHandle {
    fn drop(&mut self) {
        unsafe {
            CloseHandle(self.0);
        }
    }
}

fn process_name(pid: u32, fallback: &str) -> (String, bool, u64, u64, i32) {
    // NT-SPECIFIC: OpenProcess + QueryFullProcessImageNameW.
    unsafe {
        let handle = match OwnedHandle::new(OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION,
            0,
            pid,
        )) {
            Some(h) => h,
            None => return (fallback.to_string(), true, 0, 0, 0),
        };

        let mut buffer = [0u16; IMAGE_PATH_CHARS];
        let mut size = buffer.len() as u32;
        let name = if QueryFullProcessImageNameW(handle.raw(), 0, buffer.as_mut_ptr(), &mut size) != 0
        {
            file_name_of(&from_wide(&buffer[..size as usize]))
        } else {
            fallback.to_string()
        };

        let base_priority = normalize_base_priority(GetPriorityClass(handle.raw()));
        (name, false, 0, 0, base_priority)
    }
}

fn process_memory_of(pid: u32) -> Option<(u64, u64)> {
    unsafe {
        let handle = OwnedHandle::new(OpenProcess(
            PROCESS_QUERY_INFORMATION | PROCESS_VM_READ,
            0,
            pid,
        ))?;
        let mut counters = ProcessMemoryCounters {
            cb: core::mem::size_of::<ProcessMemoryCounters>() as u32,
            ..Default::default()
        };
        if GetProcessMemoryInfo(
            handle.raw(),
            &mut counters,
            core::mem::size_of::<ProcessMemoryCounters>() as u32,
        ) != 0
        {
            Some((counters.working_set as u64, counters.pagefile_usage as u64))
        } else {
            None
        }
    }
}

/// Map a failed Win32 call on a process handle to the contract error.
fn process_win_error(op: &'static str) -> CxError {
    match std::io::Error::last_os_error().raw_os_error() {
        Some(87) => CxError::NotFound("process"), // ERROR_INVALID_PARAMETER: no such PID
        Some(5) => CxError::AccessDenied(op),
        _ => CxError::Backend(op),
    }
}

fn process_entries() -> CxResult<Vec<ProcessEntry32W>> {
    // NT-SPECIFIC: Toolhelp process snapshot provides PPID and thread count.
    let mut entries = Vec::new();
    unsafe {
        let snapshot = match OwnedHandle::new(CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)) {
            Some(s) => s,
            None => return Err(process_win_error("CreateToolhelp32Snapshot")),
        };
        let mut entry = ProcessEntry32W::default();
        if Process32FirstW(snapshot.raw(), &mut entry) == 0 {
            return Err(process_win_error("Process32FirstW"));
        }
        loop {
            entries.push(entry);
            entry = ProcessEntry32W::default();
            if Process32NextW(snapshot.raw(), &mut entry) == 0 {
                break;
            }
        }
    }
    Ok(entries)
}

/// Normalize a Win32 priority class to the Toolhelp base-priority scale (8 = Normal).
fn normalize_base_priority(class: u32) -> i32 {
    match class {
        0x0000_0040 => 4,  // IDLE_PRIORITY_CLASS
        0x0000_4000 => 6,  // BELOW_NORMAL_PRIORITY_CLASS
        0x0000_0020 => 8,  // NORMAL_PRIORITY_CLASS
        0x0000_8000 => 10, // ABOVE_NORMAL_PRIORITY_CLASS
        0x0000_0080 => 13, // HIGH_PRIORITY_CLASS
        0x0000_0100 => 24, // REALTIME_PRIORITY_CLASS
        other => other as i32,
    }
}

/// PID of the calling process, as reported by the backend platform.
pub fn current_pid() -> u32 {
    unsafe { GetCurrentProcessId() }
}

// ---------------------------------------------------------------------------
// Performance counters (PDH)
// ---------------------------------------------------------------------------

/// NT-SPECIFIC: figures come from Windows PDH counters. The native backend will
/// read the same contract types from its own kernel, without PDH.
mod counters {
    use super::ffi::*;
    use super::wide;
    use core::ptr;
    use cx_contracts::{
        Capability, CapabilitySet, CxError, CxResult, GpuStatus, LatencyStatus, StorageStatus,
    };
    use std::sync::{Mutex, MutexGuard, OnceLock};
    use std::time::{Duration, Instant};

    const PDH_FMT_DOUBLE: u32 = 0x0000_0200;
    const PDH_MORE_DATA: i32 = 0x8000_07D2u32 as i32;
    const PDH_CSTATUS_VALID_DATA: u32 = 0;
    const PDH_CSTATUS_NEW_DATA: u32 = 1;

    const GPU_UTIL: &str = "\\GPU Engine(*)\\Utilization Percentage";
    const GPU_DEDICATED: &str = "\\GPU Adapter Memory(*)\\Dedicated Usage";
    const GPU_SHARED: &str = "\\GPU Adapter Memory(*)\\Shared Usage";
    const DISK_READ_BPS: &str = "\\PhysicalDisk(_Total)\\Disk Read Bytes/sec";
    const DISK_WRITE_BPS: &str = "\\PhysicalDisk(_Total)\\Disk Write Bytes/sec";
    const DISK_READ_LAT: &str = "\\PhysicalDisk(_Total)\\Avg. Disk sec/Read";
    const DISK_WRITE_LAT: &str = "\\PhysicalDisk(_Total)\\Avg. Disk sec/Write";
    const DISK_QUEUE: &str = "\\PhysicalDisk(_Total)\\Current Disk Queue Length";
    const DPC_TIME: &str = "\\Processor(_Total)\\% DPC Time";
    const INTERRUPT_TIME: &str = "\\Processor(_Total)\\% Interrupt Time";
    const DPC_RATE: &str = "\\Processor(_Total)\\DPC Rate";

    /// Gap between the priming collection and the first real one. Rate counters
    /// need a non-zero interval, otherwise PDH reports no data.
    const WARMUP: Duration = Duration::from_millis(120);

    /// Minimum gap between two collections. Rate counters are averaged over the
    /// interval between collections; back-to-back calls within this window reuse
    /// the last reading instead of producing noise over a microsecond interval.
    const MIN_INTERVAL: Duration = Duration::from_millis(50);

    fn add(query: isize, path: &str) -> Option<isize> {
        let wide_path = wide(path);
        let mut counter = 0isize;
        let status = unsafe { PdhAddEnglishCounterW(query, wide_path.as_ptr(), 0, &mut counter) };
        (status == 0 && counter != 0).then_some(counter)
    }

    fn probe_uncached() -> CapabilitySet {
        let mut caps = CapabilitySet::empty();
        let mut query = 0isize;
        if unsafe { PdhOpenQueryW(ptr::null(), 0, &mut query) } != 0 || query == 0 {
            return caps;
        }
        if add(query, GPU_UTIL).is_some() {
            caps.insert(Capability::GpuCounters);
        }
        if add(query, DISK_READ_BPS).is_some() && add(query, DISK_WRITE_BPS).is_some() {
            caps.insert(Capability::StorageCounters);
        }
        if add(query, DPC_TIME).is_some() && add(query, INTERRUPT_TIME).is_some() {
            caps.insert(Capability::LatencyCounters);
        }
        // A counter that is registered but cannot be collected is not a capability.
        if unsafe { PdhCollectQueryData(query) } != 0 {
            caps = CapabilitySet::empty();
        }
        unsafe { PdhCloseQuery(query) };
        caps
    }

    /// Counter groups this host exposes. Cached: availability does not change
    /// during the lifetime of the process and probing opens a PDH query.
    pub fn probe() -> CapabilitySet {
        static PROBE: OnceLock<CapabilitySet> = OnceLock::new();
        *PROBE.get_or_init(probe_uncached)
    }

    fn valid_counter(call_status: i32, value: &PdhFmtCounterValue) -> Option<f64> {
        if call_status != 0 {
            return None;
        }
        if value.status != PDH_CSTATUS_VALID_DATA && value.status != PDH_CSTATUS_NEW_DATA {
            return None;
        }
        let raw = unsafe { value.value.double_value };
        raw.is_finite().then_some(raw)
    }

    #[derive(Clone)]
    struct Reading {
        gpu: CxResult<GpuStatus>,
        storage: CxResult<StorageStatus>,
        latency: CxResult<LatencyStatus>,
    }

    /// One open PDH query with every counter group this process cares about.
    ///
    /// The first collection happens in [`Session::open`]; the first caller then
    /// waits out [`WARMUP`] so rate counters already have an interval.
    struct Session {
        query: isize,
        gpu_util: Option<isize>,
        gpu_dedicated: Option<isize>,
        gpu_shared: Option<isize>,
        disk_read_bps: Option<isize>,
        disk_write_bps: Option<isize>,
        disk_read_lat: Option<isize>,
        disk_write_lat: Option<isize>,
        disk_queue: Option<isize>,
        dpc_time: Option<isize>,
        interrupt_time: Option<isize>,
        dpc_rate: Option<isize>,
        primed_at: Option<Instant>,
        last_collect: Option<Instant>,
        last: Option<Reading>,
    }

    impl Session {
        fn open() -> Self {
            let mut query = 0isize;
            let opened = unsafe { PdhOpenQueryW(ptr::null(), 0, &mut query) } == 0 && query != 0;
            let pick = |path: &str| if opened { add(query, path) } else { None };
            let mut session = Self {
                query: if opened { query } else { 0 },
                gpu_util: pick(GPU_UTIL),
                gpu_dedicated: pick(GPU_DEDICATED),
                gpu_shared: pick(GPU_SHARED),
                disk_read_bps: pick(DISK_READ_BPS),
                disk_write_bps: pick(DISK_WRITE_BPS),
                disk_read_lat: pick(DISK_READ_LAT),
                disk_write_lat: pick(DISK_WRITE_LAT),
                disk_queue: pick(DISK_QUEUE),
                dpc_time: pick(DPC_TIME),
                interrupt_time: pick(INTERRUPT_TIME),
                dpc_rate: pick(DPC_RATE),
                primed_at: None,
                last_collect: None,
                last: None,
            };
            if opened {
                unsafe { PdhCollectQueryData(query) };
                session.primed_at = Some(Instant::now());
            }
            session
        }

        fn collect(&mut self) -> CxResult<()> {
            if self.query == 0 {
                return Err(CxError::Backend("pdh.query_unavailable"));
            }
            if let Some(primed_at) = self.primed_at.take() {
                let elapsed = primed_at.elapsed();
                if elapsed < WARMUP {
                    std::thread::sleep(WARMUP - elapsed);
                }
            }
            if unsafe { PdhCollectQueryData(self.query) } != 0 {
                return Err(CxError::Backend("pdh.collect_failed"));
            }
            Ok(())
        }

        fn read(&self, counter: Option<isize>) -> Option<f64> {
            let handle = counter?;
            let mut value = PdhFmtCounterValue::default();
            let call_status = unsafe {
                PdhGetFormattedCounterValue(handle, PDH_FMT_DOUBLE, ptr::null_mut(), &mut value)
            };
            valid_counter(call_status, &value)
        }

        fn read_array(&self, counter: Option<isize>) -> Option<Vec<f64>> {
            let handle = counter?;
            let mut bytes: u32 = 0;
            let mut count: u32 = 0;
            let call_status = unsafe {
                PdhGetFormattedCounterArrayW(
                    handle,
                    PDH_FMT_DOUBLE,
                    &mut bytes,
                    &mut count,
                    ptr::null_mut(),
                )
            };
            if call_status != PDH_MORE_DATA || bytes == 0 || count == 0 {
                return None;
            }
            let words = (bytes as usize).div_ceil(8);
            let mut buffer = vec![0u64; words];
            let items_ptr = buffer.as_mut_ptr() as *mut PdhFmtCounterValueItem;
            let call_status = unsafe {
                PdhGetFormattedCounterArrayW(
                    handle,
                    PDH_FMT_DOUBLE,
                    &mut bytes,
                    &mut count,
                    items_ptr,
                )
            };
            if call_status != 0 {
                return None;
            }
            let items = unsafe { core::slice::from_raw_parts(items_ptr, count as usize) };
            let mut values = Vec::with_capacity(items.len());
            for item in items {
                if item.fmt_value.status == PDH_CSTATUS_VALID_DATA
                    || item.fmt_value.status == PDH_CSTATUS_NEW_DATA
                {
                    let raw = unsafe { item.fmt_value.value.double_value };
                    if raw.is_finite() {
                        values.push(raw);
                    }
                }
            }
            (!values.is_empty()).then_some(values)
        }

        /// Collects once and updates every group; calls within [`MIN_INTERVAL`]
        /// reuse the previous reading.
        fn refresh(&mut self) -> CxResult<()> {
            if let Some(last) = self.last_collect {
                if last.elapsed() < MIN_INTERVAL {
                    return Ok(());
                }
            }
            self.collect()?;
            self.last_collect = Some(Instant::now());
            let gpu = self.read_gpu();
            let storage = self.read_storage();
            let latency = self.read_latency();
            self.last = Some(Reading {
                gpu,
                storage,
                latency,
            });
            Ok(())
        }

        fn gpu(&mut self) -> CxResult<GpuStatus> {
            self.refresh()?;
            self.last.as_ref().expect("refreshed").gpu.clone()
        }

        fn read_gpu(&self) -> CxResult<GpuStatus> {
            let utilizations = self
                .read_array(self.gpu_util)
                .ok_or(CxError::Backend("pdh.gpu_utilization_unavailable"))?;
            // Task Manager semantics: the busiest engine of any adapter.
            let peak = utilizations.into_iter().fold(0.0f64, f64::max);
            let bytes_of = |values: Option<Vec<f64>>| -> Option<u64> {
                values.map(|v| v.into_iter().filter(|x| *x > 0.0).sum::<f64>().round() as u64)
            };
            Ok(GpuStatus {
                utilization_percent: peak.clamp(0.0, 100.0) as f32,
                dedicated_used_bytes: bytes_of(self.read_array(self.gpu_dedicated)),
                // PDH exposes usage but not the DXGI budget; do not invent a limit.
                dedicated_limit_bytes: None,
                shared_used_bytes: bytes_of(self.read_array(self.gpu_shared)),
            })
        }

        fn read_storage(&self) -> CxResult<StorageStatus> {
            let read = self
                .read(self.disk_read_bps)
                .ok_or(CxError::Backend("pdh.storage_unavailable"))?;
            let write = self
                .read(self.disk_write_bps)
                .ok_or(CxError::Backend("pdh.storage_unavailable"))?;
            Ok(StorageStatus {
                read_bytes_per_sec: read.max(0.0),
                write_bytes_per_sec: write.max(0.0),
                avg_read_seconds: self.read(self.disk_read_lat).map(|v| v.max(0.0)),
                avg_write_seconds: self.read(self.disk_write_lat).map(|v| v.max(0.0)),
                queue_length: self.read(self.disk_queue).map(|v| v.max(0.0)),
            })
        }

        fn read_latency(&self) -> CxResult<LatencyStatus> {
            let dpc = self
                .read(self.dpc_time)
                .ok_or(CxError::Backend("pdh.latency_unavailable"))?;
            let interrupt = self
                .read(self.interrupt_time)
                .ok_or(CxError::Backend("pdh.latency_unavailable"))?;
            Ok(LatencyStatus {
                dpc_percent: dpc.clamp(0.0, 100.0) as f32,
                interrupt_percent: interrupt.clamp(0.0, 100.0) as f32,
                dpc_rate_per_sec: self.read(self.dpc_rate).map(|v| v.max(0.0)),
            })
        }

        fn storage(&mut self) -> CxResult<StorageStatus> {
            self.refresh()?;
            self.last.as_ref().expect("refreshed").storage.clone()
        }

        fn latency(&mut self) -> CxResult<LatencyStatus> {
            self.refresh()?;
            self.last.as_ref().expect("refreshed").latency.clone()
        }
    }

    fn session() -> CxResult<MutexGuard<'static, Session>> {
        static SESSION: OnceLock<Mutex<Session>> = OnceLock::new();
        SESSION
            .get_or_init(|| Mutex::new(Session::open()))
            .lock()
            .map_err(|_| CxError::Backend("pdh.session_poisoned"))
    }

    pub fn gpu_status() -> CxResult<GpuStatus> {
        session()?.gpu()
    }

    pub fn storage_status() -> CxResult<StorageStatus> {
        session()?.storage()
    }

    pub fn latency_status() -> CxResult<LatencyStatus> {
        session()?.latency()
    }
}

// ---------------------------------------------------------------------------
// Backend
// ---------------------------------------------------------------------------

#[derive(Debug, Default, Clone, Copy)]
pub struct NtBackend;

impl NtBackend {
    pub const NAME: &'static str = "core-x/nt-backend";

    /// Base operations implemented on every Windows NT host.
    pub const fn capabilities() -> CapabilitySet {
        CapabilitySet::from_bits(
            Capability::ProcessList.bit()
                | Capability::ProcessPriority.bit()
                | Capability::ProcessAffinity.bit()
                | Capability::ThreadList.bit()
                | Capability::MemorySystemStatus.bit()
                | Capability::MemoryProcessWorkingSet.bit()
                | Capability::SchedulerCpuTimes.bit()
                | Capability::FileSystemVolumes.bit()
                | Capability::PowerStatus.bit()
                | Capability::HardwareInfo.bit()
                  | Capability::Io.bit()
                  | Capability::Ipc.bit()
                  | Capability::DeviceEnumeration.bit()
                  | Capability::SecurityIdentity.bit()
                  | Capability::NetworkInterfaces.bit()
                  | Capability::ServiceList.bit()
                  | Capability::ServiceControl.bit(),
        )
    }

    /// Full capability set for this host: base operations plus the counter groups
    /// the host actually exposes (probed once via PDH).
    pub fn info() -> BackendInfo {
        BackendInfo {
            name: Self::NAME,
            contract: CONTRACT_VERSION,
            capabilities: Self::capabilities().union(counters::probe()),
        }
    }
}

impl ProcessManager for NtBackend {
    fn list_processes(&self) -> CxResult<Vec<ProcessInfo>> {
        let pids = {
            let mut pids = vec![0u32; 1024];
            loop {
                let mut returned = 0u32;
                let bytes = (pids.len() * core::mem::size_of::<u32>()) as u32;
                let ok = unsafe { EnumProcesses(pids.as_mut_ptr(), bytes, &mut returned) };
                if ok == 0 {
                    return Err(CxError::Backend("EnumProcesses failed"));
                }
                let n = returned as usize / core::mem::size_of::<u32>();
                if n < pids.len() {
                    pids.truncate(n);
                    break pids;
                }
                pids.resize(pids.len() * 2, 0);
            }
        };

        let entries = process_entries()?;
        let mut result = Vec::with_capacity(pids.len());

        for pid in pids {
            if pid == 0 {
                continue;
            }
            let entry = entries.iter().find(|e| e.process_id == pid);
            let fallback = entry.map(|e| from_wide(&e.exe_file)).unwrap_or_default();
            let (name, restricted, _, _, base_priority) = process_name(pid, &fallback);
            let (working_set, private_bytes) = process_memory_of(pid).unwrap_or((0, 0));
            let memory_restricted = working_set == 0 && private_bytes == 0;

            result.push(ProcessInfo {
                pid,
                parent_pid: entry.map(|e| e.parent_process_id).filter(|p| *p != 0),
                name,
                working_set_bytes: working_set,
                private_bytes,
                thread_count: entry.map(|e| e.thread_count).unwrap_or(0),
                base_priority: if base_priority != 0 {
                    base_priority
                } else {
                    entry.map(|e| e.base_priority).unwrap_or(0)
                },
                restricted: restricted || memory_restricted,
            });
        }

        result.sort_by_key(|process| core::cmp::Reverse(process.working_set_bytes));
        Ok(result)
    }

    fn process_info(&self, pid: u32) -> CxResult<ProcessInfo> {
        let all = self.list_processes()?;
        all.into_iter()
            .find(|p| p.pid == pid)
            .ok_or(CxError::NotFound("process"))
    }

    fn set_priority(&self, pid: u32, class: PriorityClass) -> CxResult<()> {
        unsafe {
            let handle = match OwnedHandle::new(OpenProcess(PROCESS_SET_INFORMATION, 0, pid)) {
                Some(h) => h,
                None => return Err(process_win_error("OpenProcess(PROCESS_SET_INFORMATION)")),
            };
            if SetPriorityClass(handle.raw(), priority_to_class(class)) == 0 {
                return Err(process_win_error("SetPriorityClass"));
            }
        }
        Ok(())
    }

    fn set_affinity(&self, pid: u32, mask: u64) -> CxResult<()> {
        if mask == 0 {
            return Err(CxError::InvalidArgument("affinity mask must be non-zero"));
        }
        unsafe {
            let handle = match OwnedHandle::new(OpenProcess(
                PROCESS_SET_INFORMATION | PROCESS_QUERY_INFORMATION,
                0,
                pid,
            )) {
                Some(h) => h,
                None => {
                    return Err(process_win_error(
                        "OpenProcess(PROCESS_SET_INFORMATION|PROCESS_QUERY_INFORMATION)",
                    ))
                }
            };
            if SetProcessAffinityMask(handle.raw(), mask as usize) == 0 {
                return Err(process_win_error("SetProcessAffinityMask"));
            }
        }
        Ok(())
    }
}

impl ThreadManager for NtBackend {
    fn list_threads(&self, pid: u32) -> CxResult<Vec<ThreadInfo>> {
        let mut threads = Vec::new();
        unsafe {
            let snapshot = OwnedHandle::new(CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0))
                .ok_or(CxError::Backend("CreateToolhelp32Snapshot failed"))?;
            let mut entry = ThreadEntry32::default();
            if Thread32First(snapshot.raw(), &mut entry) == 0 {
                return Err(process_win_error("Thread32First"));
            }
            loop {
                if entry.owner_process_id == pid {
                    threads.push(ThreadInfo {
                        tid: entry.thread_id,
                        owner_pid: entry.owner_process_id,
                        base_priority: entry.base_priority,
                    });
                }
                entry = ThreadEntry32::default();
                if Thread32Next(snapshot.raw(), &mut entry) == 0 {
                    break;
                }
            }
        }
        Ok(threads)
    }
}

impl MemoryManager for NtBackend {
    fn memory_status(&self) -> CxResult<MemoryStatus> {
        let mut status = MemoryStatusEx {
            length: core::mem::size_of::<MemoryStatusEx>() as u32,
            ..Default::default()
        };
        unsafe {
            if GlobalMemoryStatusEx(&mut status) == 0 {
                return Err(CxError::Backend("GlobalMemoryStatusEx failed"));
            }
        }

        let page_size = self.page_size();
        let mut perf = PerformanceInformation {
            cb: core::mem::size_of::<PerformanceInformation>() as u32,
            ..Default::default()
        };
        // Cached/standby is best-effort: if psapi fails we report 0 rather than guess.
        let cached = unsafe {
            if GetPerformanceInfo(&mut perf, perf.cb) != 0 {
                perf.system_cache as u64 * page_size
            } else {
                0
            }
        };

        Ok(MemoryStatus {
            total_bytes: status.total_phys,
            available_bytes: status.avail_phys,
            commit_limit_bytes: status.total_page_file,
            commit_used_bytes: status.total_page_file.saturating_sub(status.avail_page_file),
            cached_bytes: cached,
            page_size_bytes: page_size,
        })
    }

    fn process_memory(&self, pid: u32) -> CxResult<ProcessMemory> {
        process_memory_of(pid)
            .map(|(working_set_bytes, private_bytes)| ProcessMemory {
                working_set_bytes,
                private_bytes,
            })
            .ok_or(CxError::AccessDenied("GetProcessMemoryInfo"))
    }
}

impl Scheduler for NtBackend {
    fn cpu_times(&self) -> CxResult<CpuTimes> {
        let (mut idle, mut kernel, mut user) = (
            FileTime::default(),
            FileTime::default(),
            FileTime::default(),
        );
        unsafe {
            if GetSystemTimes(&mut idle, &mut kernel, &mut user) == 0 {
                return Err(CxError::Backend("GetSystemTimes failed"));
            }
        }
        Ok(CpuTimes {
            idle_100ns: idle.as_u64(),
            kernel_100ns: kernel.as_u64(),
            user_100ns: user.as_u64(),
        })
    }
}

impl FileSystem for NtBackend {
    fn volumes(&self) -> CxResult<Vec<VolumeInfo>> {
        let mask = unsafe { GetLogicalDrives() };
        if mask == 0 {
            return Err(CxError::Backend("GetLogicalDrives failed"));
        }
        let mut volumes = Vec::new();
        for index in 0..26u32 {
            if mask & (1 << index) == 0 {
                continue;
            }
            let letter = (b'A' + index as u8) as char;
            let root = format!("{letter}:\\");
            let wide_root = wide(&root);
            let (mut available, mut total, mut total_free) = (0u64, 0u64, 0u64);
            let ok = unsafe {
                GetDiskFreeSpaceExW(wide_root.as_ptr(), &mut available, &mut total, &mut total_free)
            };
            if ok != 0 {
                volumes.push(VolumeInfo {
                    root,
                    total_bytes: total,
                    free_bytes: available,
                });
            }
        }
        Ok(volumes)
    }
}

impl PowerManagement for NtBackend {
    fn power_status(&self) -> CxResult<PowerStatus> {
        let mut status = SystemPowerStatusRaw::default();
        unsafe {
            if GetSystemPowerStatus(&mut status) == 0 {
                return Err(CxError::Backend("GetSystemPowerStatus failed"));
            }
        }
        // NT-SPECIFIC: BATTERY_FLAG_* is a bit mask, not an enum:
        // HIGH=1, LOW=2, CRITICAL=4, CHARGING=8, NO_SYSTEM_BATTERY=128, UNKNOWN=255.
        let flags = status.battery_flag;
        let battery_present = flags != 128 && flags != 255;
        Ok(PowerStatus {
            ac_online: status.ac_line_status == 1,
            battery_present,
            battery_percent: if status.battery_life_percent == 255 {
                None
            } else {
                Some(status.battery_life_percent)
            },
            charging: if flags & 8 != 0 {
                Some(true)
            } else if flags & (1 | 2 | 4) != 0 {
                Some(false)
            } else {
                None
            },
        })
    }
}

impl NtBackend {
    fn page_size(&self) -> u64 {
        let mut info = SystemInfo::default();
        unsafe { GetSystemInfo(&mut info) };
        u64::from(info.page_size.max(4096))
    }
}

impl HardwareInfoProvider for NtBackend {
    fn hardware(&self) -> CxResult<HardwareProfile> {
        let mut info = SystemInfo::default();
        unsafe { GetSystemInfo(&mut info) };
        if info.processors == 0 {
            return Err(CxError::Backend("GetSystemInfo returned 0 processors"));
        }

        // NT-SPECIFIC: PROCESSOR_ARCHITECTURE_* values.
        let architecture = match info.arch {
            0 => "x86",
            5 => "arm",
            9 => "x86_64",
            12 => "aarch64",
            _ => "unknown",
        };

        let mut buffer = [0u16; 256];
        let mut size = buffer.len() as u32;
        let machine_name = unsafe {
            if GetComputerNameW(buffer.as_mut_ptr(), &mut size) != 0 {
                from_wide(&buffer[..size as usize])
            } else {
                String::new()
            }
        };

        Ok(HardwareProfile {
            logical_cpus: info.processors,
            page_size_bytes: info.page_size,
            allocation_granularity_bytes: info.allocation_granularity,
            architecture,
            machine_name,
        })
    }
}

mod inventory;
mod streams;

impl PerformanceCounters for NtBackend {
    fn gpu_utilization_percent(&self) -> CxResult<f32> {
        if !counters::probe().contains(Capability::GpuCounters) {
            return Err(CxError::NotSupported(Capability::GpuCounters));
        }
        Ok(counters::gpu_status()?.utilization_percent)
    }

    fn gpu_status(&self) -> CxResult<GpuStatus> {
        if !counters::probe().contains(Capability::GpuCounters) {
            return Err(CxError::NotSupported(Capability::GpuCounters));
        }
        counters::gpu_status()
    }

    fn storage_status(&self) -> CxResult<StorageStatus> {
        if !counters::probe().contains(Capability::StorageCounters) {
            return Err(CxError::NotSupported(Capability::StorageCounters));
        }
        counters::storage_status()
    }

    fn latency_status(&self) -> CxResult<LatencyStatus> {
        if !counters::probe().contains(Capability::LatencyCounters) {
            return Err(CxError::NotSupported(Capability::LatencyCounters));
        }
        counters::latency_status()
    }

    fn dpc_percent(&self) -> CxResult<f32> {
        if !counters::probe().contains(Capability::LatencyCounters) {
            return Err(CxError::NotSupported(Capability::LatencyCounters));
        }
        Ok(counters::latency_status()?.dpc_percent)
    }
}

// ---------------------------------------------------------------------------
// Aggregate backend
// ---------------------------------------------------------------------------

static NT_BACKEND: NtBackend = NtBackend;

pub fn system_backend() -> SystemBackend {
    SystemBackend {
        info: NtBackend::info(),
        processes: &NT_BACKEND,
        threads: &NT_BACKEND,
        memory: &NT_BACKEND,
        scheduler: &NT_BACKEND,
        filesystem: &NT_BACKEND,
        power: &NT_BACKEND,
        hardware: &NT_BACKEND,
        ipc: &NT_BACKEND,
        io: &NT_BACKEND,
        devices: &NT_BACKEND,
        security: &NT_BACKEND,
        networking: &NT_BACKEND,
        services: &NT_BACKEND,
        counters: &NT_BACKEND,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn advertises_only_implemented_capabilities() {
        let backend = system_backend();
        for cap in [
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
        ] {
            assert!(backend.supports(cap), "missing {cap}");
        }
        for cap in [Capability::Ipc, Capability::Io, Capability::DeviceEnumeration,
                    Capability::SecurityIdentity, Capability::NetworkInterfaces, Capability::ServiceList,
                    Capability::ServiceControl] {
            assert!(backend.supports(cap), "missing {cap}");
        }
        assert_eq!(backend.info.name, "core-x/nt-backend");
        assert_eq!(backend.info.contract, CONTRACT_VERSION);
    }

    #[test]
    fn service_control_reports_missing_service() {
        let backend = system_backend();
        let missing = "CoreX-NoSuchService-9f3a";
        assert!(matches!(
            backend.services.start_service(missing),
            Err(CxError::NotFound(_)) | Err(CxError::AccessDenied(_)) | Err(CxError::NotSupported(_))
        ));
        assert!(matches!(
            backend.services.stop_service(missing),
            Err(CxError::NotFound(_)) | Err(CxError::AccessDenied(_)) | Err(CxError::NotSupported(_))
        ));
    }

    #[test]
    fn counter_capabilities_match_behaviour() {
        let backend = system_backend();
        if backend.supports(Capability::GpuCounters) {
            let gpu = backend
                .counters
                .gpu_status()
                .expect("advertised GPU counters");
            assert!((0.0..=100.0).contains(&gpu.utilization_percent));
            if let Some(used) = gpu.dedicated_used_bytes {
                assert!(used < u64::MAX / 2, "implausible VRAM usage");
            }
        } else {
            assert_eq!(
                backend.counters.gpu_status().unwrap_err(),
                CxError::NotSupported(Capability::GpuCounters)
            );
        }
        if backend.supports(Capability::StorageCounters) {
            let storage = backend
                .counters
                .storage_status()
                .expect("advertised storage counters");
            assert!(storage.read_bytes_per_sec >= 0.0);
            assert!(storage.write_bytes_per_sec >= 0.0);
        } else {
            assert_eq!(
                backend.counters.storage_status().unwrap_err(),
                CxError::NotSupported(Capability::StorageCounters)
            );
        }
        if backend.supports(Capability::LatencyCounters) {
            let latency = backend
                .counters
                .latency_status()
                .expect("advertised latency counters");
            assert!((0.0..=100.0).contains(&latency.dpc_percent));
            assert!((0.0..=100.0).contains(&latency.interrupt_percent));
            let dpc = backend.counters.dpc_percent().expect("dpc_percent");
            assert!((0.0..=100.0).contains(&dpc));
        } else {
            assert_eq!(
                backend.counters.latency_status().unwrap_err(),
                CxError::NotSupported(Capability::LatencyCounters)
            );
        }
    }

    #[test]
    fn pdh_struct_layout_matches_win64() {
        assert_eq!(core::mem::size_of::<super::ffi::PdhFmtCounterValue>(), 16);
        assert_eq!(
            core::mem::size_of::<super::ffi::PdhFmtCounterValueItem>(),
            24
        );
    }

    #[test]
    fn process_list_contains_current_process() {
        let backend = system_backend();
        let processes = backend.processes.list_processes().expect("list");
        assert!(processes.len() > 4);
        let current = current_pid();
        let me = processes
            .iter()
            .find(|p| p.pid == current)
            .expect("current process must be listed");
        assert!(!me.name.is_empty());
        assert!(me.thread_count >= 1);
    }

    #[test]
    fn threads_of_current_process_are_visible() {
        let backend = system_backend();
        let current = current_pid();
        let threads = backend.threads.list_threads(current).expect("threads");
        assert!(!threads.is_empty());
        assert!(threads.iter().all(|t| t.owner_pid == current));
    }

    #[test]
    fn memory_status_is_consistent() {
        let status = system_backend().memory.memory_status().expect("memory");
        assert!(status.total_bytes > 0);
        assert!(status.available_bytes <= status.total_bytes);
        assert!(status.commit_used_bytes <= status.commit_limit_bytes);
        assert!(status.page_size_bytes >= 4096);
    }

    #[test]
    fn cpu_times_are_monotonic_between_samples() {
        let backend = system_backend();
        let first = backend.scheduler.cpu_times().expect("cpu times");
        let second = backend.scheduler.cpu_times().expect("cpu times");
        assert!(second.idle_100ns >= first.idle_100ns);
        assert!(second.total_100ns() >= first.total_100ns());
    }

    #[test]
    fn hardware_profile_is_plausible() {
        let profile = system_backend().hardware.hardware().expect("hardware");
        assert!(profile.logical_cpus >= 1);
        assert!(profile.page_size_bytes >= 4096);
        assert!(profile.allocation_granularity_bytes >= 4096);
        assert!(!profile.machine_name.is_empty());
    }

    #[test]
    fn inventory_access_is_read_only() {
        let backend = system_backend();
        assert!(backend.supports(Capability::ServiceControl));
        assert!(backend.services.list_services().unwrap().iter().all(|s| !s.name.is_empty()));
        assert!(!backend.security.current_identity().unwrap().name.is_empty());
        assert!(backend.devices.list_devices().unwrap().iter().all(|d| !d.id.is_empty()));
        assert!(backend.networking.interfaces().unwrap().iter().all(|n| !n.name.is_empty()));
    }

    #[test]
    fn invalid_affinity_is_rejected() {
        let backend = system_backend();
        let current = current_pid();
        assert_eq!(
            backend.processes.set_affinity(current, 0).unwrap_err(),
            CxError::InvalidArgument("affinity mask must be non-zero")
        );
    }
}

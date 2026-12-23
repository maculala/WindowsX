//! # cx-perf
//!
//! Measurement primitives for the Core X Performance Engine.
//!
//! This crate computes facts from counters. It never invents values: if a backend does
//! not expose a counter, the corresponding call returns [`cx_contracts::CxError::NotSupported`].
//!
//! Policy (which profile to apply) lives in the Settings module and must be reversible.

use cx_contracts::{CpuTimes, CxError, CxResult, MemoryManager, MemoryStatus, Scheduler};

/// CPU utilisation between two cumulative counter samples.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CpuUsage {
    pub busy_percent: f32,
    pub idle_percent: f32,
}

/// Stateful sampler: the first call primes the counter and returns `None`, because a
/// single cumulative sample cannot express a rate.
#[derive(Debug, Default, Clone)]
pub struct CpuSampler {
    previous: Option<CpuTimes>,
}

impl CpuSampler {
    pub fn new() -> Self {
        Self { previous: None }
    }

    pub fn sample(&mut self, scheduler: &dyn Scheduler) -> CxResult<Option<CpuUsage>> {
        let current = scheduler.cpu_times()?;
        let usage = self.previous.map(|prev| usage_between(prev, current));
        self.previous = Some(current);
        Ok(usage)
    }

    pub fn reset(&mut self) {
        self.previous = None;
    }
}

/// Compute usage from two cumulative samples. Returns a zero-delta result for identical
/// samples instead of dividing by zero.
pub fn usage_between(previous: CpuTimes, current: CpuTimes) -> CpuUsage {
    let idle_delta = current.idle_100ns.saturating_sub(previous.idle_100ns);
    let total_delta = current
        .total_100ns()
        .saturating_sub(previous.total_100ns())
        .max(idle_delta);
    if total_delta == 0 {
        return CpuUsage {
            busy_percent: 0.0,
            idle_percent: 0.0,
        };
    }
    let idle = (idle_delta as f64 / total_delta as f64) as f32;
    let idle_percent = (idle * 100.0).clamp(0.0, 100.0);
    CpuUsage {
        busy_percent: 100.0 - idle_percent,
        idle_percent,
    }
}

/// Memory figures normalised for display, but derived only from real counters.
#[derive(Debug, Clone, Copy)]
pub struct MemorySummary {
    pub total_gib: f64,
    pub available_gib: f64,
    pub used_percent: f32,
    pub commit_used_gib: f64,
    pub commit_limit_gib: f64,
    pub cached_gib: f64,
}

impl MemorySummary {
    pub fn from_status(status: MemoryStatus) -> Self {
        let gib = |bytes: u64| bytes as f64 / (1024.0 * 1024.0 * 1024.0);
        let used = if status.total_bytes == 0 {
            0.0
        } else {
            (status.total_bytes.saturating_sub(status.available_bytes) as f64
                / status.total_bytes as f64
                * 100.0) as f32
        };
        Self {
            total_gib: gib(status.total_bytes),
            available_gib: gib(status.available_bytes),
            used_percent: used,
            commit_used_gib: gib(status.commit_used_bytes),
            commit_limit_gib: gib(status.commit_limit_bytes),
            cached_gib: gib(status.cached_bytes),
        }
    }

    pub fn read(memory: &dyn MemoryManager) -> CxResult<Self> {
        Ok(Self::from_status(memory.memory_status()?))
    }
}

/// Rolling frametime log. Samples are milliseconds between presented frames.
#[derive(Debug, Default, Clone)]
pub struct FrameLog {
    frametimes_ms: Vec<f64>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FrameStats {
    pub frames: usize,
    pub average_ms: f64,
    /// 99th percentile frametime (worst 1% boundary).
    pub p99_ms: f64,
    /// 99.9th percentile frametime.
    pub p999_ms: f64,
    pub average_fps: f64,
    /// Average FPS of the slowest 1% of frames.
    pub low_1pct_fps: f64,
    /// Average FPS of the slowest 0.1% of frames.
    pub low_0_1pct_fps: f64,
    pub max_ms: f64,
}

impl FrameLog {
    pub fn new() -> Self {
        Self {
            frametimes_ms: Vec::new(),
        }
    }

    /// Rejects non-finite or non-positive samples: a negative frame time is a broken
    /// measurement, not a fast frame.
    pub fn record(&mut self, frametime_ms: f64) -> CxResult<()> {
        if !frametime_ms.is_finite() || frametime_ms <= 0.0 {
            return Err(CxError::InvalidArgument("frametime must be finite and > 0"));
        }
        self.frametimes_ms.push(frametime_ms);
        Ok(())
    }

    pub fn clear(&mut self) {
        self.frametimes_ms.clear();
    }

    pub fn len(&self) -> usize {
        self.frametimes_ms.len()
    }

    pub fn is_empty(&self) -> bool {
        self.frametimes_ms.is_empty()
    }

    pub fn stats(&self) -> Option<FrameStats> {
        if self.frametimes_ms.is_empty() {
            return None;
        }
        let mut sorted = self.frametimes_ms.clone();
        sorted.sort_by(f64::total_cmp);

        let n = sorted.len();
        let total: f64 = sorted.iter().sum();
        let average_ms = total / n as f64;

        let slowest_average = |fraction: f64| -> f64 {
            let count = ((n as f64 * fraction).ceil() as usize).max(1).min(n);
            let slice = &sorted[n - count..];
            slice.iter().sum::<f64>() / count as f64
        };

        Some(FrameStats {
            frames: n,
            average_ms,
            p99_ms: percentile(&sorted, 99.0),
            p999_ms: percentile(&sorted, 99.9),
            average_fps: if average_ms > 0.0 { 1000.0 / average_ms } else { 0.0 },
            low_1pct_fps: 1000.0 / slowest_average(0.01),
            low_0_1pct_fps: 1000.0 / slowest_average(0.001),
            max_ms: *sorted.last().expect("non-empty"),
        })
    }
}

/// Linear-interpolated percentile of an ascending slice.
fn percentile(sorted: &[f64], percentile: f64) -> f64 {
    debug_assert!(!sorted.is_empty());
    let rank = (percentile / 100.0) * (sorted.len() - 1) as f64;
    let low = rank.floor() as usize;
    let high = rank.ceil() as usize;
    if low == high {
        sorted[low]
    } else {
        let weight = rank - low as f64;
        sorted[low] * (1.0 - weight) + sorted[high] * weight
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identical_cpu_samples_do_not_divide_by_zero() {
        let sample = CpuTimes {
            idle_100ns: 10,
            kernel_100ns: 20,
            user_100ns: 30,
        };
        let usage = usage_between(sample, sample);
        assert_eq!(usage.busy_percent, 0.0);
        assert_eq!(usage.idle_percent, 0.0);
    }

    #[test]
    fn cpu_usage_matches_hand_computed_delta() {
        let previous = CpuTimes {
            idle_100ns: 0,
            kernel_100ns: 0,
            user_100ns: 0,
        };
        // 100 ticks total, 25 idle -> 75% busy.
        let current = CpuTimes {
            idle_100ns: 25,
            kernel_100ns: 60,
            user_100ns: 40,
        };
        let usage = usage_between(previous, current);
        assert!((usage.busy_percent - 75.0).abs() < 0.001);
        assert!((usage.idle_percent - 25.0).abs() < 0.001);
    }

    #[test]
    fn frametime_rejects_invalid_samples() {
        let mut log = FrameLog::new();
        assert!(log.record(0.0).is_err());
        assert!(log.record(-1.0).is_err());
        assert!(log.record(f64::NAN).is_err());
        assert!(log.record(16.6).is_ok());
        assert_eq!(log.len(), 1);
    }

    #[test]
    fn one_percent_low_uses_slowest_frames() {
        let mut log = FrameLog::new();
        for _ in 0..990 {
            log.record(16.0).unwrap();
        }
        for _ in 0..10 {
            log.record(100.0).unwrap();
        }
        let stats = log.stats().unwrap();
        assert_eq!(stats.frames, 1000);
        assert!((stats.low_1pct_fps - 10.0).abs() < 1e-9);
        assert!((stats.low_0_1pct_fps - 10.0).abs() < 1e-9);
        assert!((stats.max_ms - 100.0).abs() < 1e-9);
        assert!(stats.average_fps > 50.0);
    }

    #[test]
    fn empty_log_has_no_stats() {
        assert!(FrameLog::new().stats().is_none());
    }

    #[test]
    fn memory_summary_is_derived_from_counters_only() {
        let status = MemoryStatus {
            total_bytes: 16 * 1024 * 1024 * 1024,
            available_bytes: 4 * 1024 * 1024 * 1024,
            commit_limit_bytes: 32 * 1024 * 1024 * 1024,
            commit_used_bytes: 8 * 1024 * 1024 * 1024,
            cached_bytes: 2 * 1024 * 1024 * 1024,
            page_size_bytes: 4096,
        };
        let summary = MemorySummary::from_status(status);
        assert!((summary.total_gib - 16.0).abs() < 1e-9);
        assert!((summary.used_percent - 75.0).abs() < 0.01);
        assert!((summary.cached_gib - 2.0).abs() < 1e-9);
    }
}

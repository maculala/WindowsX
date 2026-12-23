//! Counter snapshots, sampled reports and CLI dispatch for `cx-bench`.

use std::fs;
use std::process::ExitCode;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use cx_contracts::*;
use cx_nt_backend::system_backend;
use cx_perf::{CpuSampler, FrameLog, MemorySummary};

use crate::frames;
use crate::json;

const SNAPSHOT_SCHEMA: &str = "core-x/bench-snapshot.v1";
const REPORT_SCHEMA: &str = "core-x/bench-report.v1";

/// Min/avg/max over a series of real counter values.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Range {
    pub min: f64,
    pub avg: f64,
    pub max: f64,
}

impl Range {
    pub fn from_values(values: &[f64]) -> Option<Self> {
        let mut count = 0usize;
        let mut sum = 0.0;
        let mut min = f64::INFINITY;
        let mut max = f64::NEG_INFINITY;
        for &value in values {
            if value.is_finite() {
                count += 1;
                sum += value;
                min = min.min(value);
                max = max.max(value);
            }
        }
        if count == 0 {
            return None;
        }
        Some(Self {
            min,
            avg: sum / count as f64,
            max,
        })
    }

    fn to_json(self) -> String {
        format!(
            "{{\"min\":{},\"avg\":{},\"max\":{}}}",
            json::number(self.min),
            json::number(self.avg),
            json::number(self.max)
        )
    }
}

/// Aggregated view of a sample run.
#[derive(Debug, Default, Clone)]
pub struct Summary {
    pub cpu_busy_percent: Option<Range>,
    pub memory_available_gib: Option<Range>,
    pub memory_used_percent: Option<Range>,
    pub gpu_utilization_percent: Option<Range>,
    pub storage_read_bytes_per_sec: Option<Range>,
    pub storage_write_bytes_per_sec: Option<Range>,
    pub dpc_percent: Option<Range>,
    pub interrupt_percent: Option<Range>,
    pub process_count: Option<Range>,
}

impl Summary {
    pub fn from_snapshots(snapshots: &[Snapshot]) -> Self {
        let mut cpu = Vec::new();
        let mut available = Vec::new();
        let mut used = Vec::new();
        let mut gpu = Vec::new();
        let mut read = Vec::new();
        let mut write = Vec::new();
        let mut dpc = Vec::new();
        let mut interrupt = Vec::new();
        let mut processes = Vec::new();

        for snapshot in snapshots {
            if let (Some(busy), Some(_)) = (snapshot.cpu_busy_percent, snapshot.cpu_idle_percent) {
                cpu.push(f64::from(busy));
            }
            if let Some(memory) = snapshot.memory {
                available.push(memory.available_gib);
                used.push(f64::from(memory.used_percent));
            }
            if let Some(status) = snapshot.gpu {
                gpu.push(f64::from(status.utilization_percent));
            }
            if let Some(status) = snapshot.storage {
                read.push(status.read_bytes_per_sec);
                write.push(status.write_bytes_per_sec);
            }
            if let Some(status) = snapshot.latency {
                dpc.push(f64::from(status.dpc_percent));
                interrupt.push(f64::from(status.interrupt_percent));
            }
            if let Some(count) = snapshot.process_count {
                processes.push(count as f64);
            }
        }

        Self {
            cpu_busy_percent: Range::from_values(&cpu),
            memory_available_gib: Range::from_values(&available),
            memory_used_percent: Range::from_values(&used),
            gpu_utilization_percent: Range::from_values(&gpu),
            storage_read_bytes_per_sec: Range::from_values(&read),
            storage_write_bytes_per_sec: Range::from_values(&write),
            dpc_percent: Range::from_values(&dpc),
            interrupt_percent: Range::from_values(&interrupt),
            process_count: Range::from_values(&processes),
        }
    }

    pub fn to_json(&self) -> String {
        let fields: [(&str, Option<Range>); 9] = [
            ("cpu_busy_percent", self.cpu_busy_percent),
            ("memory_available_gib", self.memory_available_gib),
            ("memory_used_percent", self.memory_used_percent),
            ("gpu_utilization_percent", self.gpu_utilization_percent),
            (
                "storage_read_bytes_per_sec",
                self.storage_read_bytes_per_sec,
            ),
            (
                "storage_write_bytes_per_sec",
                self.storage_write_bytes_per_sec,
            ),
            ("dpc_percent", self.dpc_percent),
            ("interrupt_percent", self.interrupt_percent),
            ("process_count", self.process_count),
        ];
        let mut out = String::from("{");
        for (index, (name, value)) in fields.iter().enumerate() {
            if index > 0 {
                out.push(',');
            }
            out.push_str(&json::string(name));
            out.push(':');
            match value {
                Some(range) => out.push_str(&range.to_json()),
                None => out.push_str("null"),
            }
        }
        out.push('}');
        out
    }
}

/// One point-in-time view of the machine, built only from backend counters.
#[derive(Debug, Clone)]
pub struct Snapshot {
    pub unix_time_sec: u64,
    pub capabilities: Vec<&'static str>,
    pub cpu_busy_percent: Option<f32>,
    pub cpu_idle_percent: Option<f32>,
    pub memory: Option<MemorySummary>,
    pub memory_error: Option<String>,
    pub process_count: Option<usize>,
    pub process_working_set_bytes: Option<u64>,
    pub process_private_bytes: Option<u64>,
    pub process_error: Option<String>,
    pub gpu: Option<GpuStatus>,
    pub gpu_error: Option<String>,
    pub storage: Option<StorageStatus>,
    pub storage_error: Option<String>,
    pub latency: Option<LatencyStatus>,
    pub latency_error: Option<String>,
    pub volumes: Vec<VolumeInfo>,
    pub volumes_error: Option<String>,
}

impl Snapshot {
    pub fn to_json(&self) -> String {
        let mut out = String::from("{\"schema\":");
        out.push_str(&json::string(SNAPSHOT_SCHEMA));
        out.push_str(&format!(",\"unix_time_sec\":{}", self.unix_time_sec));

        out.push_str(",\"capabilities\":[");
        for (index, capability) in self.capabilities.iter().enumerate() {
            if index > 0 {
                out.push(',');
            }
            out.push_str(&json::string(capability));
        }
        out.push(']');

        out.push_str(",\"cpu\":");
        match (self.cpu_busy_percent, self.cpu_idle_percent) {
            (Some(busy), Some(idle)) => out.push_str(&format!(
                "{{\"available\":true,\"busy_percent\":{:.2},\"idle_percent\":{:.2}}}",
                busy, idle
            )),
            _ => out.push_str("{\"available\":false,\"reason\":\"cpu needs a second sample\"}"),
        }

        out.push_str(",\"memory\":");
        match self.memory {
            Some(memory) => out.push_str(&format!(
                "{{\"available\":true,\"total_gib\":{:.3},\"available_gib\":{:.3},\"used_percent\":{:.2},\"commit_used_gib\":{:.3},\"commit_limit_gib\":{:.3},\"cached_gib\":{:.3}}}",
                memory.total_gib,
                memory.available_gib,
                memory.used_percent,
                memory.commit_used_gib,
                memory.commit_limit_gib,
                memory.cached_gib
            )),
            None => out.push_str(&unavailable(self.memory_error.as_deref())),
        }

        out.push_str(",\"processes\":");
        match self.process_count {
            Some(count) => out.push_str(&format!(
                "{{\"available\":true,\"count\":{},\"working_set_bytes\":{},\"private_bytes\":{}}}",
                count,
                json::opt_u64(self.process_working_set_bytes),
                json::opt_u64(self.process_private_bytes)
            )),
            None => out.push_str(&unavailable(self.process_error.as_deref())),
        }

        out.push_str(",\"gpu\":");
        match self.gpu {
            Some(gpu) => out.push_str(&format!(
                "{{\"available\":true,\"utilization_percent\":{:.2},\"dedicated_used_bytes\":{},\"dedicated_limit_bytes\":{},\"shared_used_bytes\":{}}}",
                gpu.utilization_percent,
                json::opt_u64(gpu.dedicated_used_bytes),
                json::opt_u64(gpu.dedicated_limit_bytes),
                json::opt_u64(gpu.shared_used_bytes)
            )),
            None => out.push_str(&unavailable(self.gpu_error.as_deref())),
        }

        out.push_str(",\"storage\":");
        match self.storage {
            Some(storage) => out.push_str(&format!(
                "{{\"available\":true,\"read_bytes_per_sec\":{},\"write_bytes_per_sec\":{},\"avg_read_seconds\":{},\"avg_write_seconds\":{},\"queue_length\":{}}}",
                json::number(storage.read_bytes_per_sec),
                json::number(storage.write_bytes_per_sec),
                json::opt_f64(storage.avg_read_seconds),
                json::opt_f64(storage.avg_write_seconds),
                json::opt_f64(storage.queue_length)
            )),
            None => out.push_str(&unavailable(self.storage_error.as_deref())),
        }

        out.push_str(",\"latency\":");
        match self.latency {
            Some(latency) => out.push_str(&format!(
                "{{\"available\":true,\"dpc_percent\":{:.2},\"interrupt_percent\":{:.2},\"dpc_rate_per_sec\":{}}}",
                latency.dpc_percent,
                latency.interrupt_percent,
                json::opt_f64(latency.dpc_rate_per_sec)
            )),
            None => out.push_str(&unavailable(self.latency_error.as_deref())),
        }

        out.push_str(",\"volumes\":");
        match &self.volumes_error {
            Some(error) => out.push_str(&format!(
                "{{\"available\":false,\"error\":{}}}",
                json::string(error)
            )),
            None => {
                out.push('[');
                for (index, volume) in self.volumes.iter().enumerate() {
                    if index > 0 {
                        out.push(',');
                    }
                    out.push_str(&format!(
                        "{{\"root\":{},\"total_bytes\":{},\"free_bytes\":{}}}",
                        json::string(&volume.root),
                        volume.total_bytes,
                        volume.free_bytes
                    ));
                }
                out.push(']');
            }
        }

        out.push('}');
        out
    }
}

fn unavailable(error: Option<&str>) -> String {
    format!(
        "{{\"available\":false,\"error\":{}}}",
        json::string(error.unwrap_or("unavailable"))
    )
}

fn split<T>(result: CxResult<T>) -> (Option<T>, Option<String>) {
    match result {
        Ok(value) => (Some(value), None),
        Err(error) => (None, Some(error.to_string())),
    }
}

/// Owns the backend and the stateful CPU sampler; every call is a real query.
pub struct Sampler {
    backend: SystemBackend,
    cpu: CpuSampler,
}

impl Sampler {
    pub fn new() -> Self {
        Self {
            backend: system_backend(),
            cpu: CpuSampler::new(),
        }
    }

    pub fn backend(&self) -> &SystemBackend {
        &self.backend
    }

    pub fn snapshot(&mut self) -> Snapshot {
        let backend = &self.backend;
        let cpu = self.cpu.sample(backend.scheduler).ok().flatten();
        let (memory, memory_error) = match MemorySummary::read(backend.memory) {
            Ok(summary) => (Some(summary), None),
            Err(error) => (None, Some(error.to_string())),
        };
        let (process_count, process_working_set_bytes, process_private_bytes, process_error) =
            match backend.processes.list_processes() {
                Ok(processes) => (
                    Some(processes.len()),
                    Some(processes.iter().map(|p| p.working_set_bytes).sum::<u64>()),
                    Some(processes.iter().map(|p| p.private_bytes).sum::<u64>()),
                    None,
                ),
                Err(error) => (None, None, None, Some(error.to_string())),
            };
        let (gpu, gpu_error) = split(backend.counters.gpu_status());
        let (storage, storage_error) = split(backend.counters.storage_status());
        let (latency, latency_error) = split(backend.counters.latency_status());
        let (volumes, volumes_error) = match backend.filesystem.volumes() {
            Ok(volumes) => (volumes, None),
            Err(error) => (Vec::new(), Some(error.to_string())),
        };

        Snapshot {
            unix_time_sec: SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|duration| duration.as_secs())
                .unwrap_or(0),
            capabilities: backend
                .info
                .capabilities
                .iter()
                .map(|capability| capability.as_str())
                .collect(),
            cpu_busy_percent: cpu.map(|usage| usage.busy_percent),
            cpu_idle_percent: cpu.map(|usage| usage.idle_percent),
            memory,
            memory_error,
            process_count,
            process_working_set_bytes,
            process_private_bytes,
            process_error,
            gpu,
            gpu_error,
            storage,
            storage_error,
            latency,
            latency_error,
            volumes,
            volumes_error,
        }
    }
}

pub fn collect_samples(sampler: &mut Sampler, count: usize, interval_ms: u64) -> Vec<Snapshot> {
    let mut snapshots = Vec::with_capacity(count);
    for index in 0..count {
        if index > 0 && interval_ms > 0 {
            std::thread::sleep(Duration::from_millis(interval_ms));
        }
        snapshots.push(sampler.snapshot());
    }
    snapshots
}

pub fn report_json(
    sampler: &Sampler,
    snapshots: &[Snapshot],
    interval_ms: u64,
    duration_ms: u128,
) -> String {
    let summary = Summary::from_snapshots(snapshots);
    let info = &sampler.backend().info;
    let mut out = String::from("{\"schema\":");
    out.push_str(&json::string(REPORT_SCHEMA));
    out.push_str(&format!(
        ",\"backend\":{},\"contract\":{},\"interval_ms\":{},\"sample_count\":{},\"duration_ms\":{}",
        json::string(info.name),
        json::string(&info.contract.to_string()),
        interval_ms,
        snapshots.len(),
        duration_ms
    ));
    out.push_str(",\"summary\":");
    out.push_str(&summary.to_json());
    out.push_str(",\"snapshots\":[");
    for (index, snapshot) in snapshots.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str(&snapshot.to_json());
    }
    out.push_str("]}");
    out
}

// ---------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------

pub fn cli(args: Vec<String>) -> ExitCode {
    let Some(command) = args.first().map(String::as_str) else {
        print_help();
        return ExitCode::SUCCESS;
    };
    let json_path = flag_value(&args, "--json");
    let result = match command {
        "snapshot" => run_snapshot(),
        "inventory" => Ok(crate::inventory::report()),
        "budget" => number_flag(&args, "--delay-sec", 0).and_then(crate::budget::report),
        "sample" => run_sample(&args),
        "frames" => run_frames(&args),
        "help" | "--help" | "-h" => {
            print_help();
            return ExitCode::SUCCESS;
        }
        "version" | "--version" => {
            println!("cx-bench {}", env!("CARGO_PKG_VERSION"));
            return ExitCode::SUCCESS;
        }
        other => Err(format!("unknown command: {other} (try `cx-bench help`)")),
    };
    match result {
        Ok(payload) => {
            if let Some(path) = json_path {
                let nt = cx_nt_backend::NtBackend;
                if let Err(error) = nt.create_file(std::path::Path::new(&path), payload.as_bytes()) {
                    eprintln!("cx-bench: cannot write {path}: {error}");
                    return ExitCode::from(1);
                }
                println!("wrote {path} ({} bytes)", payload.len());
            } else {
                println!("{payload}");
            }
            ExitCode::SUCCESS
        }
        Err(message) => {
            eprintln!("cx-bench: {message}");
            ExitCode::from(2)
        }
    }
}

fn flag_value(args: &[String], name: &str) -> Option<String> {
    args.iter()
        .position(|arg| arg == name)
        .and_then(|index| args.get(index + 1))
        .cloned()
}

fn number_flag(args: &[String], name: &str, default: u64) -> Result<u64, String> {
    match flag_value(args, name) {
        None => Ok(default),
        Some(raw) => raw
            .parse::<u64>()
            .map_err(|_| format!("invalid value for {name}: {raw}")),
    }
}

fn run_snapshot() -> Result<String, String> {
    let mut sampler = Sampler::new();
    Ok(sampler.snapshot().to_json())
}

fn run_sample(args: &[String]) -> Result<String, String> {
    let samples = number_flag(args, "--samples", 5)?;
    let interval_ms = number_flag(args, "--interval-ms", 500)?;
    if samples == 0 || samples > 10_000 {
        return Err("--samples must be in 1..=10000".to_string());
    }
    if interval_ms > 60_000 {
        return Err("--interval-ms must be <= 60000".to_string());
    }
    let mut sampler = Sampler::new();
    let started = SystemTime::now();
    let snapshots = collect_samples(&mut sampler, samples as usize, interval_ms);
    let duration_ms = started
        .elapsed()
        .map(|elapsed| elapsed.as_millis())
        .unwrap_or(0);
    Ok(report_json(&sampler, &snapshots, interval_ms, duration_ms))
}

fn run_frames(args: &[String]) -> Result<String, String> {
    let path = args
        .get(1)
        .filter(|arg| !arg.starts_with("--"))
        .ok_or_else(|| "usage: cx-bench frames <file> [--json <path>]".to_string())?;
    let text = fs::read_to_string(path).map_err(|error| format!("cannot read {path}: {error}"))?;
    let samples = frames::parse_frametimes(&text)?;
    if samples.is_empty() {
        return Err(format!("{path}: no frametime values found"));
    }
    let mut log = FrameLog::new();
    for ms in samples {
        log.record(ms).map_err(|error| error.to_string())?;
    }
    let stats = log
        .stats()
        .ok_or_else(|| "no frametime statistics".to_string())?;
    Ok(frames::stats_json(&stats))
}

fn print_help() {
    println!(
        "cx-bench {} — Core X benchmark suite\n\n\
         USAGE:\n  \
           cx-bench inventory [--json <new-path>]\n  \
          cx-bench snapshot [--json <path>]\n  \
          cx-bench budget [--delay-sec 600] [--json <new-path>]\n  \
           cx-bench sample [--samples N] [--interval-ms M] [--json <path>]\n  \
           cx-bench frames <file> [--json <path>]\n  \
           cx-bench version\n\n\
         snapshot  one snapshot of CPU, memory, processes, GPU, storage, latency and volumes\n\
         sample    N snapshots with a min/avg/max summary (default: 5 samples, 500 ms apart)\n\
         frames    frame-time statistics (1% / 0.1% low) from a text log, one ms value per line",
        env!("CARGO_PKG_VERSION")
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    fn snapshot_with(cpu: Option<f32>, available_gib: f64, gpu: Option<f32>) -> Snapshot {
        Snapshot {
            unix_time_sec: 1,
            capabilities: vec!["gpu.counters"],
            cpu_busy_percent: cpu,
            cpu_idle_percent: cpu.map(|value| 100.0 - value),
            memory: Some(MemorySummary {
                total_gib: 16.0,
                available_gib,
                used_percent: 50.0,
                commit_used_gib: 4.0,
                commit_limit_gib: 20.0,
                cached_gib: 1.0,
            }),
            memory_error: None,
            process_count: Some(100),
            process_working_set_bytes: Some(1),
            process_private_bytes: Some(1),
            process_error: None,
            gpu: gpu.map(|utilization| GpuStatus {
                utilization_percent: utilization,
                dedicated_used_bytes: Some(1),
                dedicated_limit_bytes: None,
                shared_used_bytes: None,
            }),
            gpu_error: if gpu.is_some() {
                None
            } else {
                Some("not supported".to_string())
            },
            storage: None,
            storage_error: Some("not supported".to_string()),
            latency: None,
            latency_error: Some("not supported".to_string()),
            volumes: Vec::new(),
            volumes_error: None,
        }
    }

    #[test]
    fn summary_computes_min_avg_max() {
        let samples = vec![
            snapshot_with(Some(10.0), 8.0, Some(20.0)),
            snapshot_with(Some(30.0), 6.0, Some(40.0)),
            snapshot_with(None, 7.0, None),
        ];
        let summary = Summary::from_snapshots(&samples);
        let cpu = summary.cpu_busy_percent.expect("cpu range");
        assert_eq!(cpu.min, 10.0);
        assert_eq!(cpu.max, 30.0);
        assert_eq!(cpu.avg, 20.0);
        let available = summary.memory_available_gib.expect("memory range");
        assert_eq!(available.min, 6.0);
        assert_eq!(available.max, 8.0);
        assert_eq!(available.avg, 7.0);
        let gpu = summary.gpu_utilization_percent.expect("gpu range");
        assert_eq!(gpu.min, 20.0);
        assert_eq!(gpu.avg, 30.0);
        assert_eq!(gpu.max, 40.0);
    }

    #[test]
    fn snapshot_json_marks_unavailable_counters_without_zeroes() {
        let snapshot = snapshot_with(None, 8.0, None);
        let text = snapshot.to_json();
        assert!(text.contains("\"cpu\":{\"available\":false"));
        assert!(text.contains("\"gpu\":{\"available\":false,\"error\":\"not supported\"}"));
        assert!(text.contains("\"latency\":{\"available\":false"));
        assert!(text.contains("\"available_gib\":8.000"));
    }

    #[test]
    fn report_json_contains_summary_and_snapshots() {
        let mut sampler = Sampler::new();
        let snapshot = snapshot_with(Some(12.5), 7.5, Some(5.0));
        let report = report_json(&sampler, &[snapshot], 250, 12);
        assert!(report.contains("\"schema\":\"core-x/bench-report.v1\""));
        assert!(report.contains("\"sample_count\":1"));
        assert!(report.contains("\"cpu_busy_percent\":{\"min\":12.5000"));
        assert!(report.contains("\"snapshots\":[{"));
        let _ = sampler.snapshot();
    }
}

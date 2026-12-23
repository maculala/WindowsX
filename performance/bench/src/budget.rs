//! Memory in use and occupied system volume. No PowerShell or PDH warm-up.
use crate::json;
use cx_contracts::{FileSystem, MemoryManager, VolumeInfo};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const RAM: u64 = 500 * 1024 * 1024;
const DISK: u64 = 5 * 1024 * 1024 * 1024;

fn used(total: u64, free: u64) -> Result<u64, String> {
    if total == 0 || free > total {
        return Err("invalid resource counters".into());
    }
    Ok(total - free)
}

fn occupied(volumes: &[VolumeInfo], root: &str) -> Result<u64, String> {
    let v = volumes
        .iter()
        .find(|v| v.root.eq_ignore_ascii_case(root))
        .ok_or_else(|| format!("no data for system volume {root}"))?;
    used(v.total_bytes, v.free_bytes)
}

fn metric(value: u64, limit: u64) -> String {
    format!(
        r#"{{"used_bytes":{value},"target_bytes":{limit},"within_target":{},"over_bytes":{}}}"#,
        value <= limit,
        value.saturating_sub(limit)
    )
}

pub fn report(delay: u64) -> Result<String, String> {
    if delay > 86400 {
        return Err("delay must be between 0 and 86400 seconds".into());
    }
    let root = format!(
        "{}\\",
        std::env::var("SystemDrive").map_err(|e| e.to_string())?
    );
    let nt = cx_nt_backend::NtBackend;
    std::thread::sleep(Duration::from_secs(delay));
    let m = nt.memory_status().map_err(|e| e.to_string())?;
    let timestamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|e| e.to_string())?
        .as_secs();
    let ram = used(m.total_bytes, m.available_bytes)?;
    let disk = occupied(&nt.volumes().map_err(|e| e.to_string())?, &root)?;
    Ok(format!(
        concat!(
            r#"{{"schema":"core-x/budget.v1","unix_time_sec":{},"delay_sec":{},"#,
            r#""root":{},"ram":{},"system_volume":{}}}"#
        ),
        timestamp,
        delay,
        json::string(&root),
        metric(ram, RAM),
        metric(disk, DISK)
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exact_boundary_and_one_byte_over() {
        assert!(metric(RAM, RAM).contains("\"within_target\":true"));
        assert!(metric(DISK + 1, DISK).contains("\"over_bytes\":1"));
        assert!(metric(DISK + 1, DISK).contains("\"within_target\":false"));
    }
    #[test]
    fn system_volume_is_selected_by_root() {
        let v = [VolumeInfo {
            root: "E:\\".into(),
            total_bytes: 12,
            free_bytes: 5,
        }];
        assert_eq!(occupied(&v, "e:\\").unwrap(), 7);
        assert!(occupied(&v, "C:\\").is_err());
    }
    #[test]
    fn invalid_samples_do_not_pass() {
        assert!(used(0, 0).is_err());
        assert!(used(4, 5).is_err());
        assert!(report(86401).is_err());
    }
}

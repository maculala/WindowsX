use serde_json::{json, Value};

use crate::api_server::map_err;

pub fn processes() -> Result<Value, (i64, String)> {
    let backend = cx_nt_backend::system_backend();
    let processes = backend.processes.list_processes().map_err(map_err)?;
    Ok(Value::Array(
        processes
            .iter()
            .map(|process| {
                json!({
                    "pid": process.pid,
                    "parent_pid": process.parent_pid,
                    "name": process.name,
                    "working_set_bytes": process.working_set_bytes,
                    "private_bytes": process.private_bytes,
                    "thread_count": process.thread_count,
                    "restricted": process.restricted
                })
            })
            .collect(),
    ))
}

pub fn snapshot() -> Result<Value, (i64, String)> {
    let backend = cx_nt_backend::system_backend();
    let memory = backend.memory.memory_status().map_err(map_err)?;
    let cpu = backend.scheduler.cpu_times().map_err(map_err)?;
    let volumes = backend.filesystem.volumes().map_err(map_err)?;
    let services = backend.services.list_services().map_err(map_err)?;
    let processes = backend.processes.list_processes().map_err(map_err)?;

    let mut top: Vec<_> = processes.iter().collect();
    top.sort_by(|a, b| b.working_set_bytes.cmp(&a.working_set_bytes));
    let top: Vec<Value> = top
        .iter()
        .take(12)
        .map(|process| {
            json!({
                "pid": process.pid,
                "name": process.name,
                "working_set_bytes": process.working_set_bytes
            })
        })
        .collect();

    let running_services = services.iter().filter(|service| service.running).count();
    let volumes: Vec<Value> = volumes
        .iter()
        .map(|volume| {
            json!({
                "root": volume.root,
                "total_bytes": volume.total_bytes,
                "free_bytes": volume.free_bytes
            })
        })
        .collect();

    Ok(json!({
        "memory": {
            "total_bytes": memory.total_bytes,
            "available_bytes": memory.available_bytes,
            "used_bytes": memory.total_bytes.saturating_sub(memory.available_bytes),
            "commit_limit_bytes": memory.commit_limit_bytes,
            "commit_used_bytes": memory.commit_used_bytes
        },
        "cpu_times": {
            "idle_100ns": cpu.idle_100ns,
            "kernel_100ns": cpu.kernel_100ns,
            "user_100ns": cpu.user_100ns
        },
        "process_count": processes.len(),
        "top_processes": top,
        "service_total": services.len(),
        "service_running": running_services,
        "volumes": volumes,
        "backend": {
            "name": backend.info.name,
            "contract": backend.info.contract.to_string()
        }
    }))
}

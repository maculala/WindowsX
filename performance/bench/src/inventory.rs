//! One-shot inventory. No names of users, hardware serials, MAC addresses or paths in reports.
use cx_contracts::*;
use crate::json::string;

fn section<T>(result: CxResult<T>, render: impl FnOnce(T) -> String) -> String {
    match result {
        Ok(value) => format!(r#"{{"available":true,{}}}"#, render(value)),
        Err(error) => format!(r#"{{"available":false,"error":{}}}"#,string(&error.to_string())),
    }
}

pub fn report() -> String {
    render_inventory(&cx_nt_backend::system_backend())
}

fn render_inventory(nt: &SystemBackend) -> String {
    let memory = section(nt.memory.memory_status(), |m| format!(
        r#""total_bytes":{},"available_bytes":{},"commit_bytes":{}"#,
        m.total_bytes,m.available_bytes,m.commit_used_bytes));
    let processes = section(nt.processes.list_processes(), |all| {
        let count = |name:&str| all.iter().filter(|p| p.name.eq_ignore_ascii_case(name)).count();
        let working_set = all.iter().filter(|p| p.name.eq_ignore_ascii_case("cx-desktop.exe") && !p.restricted)
            .map(|p|p.working_set_bytes).reduce(|a,b|a+b);
        format!(r#""visible":{},"desktop":{},"explorer":{},"desktop_ws_bytes":{}"#,
            all.len(), count("cx-desktop.exe"),count("explorer.exe"),crate::json::opt_u64(working_set))
    });
    let services = section(nt.services.list_services(), |all| {
        let running=all.iter().filter(|s|s.running).count();
        let hosts=all.iter().filter(|s|s.running).filter_map(|s|s.pid)
            .collect::<std::collections::BTreeSet<_>>().len();
        format!(r#""visible":{},"running":{},"visible_host_processes":{}"#,all.len(),running,hosts)
    });
    let devices = section(nt.devices.list_devices(), |d| format!(r#""present":{}"#,d.len()));
    let network = section(nt.networking.interfaces(), |n| format!(r#""total":{},"up":{}"#,
        n.len(),n.iter().filter(|a|a.up).count()));
    let token = section(nt.security.current_identity(), |i| format!(r#""elevated":{}"#,i.elevated));
    format!(concat!(r#"{{"schema":"core-x/inventory.v1","contract":"{}","memory":{},"processes":{},"#,
        r#""services":{},"devices":{},"network":{},"token":{}}}"#),
        CONTRACT_VERSION,memory,processes,services,devices,network,token)
}

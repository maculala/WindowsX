use serde_json::{json, Value};

use crate::api_server::map_err;

pub enum Action {
    Start,
    Stop,
    Restart,
}

pub fn list() -> Result<Value, (i64, String)> {
    let backend = cx_nt_backend::system_backend();
    let services = backend.services.list_services().map_err(map_err)?;
    Ok(Value::Array(
        services
            .iter()
            .map(|service| {
                json!({
                    "name": service.name,
                    "display_name": service.display_name,
                    "running": service.running,
                    "pid": service.pid
                })
            })
            .collect(),
    ))
}

pub fn control(params: &Value, action: Action) -> Result<Value, (i64, String)> {
    let name = params
        .get("name")
        .and_then(Value::as_str)
        .ok_or_else(|| (-32602, "service action needs string param 'name'".to_string()))?;
    let backend = cx_nt_backend::system_backend();
    match action {
        Action::Start => backend.services.start_service(name).map_err(map_err)?,
        Action::Stop => backend.services.stop_service(name).map_err(map_err)?,
        Action::Restart => backend.services.restart_service(name).map_err(map_err)?,
    }
    let services = backend.services.list_services().map_err(map_err)?;
    let service = services
        .iter()
        .find(|service| service.name.eq_ignore_ascii_case(name));
    Ok(json!({
        "name": name,
        "running": service.map(|service| service.running),
        "pid": service.and_then(|service| service.pid)
    }))
}

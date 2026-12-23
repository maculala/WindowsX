use cx_contracts::{Capability, CxError};
use serde_json::{json, Value};

use crate::config::ConfigStore;
use crate::{diagnostics, service_manager};

pub struct State {
    pub config: ConfigStore,
}

impl State {
    pub fn new() -> Self {
        Self {
            config: ConfigStore::default(),
        }
    }
}

pub fn map_err(error: CxError) -> (i64, String) {
    match error {
        CxError::NotSupported(cap) => (-32002, format!("not supported: {cap}")),
        CxError::AccessDenied(op) => (-32001, format!("access denied: {op}")),
        CxError::NotFound(what) => (-32004, format!("not found: {what}")),
        CxError::InvalidArgument(why) => (-32602, format!("invalid argument: {why}")),
        CxError::Backend(code) => (-32000, format!("backend error: {code}")),
    }
}

fn invalid(message: &str) -> (i64, String) {
    (-32602, message.to_string())
}

pub fn handle(request: &Value, state: &State) -> Value {
    let id = request.get("id").cloned().unwrap_or(Value::Null);
    let method = request.get("method").and_then(Value::as_str).unwrap_or("");
    let params = request.get("params").cloned().unwrap_or(Value::Null);
    match dispatch(method, &params, state) {
        Ok(result) => json!({"jsonrpc": "2.0", "id": id, "result": result}),
        Err((code, message)) => {
            json!({"jsonrpc": "2.0", "id": id, "error": {"code": code, "message": message}})
        }
    }
}

pub fn dispatch(method: &str, params: &Value, state: &State) -> Result<Value, (i64, String)> {
    match method {
        "ping" => Ok(json!({
            "pong": true,
            "service": "CoreX.System",
            "version": env!("CARGO_PKG_VERSION")
        })),
        "backend.info" => {
            let backend = cx_nt_backend::system_backend();
            let mut caps = Vec::new();
            for cap in Capability::ALL {
                if backend.supports(cap) {
                    caps.push(cap.as_str());
                }
            }
            Ok(json!({
                "name": backend.info.name,
                "contract": backend.info.contract.to_string(),
                "capabilities": caps
            }))
        }
        "diagnostics.snapshot" => diagnostics::snapshot(),
        "processes.list" => diagnostics::processes(),
        "services.list" => service_manager::list(),
        "services.start" => service_manager::control(params, service_manager::Action::Start),
        "services.stop" => service_manager::control(params, service_manager::Action::Stop),
        "services.restart" => service_manager::control(params, service_manager::Action::Restart),
        "config.get" => state.config.get(),
        "config.set" => {
            let key = params
                .get("key")
                .and_then(Value::as_str)
                .ok_or_else(|| invalid("config.set needs string param 'key'"))?;
            let value = params
                .get("value")
                .cloned()
                .ok_or_else(|| invalid("config.set needs param 'value'"))?;
            state.config.set(key, value)
        }
        "config.rollback" => state.config.rollback(),
        _ => Err((-32601, format!("method not found: {method}"))),
    }
}

mod api_server;
mod config;
mod diagnostics;
mod ipc;
mod service_manager;

use std::env;

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut pipe = r"\\.\pipe\corex.system".to_string();
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--pipe" => {
                if let Some(value) = args.get(i + 1) {
                    pipe = value.clone();
                    i += 1;
                }
            }
            "--dump" => {
                let state = api_server::State::new();
                match api_server::dispatch("diagnostics.snapshot", &serde_json::Value::Null, &state) {
                    Ok(value) => println!("{}", value),
                    Err((code, message)) => {
                        eprintln!("error {code}: {message}");
                        std::process::exit(1);
                    }
                }
                return;
            }
            _ => {}
        }
        i += 1;
    }
    let state = api_server::State::new();
    eprintln!("corex-system: listening on {pipe}");
    if let Err(error) = ipc::serve(&pipe, state) {
        eprintln!("corex-system: {error}");
        std::process::exit(1);
    }
}

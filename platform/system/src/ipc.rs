use crate::api_server::{handle, State};
use serde_json::Value;
use std::ffi::c_void;
use std::fs::File;
use std::io::{BufRead, BufReader, Write};
use std::os::windows::ffi::OsStrExt;
use std::os::windows::io::{FromRawHandle, RawHandle};
use std::ptr;

type Handle = *mut c_void;

const PIPE_ACCESS_DUPLEX: u32 = 0x0000_0003;
const PIPE_TYPE_BYTE: u32 = 0x0000_0000;
const PIPE_READMODE_BYTE: u32 = 0x0000_0000;
const PIPE_WAIT: u32 = 0x0000_0000;
const PIPE_UNLIMITED_INSTANCES: u32 = 255;
const ERROR_PIPE_CONNECTED: i32 = 535;

extern "system" {
    fn CreateNamedPipeW(
        lp_name: *const u16,
        dw_open_mode: u32,
        dw_pipe_mode: u32,
        n_max_instances: u32,
        n_out_buffer_size: u32,
        n_in_buffer_size: u32,
        n_default_time_out: u32,
        lp_security_attributes: *mut c_void,
    ) -> Handle;
    fn ConnectNamedPipe(h_named_pipe: Handle, lp_overlapped: *mut c_void) -> i32;
    fn DisconnectNamedPipe(h_named_pipe: Handle) -> i32;
}

pub fn serve(pipe_name: &str, state: State) -> std::io::Result<()> {
    let wide: Vec<u16> = std::ffi::OsStr::new(pipe_name)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    loop {
        let raw = unsafe {
            CreateNamedPipeW(
                wide.as_ptr(),
                PIPE_ACCESS_DUPLEX,
                PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
                PIPE_UNLIMITED_INSTANCES,
                65_536,
                65_536,
                0,
                ptr::null_mut(),
            )
        };
        if raw.is_null() || raw as isize == -1 {
            return Err(std::io::Error::last_os_error());
        }
        let connected = unsafe { ConnectNamedPipe(raw, ptr::null_mut()) };
        if connected == 0 {
            let error = std::io::Error::last_os_error();
            if error.raw_os_error() != Some(ERROR_PIPE_CONNECTED) {
                unsafe {
                    DisconnectNamedPipe(raw);
                }
                unsafe {
                    drop(File::from_raw_handle(raw as RawHandle));
                }
                continue;
            }
        }
        let mut file = unsafe { File::from_raw_handle(raw as RawHandle) };
        let reader_file = file.try_clone()?;
        let mut reader = BufReader::new(reader_file);
        let mut line = String::new();
        loop {
            line.clear();
            match reader.read_line(&mut line) {
                Ok(0) => break,
                Ok(_) => {
                    let response = match serde_json::from_str::<Value>(line.trim()) {
                        Ok(request) => handle(&request, &state),
                        Err(error) => serde_json::json!({
                            "jsonrpc": "2.0",
                            "id": null,
                            "error": {"code": -32700, "message": format!("parse error: {error}")}
                        }),
                    };
                    if writeln!(file, "{response}").is_err() || file.flush().is_err() {
                        break;
                    }
                }
                Err(_) => break,
            }
        }
        unsafe {
            DisconnectNamedPipe(raw);
        }
        drop(file);
    }
}

//! NT-specific read-only local inventory. Each snapshot owns all strings.
use super::{ffi::Handle, from_wide, wide, NtBackend, OwnedHandle};
use cx_contracts::*;
use std::{mem::size_of, ptr::{null, null_mut}};

#[link(name = "advapi32")]
extern "system" {
    fn OpenSCManagerW(machine: *const u16, db: *const u16, access: u32) -> Handle;
    fn CloseServiceHandle(handle: Handle) -> i32;
    fn OpenServiceW(scm: Handle, name: *const u16, access: u32) -> Handle;
    fn StartServiceW(service: Handle, argc: u32, argv: *const *const u16) -> i32;
    fn ControlService(service: Handle, control: u32, status: *mut [u32; 7]) -> i32;
    fn EnumServicesStatusExW(scm: Handle, level: u32, kind: u32, state: u32,
        buffer: *mut u8, size: u32, needed: *mut u32, count: *mut u32,
        resume: *mut u32, group: *const u16) -> i32;
    fn GetUserNameW(buf: *mut u16, len: *mut u32) -> i32;
    fn OpenProcessToken(process: Handle, access: u32, token: *mut Handle) -> i32;
    fn GetTokenInformation(token: Handle, class: u32, data: *mut u32, size: u32, used: *mut u32) -> i32;
}
#[link(name = "kernel32")]
extern "system" {
    fn GetCurrentProcess() -> Handle;
}
#[link(name = "cfgmgr32")]
extern "system" {
    fn CM_Get_Device_ID_List_SizeW(size: *mut u32, filter: *const u16, flags: u32) -> u32;
    fn CM_Get_Device_ID_ListW(filter: *const u16, data: *mut u16, len: u32, flags: u32) -> u32;
    fn CM_Locate_DevNodeW(node: *mut u32, id: *const u16, flags: u32) -> u32;
    fn CM_Get_DevNode_Registry_PropertyW(node: u32, prop: u32, kind: *mut u32,
        data: *mut u16, len: *mut u32, flags: u32) -> u32;
}
#[link(name = "iphlpapi")]
extern "system" {
    fn GetIfTable(table: *mut u32, size: *mut u32, sorted: i32) -> u32;
}

fn win_error(op: &'static str) -> CxError {
    match std::io::Error::last_os_error().raw_os_error() {
        Some(5) => CxError::AccessDenied(op),
        Some(1060) => CxError::NotFound("service"), // ERROR_SERVICE_DOES_NOT_EXIST
        _ => CxError::Backend(op),
    }
}

impl SecurityManager for NtBackend {
    fn current_identity(&self) -> CxResult<UserIdentity> {
        let mut user = [0u16; 257];
        let mut len = user.len() as u32;
        let mut raw = null_mut();
        let (mut elevated, mut used) = (0, 0);
        unsafe {
            if GetUserNameW(user.as_mut_ptr(), &mut len) == 0 {
                return Err(win_error("GetUserNameW"));
            }
            if OpenProcessToken(GetCurrentProcess(), 8, &mut raw) == 0 {
                return Err(win_error("TOKEN_QUERY"));
            }
            let token = OwnedHandle::new(raw).ok_or(CxError::Backend("invalid token"))?;
            if GetTokenInformation(token.raw(), 20, &mut elevated, 4, &mut used) == 0 {
                return Err(win_error("TokenElevation"));
            }
        }
        Ok(UserIdentity {name: from_wide(&user), elevated: elevated != 0})
    }
}

#[repr(C)]
struct ServiceRow {
    name: *const u16,
    display: *const u16,
    // SERVICE_STATUS_PROCESS: type, state, controls, exits, checkpoint, hint, PID, flags.
    status: [u32; 9],
}
struct Manager(Handle);
impl Drop for Manager {
    fn drop(&mut self) { unsafe { CloseServiceHandle(self.0); } }
}

fn service_text(storage: &[usize], text: *const u16) -> CxResult<String> {
    let bad = CxError::Backend("invalid SCM string");
    let offset = (text as usize).checked_sub(storage.as_ptr() as usize).ok_or(bad.clone())?;
    let size = std::mem::size_of_val(storage);
    if offset >= size || offset % 2 != 0 { return Err(bad) }
    // Buffer is zero-initialized, aligned and retained until the row is copied.
    let rest = unsafe {
        std::slice::from_raw_parts(storage.as_ptr().cast::<u16>().add(offset/2), (size-offset)/2)
    };
    let end = rest.iter().position(|&s| s == 0).ok_or(bad)?;
    Ok(String::from_utf16_lossy(&rest[..end]))
}

impl SystemServices for NtBackend {
    fn list_services(&self) -> CxResult<Vec<ServiceInfo>> {
        let raw = unsafe { OpenSCManagerW(null(), null(), 4) }; // SC_MANAGER_ENUMERATE_SERVICE
        if raw.is_null() { return Err(win_error("OpenSCManagerW")); }
        let scm = Manager(raw);
        let mut result = Vec::new();
        const SIZE: usize = 256 * 1024;
        let mut buffer = vec![0usize; SIZE / size_of::<usize>()];
        let mut resume = 0;
        for _ in 0..128 {
            let previous = resume;
            let (mut needed, mut count) = (0, 0);
            let ok = unsafe {
                EnumServicesStatusExW(scm.0, 0, 0x30, 3, buffer.as_mut_ptr().cast(),
                    SIZE as u32, &mut needed, &mut count, &mut resume, null())
            };
            if ok == 0 {
                let code = std::io::Error::last_os_error().raw_os_error();
                if code == Some(5) {return Err(CxError::AccessDenied("service.list"));}
                if code != Some(234) || previous == resume {
                    return Err(CxError::Backend("EnumServicesStatusExW"));
                }
            }
            if count as usize > SIZE / size_of::<ServiceRow>() {
                return Err(CxError::Backend("SCM row count"));
            }
            let rows = unsafe {
                std::slice::from_raw_parts(buffer.as_ptr().cast::<ServiceRow>(), count as usize)
            };
            for row in rows {
                result.push(ServiceInfo {
                    name: service_text(&buffer, row.name)?,
                    display_name: service_text(&buffer, row.display)?,
                    running: row.status[1] == 4,
                    pid: (row.status[7] != 0 && matches!(row.status[1], 4 | 5 | 6 | 7))
                        .then_some(row.status[7]),
                });
            }
            if ok != 0 {return Ok(result);}
        }
        Err(CxError::Backend("SCM pagination limit"))
    }

    fn start_service(&self, name: &str) -> CxResult<()> {
        // NT-SPECIFIC: SCM is the NT service manager; the native backend will
        // expose its own service registry behind the same trait.
        let scm_handle = unsafe { OpenSCManagerW(null(), null(), 1) }; // SC_MANAGER_CONNECT
        if scm_handle.is_null() { return Err(win_error("OpenSCManagerW")); }
        let scm = Manager(scm_handle);
        let service = unsafe { OpenServiceW(scm.0, wide(name).as_ptr(), 0x10) }; // SERVICE_START
        if service.is_null() { return Err(win_error("OpenServiceW")); }
        let _service = Manager(service);
        if unsafe { StartServiceW(service, 0, null()) } == 0 {
            return Err(win_error("StartServiceW"));
        }
        Ok(())
    }

    fn stop_service(&self, name: &str) -> CxResult<()> {
        let scm_handle = unsafe { OpenSCManagerW(null(), null(), 1) };
        if scm_handle.is_null() { return Err(win_error("OpenSCManagerW")); }
        let scm = Manager(scm_handle);
        let service = unsafe { OpenServiceW(scm.0, wide(name).as_ptr(), 0x24) }; // STOP|QUERY_STATUS
        if service.is_null() { return Err(win_error("OpenServiceW")); }
        let _service = Manager(service);
        let mut status = [0u32; 7];
        if unsafe { ControlService(service, 1, &mut status) } == 0 {
            return Err(win_error("ControlService"));
        }
        Ok(())
    }

    fn restart_service(&self, name: &str) -> CxResult<()> {
        self.stop_service(name)?;
        // A start request may be rejected while the service is still stopping.
        let mut last = CxError::Backend("restart");
        for _ in 0..20 {
            match self.start_service(name) {
                Ok(()) => return Ok(()),
                Err(CxError::NotFound(_)) => return Err(last),
                Err(e) => last = e,
            }
            std::thread::sleep(std::time::Duration::from_millis(150));
        }
        Err(last)
    }
}

fn device_name(id: &str) -> String {
    let mut node = 0;
    if unsafe { CM_Locate_DevNodeW(&mut node, wide(id).as_ptr(), 0) } == 0 {
        for property in [13, 1] { // friendly name, description
            let mut value = [0u16; 512];
            let (mut kind, mut bytes) = (0, 1024);
            let result = unsafe {
                CM_Get_DevNode_Registry_PropertyW(node, property, &mut kind,
                    value.as_mut_ptr(), &mut bytes, 0)
            };
            if result == 0 && kind == 1 && value[0] != 0 {return from_wide(&value);}
        }
    }
    id.to_owned()
}

impl DeviceManager for NtBackend {
    fn list_devices(&self) -> CxResult<Vec<DeviceInfo>> {
        const PRESENT: u32 = 0x100;
        for _ in 0..3 {
            let mut n = 0;
            if unsafe { CM_Get_Device_ID_List_SizeW(&mut n, null(), PRESENT) } != 0 ||
                !(1..=8_388_608).contains(&n) {
                return Err(CxError::Backend("CM_Get_Device_ID_List_SizeW"));
            }
            let mut ids = vec![0u16; n as usize];
            match unsafe { CM_Get_Device_ID_ListW(null(), ids.as_mut_ptr(), n, PRESENT) } {
                26 => continue, // CR_BUFFER_SMALL after hotplug
                0 => {},
                _ => return Err(CxError::Backend("CM_Get_Device_ID_ListW")),
            }
            return Ok(ids.split(|&v| v == 0).take_while(|s| !s.is_empty()).map(|raw| {
                let id = String::from_utf16_lossy(raw);
                let category = match id.split('\\').next() {
                    Some("PCI") => "PCI", Some("USB") => "USB", Some("ACPI") => "ACPI",
                    Some("HID") => "HID", Some("BTHENUM") => "Bluetooth", _ => "other",
                };
                DeviceInfo { name:device_name(&id), id, category }
            }).collect());
        }
        Err(CxError::Backend("device list changed repeatedly"))
    }
}

#[repr(C)]
struct IfRow {
    name: [u16;256], index: u32, kind: u32, mtu: u32, speed: u32,
    address_len: u32, address: [u8;8], admin: u32, state: i32,
    counters: [u32;13], description_len: u32, description: [u8;256],
}
impl Networking for NtBackend {
    fn interfaces(&self) -> CxResult<Vec<NetworkInterfaceInfo>> {
        let mut size = 16384u32;
        for _ in 0..4 {
            if !(4..=16_777_216).contains(&size) {break;}
            let mut words = vec![0u32; (size as usize).div_ceil(4)];
            match unsafe { GetIfTable(words.as_mut_ptr(), &mut size, 1) } {
                122 => continue,
                0 => {},
                _ => return Err(CxError::Backend("GetIfTable")),
            }
            let count = words[0] as usize;
            if count > (words.len()-1)*4/size_of::<IfRow>() {break;}
            // MIB_IFTABLE starts with a DWORD count followed by 4-byte aligned rows.
            let rows = unsafe {
                std::slice::from_raw_parts(words.as_ptr().add(1).cast::<IfRow>(), count)
            };
            return Ok(rows.iter().map(|r| {
                let address = r.address.get(..r.address_len as usize).unwrap_or_default();
                let mac = address.iter().map(|b|format!("{b:02X}")).collect::<Vec<_>>().join(":");
                let name = from_wide(&r.name);
                NetworkInterfaceInfo { name: if name.is_empty() {format!("ifIndex {}", r.index)} else {name},
                    mac, up: r.state == 5 }
            }).collect());
        }
        Err(CxError::Backend("invalid or changing interface table"))
    }
}

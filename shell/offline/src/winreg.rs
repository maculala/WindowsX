//! Windows backend: loads offline SYSTEM/SOFTWARE hives with RegLoadKeyW and operates on them
//! through the native registry API. Used by corex-offline.exe in WinPE.

use crate::model::{Hive, RegValue};
use crate::registry::RegistryBackend;
use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::path::Path;
use windows_sys::Win32::Foundation::{
    ERROR_FILE_NOT_FOUND, ERROR_MORE_DATA, ERROR_NO_MORE_ITEMS, ERROR_SUCCESS,
};
use windows_sys::Win32::System::Registry::{
    RegCloseKey, RegCreateKeyExW, RegDeleteValueW, RegEnumKeyExW, RegLoadKeyW, RegOpenKeyExW,
    RegQueryValueExW, RegSetValueExW, RegUnLoadKeyW, HKEY, HKEY_LOCAL_MACHINE, KEY_READ,
    KEY_SET_VALUE, KEY_WRITE, REG_DWORD, REG_MULTI_SZ, REG_OPTION_NON_VOLATILE, REG_SZ,
};
use windows_sys::Win32::Security::{
    AdjustTokenPrivileges, LookupPrivilegeValueW, SE_PRIVILEGE_ENABLED, TOKEN_ADJUST_PRIVILEGES,
    TOKEN_PRIVILEGES, TOKEN_QUERY,
};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};

/// RegLoadKeyW requires SeRestorePrivilege; the privilege is present but disabled by default,
/// including in WinPE SYSTEM tokens.
fn enable_privilege(name: &str) {
    use std::mem::zeroed;
    use std::ptr::null_mut;
    unsafe {
        let mut token: windows_sys::Win32::Foundation::HANDLE = null_mut();
        if OpenProcessToken(
            GetCurrentProcess(),
            TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY,
            &mut token,
        ) == 0
        {
            return;
        }
        let wname = wide(name);
        let mut luid = zeroed();
        if LookupPrivilegeValueW(std::ptr::null(), wname.as_ptr(), &mut luid) != 0 {
            let mut tp: TOKEN_PRIVILEGES = zeroed();
            tp.PrivilegeCount = 1;
            tp.Privileges[0].Luid = luid;
            tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
            AdjustTokenPrivileges(token, 0, &tp, 0, null_mut(), null_mut());
        }
        windows_sys::Win32::Foundation::CloseHandle(token);
    }
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn wide_os(p: &Path) -> Vec<u16> {
    OsStr::new(p).encode_wide().chain(std::iter::once(0)).collect()
}

pub struct WinHiveRegistry {
    sys_mount: String,
    sw_mount: String,
    mounted: bool,
}

impl WinHiveRegistry {
    pub fn mount(system_hive: &Path, software_hive: &Path) -> Result<Self, String> {
        enable_privilege("SeRestorePrivilege");
        enable_privilege("SeBackupPrivilege");
        enable_privilege("SeTakeOwnershipPrivilege");
        let pid = std::process::id();
        let sys_mount = format!("CoreXOfflineSYSTEM{pid}");
        let sw_mount = format!("CoreXOfflineSOFTWARE{pid}");
        let sys_path = wide_os(system_hive);
        let code = unsafe { RegLoadKeyW(HKEY_LOCAL_MACHINE, wide(&sys_mount).as_ptr(), sys_path.as_ptr()) };
        if code != ERROR_SUCCESS {
            return Err(format!(
                "RegLoadKeyW(SYSTEM) failed: win32={code}; need administrator/SeRestorePrivilege and a valid hive at {}",
                system_hive.display()
            ));
        }
        let sw_path = wide_os(software_hive);
        let code = unsafe { RegLoadKeyW(HKEY_LOCAL_MACHINE, wide(&sw_mount).as_ptr(), sw_path.as_ptr()) };
        if code != ERROR_SUCCESS {
            unsafe {
                RegUnLoadKeyW(HKEY_LOCAL_MACHINE, wide(&sys_mount).as_ptr());
            }
            return Err(format!(
                "RegLoadKeyW(SOFTWARE) failed: win32={code}; need administrator/SeRestorePrivilege and a valid hive at {}",
                software_hive.display()
            ));
        }
        Ok(WinHiveRegistry {
            sys_mount,
            sw_mount,
            mounted: true,
        })
    }

    pub fn unmount(mut self) -> Result<(), String> {
        self.unload()
    }

    fn unload(&mut self) -> Result<(), String> {
        if !self.mounted {
            return Ok(());
        }
        let c1 = unsafe { RegUnLoadKeyW(HKEY_LOCAL_MACHINE, wide(&self.sys_mount).as_ptr()) };
        let c2 = unsafe { RegUnLoadKeyW(HKEY_LOCAL_MACHINE, wide(&self.sw_mount).as_ptr()) };
        self.mounted = false;
        if c1 != ERROR_SUCCESS || c2 != ERROR_SUCCESS {
            return Err(format!("RegUnLoadKeyW failed: SYSTEM={c1}, SOFTWARE={c2}"));
        }
        Ok(())
    }

    fn full_key(&self, hive: Hive, key: &str) -> Result<String, String> {
        let mount = match hive {
            Hive::System => &self.sys_mount,
            Hive::Software => &self.sw_mount,
            Hive::Hkcu => return Err("HKCU is not available offline".to_string()),
        };
        let k = key.trim_matches('\\');
        if k.is_empty() {
            Ok(mount.clone())
        } else {
            Ok(format!("{mount}\\{k}"))
        }
    }

    fn open(&self, hive: Hive, key: &str, sam: u32) -> Result<Option<HKEY>, String> {
        let full = self.full_key(hive, key)?;
        let mut h: HKEY = std::ptr::null_mut();
        let code = unsafe {
            RegOpenKeyExW(HKEY_LOCAL_MACHINE, wide(&full).as_ptr(), 0, sam, &mut h)
        };
        if code == ERROR_FILE_NOT_FOUND {
            return Ok(None);
        }
        if code != ERROR_SUCCESS {
            return Err(format!("RegOpenKeyExW({full}) failed: win32={code}"));
        }
        Ok(Some(h))
    }
}

impl Drop for WinHiveRegistry {
    fn drop(&mut self) {
        let _ = self.unload();
    }
}

fn decode_multi_sz(bytes: &[u8]) -> Vec<String> {
    let mut units: Vec<u16> = bytes
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    while units.last() == Some(&0) {
        units.pop();
    }
    let mut out = Vec::new();
    let mut cur: Vec<u16> = Vec::new();
    for u in units {
        if u == 0 {
            out.push(String::from_utf16_lossy(&cur));
            cur.clear();
        } else {
            cur.push(u);
        }
    }
    if !cur.is_empty() {
        out.push(String::from_utf16_lossy(&cur));
    }
    out
}

impl RegistryBackend for WinHiveRegistry {
    fn read_value(&self, hive: Hive, key: &str, name: &str) -> Result<Option<RegValue>, String> {
        let h = match self.open(hive, key, KEY_READ)? {
            Some(h) => h,
            None => return Ok(None),
        };
        let wname = wide(name);
        let mut ty: u32 = 0;
        let mut len: u32 = 0;
        let code = unsafe {
            RegQueryValueExW(h, wname.as_ptr(), std::ptr::null(), &mut ty, std::ptr::null_mut(), &mut len)
        };
        if code == ERROR_FILE_NOT_FOUND {
            unsafe { RegCloseKey(h) };
            return Ok(None);
        }
        if code != ERROR_SUCCESS {
            unsafe { RegCloseKey(h) };
            return Err(format!("RegQueryValueExW({key}\\{name}, size) failed: win32={code}"));
        }
        let mut buf = vec![0u8; len as usize];
        let mut len2 = len;
        let code = unsafe {
            RegQueryValueExW(
                h,
                wname.as_ptr(),
                std::ptr::null(),
                &mut ty,
                if buf.is_empty() { std::ptr::null_mut() } else { buf.as_mut_ptr() },
                &mut len2,
            )
        };
        unsafe { RegCloseKey(h) };
        if code != ERROR_SUCCESS {
            return Err(format!("RegQueryValueExW({key}\\{name}) failed: win32={code}"));
        }
        buf.truncate(len2 as usize);
        match ty {
            REG_DWORD => {
                if buf.len() < 4 {
                    return Err(format!("{key}\\{name}: REG_DWORD is shorter than 4 bytes"));
                }
                Ok(Some(RegValue::Dword(u32::from_le_bytes([buf[0], buf[1], buf[2], buf[3]]))))
            }
            REG_SZ => {
                let units: Vec<u16> = buf.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
                let trimmed: Vec<u16> = units.into_iter().take_while(|u| *u != 0).collect();
                Ok(Some(RegValue::Sz(String::from_utf16_lossy(&trimmed))))
            }
            REG_MULTI_SZ => Ok(Some(RegValue::MultiSz(decode_multi_sz(&buf)))),
            other => Err(format!("{key}\\{name}: unsupported registry type {other}")),
        }
    }

    fn write_value(&mut self, hive: Hive, key: &str, name: &str, value: &RegValue) -> Result<(), String> {
        let full = self.full_key(hive, key)?;
        let mut h: HKEY = std::ptr::null_mut();
        // Existing service keys (DPS, Wdi*, SecurityHealthService, ...) can deny KEY_CREATE_SUB_KEY
        // to administrators; setting a value only needs KEY_SET_VALUE. Create only when absent.
        let mut code = unsafe {
            RegOpenKeyExW(HKEY_LOCAL_MACHINE, wide(&full).as_ptr(), 0, KEY_SET_VALUE, &mut h)
        };
        if code == ERROR_FILE_NOT_FOUND {
            let mut disp: u32 = 0;
            code = unsafe {
                RegCreateKeyExW(
                    HKEY_LOCAL_MACHINE,
                    wide(&full).as_ptr(),
                    0,
                    std::ptr::null(),
                    REG_OPTION_NON_VOLATILE,
                    KEY_WRITE,
                    std::ptr::null(),
                    &mut h,
                    &mut disp,
                )
            };
            if code != ERROR_SUCCESS {
                return Err(format!("RegCreateKeyExW({full}) failed: win32={code}"));
            }
        } else if code != ERROR_SUCCESS {
            return Err(format!("RegOpenKeyExW({full}, KEY_SET_VALUE) failed: win32={code}"));
        }
        let (ty, data): (u32, Vec<u8>) = match value {
            RegValue::Dword(n) => (REG_DWORD, n.to_le_bytes().to_vec()),
            RegValue::Sz(s) => {
                let mut v: Vec<u16> = s.encode_utf16().collect();
                v.push(0);
                (REG_SZ, v.iter().flat_map(|u| u.to_le_bytes()).collect())
            }
            RegValue::MultiSz(list) => {
                let mut v: Vec<u16> = Vec::new();
                for s in list {
                    v.extend(s.encode_utf16());
                    v.push(0);
                }
                v.push(0);
                (REG_MULTI_SZ, v.iter().flat_map(|u| u.to_le_bytes()).collect())
            }
        };
        let code = unsafe {
            RegSetValueExW(
                h,
                wide(name).as_ptr(),
                0,
                ty,
                data.as_ptr(),
                data.len() as u32,
            )
        };
        unsafe { RegCloseKey(h) };
        if code != ERROR_SUCCESS {
            return Err(format!("RegSetValueExW({full}\\{name}) failed: win32={code}"));
        }
        Ok(())
    }

    fn delete_value(&mut self, hive: Hive, key: &str, name: &str) -> Result<(), String> {
        let h = match self.open(hive, key, KEY_SET_VALUE)? {
            Some(h) => h,
            None => return Ok(()),
        };
        let code = unsafe { RegDeleteValueW(h, wide(name).as_ptr()) };
        unsafe { RegCloseKey(h) };
        if code == ERROR_SUCCESS || code == ERROR_FILE_NOT_FOUND {
            Ok(())
        } else {
            Err(format!("RegDeleteValueW({key}\\{name}) failed: win32={code}"))
        }
    }

    fn subkey_names(&self, hive: Hive, key: &str) -> Result<Vec<String>, String> {
        let h = match self.open(hive, key, KEY_READ)? {
            Some(h) => h,
            None => return Ok(Vec::new()),
        };
        let mut out = Vec::new();
        let mut index: u32 = 0;
        loop {
            let mut buf = vec![0u16; 256];
            let mut len: u32 = buf.len() as u32;
            let code = unsafe {
                RegEnumKeyExW(
                    h,
                    index,
                    buf.as_mut_ptr(),
                    &mut len,
                    std::ptr::null(),
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                    std::ptr::null_mut(),
                )
            };
            if code == ERROR_NO_MORE_ITEMS {
                break;
            }
            if code == ERROR_MORE_DATA {
                let mut big = vec![0u16; 1024];
                let mut blen: u32 = big.len() as u32;
                let code2 = unsafe {
                    RegEnumKeyExW(
                        h,
                        index,
                        big.as_mut_ptr(),
                        &mut blen,
                        std::ptr::null(),
                        std::ptr::null_mut(),
                        std::ptr::null_mut(),
                        std::ptr::null_mut(),
                    )
                };
                if code2 != ERROR_SUCCESS {
                    unsafe { RegCloseKey(h) };
                    return Err(format!("RegEnumKeyExW({key}) failed: win32={code2}"));
                }
                out.push(String::from_utf16_lossy(&big[..blen as usize]));
            } else if code == ERROR_SUCCESS {
                out.push(String::from_utf16_lossy(&buf[..len as usize]));
            } else {
                unsafe { RegCloseKey(h) };
                return Err(format!("RegEnumKeyExW({key}) failed: win32={code}"));
            }
            index += 1;
        }
        unsafe { RegCloseKey(h) };
        out.sort_by(|a, b| a.to_ascii_lowercase().cmp(&b.to_ascii_lowercase()));
        Ok(out)
    }

    fn key_exists(&self, hive: Hive, key: &str) -> Result<bool, String> {
        Ok(self.open(hive, key, KEY_READ)?.is_some())
    }
}

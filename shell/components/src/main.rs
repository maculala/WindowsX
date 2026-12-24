//! Core X Components — native Win32 UI in Rust (no GPU/OpenGL dependency).
//! Each button calls C:\Windows\CoreX\CoreXComponents.ps1 -Action <name> (elevated backend).
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::ffi::c_void;
use std::process::Command;
use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{GetStockObject, COLOR_WINDOW, DEFAULT_GUI_FONT, HBRUSH};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const ROWS: &[(&str, &str, &str)] = &[
    ("Store", "Remove-Store", "Restore-Store"),
    ("Xbox / GamingServices / GameInput", "Remove-Xbox", "Restore-Xbox"),
    ("Photos / Calculator / Notepad / Paint / Terminal", "Remove-Apps", "Restore-Apps"),
    ("Microsoft Edge", "Remove-Edge", "Restore-Edge"),
    ("Windows Defender", "Remove-Defender", "Restore-Defender"),
    ("OneDrive", "Remove-OneDrive", "Restore-OneDrive"),
    ("SmartScreen", "Remove-SmartScreen", "Restore-SmartScreen"),
    ("BitLocker", "Remove-BitLocker", "Restore-BitLocker"),
    ("Hyper-V", "Remove-HyperV", "Restore-HyperV"),
    ("WSL2", "Remove-WSL", "Restore-WSL"),
    ("Speech", "Remove-Speech", "Restore-Speech"),
    ("Windows Update", "Remove-WU", "Restore-WU"),
    ("Print Spooler", "Remove-PrintSpooler", "Restore-PrintSpooler"),
    ("Windows Error Reporting", "Remove-WER", "Restore-WER"),
    ("Remote Registry", "Remove-RemoteRegistry", "Restore-RemoteRegistry"),
    ("Media Sharing", "Remove-MediaSharing", "Restore-MediaSharing"),
    ("Game DVR / Game Bar", "Remove-GameDVR", "Restore-GameDVR"),
    ("Hibernation", "Remove-Hibernation", "Restore-Hibernation"),
    ("Windows Search", "Remove-Search", "Restore-Search"),
    ("Background services", "Remove-BackgroundServices", "Restore-BackgroundServices"),
    ("Component Store (WinSxS)", "Remove-WinSxS", "Restore-WinSxS"),
];

fn w(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn run_action(name: &str) {
    let _ = Command::new("powershell.exe")
        .args([
            "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
            r"C:\Windows\CoreX\CoreXComponents.ps1", "-Action", name,
        ])
        .spawn();
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    match msg {
        WM_COMMAND => {
            let id = (wp & 0xffff) as usize;
            if (100..=143).contains(&id) {
                let idx = (id - 100) / 2;
                if idx < ROWS.len() {
                    run_action(if id % 2 == 0 { ROWS[idx].1 } else { ROWS[idx].2 });
                }
            }
            0
        }
        WM_DESTROY => {
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn main() {
    unsafe {
        let hinst = GetModuleHandleW(std::ptr::null());
        let cls_name = w("CoreXComponents");
        let title = w("Core X Components — удалить / вернуть");
        let wc = WNDCLASSW {
            style: 0,
            lpfnWndProc: Some(wndproc),
            cbClsExtra: 0,
            cbWndExtra: 0,
            hInstance: hinst,
            hIcon: 0 as _,
            hCursor: LoadCursorW(0 as _, IDC_ARROW),
            hbrBackground: (COLOR_WINDOW + 1) as HBRUSH,
            lpszMenuName: std::ptr::null(),
            lpszClassName: cls_name.as_ptr(),
        };
        RegisterClassW(&wc);
        let hwnd = CreateWindowExW(
            0, cls_name.as_ptr(), title.as_ptr(), WS_OVERLAPPEDWINDOW | WS_VISIBLE,
            CW_USEDEFAULT, CW_USEDEFAULT, 780, 700, std::ptr::null_mut(), std::ptr::null_mut(), hinst, std::ptr::null_mut(),
        );
        if hwnd.is_null() { return; }
        let font = GetStockObject(DEFAULT_GUI_FONT as i32);
        let static_cls = w("STATIC");
        let button_cls = w("BUTTON");
        let mut y = 12;
        for (i, (name, _, _)) in ROWS.iter().enumerate() {
            let label = w(name);
            let l = CreateWindowExW(0, static_cls.as_ptr(), label.as_ptr(), WS_CHILD | WS_VISIBLE,
                14, y, 400, 24, hwnd, std::ptr::null_mut(), hinst, std::ptr::null_mut());
            SendMessageW(l, WM_SETFONT, font as usize as WPARAM, 1);
            let del = w("Удалить");
            let b1 = CreateWindowExW(0, button_cls.as_ptr(), del.as_ptr(), WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON as u32,
                430, y - 2, 100, 28, hwnd, (100 + i * 2) as usize as HMENU, hinst, std::ptr::null_mut());
            SendMessageW(b1, WM_SETFONT, font as usize as WPARAM, 1);
            let res = w("Вернуть");
            let b2 = CreateWindowExW(0, button_cls.as_ptr(), res.as_ptr(), WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON as u32,
                540, y - 2, 100, 28, hwnd, (101 + i * 2) as usize as HMENU, hinst, std::ptr::null_mut());
            SendMessageW(b2, WM_SETFONT, font as usize as WPARAM, 1);
            y += 28;
        }
        let note = w("Store/Xbox/приложения — из payload; Edge — winget; OneDrive — установщик; WinSxS/BitLocker/фичи — ISO. Background services возвращает CDP/Wpn/Store/Xbox/диагностику. Действия требуют UAC.");
        let n = CreateWindowExW(0, static_cls.as_ptr(), note.as_ptr(), WS_CHILD | WS_VISIBLE,
            14, y + 8, 730, 42, hwnd, std::ptr::null_mut(), hinst, std::ptr::null_mut());
        SendMessageW(n, WM_SETFONT, font as usize as WPARAM, 1);
        ShowWindow(hwnd, SW_SHOW);
        let mut msg: MSG = std::mem::zeroed();
        while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}

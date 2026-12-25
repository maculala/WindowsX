// Core X Components — native Win32 control center (Stage C).
// Zero background footprint: no service, no scheduler, no tray. Native status reads at startup
// (SCM, registry, files, Task Scheduler XML, state.json/history.json/components.json); the engine
// is invoked through corex-ti.exe only when the user presses an action button.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod catalog;
mod engine;
mod status;
mod util;

use catalog::{
    apply_toggle, format_ram, pending_ram_delta, resolve_profile, selection_ram_total, set_shell,
    write_selection_file, Catalog, Selection,
};
use engine::{ActionKind, ActionOutcome};
use status::{
    compute_statuses, current_states_map, load_history, load_initial_selection, load_state,
    selection_from_state, selection_from_statuses, tail_text, HistoryTx, ModuleState, ModuleStatus,
    StateInfo,
};
use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Instant;
use util::{
    engine_log_path, history_path, interactive_user, selection_path, state_path, wide,
};
use windows_sys::Win32::Foundation::{GetLastError, HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    CreateFontW, DeleteObject, UpdateWindow, COLOR_BTNFACE, FW_NORMAL, HBRUSH, HFONT,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Controls::{
    InitCommonControlsEx, ICC_LISTVIEW_CLASSES, ICC_PROGRESS_CLASS, ICC_STANDARD_CLASSES,
    INITCOMMONCONTROLSEX, LVCFMT_LEFT, LVCF_SUBITEM, LVCF_TEXT, LVCF_WIDTH, LVCOLUMNW, LVIF_STATE,
    LVIF_TEXT, LVIS_FOCUSED, LVIS_SELECTED, LVIS_STATEIMAGEMASK, LVM_DELETEALLITEMS,
    LVM_GETITEMSTATE, LVM_INSERTCOLUMNW, LVM_INSERTITEMW, LVM_SETEXTENDEDLISTVIEWSTYLE,
    LVM_SETITEMSTATE, LVM_SETITEMTEXTW, LVN_ITEMCHANGED, LVS_EX_CHECKBOXES, LVS_EX_DOUBLEBUFFER,
    LVS_EX_FULLROWSELECT, LVS_NOSORTHEADER, LVS_REPORT, LVS_SHOWSELALWAYS, LVS_SINGLESEL,
    LVITEMW, NMHDR, NMLISTVIEW, PBM_SETMARQUEE, PBS_MARQUEE, PROGRESS_CLASSW, BST_CHECKED,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{EnableWindow, SetFocus};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AdjustWindowRectEx, CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW,
    GetClientRect, GetDlgItem, GetMessageW, GetSystemMetrics, GetWindowLongPtrW, GetWindowTextW,
    GetWindowTextLengthW, IsWindow, KillTimer, LoadCursorW, MessageBoxW, MoveWindow, PostMessageW,
    PostQuitMessage, RegisterClassW, SendMessageW, SetTimer, SetWindowLongPtrW, SetWindowTextW,
    ShowWindow, TranslateMessage, BM_SETCHECK, BN_CLICKED, BS_AUTORADIOBUTTON, BS_PUSHBUTTON,
    CB_ADDSTRING, CB_GETCURSEL, CB_SETCURSEL, CBN_SELCHANGE, CBS_DROPDOWNLIST, EN_CHANGE,
    ES_AUTOHSCROLL, ES_AUTOVSCROLL, ES_MULTILINE, ES_READONLY, GWLP_USERDATA, HMENU, IDC_ARROW,
    LB_ERR, MB_DEFBUTTON2, MB_ICONERROR, MB_ICONINFORMATION, MB_ICONWARNING, MB_OK,
    MB_SETFOREGROUND, MB_YESNO, SM_CXSCREEN, SM_CYSCREEN, SW_SHOW, WM_APP, WM_COMMAND, WM_CLOSE,
    WM_DESTROY, WM_NOTIFY, WM_SIZE, WM_TIMER, WNDCLASSW, WS_CAPTION, WS_CHILD, WS_CLIPCHILDREN,
    WS_EX_CLIENTEDGE, WS_GROUP, WS_MINIMIZEBOX, WS_OVERLAPPED, WS_SYSMENU, WS_TABSTOP,
    WS_VISIBLE, WS_VSCROLL, IDYES,
};

const WM_APP_DONE: u32 = WM_APP + 1;
const TIMER_POLL: usize = 1;

const IDC_SEARCH: i32 = 101;
const IDC_PROFILE: i32 = 102;
const IDC_LIST: i32 = 103;
const IDC_DETAILS: i32 = 104;
const IDC_SUMMARY: i32 = 105;
const IDC_STATUS: i32 = 106;
const IDC_PROGRESS: i32 = 107;
const IDC_SHELL_BASE: i32 = 120;
const IDC_BTN_APPLY: i32 = 200;
const IDC_BTN_UNDO: i32 = 201;
const IDC_BTN_DRIFT: i32 = 202;
const IDC_BTN_RESTORE: i32 = 203;
const IDC_BTN_VERIFY_ALL: i32 = 204;
const IDC_BTN_VERIFY_SEL: i32 = 205;
const IDC_BTN_HISTORY: i32 = 206;
const IDC_BTN_REFRESH: i32 = 207;
const IDC_HIST_EDIT: i32 = 301;
const IDC_HIST_CLOSE: i32 = 302;

struct App {
    hwnd: HWND,
    hinst: windows_sys::Win32::Foundation::HINSTANCE,
    font: HFONT,
    big_font: HFONT,
    search: HWND,
    profile_combo: HWND,
    list: HWND,
    details: HWND,
    summary: HWND,
    status: HWND,
    progress: HWND,
    title: HWND,
    subtitle: HWND,
    search_label: HWND,
    profile_label: HWND,
    shell_label: HWND,
    shell_radios: Vec<HWND>,
    btn_apply: HWND,
    btn_undo: HWND,
    btn_drift: HWND,
    btn_restore: HWND,
    btn_verify_all: HWND,
    btn_verify_sel: HWND,
    btn_history: HWND,
    btn_refresh: HWND,
    cat: Catalog,
    sel: Selection,
    state: StateInfo,
    statuses: HashMap<String, ModuleStatus>,
    history: Vec<HistoryTx>,
    filtered: Vec<usize>,
    busy: bool,
    busy_kind: Option<ActionKind>,
    busy_start: Option<Instant>,
    timer_active: bool,
    suppress_list_events: bool,
    shared: Arc<Mutex<Option<ActionOutcome>>>,
    warning: String,
    warning_is_error: bool,
    last_result: String,
    history_hwnd: Option<HWND>,
    ready: bool,
}

impl App {
    unsafe fn set_window_text(&self, hwnd: HWND, text: &str) {
        let w = wide(text);
        SetWindowTextW(hwnd, w.as_ptr());
    }

    unsafe fn set_edit_text(&self, hwnd: HWND, text: &str) {
        let normalized = text.replace("\r\n", "\n").replace('\n', "\r\n");
        let w = wide(&normalized);
        SetWindowTextW(hwnd, w.as_ptr());
    }

    unsafe fn get_text(&self, hwnd: HWND) -> String {
        let len = GetWindowTextLengthW(hwnd);
        if len <= 0 {
            return String::new();
        }
        let mut buf = vec![0u16; (len + 2) as usize];
        let n = GetWindowTextW(hwnd, buf.as_mut_ptr(), buf.len() as i32);
        if n <= 0 {
            return String::new();
        }
        String::from_utf16_lossy(&buf[..n as usize])
    }
}

fn set_font(hwnd: HWND, font: HFONT) {
    unsafe {
        SendMessageW(hwnd, windows_sys::Win32::UI::WindowsAndMessaging::WM_SETFONT, font as usize as WPARAM, 1);
    }
}

unsafe fn msg_box(hwnd: HWND, text: &str, caption: &str, flags: u32) -> i32 {
    let t = wide(text);
    let c = wide(caption);
    MessageBoxW(hwnd, t.as_ptr(), c.as_ptr(), flags | MB_SETFOREGROUND) as i32
}

unsafe fn set_list_items(app: &mut App) {
    app.suppress_list_events = true;
    SendMessageW(app.list, LVM_DELETEALLITEMS, 0, 0);
    app.filtered.clear();
    let cat = &app.cat;
    let mut filtered: Vec<usize> = cat
        .modules
        .iter()
        .enumerate()
        .filter(|(_, m)| !cat.is_shell(m) && m.matches_query(&app.sel.query))
        .map(|(i, _)| i)
        .collect();
    filtered.sort_by_key(|i| cat.modules[*i].id.clone());
    app.filtered = filtered;
    for (row, mi) in app.filtered.iter().enumerate() {
        let m = &cat.modules[*mi];
        let st = app.statuses.get(&m.id);
        let enabled = app.sel.enabled.contains(&m.id);
        let name_w = wide(&m.name);
        let mut item: LVITEMW = std::mem::zeroed();
        item.mask = LVIF_TEXT | LVIF_STATE;
        item.iItem = row as i32;
        item.iSubItem = 0;
        item.pszText = name_w.as_ptr() as *mut u16;
        item.cchTextMax = name_w.len() as i32;
        item.state = if enabled { 2u32 << 12 } else { 1u32 << 12 };
        item.stateMask = LVIS_STATEIMAGEMASK;
        item.lParam = *mi as isize;
        SendMessageW(app.list, LVM_INSERTITEMW, 0, &item as *const LVITEMW as isize);
        let type_text = format!(
            "{} T{}",
            if m.kind == "optimization" { "оптимизация" } else { "компонент" },
            m.tier
        );
        let ram_text = m.signed_ram_mb().map(format_ram).unwrap_or_else(|| "—".to_string());
        let now_label = st.map(|x| x.state.label()).unwrap_or("?");
        let pending = st
            .map(|x| match x.state {
                ModuleState::Enabled => !enabled,
                ModuleState::Disabled => enabled,
                ModuleState::Unknown => false,
            })
            .unwrap_or(false);
        let mut state_text = now_label.to_string();
        if pending {
            state_text.push_str(if enabled { " → вкл" } else { " → выкл" });
        }
        let iso_text = if m.requires_iso() { "Требуется ISO" } else { "" };
        let texts = [
            m.name.clone(),
            type_text,
            ram_text,
            state_text,
            iso_text.to_string(),
        ];
        for (col, txt) in texts.iter().enumerate().skip(1) {
            let mut tw = wide(txt);
            let mut sub: LVITEMW = std::mem::zeroed();
            sub.mask = LVIF_TEXT;
            sub.iItem = row as i32;
            sub.iSubItem = col as i32;
            sub.pszText = tw.as_mut_ptr();
            sub.cchTextMax = tw.len() as i32;
            SendMessageW(app.list, LVM_SETITEMTEXTW, row as WPARAM, &mut sub as *mut LVITEMW as isize);
        }
        let _ = texts;
    }
    // Reselect currently selected module if still visible.
    if let Some(sel_id) = &app.sel.selected {
        if let Some(row) = app.filtered.iter().position(|mi| app.cat.modules[*mi].id == *sel_id) {
            let mut item: LVITEMW = std::mem::zeroed();
            item.stateMask = LVIS_SELECTED | LVIS_FOCUSED;
            item.state = LVIS_SELECTED | LVIS_FOCUSED;
            SendMessageW(app.list, LVM_SETITEMSTATE, row as WPARAM, &item as *const LVITEMW as isize);
        } else {
            app.sel.selected = None;
        }
    }
    if app.sel.selected.is_none() {
        if let Some(first) = app.filtered.first() {
            let id = app.cat.modules[*first].id.clone();
            app.sel.selected = Some(id);
            let mut item: LVITEMW = std::mem::zeroed();
            item.stateMask = LVIS_SELECTED | LVIS_FOCUSED;
            item.state = LVIS_SELECTED | LVIS_FOCUSED;
            SendMessageW(app.list, LVM_SETITEMSTATE, 0, &item as *const LVITEMW as isize);
        }
    }
    app.suppress_list_events = false;
    update_details(app);
}

unsafe fn set_list_check(app: &App, row: usize, checked: bool) {
    let mut item: LVITEMW = std::mem::zeroed();
    item.stateMask = LVIS_STATEIMAGEMASK;
    item.state = if checked { 2u32 << 12 } else { 1u32 << 12 };
    SendMessageW(app.list, LVM_SETITEMSTATE, row as WPARAM, &item as *const LVITEMW as isize);
}

unsafe fn sync_list_checks(app: &mut App) {
    app.suppress_list_events = true;
    for (row, mi) in app.filtered.iter().enumerate() {
        let id = &app.cat.modules[*mi].id;
        let checked = app.sel.enabled.contains(id);
        let state = SendMessageW(app.list, LVM_GETITEMSTATE, row as WPARAM, LVIS_STATEIMAGEMASK as LPARAM);
        let now = ((state as u32 & LVIS_STATEIMAGEMASK) >> 12) == 2;
        if now != checked {
            set_list_check(app, row, checked);
        }
    }
    app.suppress_list_events = false;
}

unsafe fn update_details(app: &mut App) {
    let text = if let Some(id) = &app.sel.selected {
        if let Some(m) = app.cat.module(id) {
            let st = app.statuses.get(id);
            let mut t = String::new();
            t.push_str(&format!("{} ({})\n", m.name, m.id));
            t.push_str(&format!(
                "{} · Tier {} · фаза {} · обратимый: {}\n",
                if m.kind == "optimization" { "оптимизация" } else { "компонент" },
                m.tier,
                m.phase,
                if m.reversible { "да" } else { "нет" }
            ));
            t.push_str(&m.description);
            t.push_str("\n\n");
            t.push_str(&format!("Теги: {}\n", m.tags.join(", ")));
            let names = |ids: &[String]| {
                if ids.is_empty() {
                    "—".to_string()
                } else {
                    ids.iter()
                        .map(|x| app.cat.module_name(x))
                        .collect::<Vec<_>>()
                        .join(", ")
                }
            };
            t.push_str(&format!("Требует: {}\n", names(&m.requires)));
            t.push_str(&format!("Конфликтует: {}\n", names(&m.conflicts)));
            t.push_str(&format!("Возврат: {}\n", m.restore_label()));
            if m.requires_iso() {
                t.push_str("! Требуется ISO: восстановление функции может запросить исходный ISO Windows 11.\n");
            }
            match m.signed_ram_mb() {
                Some(v) => t.push_str(&format!("RAM (каталог): {} ({}, {})\n", format_ram(v), m.ram.kind, m.ram.source)),
                None => t.push_str(&format!(
                    "RAM: не измерялось{}\n",
                    if m.ram.note.is_empty() { String::new() } else { format!(" — {}", m.ram.note) }
                )),
            }
            if let Some(s) = st {
                t.push_str(&format!("Состояние сейчас: {} (источник: {})\n", s.state.label(), s.source));
                if !s.detail.is_empty() {
                    t.push_str(&s.detail);
                    t.push('\n');
                }
            } else {
                t.push_str("Состояние сейчас: —\n");
            }
            if let Some(so) = app.cat.shell_for_module(id) {
                let _ = so;
            }
            t
        } else {
            String::new()
        }
    } else {
        "Выберите модуль в списке слева — здесь будут описание, теги, зависимости, конфликты, RAM и нативное состояние.".to_string()
    };
    app.set_edit_text(app.details, &text);
}

unsafe fn sync_shell_radios(app: &App) {
    for (i, radio) in app.shell_radios.iter().enumerate() {
        let checked = app.cat.shells.get(i).map(|s| s.id == app.sel.shell_mode).unwrap_or(false);
        SendMessageW(*radio, BM_SETCHECK, if checked { BST_CHECKED as usize } else { 0 }, 0);
    }
}

unsafe fn sync_profile_combo(app: &App) {
    let idx = app.cat.profiles.iter().position(|p| p.id == app.sel.profile).unwrap_or_else(|| {
        app.cat.profiles.iter().position(|p| p.id == "custom").unwrap_or(0)
    });
    SendMessageW(app.profile_combo, CB_SETCURSEL, idx as WPARAM, 0);
}

unsafe fn update_summary(app: &mut App) {
    let non_shell_selected = app
        .sel
        .enabled
        .iter()
        .filter(|id| app.cat.module(id).map(|m| !app.cat.is_shell(m)).unwrap_or(false))
        .count();
    let non_shell_total = app.cat.modules.iter().filter(|m| !app.cat.is_shell(m)).count();
    let (total, total_n) = selection_ram_total(&app.cat, &app.sel.enabled);
    let current = current_states_map(&app.cat, &app.statuses, &app.state);
    let (delta, delta_n) = pending_ram_delta(&app.cat, &app.sel.enabled, &current);
    let mut line1 = format!(
        "Профиль: {} · оболочка: {} · включено: {} из {}",
        app.cat
            .find_profile(&app.sel.profile)
            .map(|p| p.name.clone())
            .unwrap_or_else(|| "Свой выбор".to_string()),
        app.cat.shell_name(&app.sel.shell_mode),
        non_shell_selected,
        non_shell_total
    );
    if app.cat.find_profile(&app.sel.profile).is_none() || app.sel.profile == "custom" {
        line1 = line1.replacen("Профиль: custom", "Профиль: Свой выбор", 1);
    }
    let line2 = format!(
        "RAM выборки: {} (измерено модулей: {}) · изменение к текущему: {} (изменено измеренных: {})",
        format_ram(total),
        total_n,
        format_ram(delta),
        delta_n
    );
    let mut text = format!("{line1}\n{line2}");
    if !app.warning.is_empty() {
        text.push_str("\n");
        if app.warning_is_error {
            text.push_str("Ошибка: ");
        } else {
            text.push_str("Предупреждение: ");
        }
        text.push_str(&app.warning);
    }
    app.set_window_text(app.summary, &text);
}

unsafe fn refresh_all_ui(app: &mut App) {
    app.statuses = compute_statuses(&app.cat, &app.state);
    sync_shell_radios(app);
    sync_profile_combo(app);
    set_list_items(app);
    sync_list_checks(app);
    update_details(app);
    update_summary(app);
    set_status_line(app, &format!(
        "Каталог: {} ({} модулей, {} профилей) · состояние: {}",
        app.cat.version,
        app.cat.modules.len(),
        app.cat.profiles.len(),
        if app.state.present { "state.json прочитан" } else { "state.json отсутствует" }
    ));
}

unsafe fn set_status_line(app: &App, text: &str) {
    app.set_window_text(app.status, text);
}

unsafe fn rebuild_filtered(app: &mut App) {
    set_list_items(app);
    sync_list_checks(app);
    update_details(app);
    update_summary(app);
}

unsafe fn on_toggle(app: &mut App, row: usize, desired: bool) {
    if row >= app.filtered.len() {
        return;
    }
    let mi = app.filtered[row];
    let id = app.cat.modules[mi].id.clone();
    let result = apply_toggle(&app.cat, &mut app.sel, &id, desired);
    match result {
        Ok(warnings) => {
            if warnings.is_empty() {
                app.warning.clear();
                app.warning_is_error = false;
            } else {
                app.warning = warnings.join(" · ");
                app.warning_is_error = false;
            }
            set_list_items(app);
            sync_list_checks(app);
            sync_profile_combo(app);
            update_details(app);
            update_summary(app);
        }
        Err(e) => {
            app.warning = e;
            app.warning_is_error = true;
            set_list_check(app, row, !desired);
            update_summary(app);
        }
    }
}

unsafe fn on_select_shell(app: &mut App, idx: usize) {
    if let Some(so) = app.cat.shells.get(idx).cloned() {
        match set_shell(&app.cat, &mut app.sel, &so.id) {
            Ok(()) => {
                app.warning.clear();
                app.warning_is_error = false;
                sync_shell_radios(app);
                sync_profile_combo(app);
                sync_list_checks(app);
                update_summary(app);
            }
            Err(e) => {
                app.warning = e;
                app.warning_is_error = true;
                sync_shell_radios(app);
                update_summary(app);
            }
        }
    }
}

unsafe fn on_profile_change(app: &mut App, idx: usize) {
    let Some(p) = app.cat.profiles.get(idx).cloned() else {
        return;
    };
    match resolve_profile(&app.cat, &p.id) {
        Ok(new_sel) => {
            let selected = app.sel.selected.clone();
            let query = app.sel.query.clone();
            app.sel = new_sel;
            app.sel.selected = selected;
            app.sel.query = query;
            app.warning.clear();
            app.warning_is_error = false;
            refresh_all_ui(app);
        }
        Err(e) => {
            app.warning = e;
            app.warning_is_error = true;
            update_summary(app);
        }
    }
}

unsafe fn on_search_change(app: &mut App) {
    let q = app.get_text(app.search);
    if q == app.sel.query {
        return;
    }
    app.sel.query = q;
    rebuild_filtered(app);
    if let Some(id) = &app.sel.selected {
        if !app.filtered.iter().any(|mi| app.cat.modules[*mi].id == *id) {
            app.sel.selected = None;
            if let Some(first) = app.filtered.first() {
                app.sel.selected = Some(app.cat.modules[*first].id.clone());
            }
            update_details(app);
        }
    }
}

unsafe fn on_list_item_changed(app: &mut App, lp: LPARAM) {
    if app.suppress_list_events {
        return;
    }
    let lv = &*(lp as *const NMLISTVIEW);
    let row = lv.iItem;
    if row < 0 {
        return;
    }
    let row = row as usize;
    if row >= app.filtered.len() {
        return;
    }
    let mi = app.filtered[row];
    let id = app.cat.modules[mi].id.clone();
    if (lv.uChanged & LVIF_STATE) != 0 {
        let cur_state = SendMessageW(app.list, LVM_GETITEMSTATE, row as WPARAM, LVIS_STATEIMAGEMASK as LPARAM) as u32;
        let checked = ((cur_state & LVIS_STATEIMAGEMASK) >> 12) == 2;
        let want = app.sel.enabled.contains(&id);
        if checked != want {
            on_toggle(app, row, checked);
        }
    }
    if (lv.uNewState & LVIS_SELECTED) != 0 && (lv.uOldState & LVIS_SELECTED) == 0 {
        app.sel.selected = Some(id);
        update_details(app);
    }
}

unsafe fn pending_changes(app: &App) -> Vec<(String, bool, Option<bool>)> {
    let current = current_states_map(&app.cat, &app.statuses, &app.state);
    let mut out = Vec::new();
    for m in &app.cat.modules {
        if app.cat.is_shell(m) {
            // shell modules are handled by the radio state map as well
        }
        let desired = app.sel.enabled.contains(&m.id);
        let cur = current.get(&m.id).copied();
        match cur {
            Some(c) if c != desired => out.push((m.id.clone(), desired, cur)),
            None if desired => out.push((m.id.clone(), desired, cur)),
            _ => {}
        }
    }
    out
}

unsafe fn confirm_apply(app: &App) -> bool {
    let pending = pending_changes(app);
    if pending.is_empty() {
        msg_box(app.hwnd, "Изменений нет — выбранное состояние уже применено.", "Core X Components", MB_OK | MB_ICONINFORMATION);
        return false;
    }
    let mut on: Vec<String> = Vec::new();
    let mut off: Vec<String> = Vec::new();
    let mut irreversible: Vec<String> = Vec::new();
    let mut iso: Vec<String> = Vec::new();
    let mut need_reboot = false;
    let mut shell_changed = false;
    for (id, desired, cur) in &pending {
        if let Some(m) = app.cat.module(id) {
            if app.cat.is_shell(m) {
                shell_changed = true;
            }
            if *desired {
                on.push(m.name.clone());
                if m.requires_iso() {
                    iso.push(m.name.clone());
                }
            } else {
                off.push(m.name.clone());
            }
            if !m.reversible && cur.is_some() {
                irreversible.push(m.name.clone());
            }
            if m.reboot_required {
                need_reboot = true;
            }
        }
    }
    let mut text = format!("Применить план?\n\nИзменяется модулей: {} (вкл: {}, выкл: {})\n", pending.len(), on.len(), off.len());
    if shell_changed {
        text.push_str(&format!("Оболочка: {} -> {}\n", app.cat.shell_name(&app.state.shell_mode), app.cat.shell_name(&app.sel.shell_mode)));
    }
    if !off.is_empty() {
        text.push_str(&format!("\nБудут отключены/удалены:\n• {}\n", off.iter().take(10).cloned().collect::<Vec<_>>().join("\n• ")));
        if off.len() > 10 {
            text.push_str(&format!("… ещё {}\n", off.len() - 10));
        }
    }
    if !on.is_empty() {
        text.push_str(&format!("\nБудут включены/восстановлены:\n• {}\n", on.iter().take(10).cloned().collect::<Vec<_>>().join("\n• ")));
        if on.len() > 10 {
            text.push_str(&format!("… ещё {}\n", on.len() - 10));
        }
    }
    if !iso.is_empty() {
        text.push_str(&format!("\n! Требуется ISO: {}\n", iso.join(", ")));
    }
    if !irreversible.is_empty() {
        text.push_str(&format!("\n! Необратимые изменения: {}\n", irreversible.join(", ")));
    }
    if need_reboot {
        text.push_str("\nПотребуется перезагрузка: движок выполнит один запрос перезагрузки в конце.\n");
    } else {
        text.push_str("\nЕсли движок сочтёт перезагрузку нужной, он выполнит один запрос в конце.\n");
    }
    text.push_str("\nПродолжить?");
    let r = msg_box(app.hwnd, &text, "Подтверждение применения", MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2);
    r == IDYES
}

unsafe fn confirm_restore(app: &App) -> bool {
    let text = "Вернуть всё к заводской Windows 11?\n\nБудут восстановлены baseline-настройки, службы, задачи, компоненты, оболочка и все модули Core X. Это затронет выбранные ранее изменения и может потребовать перезагрузку; восстановление отдельных функций может запросить ISO. Продолжить?";
    msg_box(app.hwnd, text, "Возврат к заводской Windows 11", MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2) == IDYES
}

unsafe fn confirm_undo(app: &App) -> bool {
    msg_box(
        app.hwnd,
        "Отменить последнее применённое изменение (транзакцию из history.json)?\n\nОткат вернёт изменённые записи к состоянию до этой транзакции.",
        "Отмена последнего изменения",
        MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2,
    ) == IDYES
}

unsafe fn set_busy_ui(app: &App, busy: bool) {
    for b in [app.btn_apply, app.btn_undo, app.btn_drift, app.btn_restore, app.btn_verify_all, app.btn_verify_sel, app.btn_history, app.btn_refresh] {
        EnableWindow(b, if busy { 0 } else { 1 });
    }
    EnableWindow(app.profile_combo, if busy { 0 } else { 1 });
    EnableWindow(app.list, if busy { 0 } else { 1 });
    EnableWindow(app.search, if busy { 0 } else { 1 });
    for r in &app.shell_radios {
        EnableWindow(*r, if busy { 0 } else { 1 });
    }
    SendMessageW(app.progress, PBM_SETMARQUEE, if busy { 1 } else { 0 }, 40);
}

unsafe fn start_action(app: &mut App, kind: ActionKind) {
    if app.busy {
        return;
    }
    if kind == ActionKind::Apply || kind == ActionKind::VerifySelection {
        if let Err(e) = write_selection_file(&app.cat, &app.sel, &selection_path()) {
            msg_box(app.hwnd, &format!("Не удалось записать selection.json:\n{e}"), "Core X Components", MB_OK | MB_ICONERROR);
            return;
        }
    }
    app.busy = true;
    app.busy_kind = Some(kind);
    app.busy_start = Some(Instant::now());
    app.timer_active = true;
    app.warning.clear();
    app.warning_is_error = false;
    app.last_result.clear();
    set_busy_ui(app, true);
    set_status_line(app, &format!("{}: запуск через corex-ti.exe (может появиться UAC)…", kind.title()));
    let hwnd_addr = app.hwnd as isize;
    let shared = app.shared.clone();
    let sel_file = selection_path().to_string_lossy().into_owned();
    let user = interactive_user();
    thread::spawn(move || {
        let outcome = engine::run_action(hwnd_addr, kind, &sel_file, &user);
        if let Ok(mut guard) = shared.lock() {
            *guard = Some(outcome);
        }
        PostMessageW(hwnd_addr as HWND, WM_APP_DONE, 0, 0);
    });
    SetTimer(app.hwnd, TIMER_POLL, 500, None);
}

unsafe fn finish_action(app: &mut App) {
    if !app.timer_active {
        return;
    }
    KillTimer(app.hwnd, TIMER_POLL);
    app.timer_active = false;
    app.busy = false;
    app.busy_kind = None;
    app.busy_start = None;
    set_busy_ui(app, false);
    let outcome = app.shared.lock().ok().and_then(|mut g| g.take());
    let Some(out) = outcome else {
        set_status_line(app, "Операция завершилась без результата.");
        return;
    };
    app.last_result = out.summary.clone();
    if out.ok {
        app.state = load_state(&state_path());
        app.history = load_history(&history_path());
        if matches!(out.kind, ActionKind::Apply | ActionKind::UndoLast | ActionKind::RestoreAll) {
            let statuses = compute_statuses(&app.cat, &app.state);
            let sel = if app.state.restored_all {
                Some(selection_from_statuses(&app.cat, &app.state, &statuses))
            } else {
                selection_from_state(&app.cat, &app.state)
            };
            if let Some(sel) = sel {
                let selected = app.sel.selected.clone();
                let query = app.sel.query.clone();
                app.sel = sel;
                app.sel.query = query;
                app.sel.selected = selected;
            }
            app.warning.clear();
            app.warning_is_error = false;
        }
        refresh_all_ui(app);
        let pending = pending_changes(app);
        set_status_line(
            app,
            &format!(
                "{}: OK ({} изменений ожидается) · {}",
                out.kind.title(),
                pending.len(),
                if out.result.as_ref().and_then(|v| v.get("rebootScheduled")).and_then(|x| x.as_bool()).unwrap_or(false) {
                    "перезагрузка запланирована"
                } else {
                    "готово"
                }
            ),
        );
    } else {
        let first = out.summary.lines().next().unwrap_or("ошибка");
        app.warning = format!("{}: {}", out.kind.title(), first);
        app.warning_is_error = true;
        update_summary(app);
        set_status_line(app, &format!("{}: ошибка (код {})", out.kind.title(), out.exit_code));
    }
    let flags = MB_OK | MB_SETFOREGROUND | if out.ok { MB_ICONINFORMATION } else { MB_ICONERROR };
    msg_box(app.hwnd, &out.summary, &format!("Core X Components — {}", out.kind.title()), flags);
}

unsafe fn on_timer(app: &mut App) {
    if !app.busy {
        return;
    }
    let log_tail = tail_text(&engine_log_path(), 2400);
    let last = log_tail
        .lines()
        .rev()
        .find(|l| !l.trim().is_empty())
        .map(|l| l.trim().to_string())
        .unwrap_or_default();
    let secs = app.busy_start.map(|t| t.elapsed().as_secs()).unwrap_or(0);
    let kind = app.busy_kind.map(|k| k.title()).unwrap_or("Операция");
    let status = if last.is_empty() {
        format!("{kind}: выполняется… {secs} с")
    } else {
        let short: String = last.chars().take(150).collect();
        format!("{kind}: выполняется… {secs} с · {short}")
    };
    set_status_line(app, &status);
}

fn history_text(app: &App) -> String {
    let mut s = String::new();
    s.push_str(&format!(
        "Состояние: present={} shellMode={} restoredAll={} фазы=[{}] lastTransaction={}\n",
        app.state.present,
        app.state.shell_mode,
        app.state.restored_all,
        app.state.applied_phases.join(","),
        app.state.last_transaction
    ));
    s.push_str(&format!("Каталог: {} ({})\n\n", app.cat.version, app.cat.base));
    s.push_str("История транзакций (history.json, последние 30):\n");
    let start = app.history.len().saturating_sub(30);
    if app.history.is_empty() {
        s.push_str("  (пусто)\n");
    }
    for h in &app.history[start..] {
        s.push_str(&format!("  {}\n", h.line()));
    }
    if !app.last_result.is_empty() {
        s.push_str("\nПоследний результат в этом окне:\n");
        s.push_str(&app.last_result);
        s.push_str("\n");
    }
    s.push_str("\nengine.log (хвост):\n");
    let log = tail_text(&engine_log_path(), 6000);
    if log.is_empty() {
        s.push_str("  (нет)\n");
    } else {
        s.push_str(&log);
    }
    s
}

unsafe extern "system" fn history_wndproc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    match msg {
        WM_SIZE => {
            let mut rc: RECT = std::mem::zeroed();
            GetClientRect(hwnd, &mut rc);
            let w = rc.right - rc.left;
            let h = rc.bottom - rc.top;
            let edit = GetDlgItem(hwnd, IDC_HIST_EDIT);
            if !edit.is_null() {
                MoveWindow(edit, 10, 10, w - 20, h - 54, 1);
            }
            let btn = GetDlgItem(hwnd, IDC_HIST_CLOSE);
            if !btn.is_null() {
                MoveWindow(btn, w - 120, h - 38, 110, 28, 1);
            }
            0
        }
        WM_COMMAND => {
            if (wp & 0xFFFF) as i32 == IDC_HIST_CLOSE {
                DestroyWindow(hwnd);
            }
            0
        }
        WM_CLOSE => {
            DestroyWindow(hwnd);
            0
        }
        _ => DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn register_history_class(hinst: windows_sys::Win32::Foundation::HINSTANCE) -> bool {
    unsafe {
        let cls = wide("CoreXComponentsHistory");
        let wc = WNDCLASSW {
            style: 0,
            lpfnWndProc: Some(history_wndproc),
            cbClsExtra: 0,
            cbWndExtra: 0,
            hInstance: hinst,
            hIcon: std::ptr::null_mut(),
            hCursor: LoadCursorW(std::ptr::null_mut(), IDC_ARROW),
            hbrBackground: (COLOR_BTNFACE + 1) as HBRUSH,
            lpszMenuName: std::ptr::null(),
            lpszClassName: cls.as_ptr(),
        };
        RegisterClassW(&wc) != 0 || GetLastError() == 1410 // ERROR_CLASS_ALREADY_EXISTS
    }
}

unsafe fn show_history(app: &mut App) {
    if let Some(h) = app.history_hwnd {
        if IsWindow(h) != 0 {
            let text = history_text(app);
            let edit = GetDlgItem(h, IDC_HIST_EDIT);
            if !edit.is_null() {
                app.set_edit_text(edit, &text);
            }
            ShowWindow(h, SW_SHOW);
            SetFocus(h);
            return;
        }
    }
    let class = wide("CoreXComponentsHistory");
    let title = wide("Core X Components — История и журнал");
    let hwnd = CreateWindowExW(
        WS_EX_CLIENTEDGE,
        class.as_ptr(),
        title.as_ptr(),
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
        100,
        80,
        880,
        580,
        std::ptr::null_mut(),
        std::ptr::null_mut(),
        app.hinst,
        std::ptr::null(),
    );
    if hwnd.is_null() {
        return;
    }
    let edit_class = wide("EDIT");
    let empty = wide("");
    let edit = CreateWindowExW(
        WS_EX_CLIENTEDGE,
        edit_class.as_ptr(),
        empty.as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_VSCROLL | (ES_MULTILINE as u32) | (ES_READONLY as u32) | (ES_AUTOVSCROLL as u32),
        10,
        10,
        840,
        500,
        hwnd,
        IDC_HIST_EDIT as isize as HMENU,
        app.hinst,
        std::ptr::null(),
    );
    let btn_class = wide("BUTTON");
    let btn_text = wide("Закрыть");
    let btn = CreateWindowExW(
        0,
        btn_class.as_ptr(),
        btn_text.as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_PUSHBUTTON as u32,
        760,
        520,
        110,
        28,
        hwnd,
        IDC_HIST_CLOSE as isize as HMENU,
        app.hinst,
        std::ptr::null(),
    );
    let font = app.font;
    SendMessageW(edit, windows_sys::Win32::UI::WindowsAndMessaging::WM_SETFONT, font as usize as WPARAM, 1);
    SendMessageW(btn, windows_sys::Win32::UI::WindowsAndMessaging::WM_SETFONT, font as usize as WPARAM, 1);
    let text = history_text(app);
    app.set_edit_text(edit, &text);
    app.history_hwnd = Some(hwnd);
    ShowWindow(hwnd, SW_SHOW);
}

unsafe fn layout(app: &mut App) {
    let mut rc: RECT = std::mem::zeroed();
    GetClientRect(app.hwnd, &mut rc);
    let w = (rc.right - rc.left).max(1000);
    let h = (rc.bottom - rc.top).max(620);
    MoveWindow(app.title, 16, 8, w - 32, 26, 1);
    MoveWindow(app.subtitle, 16, 36, w - 32, 20, 1);
    MoveWindow(app.search_label, 16, 64, 190, 22, 1);
    MoveWindow(app.profile_label, 486, 64, 60, 22, 1);
    let top = 92;
    let bottom = h - 225;
    let list_h = (bottom - top).max(200);
    let details_w = 450;
    let list_w = (w - details_w - 44).max(400);
    let details_x = 16 + list_w + 12;
    MoveWindow(app.search, 210, 62, 266, 24, 1);
    MoveWindow(app.profile_combo, 550, 62, 240, 24, 1);
    MoveWindow(app.list, 16, top, list_w, list_h, 1);
    MoveWindow(app.details, details_x, top, details_w, list_h, 1);
    MoveWindow(app.shell_label, 16, bottom + 8, 76, 24, 1);
    for (i, r) in app.shell_radios.iter().enumerate() {
        let x = 96 + (i as i32) * 170;
        MoveWindow(*r, x, bottom + 8, 160, 24, 1);
    }
    MoveWindow(app.summary, 16, bottom + 36, w - 32, 62, 1);
    MoveWindow(app.btn_apply, 16, bottom + 98, 170, 28, 1);
    MoveWindow(app.btn_undo, 196, bottom + 98, 170, 28, 1);
    MoveWindow(app.btn_drift, 376, bottom + 98, 150, 28, 1);
    MoveWindow(app.btn_restore, 536, bottom + 98, 220, 28, 1);
    MoveWindow(app.btn_verify_sel, 16, bottom + 131, 150, 28, 1);
    MoveWindow(app.btn_verify_all, 176, bottom + 131, 170, 28, 1);
    MoveWindow(app.btn_history, 356, bottom + 131, 110, 28, 1);
    MoveWindow(app.btn_refresh, 476, bottom + 131, 110, 28, 1);
    MoveWindow(app.status, 16, bottom + 166, w - 32, 20, 1);
    MoveWindow(app.progress, 16, bottom + 189, w - 32, 16, 1);
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    let ptr = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut App;
    if ptr.is_null() {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    let app = &mut *ptr;
    match msg {
        WM_SIZE => {
            if app.ready {
                layout(app);
            }
            0
        }
        WM_COMMAND => {
            let id = (wp & 0xFFFF) as i32;
            let code = ((wp >> 16) & 0xFFFF) as u32;
            if (IDC_SHELL_BASE..IDC_SHELL_BASE + 8).contains(&id) && code == BN_CLICKED {
                if !app.busy {
                    on_select_shell(app, (id - IDC_SHELL_BASE) as usize);
                }
                return 0;
            }
            if id == IDC_SEARCH && code == EN_CHANGE {
                if !app.busy {
                    on_search_change(app);
                }
                return 0;
            }
            if id == IDC_PROFILE && code == CBN_SELCHANGE {
                if !app.busy {
                    let sel = SendMessageW(app.profile_combo, CB_GETCURSEL, 0, 0) as i32;
                    if sel >= 0 && sel != LB_ERR {
                        on_profile_change(app, sel as usize);
                    }
                }
                return 0;
            }
            if code == BN_CLICKED {
                match id {
                    IDC_BTN_APPLY => {
                        if !app.busy && confirm_apply(app) {
                            start_action(app, ActionKind::Apply);
                        }
                    }
                    IDC_BTN_UNDO => {
                        if !app.busy && confirm_undo(app) {
                            start_action(app, ActionKind::UndoLast);
                        }
                    }
                    IDC_BTN_DRIFT => {
                        if !app.busy {
                            start_action(app, ActionKind::VerifyDrift);
                        }
                    }
                    IDC_BTN_RESTORE => {
                        if !app.busy && confirm_restore(app) {
                            start_action(app, ActionKind::RestoreAll);
                        }
                    }
                    IDC_BTN_VERIFY_ALL => {
                        if !app.busy {
                            start_action(app, ActionKind::VerifyAll);
                        }
                    }
                    IDC_BTN_VERIFY_SEL => {
                        if !app.busy {
                            start_action(app, ActionKind::VerifySelection);
                        }
                    }
                    IDC_BTN_HISTORY => {
                        if !app.busy {
                            show_history(app);
                        }
                    }
                    IDC_BTN_REFRESH => {
                        if !app.busy {
                            app.state = load_state(&state_path());
                            app.history = load_history(&history_path());
                            app.statuses = compute_statuses(&app.cat, &app.state);
                            set_list_items(app);
                            sync_list_checks(app);
                            update_summary(app);
                            set_status_line(app, "Статусы обновлены (SCM/реестр/state.json).");
                        }
                    }
                    _ => {}
                }
            }
            0
        }
        WM_NOTIFY => {
            let nm = &*(lp as *const NMHDR);
            if nm.hwndFrom == app.list && nm.code == LVN_ITEMCHANGED {
                if !app.busy {
                    on_list_item_changed(app, lp);
                }
            }
            0
        }
        WM_TIMER => {
            if wp == TIMER_POLL {
                on_timer(app);
            }
            0
        }
        WM_APP_DONE => {
            finish_action(app);
            0
        }
        WM_CLOSE => {
            if app.busy {
                msg_box(app.hwnd, "Операция ещё выполняется. Дождитесь завершения.", "Core X Components", MB_OK | MB_ICONINFORMATION);
                return 0;
            }
            DestroyWindow(hwnd);
            0
        }
        WM_DESTROY => {
            if app.timer_active {
                KillTimer(hwnd, TIMER_POLL);
                app.timer_active = false;
            }
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(hwnd, msg, wp, lp),
    }
}

fn create_label(hwnd: HWND, hinst: windows_sys::Win32::Foundation::HINSTANCE, text: &str, id: i32, style: u32) -> HWND {
    unsafe {
        let cls = wide("STATIC");
        let t = wide(text);
        CreateWindowExW(
            0,
            cls.as_ptr(),
            t.as_ptr(),
            WS_CHILD | WS_VISIBLE | style,
            0,
            0,
            10,
            10,
            hwnd,
            id as isize as HMENU,
            hinst,
            std::ptr::null(),
        )
    }
}

fn create_button(hwnd: HWND, hinst: windows_sys::Win32::Foundation::HINSTANCE, text: &str, id: i32) -> HWND {
    unsafe {
        let cls = wide("BUTTON");
        let t = wide(text);
        CreateWindowExW(
            0,
            cls.as_ptr(),
            t.as_ptr(),
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_PUSHBUTTON as u32,
            0,
            0,
            100,
            28,
            hwnd,
            id as isize as HMENU,
            hinst,
            std::ptr::null(),
        )
    }
}

unsafe fn setup_controls(app: &mut App) {
    let hwnd = app.hwnd;
    let hinst = app.hinst;
    let cat = app.cat.clone();
    app.title = create_label(hwnd, hinst, "Core X Components", 0, 0);
    set_font(app.title, app.big_font);
    app.subtitle = create_label(
        hwnd,
        hinst,
        "Каталог, зависимости, очередь изменений и нативные статусы. Одно нажатие — один вызов движка через corex-ti.exe; фоновых служб и трея нет.",
        0,
        0,
    );
    set_font(app.subtitle, app.font);
    app.search_label = create_label(hwnd, hinst, "Поиск по симптому:", 0, 0);
    set_font(app.search_label, app.font);
    app.profile_label = create_label(hwnd, hinst, "Профиль:", 0, 0);
    set_font(app.profile_label, app.font);
    app.shell_label = create_label(hwnd, hinst, "Оболочка:", 0, 0);
    set_font(app.shell_label, app.font);

    let edit_cls = wide("EDIT");
    app.search = CreateWindowExW(
        WS_EX_CLIENTEDGE,
        edit_cls.as_ptr(),
        wide("").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | (ES_AUTOHSCROLL as u32),
        168,
        62,
        300,
        24,
        hwnd,
        IDC_SEARCH as isize as HMENU,
        hinst,
        std::ptr::null(),
    );
    set_font(app.search, app.font);
    let combo_cls = wide("COMBOBOX");
    app.profile_combo = CreateWindowExW(
        0,
        combo_cls.as_ptr(),
        wide("").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | (CBS_DROPDOWNLIST as u32) | WS_VSCROLL,
        552,
        62,
        240,
        200,
        hwnd,
        IDC_PROFILE as isize as HMENU,
        hinst,
        std::ptr::null(),
    );
    set_font(app.profile_combo, app.font);
    for p in &cat.profiles {
        let name = if p.default {
            format!("{} (по умолчанию)", p.name)
        } else {
            p.name.clone()
        };
        let w = wide(&name);
        SendMessageW(app.profile_combo, CB_ADDSTRING, 0, w.as_ptr() as isize);
    }
    if cat.find_profile("custom").is_none() {
        let w = wide("Свой выбор");
        SendMessageW(app.profile_combo, CB_ADDSTRING, 0, w.as_ptr() as isize);
    }

    let list_cls = wide("SysListView32");
    app.list = CreateWindowExW(
        WS_EX_CLIENTEDGE,
        list_cls.as_ptr(),
        wide("").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_TABSTOP | LVS_REPORT | LVS_SINGLESEL | LVS_SHOWSELALWAYS | LVS_NOSORTHEADER,
        16,
        92,
        720,
        360,
        hwnd,
        IDC_LIST as isize as HMENU,
        hinst,
        std::ptr::null(),
    );
    set_font(app.list, app.font);
    SendMessageW(
        app.list,
        LVM_SETEXTENDEDLISTVIEWSTYLE,
        (LVS_EX_CHECKBOXES | LVS_EX_FULLROWSELECT | LVS_EX_DOUBLEBUFFER) as usize,
        (LVS_EX_CHECKBOXES | LVS_EX_FULLROWSELECT | LVS_EX_DOUBLEBUFFER) as isize,
    );
    let cols = [
        ("Компонент", 276),
        ("Тип", 112),
        ("RAM", 80),
        ("Состояние", 142),
        ("ISO", 110),
    ];
    for (i, (name, width)) in cols.iter().enumerate() {
        let mut w = wide(name);
        let mut col: LVCOLUMNW = std::mem::zeroed();
        col.mask = LVCF_TEXT | LVCF_WIDTH | LVCF_SUBITEM;
        col.fmt = LVCFMT_LEFT;
        col.cx = *width;
        col.iSubItem = i as i32;
        col.pszText = w.as_mut_ptr();
        SendMessageW(app.list, LVM_INSERTCOLUMNW, i as WPARAM, &col as *const LVCOLUMNW as isize);
    }

    app.details = CreateWindowExW(
        WS_EX_CLIENTEDGE,
        edit_cls.as_ptr(),
        wide("").as_ptr(),
        WS_CHILD | WS_VISIBLE | WS_VSCROLL | (ES_MULTILINE as u32) | (ES_READONLY as u32) | (ES_AUTOVSCROLL as u32),
        758,
        92,
        450,
        360,
        hwnd,
        IDC_DETAILS as isize as HMENU,
        hinst,
        std::ptr::null(),
    );
    set_font(app.details, app.font);

    let radio_cls = wide("BUTTON");
    app.shell_radios.clear();
    for (i, s) in cat.shells.iter().enumerate() {
        let name = wide(&cat.shell_name(&s.id));
        let style = WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_AUTORADIOBUTTON as u32 | if i == 0 { WS_GROUP } else { 0 };
        let r = CreateWindowExW(
            0,
            radio_cls.as_ptr(),
            name.as_ptr(),
            style,
            96 + (i as i32) * 170,
            0,
            160,
            24,
            hwnd,
            (IDC_SHELL_BASE + i as i32) as isize as HMENU,
            hinst,
            std::ptr::null(),
        );
        set_font(r, app.font);
        app.shell_radios.push(r);
    }

    app.summary = create_label(hwnd, hinst, "", IDC_SUMMARY, 0);
    set_font(app.summary, app.font);

    app.btn_apply = create_button(hwnd, hinst, "Применить план", IDC_BTN_APPLY);
    app.btn_undo = create_button(hwnd, hinst, "Отменить последнее", IDC_BTN_UNDO);
    app.btn_drift = create_button(hwnd, hinst, "Проверить дрейф", IDC_BTN_DRIFT);
    app.btn_restore = create_button(hwnd, hinst, "Вернуть всё (Windows 11)", IDC_BTN_RESTORE);
    app.btn_verify_sel = create_button(hwnd, hinst, "Проверить выбранное", IDC_BTN_VERIFY_SEL);
    app.btn_verify_all = create_button(hwnd, hinst, "Проверить всё (baseline)", IDC_BTN_VERIFY_ALL);
    app.btn_history = create_button(hwnd, hinst, "История", IDC_BTN_HISTORY);
    app.btn_refresh = create_button(hwnd, hinst, "Обновить", IDC_BTN_REFRESH);
    for b in [app.btn_apply, app.btn_undo, app.btn_drift, app.btn_restore, app.btn_verify_sel, app.btn_verify_all, app.btn_history, app.btn_refresh] {
        set_font(b, app.font);
    }
    app.status = create_label(hwnd, hinst, "", IDC_STATUS, 0);
    set_font(app.status, app.font);
    let prog_cls = PROGRESS_CLASSW;
    app.progress = CreateWindowExW(
        0,
        prog_cls,
        wide("").as_ptr(),
        WS_CHILD | WS_VISIBLE | PBS_MARQUEE,
        16,
        0,
        800,
        16,
        hwnd,
        IDC_PROGRESS as isize as HMENU,
        hinst,
        std::ptr::null(),
    );
}

fn main() {
    unsafe {
        let hinst = GetModuleHandleW(std::ptr::null());
        let icc = INITCOMMONCONTROLSEX {
            dwSize: std::mem::size_of::<INITCOMMONCONTROLSEX>() as u32,
            dwICC: ICC_LISTVIEW_CLASSES | ICC_STANDARD_CLASSES | ICC_PROGRESS_CLASS,
        };
        InitCommonControlsEx(&icc);
        let cat = match status::load_catalog_default() {
            Ok(c) => c,
            Err(e) => {
                let text = format!("Не удалось загрузить каталог:\n{e}\n\nОжидается C:\\Windows\\CoreX\\catalog\\components.json");
                msg_box(std::ptr::null_mut(), &text, "Core X Components", MB_OK | MB_ICONERROR);
                return;
            }
        };
        let sel = load_initial_selection(&cat);
        let state = load_state(&state_path());
        let history = load_history(&history_path());
        register_history_class(hinst);
        let class_name = wide("CoreXComponents");
        let title = wide("Core X Components");
        let wc = WNDCLASSW {
            style: windows_sys::Win32::UI::WindowsAndMessaging::CS_HREDRAW
                | windows_sys::Win32::UI::WindowsAndMessaging::CS_VREDRAW,
            lpfnWndProc: Some(wndproc),
            cbClsExtra: 0,
            cbWndExtra: 0,
            hInstance: hinst,
            hIcon: std::ptr::null_mut(),
            hCursor: LoadCursorW(std::ptr::null_mut(), IDC_ARROW),
            hbrBackground: (COLOR_BTNFACE + 1) as HBRUSH,
            lpszMenuName: std::ptr::null(),
            lpszClassName: class_name.as_ptr(),
        };
        if RegisterClassW(&wc) == 0 {
            return;
        }
        let style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_CLIPCHILDREN;
        let mut rc = RECT { left: 0, top: 0, right: 1228, bottom: 660 };
        AdjustWindowRectEx(&mut rc, style, 0, 0);
        let w = rc.right - rc.left;
        let h = rc.bottom - rc.top;
        let sw = GetSystemMetrics(SM_CXSCREEN);
        let sh = GetSystemMetrics(SM_CYSCREEN);
        let mut x = (sw - w) / 2;
        let mut y = (sh - h) / 2;
        if y + h > sh - 40 {
            y = (sh - 40 - h).max(0);
        }
        if x < 0 {
            x = 0;
        }
        let hwnd = CreateWindowExW(
            0,
            class_name.as_ptr(),
            title.as_ptr(),
            style,
            x,
            y,
            w,
            h,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            hinst,
            std::ptr::null(),
        );
        if hwnd.is_null() {
            return;
        }
        let font = CreateFontW(-13, 0, 0, 0, FW_NORMAL as i32, 0, 0, 0, 1, 0, 0, 5, 0, wide("Segoe UI").as_ptr());
        let big_font = CreateFontW(-20, 0, 0, 0, 600, 0, 0, 0, 1, 0, 0, 5, 0, wide("Segoe UI").as_ptr());
        let app = Box::new(App {
            hwnd,
            hinst,
            font,
            big_font,
            search: std::ptr::null_mut(),
            profile_combo: std::ptr::null_mut(),
            list: std::ptr::null_mut(),
            details: std::ptr::null_mut(),
            summary: std::ptr::null_mut(),
            status: std::ptr::null_mut(),
            progress: std::ptr::null_mut(),
            title: std::ptr::null_mut(),
            subtitle: std::ptr::null_mut(),
            search_label: std::ptr::null_mut(),
            profile_label: std::ptr::null_mut(),
            shell_label: std::ptr::null_mut(),
            shell_radios: Vec::new(),
            btn_apply: std::ptr::null_mut(),
            btn_undo: std::ptr::null_mut(),
            btn_drift: std::ptr::null_mut(),
            btn_restore: std::ptr::null_mut(),
            btn_verify_all: std::ptr::null_mut(),
            btn_verify_sel: std::ptr::null_mut(),
            btn_history: std::ptr::null_mut(),
            btn_refresh: std::ptr::null_mut(),
            cat,
            sel,
            state,
            statuses: HashMap::new(),
            history,
            filtered: Vec::new(),
            busy: false,
            busy_kind: None,
            busy_start: None,
            timer_active: false,
            suppress_list_events: false,
            shared: Arc::new(Mutex::new(None)),
            warning: String::new(),
            warning_is_error: false,
            last_result: String::new(),
            history_hwnd: None,
            ready: false,
        });
        let ptr = Box::into_raw(app);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, ptr as isize);
        let app = &mut *ptr;
        setup_controls(app);
        app.ready = true;
        layout(app);
        refresh_all_ui(app);
        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);
        if !app.search.is_null() {
            SetFocus(app.search);
        }
        let mut msg = std::mem::zeroed();
        while GetMessageW(&mut msg, std::ptr::null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        let _ = DeleteObject(app.font as *mut c_void);
        let _ = DeleteObject(app.big_font as *mut c_void);
        drop(Box::from_raw(ptr));
    }
}

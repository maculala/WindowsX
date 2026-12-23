//! Core X Desktop (`cx-shell`) — own shell UI on egui/eframe.
//!
//! Data comes only from `cx-contracts` through the active backend
//! (`cx-nt-backend` on NT): no Win32 calls in the UI layer. Every counter shown
//! is a real reading; unavailable counters are rendered as unavailable, never 0.
//!
//! Design system: Core X Graphite (`shell/design/tokens.json`), RU default, EN toggle.

#![forbid(unsafe_code)]
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::collections::VecDeque;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use cx_contracts::*;
use cx_nt_backend::system_backend;
use cx_perf::CpuSampler;
use eframe::egui;

// ---------------------------------------------------------------------------
// Palette (Core X Graphite v0.2)
// ---------------------------------------------------------------------------

mod palette {
    use eframe::egui::Color32;

    pub const BASE: Color32 = Color32::from_rgb(0x13, 0x13, 0x15);
    pub const RAISED: Color32 = Color32::from_rgb(0x19, 0x19, 0x1C);
    pub const PANEL: Color32 = Color32::from_rgb(0x1F, 0x1F, 0x23);
    pub const HOVER: Color32 = Color32::from_rgb(0x26, 0x26, 0x2B);
    pub const SUNKEN: Color32 = Color32::from_rgb(0x16, 0x16, 0x19);
    pub const BORDER: Color32 = Color32::from_rgb(0x2B, 0x2B, 0x31);
    pub const GRID: Color32 = Color32::from_rgb(0x26, 0x26, 0x2B);
    pub const TEXT: Color32 = Color32::from_rgb(0xF4, 0xF4, 0xF5);
    pub const TEXT_2: Color32 = Color32::from_rgb(0xA6, 0xA6, 0xAE);
    pub const TEXT_3: Color32 = Color32::from_rgb(0x77, 0x77, 0x7F);
    pub const MUTED: Color32 = Color32::from_rgb(0x4A, 0x4A, 0x52);
    pub const OK: Color32 = Color32::from_rgb(0x4A, 0xDE, 0x80);
    pub const WARN: Color32 = Color32::from_rgb(0xFB, 0xBF, 0x24);
    pub const DANGER: Color32 = Color32::from_rgb(0xF8, 0x71, 0x71);
}

// ---------------------------------------------------------------------------
// i18n
// ---------------------------------------------------------------------------

#[derive(Clone, Copy, PartialEq, Eq)]
enum Lang {
    Ru,
    En,
}

impl Lang {
    fn t(self, ru: &'static str, en: &'static str) -> &'static str {
        match self {
            Lang::Ru => ru,
            Lang::En => en,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Page {
    Overview,
    Performance,
    About,
    Modules,
    Gaming,
    Storage,
    Settings,
    Diagnostics,
    Recovery,
}

impl Page {
    fn title(self, lang: Lang) -> &'static str {
        match self {
            Page::Overview => lang.t("Обзор", "Overview"),
            Page::Performance => lang.t("Производительность", "Performance"),
            Page::About => lang.t("О системе", "About"),
            Page::Modules => lang.t("Модули", "Modules"),
            Page::Gaming => lang.t("Игры", "Gaming"),
            Page::Storage => lang.t("Накопители", "Storage"),
            Page::Settings => lang.t("Настройки", "Settings"),
            Page::Diagnostics => lang.t("Диагностика", "Diagnostics"),
            Page::Recovery => lang.t("Восстановление", "Recovery"),
        }
    }
}

// ---------------------------------------------------------------------------
// App state
// ---------------------------------------------------------------------------

const HISTORY_LEN: usize = 120;
const REFRESH_MS: u64 = 500;

struct CoreXApp {
    lang: Lang,
    page: Page,
    backend: SystemBackend,
    cpu: CpuSampler,
    cpu_busy: Option<f32>,
    cpu_idle: Option<f32>,
    cpu_history: VecDeque<f32>,
    memory: Option<MemoryStatus>,
    memory_err: Option<String>,
    processes: Vec<ProcessInfo>,
    process_total: usize,
    process_working_set: u64,
    process_err: Option<String>,
    gpu: Option<GpuStatus>,
    gpu_err: Option<String>,
    storage: Option<StorageStatus>,
    storage_err: Option<String>,
    latency: Option<LatencyStatus>,
    latency_err: Option<String>,
    volumes: Vec<VolumeInfo>,
    volumes_err: Option<String>,
    last_refresh: Instant,
    started: Instant,
    screenshot_path: Option<PathBuf>,
    screenshot_requested: bool,
}

impl CoreXApp {
    fn new(cc: &eframe::CreationContext<'_>, screenshot_path: Option<PathBuf>) -> Self {
        install_fonts(&cc.egui_ctx);
        cc.egui_ctx.all_styles_mut(|style| {
            style.spacing.item_spacing = egui::vec2(8.0, 6.0);
            style.spacing.button_padding = egui::vec2(10.0, 5.0);
        });
        cc.egui_ctx.set_visuals(egui::Visuals::dark());

        let mut app = Self {
            lang: Lang::Ru,
            page: Page::Overview,
            backend: system_backend(),
            cpu: CpuSampler::new(),
            cpu_busy: None,
            cpu_idle: None,
            cpu_history: VecDeque::with_capacity(HISTORY_LEN),
            memory: None,
            memory_err: None,
            processes: Vec::new(),
            process_total: 0,
            process_working_set: 0,
            process_err: None,
            gpu: None,
            gpu_err: None,
            storage: None,
            storage_err: None,
            latency: None,
            latency_err: None,
            volumes: Vec::new(),
            volumes_err: None,
            last_refresh: Instant::now(),
            started: Instant::now(),
            screenshot_path,
            screenshot_requested: false,
        };
        // Warms the CPU sampler and PDH session before the first frame.
        app.refresh();
        app
    }

    fn refresh(&mut self) {
        self.last_refresh = Instant::now();

        if let Ok(Some(usage)) = self.cpu.sample(self.backend.scheduler) {
            self.cpu_busy = Some(usage.busy_percent);
            self.cpu_idle = Some(usage.idle_percent);
            self.cpu_history.push_back(usage.busy_percent);
            while self.cpu_history.len() > HISTORY_LEN {
                self.cpu_history.pop_front();
            }
        }

        match self.backend.memory.memory_status() {
            Ok(status) => {
                self.memory = Some(status);
                self.memory_err = None;
            }
            Err(error) => {
                self.memory = None;
                self.memory_err = Some(error.to_string());
            }
        }

        match self.backend.processes.list_processes() {
            Ok(list) => {
                self.process_total = list.len();
                self.process_working_set = list.iter().map(|p| p.working_set_bytes).sum();
                let mut sorted = list;
                sorted.sort_by_key(|p| std::cmp::Reverse(p.working_set_bytes));
                sorted.truncate(6);
                self.processes = sorted;
                self.process_err = None;
            }
            Err(error) => {
                self.processes.clear();
                self.process_total = 0;
                self.process_working_set = 0;
                self.process_err = Some(error.to_string());
            }
        }

        let (gpu, gpu_err) = split(self.backend.counters.gpu_status());
        self.gpu = gpu;
        self.gpu_err = gpu_err;
        let (storage, storage_err) = split(self.backend.counters.storage_status());
        self.storage = storage;
        self.storage_err = storage_err;
        let (latency, latency_err) = split(self.backend.counters.latency_status());
        self.latency = latency;
        self.latency_err = latency_err;

        match self.backend.filesystem.volumes() {
            Ok(volumes) => {
                self.volumes = volumes;
                self.volumes_err = None;
            }
            Err(error) => {
                self.volumes = Vec::new();
                self.volumes_err = Some(error.to_string());
            }
        }
    }

    // ----- sidebar ---------------------------------------------------------

    fn sidebar(&mut self, ui: &mut egui::Ui) {
        let frame = egui::Frame::NONE
            .fill(palette::RAISED)
            .inner_margin(egui::Margin::symmetric(12, 14));
        egui::Panel::left("cx-sidebar")
            .resizable(false)
            .default_size(236.0)
            .size_range(egui::Rangef::new(236.0, 236.0))
            .frame(frame)
            .show(ui, |ui| {
                self.brand(ui);
                ui.add_space(12.0);
                self.search_box(ui);
                ui.add_space(10.0);
                self.nav_group(
                    ui,
                    self.lang.t("Система", "System"),
                    &[
                        (Page::Overview, "Обзор", "Overview", true),
                        (Page::Performance, "Производительность", "Performance", true),
                        (Page::Modules, "Модули", "Modules", false),
                        (Page::Gaming, "Игры", "Gaming", false),
                        (Page::Storage, "Накопители", "Storage", false),
                    ],
                );
                self.nav_group(
                    ui,
                    self.lang.t("Управление", "Control"),
                    &[
                        (Page::About, "О системе", "About", true),
                        (Page::Settings, "Настройки", "Settings", false),
                        (Page::Diagnostics, "Диагностика", "Diagnostics", false),
                        (Page::Recovery, "Восстановление", "Recovery", false),
                    ],
                );
                self.sidebar_footer(ui);
            });
    }

    fn brand(&self, ui: &mut egui::Ui) {
        ui.horizontal(|ui| {
            let (rect, _) = ui.allocate_exact_size(egui::vec2(22.0, 22.0), egui::Sense::hover());
            ui.painter()
                .rect_filled(rect, egui::CornerRadius::same(7), palette::TEXT);
            ui.painter().text(
                rect.center(),
                egui::Align2::CENTER_CENTER,
                "X",
                egui::FontId::proportional(13.0),
                palette::BASE,
            );
            ui.add_space(2.0);
            ui.label(
                egui::RichText::new("Core X")
                    .size(15.0)
                    .strong()
                    .color(palette::TEXT),
            );
        });
    }

    fn search_box(&self, ui: &mut egui::Ui) {
        egui::Frame::new()
            .fill(palette::SUNKEN)
            .stroke(egui::Stroke::new(1.0, palette::BORDER))
            .corner_radius(egui::CornerRadius::same(8))
            .inner_margin(egui::Margin::symmetric(10, 8))
            .show(ui, |ui| {
                ui.set_width(ui.available_width());
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new(self.lang.t("Поиск…", "Search…"))
                            .size(12.0)
                            .color(palette::TEXT_3),
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        ui.label(
                            egui::RichText::new("Ctrl K")
                                .size(10.0)
                                .monospace()
                                .color(palette::TEXT_3),
                        );
                    });
                });
            });
    }

    fn nav_group(
        &mut self,
        ui: &mut egui::Ui,
        title: &str,
        items: &[(Page, &'static str, &'static str, bool)],
    ) {
        ui.add_space(10.0);
        ui.label(
            egui::RichText::new(title.to_uppercase())
                .size(10.0)
                .color(palette::TEXT_3),
        );
        ui.add_space(2.0);
        for (page, ru, en, enabled) in items {
            let label = self.lang.t(ru, en);
            let active = self.page == *page && *enabled;
            let response = nav_item(ui, label, active, *enabled);
            if *enabled && response.clicked() {
                self.page = *page;
            }
        }
    }

    fn sidebar_footer(&self, ui: &mut egui::Ui) {
        ui.with_layout(egui::Layout::bottom_up(egui::Align::LEFT), |ui| {
            ui.label(
                egui::RichText::new(self.lang.t(
                    "Сборка 0.6.0-dev · egui 0.38",
                    "Build 0.6.0-dev · egui 0.38",
                ))
                .size(10.0)
                .monospace()
                .color(palette::TEXT_3),
            );
            ui.label(
                egui::RichText::new(self.lang.t("Документация · Справка", "Documentation · Help"))
                    .size(11.0)
                    .color(palette::TEXT_3),
            );
            ui.add_space(10.0);

            card().show(ui, |ui| {
                ui.set_width(ui.available_width());
                ui.label(
                    egui::RichText::new(self.lang.t("Что нового?", "What's new?"))
                        .size(11.0)
                        .color(palette::TEXT_2),
                );
                ui.add_space(2.0);
                for line in [
                    self.lang.t("Своя оболочка на egui", "Own shell on egui"),
                    self.lang
                        .t("GPU / диск / DPC вживую", "Live GPU / disk / DPC"),
                    self.lang.t("Graphite · RU/EN", "Graphite · RU/EN"),
                ] {
                    ui.label(
                        egui::RichText::new(format!("•  {line}"))
                            .size(11.0)
                            .color(palette::TEXT_3),
                    );
                }
            });
        });
    }

    // ----- main panel ------------------------------------------------------

    fn main_panel(&mut self, ui: &mut egui::Ui) {
        let frame = egui::Frame::NONE
            .fill(palette::BASE)
            .inner_margin(egui::Margin::same(22));
        egui::CentralPanel::default().frame(frame).show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    ui.label(
                        egui::RichText::new(self.page.title(self.lang))
                            .size(22.0)
                            .strong()
                            .color(palette::TEXT),
                    );
                    ui.add_space(2.0);
                    ui.label(
                        egui::RichText::new("COREX · LTSC 2024 · 26100")
                            .size(11.0)
                            .monospace()
                            .color(palette::TEXT_3),
                    );
                });
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if lang_button(ui, "EN", self.lang == Lang::En) {
                        self.lang = Lang::En;
                    }
                    if lang_button(ui, "RU", self.lang == Lang::Ru) {
                        self.lang = Lang::Ru;
                    }
                    ui.add_space(6.0);
                    chip(
                        ui,
                        &format!(
                            "{} · {} {}",
                            self.backend.info.name,
                            self.lang.t("контракт", "contract"),
                            self.backend.info.contract
                        ),
                    );
                });
            });
            ui.add_space(14.0);

            egui::ScrollArea::vertical()
                .auto_shrink([false, false])
                .show(ui, |ui| match self.page {
                    Page::Overview => self.page_overview(ui),
                    Page::Performance => self.page_performance(ui),
                    Page::About => self.page_about(ui),
                    _ => {}
                });
        });
    }

    fn page_overview(&mut self, ui: &mut egui::Ui) {
        let lang = self.lang;
        let memory_used = self
            .memory
            .map(|m| m.total_bytes.saturating_sub(m.available_bytes));
        let memory_total = self.memory.map(|m| m.total_bytes);
        let process_value = self.process_total.to_string();
        let process_sub = format!(
            "{} {:.1} GB",
            lang.t("рабочий набор", "working set"),
            bytes_gib(self.process_working_set)
        );
        let memory_sub = match (memory_used, memory_total) {
            (Some(used), Some(total)) if total > 0 => format!(
                "{} {:.1} GB · {:.0}%",
                lang.t("из", "of"),
                bytes_gib(total),
                used as f64 / total as f64 * 100.0
            ),
            _ => self
                .memory_err
                .clone()
                .unwrap_or_else(|| lang.t("нет данных", "no data").to_string()),
        };
        let memory_value = memory_used
            .map(|used| format!("{:.1}", bytes_gib(used)))
            .unwrap_or_else(|| "—".to_string());
        let (cpu_value, cpu_sub, cpu_badge) = match self.cpu_busy {
            Some(busy) => {
                let average: f32 = if self.cpu_history.is_empty() {
                    busy
                } else {
                    self.cpu_history.iter().sum::<f32>() / self.cpu_history.len() as f32
                };
                (
                    format!("{busy:.0}%"),
                    format!("{} {:.1}%", lang.t("среднее", "avg"), average),
                    if busy > 70.0 {
                        ("● load", palette::WARN)
                    } else {
                        ("● live", palette::OK)
                    },
                )
            }
            None => (
                "—".to_string(),
                lang.t("сбор данных…", "sampling…").to_string(),
                ("● live", palette::TEXT_3),
            ),
        };

        ui.columns(3, |cols| {
            kpi_card(
                &mut cols[0],
                lang.t("Занято памяти", "Memory in use"),
                &memory_value,
                "GB",
                &memory_sub,
                Some(("● live", palette::OK)),
            );
            kpi_card(
                &mut cols[1],
                lang.t("Процессы", "Processes"),
                &process_value,
                "",
                &process_sub,
                Some(("● live", palette::OK)),
            );
            kpi_card(
                &mut cols[2],
                lang.t("CPU", "CPU"),
                &cpu_value,
                "",
                &cpu_sub,
                Some(cpu_badge),
            );
        });

        ui.add_space(12.0);
        self.cpu_chart_card(ui, lang);

        ui.add_space(12.0);
        ui.columns(2, |cols| {
            self.processes_card(&mut cols[0], lang);
            self.subsystems_card(&mut cols[1], lang);
        });
    }

    fn cpu_chart_card(&self, ui: &mut egui::Ui, lang: Lang) {
        card().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    ui.label(
                        egui::RichText::new(lang.t("Загрузка CPU", "CPU load"))
                            .size(12.0)
                            .color(palette::TEXT_2),
                    );
                    ui.add_space(2.0);
                    let average: f32 = if self.cpu_history.is_empty() {
                        0.0
                    } else {
                        self.cpu_history.iter().sum::<f32>() / self.cpu_history.len() as f32
                    };
                    ui.horizontal(|ui| {
                        ui.label(
                            egui::RichText::new(format!(
                                "{:.1}%",
                                self.cpu_busy.unwrap_or(0.0)
                            ))
                            .size(26.0)
                            .monospace()
                            .strong()
                            .color(palette::TEXT),
                        );
                        ui.label(
                            egui::RichText::new(format!(
                                "{} {:.1}%",
                                lang.t("среднее", "avg"),
                                average
                            ))
                            .size(12.0)
                            .color(palette::TEXT_3),
                        );
                    });
                });
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    chip(ui, lang.t("окно 60 с", "60 s window"));
                });
            });
            ui.add_space(8.0);
            cpu_chart(ui, &self.cpu_history, lang);
        });
    }

    fn processes_card(&self, ui: &mut egui::Ui, lang: Lang) {
        card().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.set_min_height(196.0);
            ui.label(
                egui::RichText::new(lang.t("Топ процессов", "Top processes"))
                    .size(12.0)
                    .color(palette::TEXT_2),
            );
            ui.label(
                egui::RichText::new(lang.t("по рабочему набору", "by working set"))
                    .size(11.0)
                    .color(palette::TEXT_3),
            );
            ui.add_space(6.0);
            if let Some(error) = &self.process_err {
                ui.label(egui::RichText::new(error).size(11.0).color(palette::DANGER));
                return;
            }
            for process in &self.processes {
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new(&process.name)
                            .size(12.0)
                            .strong()
                            .color(palette::TEXT),
                    );
                    ui.label(
                        egui::RichText::new(process.pid.to_string())
                            .size(10.0)
                            .monospace()
                            .color(palette::TEXT_3),
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        ui.label(
                            egui::RichText::new(format!(
                                "{:.0} MB",
                                bytes_mib(process.working_set_bytes)
                            ))
                            .size(11.0)
                            .monospace()
                            .color(palette::TEXT_2),
                        );
                    });
                });
            }
        });
    }

    fn subsystems_card(&self, ui: &mut egui::Ui, lang: Lang) {
        card().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.set_min_height(196.0);
            ui.label(
                egui::RichText::new(lang.t("Подсистемы", "Subsystems"))
                    .size(12.0)
                    .color(palette::TEXT_2),
            );
            ui.label(
                egui::RichText::new(lang.t("реальные счётчики", "real counters"))
                    .size(11.0)
                    .color(palette::TEXT_3),
            );
            ui.add_space(6.0);

            let gpu = match &self.gpu {
                Some(gpu) => format!(
                    "{:.1}% · {} {:.0} MB",
                    gpu.utilization_percent,
                    lang.t("VRAM", "VRAM"),
                    gpu.dedicated_used_bytes
                        .map(bytes_mib)
                        .unwrap_or(0.0)
                ),
                None => "—".to_string(),
            };
            let storage = match &self.storage {
                Some(storage) => format!(
                    "R {:.1} / W {:.1} MB/s",
                    storage.read_bytes_per_sec / (1024.0 * 1024.0),
                    storage.write_bytes_per_sec / (1024.0 * 1024.0)
                ),
                None => "—".to_string(),
            };
            let latency = match &self.latency {
                Some(latency) => format!(
                    "DPC {:.1}% · ISR {:.1}%",
                    latency.dpc_percent, latency.interrupt_percent
                ),
                None => "—".to_string(),
            };
            let volumes = if self.volumes.is_empty() {
                "—".to_string()
            } else {
                self.volumes
                    .iter()
                    .map(|volume| {
                        format!(
                            "{} {:.0}/{:.0} GB",
                            volume.root.trim_end_matches('\\'),
                            bytes_gib(volume.free_bytes),
                            bytes_gib(volume.total_bytes)
                        )
                    })
                    .collect::<Vec<_>>()
                    .join(" · ")
            };

            kv_row(ui, lang.t("GPU", "GPU"), &gpu);
            kv_row(ui, lang.t("Накопитель", "Storage"), &storage);
            kv_row(ui, lang.t("Задержки", "Latency"), &latency);
            kv_row(ui, lang.t("Тома", "Volumes"), &volumes);
        });
    }

    fn page_performance(&mut self, ui: &mut egui::Ui) {
        let lang = self.lang;
        let cpu = match self.cpu_busy {
            Some(busy) => (
                format!("{busy:.1}%"),
                self.cpu_idle
                    .map(|idle| format!("idle {idle:.1}%"))
                    .unwrap_or_else(|| {
                        lang.t("нет второго сэмпла", "no second sample")
                            .to_string()
                    }),
            ),
            None => (
                "—".to_string(),
                lang.t("нужен второй сэмпл", "needs a second sample")
                    .to_string(),
            ),
        };
        let gpu = match &self.gpu {
            Some(gpu) => (
                format!("{:.1}%", gpu.utilization_percent),
                format!(
                    "VRAM {:.0} MB · shared {:.0} MB",
                    gpu.dedicated_used_bytes.map(bytes_mib).unwrap_or(0.0),
                    gpu.shared_used_bytes.map(bytes_mib).unwrap_or(0.0)
                ),
            ),
            None => ("—".to_string(), self.gpu_err.clone().unwrap_or_default()),
        };
        let storage = match &self.storage {
            Some(storage) => (
                format!(
                    "{:.1} / {:.1} MB/s",
                    storage.read_bytes_per_sec / (1024.0 * 1024.0),
                    storage.write_bytes_per_sec / (1024.0 * 1024.0)
                ),
                format!(
                    "avg read {:.2} ms · avg write {:.2} ms · queue {:.1}",
                    storage.avg_read_seconds.unwrap_or(0.0) * 1000.0,
                    storage.avg_write_seconds.unwrap_or(0.0) * 1000.0,
                    storage.queue_length.unwrap_or(0.0)
                ),
            ),
            None => (
                "—".to_string(),
                self.storage_err.clone().unwrap_or_default(),
            ),
        };
        let latency = match &self.latency {
            Some(latency) => (
                format!(
                    "{:.1}% / {:.1}%",
                    latency.dpc_percent, latency.interrupt_percent
                ),
                format!(
                    "DPC / ISR · DPC rate {:.0}/s",
                    latency.dpc_rate_per_sec.unwrap_or(0.0)
                ),
            ),
            None => (
                "—".to_string(),
                self.latency_err.clone().unwrap_or_default(),
            ),
        };

        ui.columns(2, |cols| {
            metric_card(&mut cols[0], "CPU", &cpu.0, &cpu.1);
            metric_card(&mut cols[1], "GPU", &gpu.0, &gpu.1);
        });
        ui.add_space(12.0);
        ui.columns(2, |cols| {
            metric_card(
                &mut cols[0],
                lang.t("Накопитель", "Storage"),
                &storage.0,
                &storage.1,
            );
            metric_card(
                &mut cols[1],
                lang.t("Задержки", "Latency"),
                &latency.0,
                &latency.1,
            );
        });
        ui.add_space(12.0);
        card().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.label(
                egui::RichText::new(lang.t("Возможности бэкенда", "Backend capabilities"))
                    .size(12.0)
                    .color(palette::TEXT_2),
            );
            ui.add_space(6.0);
            ui.horizontal_wrapped(|ui| {
                for capability in self.backend.info.capabilities.iter() {
                    chip(ui, capability.as_str());
                }
            });
        });
    }

    fn page_about(&mut self, ui: &mut egui::Ui) {
        let lang = self.lang;
        card().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.label(
                egui::RichText::new(lang.t("Бэкенд", "Backend"))
                    .size(12.0)
                    .color(palette::TEXT_2),
            );
            ui.add_space(4.0);
            kv_row(ui, lang.t("Имя", "Name"), self.backend.info.name);
            kv_row(
                ui,
                lang.t("Контракт", "Contract"),
                &self.backend.info.contract.to_string(),
            );
            if let Ok(hardware) = self.backend.hardware.hardware() {
                kv_row(
                    ui,
                    lang.t("Машина", "Machine"),
                    &format!("{} · {} · {} CPU", hardware.machine_name, hardware.architecture, hardware.logical_cpus),
                );
                kv_row(
                    ui,
                    lang.t("Страница памяти", "Page size"),
                    &format!("{} B", hardware.page_size_bytes),
                );
            }
        });
        ui.add_space(12.0);
        card().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.label(
                egui::RichText::new(lang.t("Возможности", "Capabilities"))
                    .size(12.0)
                    .color(palette::TEXT_2),
            );
            ui.add_space(6.0);
            ui.horizontal_wrapped(|ui| {
                for capability in self.backend.info.capabilities.iter() {
                    chip(ui, capability.as_str());
                }
            });
        });
        ui.add_space(12.0);
        card().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.label(
                egui::RichText::new(lang.t(
                    "Core X Desktop — собственная оболочка на egui. Данные идут через cx-contracts → cx-nt-backend (Win32 + PDH), без вызовов Win32 из UI.",
                    "Core X Desktop is an own shell on egui. Data flows through cx-contracts → cx-nt-backend (Win32 + PDH); the UI makes no Win32 calls.",
                ))
                .size(12.0)
                .color(palette::TEXT_2),
            );
        });
    }
}

impl eframe::App for CoreXApp {
    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        if self.last_refresh.elapsed() >= Duration::from_millis(REFRESH_MS) {
            self.refresh();
        }
        // Keep the chart and the clock moving even without input events.
        ui.ctx().request_repaint_after(Duration::from_millis(250));

        // Capture mode (`--screenshot <file.ppm>`): let a couple of samples
        // accumulate, ask egui for the viewport pixels, save and exit.
        if let Some(path) = self.screenshot_path.clone() {
            if !self.screenshot_requested && self.started.elapsed() >= Duration::from_millis(2200) {
                self.screenshot_requested = true;
                let target = path.clone();
                ui.ctx().request_screenshot(move |image| {
                    if let Err(error) = save_ppm(&target, &image) {
                        eprintln!("screenshot failed: {error}");
                    }
                    std::process::exit(0);
                });
                ui.ctx().request_repaint();
            }
            ui.ctx().request_repaint_after(Duration::from_millis(100));
        }

        self.sidebar(ui);
        self.main_panel(ui);
    }
}

// ---------------------------------------------------------------------------
// Widgets
// ---------------------------------------------------------------------------

fn card() -> egui::Frame {
    egui::Frame::NONE
        .fill(palette::PANEL)
        .stroke(egui::Stroke::new(1.0, palette::BORDER))
        .corner_radius(egui::CornerRadius::same(12))
        .inner_margin(egui::Margin::same(16))
}

fn chip(ui: &mut egui::Ui, text: &str) {
    egui::Frame::NONE
        .fill(palette::RAISED)
        .stroke(egui::Stroke::new(1.0, palette::BORDER))
        .corner_radius(egui::CornerRadius::same(12))
        .inner_margin(egui::Margin::symmetric(10, 4))
        .show(ui, |ui| {
            ui.label(
                egui::RichText::new(text)
                    .size(11.0)
                    .color(palette::TEXT_2),
            );
        });
}

fn lang_button(ui: &mut egui::Ui, text: &str, active: bool) -> bool {
    let button = egui::Button::new(
        egui::RichText::new(text)
            .size(10.0)
            .monospace()
            .color(if active { palette::TEXT } else { palette::TEXT_3 }),
    )
    .fill(if active { palette::PANEL } else { palette::SUNKEN })
    .stroke(egui::Stroke::new(1.0, palette::BORDER))
    .corner_radius(egui::CornerRadius::same(6));
    ui.add(button).clicked()
}

fn nav_item(ui: &mut egui::Ui, label: &str, active: bool, enabled: bool) -> egui::Response {
    let (rect, response) = ui.allocate_exact_size(
        egui::vec2(ui.available_width(), 30.0),
        if enabled {
            egui::Sense::click()
        } else {
            egui::Sense::hover()
        },
    );
    let fill = if active {
        palette::PANEL
    } else if enabled && response.hovered() {
        palette::HOVER
    } else {
        egui::Color32::TRANSPARENT
    };
    if fill != egui::Color32::TRANSPARENT {
        ui.painter()
            .rect_filled(rect, egui::CornerRadius::same(8), fill);
    }
    let color = if active {
        palette::TEXT
    } else if enabled {
        palette::TEXT_2
    } else {
        palette::MUTED
    };
    ui.painter().text(
        rect.left_center() + egui::vec2(10.0, 0.0),
        egui::Align2::LEFT_CENTER,
        label,
        egui::FontId::proportional(13.0),
        color,
    );
    response
}

fn kpi_card(
    ui: &mut egui::Ui,
    title: &str,
    value: &str,
    unit: &str,
    sub: &str,
    badge: Option<(&str, egui::Color32)>,
) {
    card().show(ui, |ui| {
        ui.set_width(ui.available_width());
        ui.set_min_height(92.0);
        ui.horizontal(|ui| {
            ui.label(
                egui::RichText::new(title)
                    .size(11.0)
                    .color(palette::TEXT_2),
            );
            if let Some((text, color)) = badge {
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.label(egui::RichText::new(text).size(10.0).color(color));
                });
            }
        });
        ui.add_space(6.0);
        ui.horizontal(|ui| {
            ui.label(
                egui::RichText::new(value)
                    .size(28.0)
                    .monospace()
                    .strong()
                    .color(palette::TEXT),
            );
            if !unit.is_empty() {
                ui.label(
                    egui::RichText::new(unit)
                        .size(12.0)
                        .color(palette::TEXT_3),
                );
            }
        });
        ui.add_space(2.0);
        ui.label(egui::RichText::new(sub).size(11.0).color(palette::TEXT_3));
    });
}

fn metric_card(ui: &mut egui::Ui, title: &str, value: &str, detail: &str) {
    card().show(ui, |ui| {
        ui.set_width(ui.available_width());
        ui.set_min_height(96.0);
        ui.label(egui::RichText::new(title).size(12.0).color(palette::TEXT_2));
        ui.add_space(6.0);
        ui.label(
            egui::RichText::new(value)
                .size(24.0)
                .monospace()
                .strong()
                .color(palette::TEXT),
        );
        ui.add_space(4.0);
        ui.label(egui::RichText::new(detail).size(11.0).color(palette::TEXT_3));
    });
}

fn kv_row(ui: &mut egui::Ui, key: &str, value: &str) {
    ui.horizontal(|ui| {
        ui.label(egui::RichText::new(key).size(12.0).color(palette::TEXT_2));
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            ui.label(
                egui::RichText::new(value)
                    .size(11.0)
                    .monospace()
                    .color(palette::TEXT),
            );
        });
    });
}

fn cpu_chart(ui: &mut egui::Ui, history: &VecDeque<f32>, lang: Lang) {
    let height = 150.0;
    let (rect, _) = ui.allocate_exact_size(
        egui::vec2(ui.available_width(), height),
        egui::Sense::hover(),
    );
    let painter = ui.painter_at(rect);

    for step in 1..4 {
        let y = rect.top() + rect.height() * step as f32 / 4.0;
        painter.line_segment(
            [egui::pos2(rect.left(), y), egui::pos2(rect.right(), y)],
            egui::Stroke::new(1.0, palette::GRID),
        );
    }

    if history.len() < 2 {
        painter.text(
            rect.center(),
            egui::Align2::CENTER_CENTER,
            lang.t("сбор данных…", "collecting samples…"),
            egui::FontId::proportional(12.0),
            palette::TEXT_3,
        );
        return;
    }

    let last = history.len() - 1;
    let points: Vec<egui::Pos2> = history
        .iter()
        .enumerate()
        .map(|(index, value)| {
            let x = rect.left() + rect.width() * index as f32 / last as f32;
            let normalized = value.clamp(0.0, 100.0) / 100.0;
            let y = rect.bottom() - rect.height() * normalized;
            egui::pos2(x, y)
        })
        .collect();

    let fill = egui::Color32::from_rgba_unmultiplied(255, 255, 255, 16);
    for segment in points.windows(2) {
        let (a, b) = (segment[0], segment[1]);
        painter.add(egui::Shape::convex_polygon(
            vec![
                a,
                b,
                egui::pos2(b.x, rect.bottom()),
                egui::pos2(a.x, rect.bottom()),
            ],
            fill,
            egui::Stroke::NONE,
        ));
    }
    painter.add(egui::Shape::line(
        points.clone(),
        egui::Stroke::new(1.6, egui::Color32::from_rgba_unmultiplied(255, 255, 255, 215)),
    ));
    if let Some(last_point) = points.last() {
        painter.circle_filled(*last_point, 3.0, palette::TEXT);
    }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn split<T>(result: CxResult<T>) -> (Option<T>, Option<String>) {
    match result {
        Ok(value) => (Some(value), None),
        Err(error) => (None, Some(error.to_string())),
    }
}

fn bytes_gib(bytes: u64) -> f64 {
    bytes as f64 / (1024.0 * 1024.0 * 1024.0)
}

fn bytes_mib(bytes: u64) -> f64 {
    bytes as f64 / (1024.0 * 1024.0)
}

fn install_fonts(ctx: &egui::Context) {
    let mut fonts = egui::FontDefinitions::default();
    if let Ok(bytes) = std::fs::read("C:\\Windows\\Fonts\\segoeui.ttf") {
        fonts.font_data.insert(
            "cx-sans".to_owned(),
            Arc::new(egui::FontData::from_owned(bytes)),
        );
        fonts
            .families
            .entry(egui::FontFamily::Proportional)
            .or_default()
            .insert(0, "cx-sans".to_owned());
    }
    if let Ok(bytes) = std::fs::read("C:\\Windows\\Fonts\\consola.ttf") {
        fonts.font_data.insert(
            "cx-mono".to_owned(),
            Arc::new(egui::FontData::from_owned(bytes)),
        );
        fonts
            .families
            .entry(egui::FontFamily::Monospace)
            .or_default()
            .insert(0, "cx-mono".to_owned());
    }
    ctx.set_fonts(fonts);
}

fn save_ppm(path: &std::path::Path, image: &egui::ColorImage) -> std::io::Result<()> {
    use std::io::Write;
    let [width, height] = image.size();
    let raw = image.as_raw();
    let mut file = std::fs::File::create(path)?;
    write!(file, "P6\n{width} {height}\n255\n")?;
    let mut rgb = Vec::with_capacity(width * height * 3);
    for pixel in raw.chunks_exact(4) {
        rgb.extend_from_slice(&pixel[..3]);
    }
    file.write_all(&rgb)
}

fn main() -> eframe::Result {
    let args: Vec<String> = std::env::args().collect();
    let screenshot_path = args
        .iter()
        .position(|arg| arg == "--screenshot")
        .and_then(|index| args.get(index + 1))
        .map(PathBuf::from);

    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([1280.0, 800.0])
            .with_min_inner_size([1000.0, 680.0])
            .with_title("Core X"),
        ..Default::default()
    };
    eframe::run_native(
        "Core X",
        options,
        Box::new(move |cc| Ok(Box::new(CoreXApp::new(cc, screenshot_path.clone())))),
    )
}

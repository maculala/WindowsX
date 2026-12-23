# CORE_X_ARCHITECTURE_AUDIT.md

**Дата:** 2026-12-20 · **Снимок:** `HEAD cb64239` + незакоммиченное рабочее дерево (9 modified, 6 untracked; всё после 19.12 22:37) ·
**Метод:** чтение кода, документов и результатов испытаний; три независимых аудита (Rust-крейты, C++/PowerShell, документация/планы); артефакты из `docs/measurements` и `build/out`. Код не изменялся.

**Повод:** корректировка направления (2026-12-20): Core X — собственная модульная платформа на NT-фундаменте;
NT Backend → будущий Native Kernel; Core X System, Core X Desktop (WinUI 3 + C#), Module Manager, Performance Engine;
B и C сохраняются как отдельные профили. Интерфейс нового Desktop — привычный Windows 11 (панель снизу, «Пуск» и приложения по центру, трей справа, обычные окна с кнопками справа вверху) + тёмное стекло, но собственная реализация.

---

## 1. Вывод за одну минуту

- Фактически Core X сейчас — **набор надстроек над Windows 11 LTSC**: B = штатная оболочка + тёмная тема + политика 22 служб + `cx-control` по запросу; C = своя оболочка Glass (`cx-init`/`cx-desktop`, C++/Win32/GDI+) + та же политика + WSearch off; A = контроль. Установщик — собственный PE-мастер (wimlib). Замеры A/B/C есть.
- Собственные разработки, которые **реально работают**: PE-установщик (`cx-setup.exe`), `cx-desktop`/`cx-init` (C++), `cx-control` (C++), `cx-contracts` + `cx-nt-backend` + `cx-perf` + `cx-bench` (Rust: системные контракты, мониторинг, бенчмарк), `ModuleManager.psm1` (валидация 26 манифестов + DISM-удаление на офлайн-образе), `Packages.psm1` (локальный стор с ревизиями/rollback), `Optimize.ps1`/`policy.json` (службы с rollback), `Stage.ps1`/`pe.ps1` (сборка payload/PE), замеры и скрипты.
- **Чего нет вообще:** C#/WinUI 3 — 0 строк; Core X System как продукт (Service Manager, Package Manager, System API, Config, Diagnostics); Core X Desktop на WinUI 3; Performance Engine как движков (есть только мониторинг/бенч); Native Kernel (пустой крейт без `src/`); полноценный IPC; System API (Service Control, пакеты, модули, конфиг, диагностика).
- **Главные препятствия:** UI, логика и системные вызовы слиты в `shell/desktop/main.cpp` (1031 стр.); четыре копии GDI+ UI; две подсистемы метрик (C++ `nt.hpp` и Rust `cx-perf`); PowerShell как рантайм-слой (WinForms, DISM, sc.exe, CIM); контракты без Service Control/пакетов/модулей/IPC; документация заморожена на 0.7–0.9 и противоречит коду; нет манифестов ISO; замеры по одному прогону с коллектором внутри.
- B13 и C16/C17 сохранены и пригодны как отдельные профили; переписывать их не требуется.

---

## 2. Инвентаризация по факту

### 2.1 Профили

| Профиль | Что это | Оболочка | Оптимизация | Установка | Артефакт |
|---|---|---|---|---|---|
| A | чистая Windows 11 Enterprise LTSC 2024 (26100.1742) | `explorer` | нет | Windows Setup | `docs/measurements/2026-12-19-A/` (JSON) |
| B | Windows shell + Core X | `explorer` + `cx-control.exe` (панель по запросу, ярлык) | `policy.json` — 22 службы (8 disabled / 14 manual), `theme.cmd` через RunOnce (тёмная тема, обои, центр панели), `corex`-админ | PE-мастер (wimlib) | `build/out/CoreX-11-0_13-b.iso` (9,8 ГБ, несжатый WIM) |
| C | Glass (своя оболочка) | `cx-init.exe` → `cx-desktop.exe` (C++/Win32/GDI+); Shell через `glass.cmd` (RunOnce → HKCU-политика Shell → рестарт) | policy 22 + WSearch off + `wlidsvc` demand; тема/обои через `theme.cmd` | PE-мастер | `build/out/CoreX-11-0_17-c.iso` (5,1 ГБ; C16 + фикс рендера PE) |
| C16 | то же, замер в покое | — | — | — | `docs/measurements/2026-12-20-C16/` (своего ISO нет) |

Детали провижининга (факт):
- `installer/vm/windows.cmd` (B): правит `Default\NTUSER.DAT` (тема/обои/панель) — **профиль это не наследует**; поэтому тема ставится `theme.cmd` из HKLM RunOnce; `net user corex CoreX!123` + Administrators (LocalAccount `Group` в unattend не работает); `Optimize.ps1 -Apply`; `cx-control --install-link`.
- `installer/vm/provision.cmd` (C): Shell в specialize ставить нельзя (ломает OOBE — KNOWN_ISSUES #35); `Optimize.ps1 -Apply`; `sc config WSearch disabled`; `sc config wlidsvc demand`; `net user corex` + Administrators.
- `installer/vm/glass.cmd`: при первом входе ставит `HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System\Shell = %SystemRoot%\CoreX\cx-init.exe` и перезагружает.
- `installer/vm/answer-full.xml`: specialize (provision.cmd, RunOnce `theme.cmd`/`glass.cmd`), oobeSystem (LocalAccount `corex`, AutoLogon), FirstLogonCommands (коллектор). **VM-only**: `WillWipeDisk`, пароль в открытом виде, `LabConfig` Bypass.
- `optimize.ps1`: 8 disabled — DiagTrack, SysMain, CDPSvc, CDPUserSvc, cbdhsvc, OneSyncSvc, UdkUserSvc, SSDPSRV; 14 demand — Spooler, PcaSvc, RmSvc, lmhosts, NcbService, DPS, WdiSystemHost, DusmSvc, ShellHWDetection, SENS, TrkWks, LanmanServer, BDESVC, edgeupdate. Сохраняет исходные типы запуска, идемпотентен, лог `service-policy.log`.
- `policy.json` заявляет «search stay untouched» — но C-скрипт отключает WSearch (противоречие, см. §2.7).

### 2.2 Системный слой (Rust)

| Крейт | Факт | Тесты |
|---|---|---|
| `kernel_interfaces` (**cx-contracts**) | Версия контракта **0.3**; `Capability` — **20** вариантов (включая `ServiceControl=15`, не привязанный ни к одному методу); 14 трейтов + `SystemBackend` (14 `&'static dyn`-полей); `std` (не `no_std`), `#![deny(unsafe_code)]`; все методы трейтов по умолчанию → `NotSupported`; NT-семантика в типах: `base_priority` («8 = Normal»), `CpuTimes` в 100-ns FILETIME | 4 unit-теста (capability bits, defaults NotSupported — только 6 методов, версия 0.3) |
| `kernel/nt_backend` (**cx-nt-backend**) | 14 трейтов на Win32/PDH: `EnumProcesses`/Toolhelp, `GlobalMemoryStatusEx`, `GetSystemTimes`, тома, питание, `CM_*` устройства, `GetIfTable`, SCM `EnumServicesStatusExW`, PDH (11 счётчиков GPU/disk/latency/DPC); `#![cfg(windows)]`; ручной FFI (42 строки `unsafe`), без `windows-sys`; глобалы `NT_BACKEND`, `OnceLock PROBE`, `OnceLock<Mutex<Session>>`; advertised: 16 базовых + до 3 счётчиков = максимум **19** | 12 (10 live-host + 2 pipe/file) |
| `performance/engine` (**cx-perf**) | `CpuSampler`, `MemorySummary`, `FrameLog`/`FrameStats` (p99/p999, low 1 %/0,1 %, average_fps); **профилей/политик нет** | 6 |
| `performance/bench` (**cx-bench**) | CLI: `snapshot`, `sample`, `frames` (plain/CSV `msBetweenPresents`), `inventory`, `budget` (цели 500 MiB / 5 GiB, схема `core-x/budget.v1`), `--json` через `NtBackend::create_file`; ручной JSON; 14 тестов (часть non-hermetic) | 14 |
| `kernel/native_backend` (**cx-native**) | **Только `Cargo.toml` + `Cargo.lock`** (`r-efi = 6.0.0`); `src/main.rs` отсутствует — не собирается; README нет | 0 |
| `shell/app` (**egui cx-shell**) | Отдельный workspace (Rust 1.95), egui/eframe 0.38; 9 страниц, работают 3 (Overview/Performance/About), 6 — disabled-заглушки; поиск декоративный; 0 тестов; в ISO не входит; `Cargo.lock` нет | 0 |

Дефекты, найденные в коде (важно исправить до расширения API):
- `impl PerformanceCounters for NtBackend` переопределяет методы безусловно и возвращает `CxError::Backend(...)`, тогда как тест `counter_capabilities_match_behaviour` ожидает `NotSupported(Capability::GpuCounters)`; `probe()` проверяет только `PdhAddEnglishCounterW`, не `PdhCollectQueryData`.
- `PowerManagement::power_status`: `BatteryFlag` — битовая маска, а сравнивается равенством; `1 = HIGH` трактуется как `charging: Some(false)`.
- `ProcessInfo.base_priority`: смешение шкал `GetPriorityClass` (Normal = 32) и Toolhelp `pcPriClassBase` (Normal = 8).
- `list_threads`/`process_entries` глотают ошибки (возвращают пустое/частичное); `EnumProcesses` — фиксированный буфер 4096 PID; `process_info` делает полный `list_processes()`.
- `set_priority`/`set_affinity`: любая ошибка → `AccessDenied`; `NotFound` для несуществующего PID не используется.
- `ServiceControl` — мёртвая capability (нет метода).

### 2.3 Оболочки и приложения (C++)

- **`shell/desktop` (cx-desktop, C++20/Win32/GDI+)** — фактическая C-оболочка (Glass):
  - `main.cpp` 1031 стр. (UI + логика + hit-test + реестр + `action()` на 40+ id), `nt.hpp` (прямые Win32: `EnumWindows`, `CreateToolhelp32Snapshot`, `GetProcessMemoryInfo`, `GlobalMemoryStatusEx`, `GetDiskFreeSpaceExW`, `CreateProcessW`, `SHGetKnownFolderPath` и др.), `model.hpp`, `navigation.hpp` (4 рабочих стола; `Launcher` — 9 встроенных приложений RU/EN), `motion.hpp` (280 мс), `layout.hpp`, `preferences.hpp` (HKCU `Software\CoreX\Desktop`; профили из `gaming/profiles.hpp`), `file_actions.hpp` (копия файла/создание папки), `tools.hpp` (294 стр.: окна «Файлы», «Процессы»), `wallpaper.hpp` (история CPU по `GetSystemTimes`).
  - Визуал: Фудзи/стекло, часы и дата по центру, верхняя панель, док снизу; рабочие столы F12, тайлинг F10/F11, поиск F1/Ctrl+Alt+Space, файлы F2, окна F3, система F4, стиль F5, настройки F6/F7, уведомления F8, процессы F9.
  - Ограничения (по коду и README): нет трея, мультимонитора, панели поверх развёрнутых окон; файловый менеджер — только каталоги и `.exe`; копирование синхронное; язык жёстко русский; шрифты Segoe/Segoe MDL2 захардкожены; F5 — 3 настройки.
- **`system/init` (cx-init, 66 стр.)** — супервизор `cx-desktop.exe`: мьютекс `Local\CoreX.Init.0.7`, до 3 перезапусков, затем MessageBox/taskmgr; тестов нет.
- **`shell/windows/control.cpp` (cx-control, 325 стр.)** — B-панель поверх Explorer (C++/Win32/GDI+, DWM backdrop); `--install-link`, `--preview`; кнопки → `ms-settings:` или `settings\Control.ps1 -Section N`.
- **`settings/Control.ps1`** (WinForms, ~23,5 КБ) — 14 разделов; жёсткая связка по номерам `-Section` с `cx-desktop`/`cx-control`.
- **`installer/pe/main.cpp`** (`cx-setup.exe`, 285 стр.) — 2 экрана (язык → обзор), diskpart (GPT: EFI 100 МБ `S:`, MSR 16 МБ, primary `C:`), `wimlib-imagex apply` с разбором % из stdout, `xcopy sources\$OEM$\$$\* C:\Windows\`, `answer-full.xml` → `C:\Windows\Panther\Unattend.xml`, `bcdboot C:\Windows /s S: /f UEFI`, `wpeutil reboot`; лог `install.log`; `--render`; offscreen-рендер (фикс C17). Тестов нет.
- **Gaming**: `gaming/profiles.hpp` — заготовка профилей; Gaming Engine как компонент **отсутствует**.

### 2.4 PowerShell-слой (фактический рантайм-слой управления)

- **Модули**: 26 манифестов (`system/modules/manifests/*.json`): 18 `protected=true, removable=false`, 8 `removable` (cortana, handwriting-ocr, ie-legacy, mixed-reality, powershell2, teams, wmp-legacy, wordpad); `sizeMB: null` у всех; 12 целей удаления (appx/capabilities). `ModuleManager.psm1` (218 стр.): `Get-CxModule`, `Test-CxManifests` (валидны все 26), `Get-CxModuleDependents`, `Write-CxJournal`, `Remove-CxModule` (DISM только на смонтированном ReadWrite-образе; `-DryRun`), `New-CxRestorePoint`. Тесты: `tests/nt-management.ps1` (валидация/отказы/циклы); **DISM-путь не тестировался**.
- **Пакеты**: `Packages.psm1` (138 стр.): `%LOCALAPPDATA%\CoreX\Packages`, `objects\<sha256>.exe`, `active.json`, ревизии `state-<rev>.json`, `events.jsonl`, `write.lock`; `Install/Repair/Enable/Disable/Remove/Rollback`, граф зависимостей, `Start-CxPackage`; тесты на инертных EXE; `Start` не тестировался.
- **Службы**: `Services.psm1` (CIM), `Optimize.ps1` (-Apply/-Rollback, state + log); тестов нет.
- **Сборка**: `deployment/Stage.ps1` (39 стр., payload с манифестом sha256), `image_builder/pe.ps1` (56 стр.: `cx-setup.exe` cl, wimlib, answer-full, обои, unattend-варианты, winpeshl.ini, `wimlib update boot.wim` индекс 2), `image_builder/vm.ps1` (140 стр.: pinned tree, build, `oscdimg` — **нестабильно зависает**, Move-Item ACL), `scripts/build-desktop.ps1` (cl cx-desktop/cx-control, cx-bench), `scripts/*` (12 скриптов).
- **Верификация**: `verification/` — README (устарел), `autounattend.xml` (Setup, VM-only), `collect.ps1`.

### 2.5 Тесты (что есть)

| Тест | Покрывает | Запуск |
|---|---|---|
| `cargo test` (36) | 4 contracts + 12 nt_backend + 6 perf + 14 bench; 26 требуют живой Windows/PDH/SCM | вручную / `tests/run.ps1` |
| `tests/desktop.cpp` | cadence, arrange, transition, Workspaces, Launcher, Desktop, History | `scripts/build-desktop.ps1` |
| `tests/desktop-windows.py` | окна CoreXDesktop/CoreXLauncher/CoreXTool, F1/F2/F9/F10/F11/F12, `--idle` | вручную |
| `tests/nt-management.ps1` | манифесты/циклы/protected; Packages install/rollback/repair | `tests/run.ps1` |
| `tests/run.ps1` | парсер ps1, validate, nt-management, cargo test, Build-NT -Preflight | PS7 |
| `tests/vm-iso.ps1` | ISO: UDF, setup.exe, wim/autounattend, cx-bench budget, `--preview`, сверка sha256 payload | требует `<iso>.json` (у B13/C17 его нет) |
| `tests/boot-vm.py`, `compatibility/console.c` | diskless UEFI boot; Win64 консольный пример | вручную |

**Не покрыто**: `cx-init`, `cx-control`, PE-мастер, `Optimize.ps1`, DISM-ветка `Remove-CxModule`, `Start-CxPackage`, `shell/app` (0), `cx-native` (0).

### 2.6 Артефакты и замеры

- `build/out`: `CoreX-11-0_13-b.iso` (9 802 555 392 Б), `CoreX-11-0_17-c.iso` (5 116 618 752 Б), каталог `CoreX-Glass/` (пакет 0.9), 4 PNG рендера Glass. **JSON/SHA-манифестов нет** (сборка вручную, `vm.ps1` зависает на oscdimg — KNOWN_ISSUES #28).
- `docs/measurements` (8 папок, 33 файла): `2026-12-19-A` (boot/idle JSON), `B-fast` (+4 PNG), `B-nopolicy` (boot), `B12` (+4 PNG), `B13` (+4 PNG), `C15` (+4 PNG), `C16` (+3 PNG), `C17` (1 PNG, **без JSON**).
- idle10m (ОЗУ/процессы/службы/CPU/uptime/коллектор):

| Точка | ОЗУ, МиБ | Проц | Службы | CPU % | uptime, с | Коллектор |
|---|---:|---:|---:|---:|---:|---:|
| A | 1697,4 | 97 | 261/87 | 51 | 889 | 168,9 |
| B-fast | 1654,1 | 72 | 260/66 | 5 | 1046 | 179,8 |
| B12 | 1473,3 | 63 | 260/62 | 4 | 836 | 180,0 |
| B13 | 1513,3 | 69 | 260/62 | 29 | 708 | 199,5 |
| C15 | 1529,7 | 76 | 260/69 | 16 | 778 | 168,7 |
| C16 | **1263,4** | **51** | 260/60 | **0** | 1785 | 171,8 |
| B-nopolicy (boot) | 1439,3 | 72 | 261/76 | 18 | 147 | 79,4 |
| C16 boot (через 20 мин) | 1960,7 | 58 | 260/64 | 30 | 1183 | 97,4 |

- Оговорки: коллектор 97–199,5 МиБ входит во все снимки; по одному прогону на точку (правило ≥3 повторов не выполнено); `installedCapabilities`/`enabledFeatures`/`provisionedAppx` пусты (коллектор без прав); 5 ГиБ нигде не измерено; C15 JSON timestamp 02:26 против QEMU 05:11 (часы гостя); C17 не установлен и не измерен; у B13/C17 нет `.json` → `tests/vm-iso.ps1` не пройдёт; цели PERFORMANCE §4 (1,2 ГБ/55/45/12 с) противоречат мастер-промту (500 МиБ/5 ГиБ).
- Установка: B13 — 11:09 (apply 2:30 + post 6:40), B12 — 12:32 (LZX ~4:00); «минута» — только развёртывание готового qcow2 (169 с копия 16 ГБ на ~94 МБ/с + 45 с старт; на NVMe ~1 мин).
- Цель 500 МиБ: разрыв у C16 — 763 МиБ с коллектором / ~592 без; у B13 — 1013 / ~814. Крупнейшие: MsMpEng 210, svchost-группы, dwm 67, ctfmon 30 (C16); у B13 ещё SearchHost 174 + explorer 137 + StartMenu 107.

### 2.7 Документация — расхождения с фактами

| Утверждение | Факт |
|---|---|
| README: ссылки на `CoreX-Glass-0_9-x64.iso`, `CoreX-Dawn-0_8`, `CoreX-VM-0_6`, `CoreX-minimal-...`, `CoreX-Desktop-Dawn/`, `CoreX-VM-0_6-checks/`; «18 манифестов»; «Installer — не начат» | файлов нет в `build/out`; манифестов 26; PE-установщик работает (B12/B13/C15/C16) |
| ARCHITECTURE, shell/README, ROADMAP (этап 6): оболочка «Rust + egui, решение заказчика» | в поставке C++ `cx-desktop`/`cx-control`; `shell/app` (egui) — не собирается, не входит в ISO |
| ARCHITECTURE: контракты 0.2, «19 capabilities», IPC/IO/Devices/Net/Security/Services — NotSupported | 0.3, 20 объявленных / до 19 advertised, эти интерфейсы реализованы и рекламируются; `ServiceControl` — мёртвый |
| ROADMAP: «проверки приостановлены» | 20.12 возобновлены: 6 установок, замеры A/B/C |
| BUILD.md: сценарии 0.6–0.9, «0.7 не запускались» | нет PE-пути B/C (`pe.ps1`, `-WindowsShell`, `Stage.ps1`, `answer-full.xml`, ручной oscdimg), нет B13/C17 |
| SECURITY: `security\audit.ps1` | файла нет; есть `security/Status.psm1` |
| policy.json: «search untouched» | C-скрипт отключает `WSearch` (и `wlidsvc` → demand) |
| PERFORMANCE: «Политика 0.7 NT · измерений пока нет»; §4 цели 1,2 ГБ/55/45/12 с | измерения есть; цели расходятся с мастер-промтом |
| KNOWN_ISSUES #1 (нет baseline), «0.9 не проверена»; docs/NT_07 «код не собирался» | A снят; C15/C16/B12/B13 установлены; 36 тестов Rust, 26 манифестов |
| `docs/design/README.md` | отсутствует (есть `GLASS.md`); `shell/desktop/README` — «0.7» при фактической 0.9 |

---

## 3. Классификация

### 3.1 Собственные разработки Core X (реально работают)
PE-мастер + `pe.ps1`/`Stage.ps1` (установка и сборка B/C); `cx-desktop` + `cx-init` (C-оболочка, Glass); `cx-control` (B-панель); `cx-contracts` + `cx-nt-backend` (прототип системного API/мониторинга); `cx-perf` + `cx-bench` (метрики/бенчмарк/JSON); `ModuleManager` (валидация + офлайн-DISM); `Packages` (стор с ревизиями/rollback); `Optimize`/`policy.json` (службы + rollback); `theme.cmd`/`glass.cmd`/`answer-full.xml`/`provision.cmd` (провижининг); замеры (`docs/measurements`, PERFORMANCE).

### 3.2 Обычная Windows-конфигурация
Тёмная тема/обои/прозрачность/центр панели (реестр); политика 22 служб (`sc config`); WSearch off / wlidsvc demand; unattend (`LabConfig` Bypass, Autologon, LocalAccount, FirstLogonCommands); Compact OS; профили `minimal`/`full` в `build.ps1` — `remove: []` (ничего не удаляют).

### 3.3 Прототипы и каркасы (не выдавать за готовое)
`shell/app` (egui: 3/9 страниц, 0 тестов, не собирается); `cx-native` (пустой крейт); `cx-desktop` (монолит, нет трея/мультимонитора); `ModuleManager` DISM-путь; `Packages.Start`; `cx-control`; PE-мастер (без тестов); `gaming/profiles.hpp` (заготовка профилей); `cx-perf` (профилей/политик нет).

### 3.4 Отсутствует
C#/WinUI 3 (0 строк); Core X System (Service Manager, Package Manager, System API, Config, Diagnostics); Core X Desktop (WinUI 3: рабочий стол, панель задач, меню запуска, файловый менеджер, центр уведомлений, настройки, Control Center); Performance Engine (CPU/Memory/GPU/Storage/Latency/Gaming — как движки); Module Manager (install/remove/disable/restore/deps/compat — только PS-частично); IPC (named pipe/C ABI) между C++/Rust/C#; System API (Service Control, Packages, Modules, Config, Diagnostics, Performance, Desktop); Native Kernel; манифесты ISO/sha256, подпись, recovery установки; тесты совместимости (Win32/COM/.NET/драйверы/anti-cheat) — только `console.c`.

---

## 4. Архитектурные решения, препятствующие развитию

1. **Монолит `shell/desktop/main.cpp`**: UI, hit-test, русские строки, реестр и `action()` в одном файле; `tools.hpp` смешивает окно, рендер и ФС; выделены только `model/navigation/motion/layout/wallpaper` (они и покрыты тестами).
2. **Четыре копии GDI+ UI** (`shell/desktop/main.cpp`, `tools.hpp`, `shell/windows/control.cpp`, `installer/pe/main.cpp`) без общей библиотеки — любая правка дублируется.
3. **Нет C ABI/IPC**: C++-оболочка и PowerShell-модули не могут работать через Rust System API; `nt.hpp` (C++) и `cx-perf` (Rust) считают одно и то же; `cx-contracts` требует `std`, что мешает будущему `no_std`-ядру.
4. **PowerShell как рантайм-слой**: WinForms, DISM, `sc.exe`, CIM, `ms-settings:` — не системная среда; медленно, не тестируется, зависит от Windows-утилит.
5. **Контракты неполны и нестроги**: нет Service Control, Packages, Modules, Config, Diagnostics, IPC (named pipe), System API (запуск/завершение процессов, события, окружение); `NotSupported` нарушен в `PerformanceCounters`; `ServiceControl` мёртв; capability 20 vs 19; NT-семантика в типах.
6. **C++-оболочка завязана на Win32/DWM/GDI+/HKCU**: для нового Desktop на WinUI 3 нужны свои UI-слой, композитор и API; Glass-дизайн (док, верхние островки, гигантские часы) не соответствует требованию «привычный Windows-layout».
7. **Документация расходится с кодом** (см. §2.7): egui-описание, «installer не начат», B/C не описаны; это приведёт новые разработки к неверным решениям.
8. **Грязное рабочее дерево** (9 modified + 6 untracked), нет манифестов ISO, сборка вручную (`oscdimg` зависает) — воспроизводимость не подтверждена.
9. **Замеры**: по одному прогону, коллектор внутри, пустые capabilities, 5 ГиБ не измерено; цель 500 МиБ при текущем подходе недостижима (C16 1263 с коллектором, ~1092 без).
10. **Установка 11:09–13:40** против цели 5 мин: post-reboot 6:40 (OOBE ~4 мин, TianoCore ~1,5, specialize ~1,5); «минута» — только развёртывание образа.

---

## 5. Что переиспользовать (не ломать)

- **B13** (`build/out/CoreX-11-0_13-b.iso`) и **C16/C17** (`build/out/CoreX-11-0_17-c.iso`) — отдельные профили; установщик, политика, theme/glass-провижининг — оставить.
- **PE-мастер** (`installer/pe/main.cpp` + `image_builder/pe.ps1`, `deployment/Stage.ps1`) — основа установщика Core X; нужны тесты и манифесты ISO.
- **Rust**: `kernel_interfaces` (после исправлений и расширения — ядро System API), `kernel/nt_backend` (переезд в `platform/nt_backend`), `performance/engine` + `performance/bench` (основа Performance Engine).
- **Модель Module Manager/Packages** (манифесты, ревизии, rollback) — переиспользовать при переводе на C#/System API; PowerShell-версию оставить как офлайн-инструмент для образов.
- **optimize.ps1/policy.json** — как «NT-оптимизация» (B-профиль), с rollback.
- **26 манифестов** — вход для нового Module Manager (схему пересмотреть: тип, зависимости, capability, подпись).
- **tests** и **docs/measurements** — сохранить, дополнить (3 повтора, без коллектора в отдельном снимке, 5 ГиБ).
- **Glass (cx-desktop)** — оставить как C-профиль/референс; не развивать как основной Desktop (новый Desktop — WinUI 3 + C#).

---

## 6. Открытые вопросы (решить до кода)

1. Glass (C) — заморозить как есть (C-профиль) или поддерживать до появления нового Desktop?
2. `shell/app` (egui) — в архив (из поставки и из доков)?
3. Module Manager на C#: срок/объём; PowerShell-версия остаётся офлайн-инструментом для образов?
4. System API: Rust (C ABI) + C#-обёртка; транспорт IPC — named pipe + JSON/MessagePack? Кто хост (служба `CoreX.System` под SYSTEM)?
5. Core X Desktop (WinUI 3): состав MVP (панель задач, меню запуска, трей, файловый менеджер, настройки, Control Center), когда заменяет `explorer` в C-профиле; методика тестирования (WinAppDriver / ручные сценарии в VM).
6. Цель по ОЗУ: 500 МиБ при штатной оболочке и Defender недостижима; зафиксировать реалистичную (например ≤1,0–1,2 ГиБ в покое с Defender) или разрешить отключение Defender (сейчас запрещено мастер-промтом).
7. 5 ГиБ: методика измерения (DISM / disk usage после установки) и срок.
8. Подпись ISO/манифесты/sha256 — когда; нужен ли CI.
9. Коммит текущего дерева (9 modified + 6 untracked) — отдельным снимком (по решению пользователя).

---

## 7. Источники

Код: `kernel_interfaces/src/*`, `kernel/nt_backend/src/*`, `kernel/native_backend/Cargo.toml`, `performance/{engine,bench}/src/*`, `shell/desktop/*.{cpp,hpp}`, `shell/app/src/main.rs`, `shell/windows/control.cpp`, `system/init/main.cpp`, `installer/pe/main.cpp`, `installer/vm/{windows.cmd,provision.cmd,theme.cmd,glass.cmd,answer-full.xml}`, `system/modules/*`, `system/packages/Packages.psm1`, `system/services/*`, `deployment/Stage.ps1`, `image_builder/{pe,vm}.ps1`, `tests/*`.
Документы: `README.md`, `ARCHITECTURE.md`, `ROADMAP.md`, `KERNEL_MIGRATION.md`, `CORE_X_MASTER_PROMPT.md`, `BUILD.md`, `COMPATIBILITY.md`, `SECURITY.md`, `PERFORMANCE.md`, `KNOWN_ISSUES.md`, `DEVELOPMENT_LOG.md`, `docs/NT_07.md`, `docs/design/GLASS.md`, `verification/README.md`.
Артефакты: `build/out/*`, `docs/measurements/*`.

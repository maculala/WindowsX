# Core X — Roadmap

**Версия 1.0 · 2026-12-20 · после корректировки направления**
См. `ARCHITECTURE.md` v1.0 и `CORE_X_ARCHITECTURE_AUDIT.md` (факт на 20.12).

Приоритеты (заданы пользователем): **1)** архитектура → **2)** собственная системная среда → **3)** Module Manager → **4)** System API → **5)** собственный Desktop → **6)** Performance Engine → **7)** Gaming Engine → **8)** совместимость → **9)** установщик → **10)** дальнейшая оптимизация.
Долгосрочно: Native Kernel Backend (Rust, no_std) — отдельный трек, в образ не включается.

Статусы: ✅ готово · 🟡 идёт/частично · ⬜ план. Прототипы не считаются готовыми (см. аудит).

**Сохраняется без изменений:** B13 (`build/out/CoreX-11-0_13-b.iso`), C16/C17 (`build/out/CoreX-11-0_17-c.iso`), PE-установщик, `docs/measurements`, `Optimize.ps1`/`policy.json`, `theme.cmd`/`glass.cmd`, скрипты замеров, исторические документы.

---

## Этап 0. Аудит и фиксация ✅ (документы готовы)

- `CORE_X_ARCHITECTURE_AUDIT.md` — что есть/чего нет/что мешает, с файлами и цифрами.
- `ARCHITECTURE.md` v1.0 — целевая архитектура.
- `ROADMAP.md` v1.0 — этот документ.
- **Открыто:** снимок рабочего дерева (9 modified + 6 untracked) — коммит/тег по решению пользователя; актуализация `README/BUILD/SECURITY/PERFORMANCE/KNOWN_ISSUES` — сквозная задача (см. ниже).

---

## Этап 1. Контракты и System API v1 (Rust) — приоритет 1/4

**Цель:** единый System API, которому можно доверять: корректный `NotSupported`, полный набор доменов, стабильные версии, C ABI и JSON-транспорт.

**Файлы:**
- `kernel_interfaces/src/{lib.rs, capability.rs, types.rs, error.rs}` → расширить:
  - `services.rs` (list + **control**: start/stop/restart, статус, тип запуска, зависимости; `ServiceControl` перестаёт быть мёртвым);
  - `packages.rs` (list/install/remove/repair/rollback/start); `modules.rs` (list/install/remove/disable/enable/restore/deps/compat);
  - `config.rs` (read/write/schema/rollback); `diagnostics.rs` (snapshot/health/export);
  - `ipc.rs` (named pipe, запрос/ответ, таймауты); `desktop.rs` (уведомления, рабочие столы, трей — для Shell); `process.rs` расширить (start/kill).
- `kernel/nt_backend/src/{lib.rs, counters.rs, services.rs, streams.rs}` — исправить:
  - `PerformanceCounters`: возвращать `NotSupported` при отсутствии счётчика (как требует тест); `probe()` — проверять `PdhCollectQueryData`;
  - `PowerManagement`: `BatteryFlag` как маска; `ProcessInfo.base_priority` — одна шкала (нормализовать);
  - ошибки: `NotFound` для несуществующего PID; не глотать ошибки `list_threads`/`process_entries`; `EnumProcesses` — растущий буфер;
  - реализовать `ServiceControl` (OpenSCManager/ChangeServiceConfig/StartService/ControlService).
- `kernel_interfaces/Cargo.toml` — фича `std`/`no_std`-совместимые типы (без `PipeReader/Path/Error` в ядре контрактов).
- C ABI: `kernel_interfaces/include/cx_api.h` (новое) + `kernel_interfaces/src/c_api.rs`.

**Зависимости:** нет внешних; MSVC linker для тестов; PDH/SCM на тестовой машине.

**Тесты:** unit-тесты на каждый контракт и каждую advertised capability; тесты ошибок (`NotSupported` vs `Backend` vs `AccessDenied`); C ABI smoke; тест «capability ↔ метод».
**Критерии завершения (DoD):**
1. `cargo test --workspace` зелёный на чистой Windows 11 LTSC (без PDH-счётчика — `NotSupported`, не падение).
2. `contract_version = 1.0`; все домены из §7 ARCHITECTURE объявлены; `ServiceControl` работает (list/start/stop/restart на тестовой службе).
3. Каждая advertised capability имеет тест и соответствующую реализацию; `CAPABILITY_MATRIX` в `docs/`.
4. `KERNEL_MIGRATION.md` обновлён (новые NT-SPECIFIC места).
**Риски:** ручной FFI/unsafe; SCM-права; поведение PDH на разных SKU.

---

## Этап 2. Core X System — системный хост и SDK (приоритет 2) 🟡

**Цель:** собственная системная среда: `CoreX.System` (Rust-служба) + `CoreX.Sdk` (C#) + IPC; Service Manager, Config, Diagnostics.

**Файлы:**
- `platform/system/` (новое, Rust): `Cargo.toml`, `src/main.rs` (хост), `src/ipc.rs` (named pipe `\\.\pipe\corex.system`, JSON-RPC), `src/service_manager.rs` (реестр своих служб: id, бинарь, автозапуск, deps, рестарт, права; SCM-адаптер для Windows-служб), `src/config.rs` (`%ProgramData%\CoreX\config\*.json`, схемы, версии, rollback), `src/diagnostics.rs` (health, снимки, журналы), `src/api_server.rs` (диспетчер System API).
- `desktop/CoreX.Sdk/` (новое, C#): `CoreX.Sdk.csproj`, клиент pipe/JSON, типы API, `ICoreXClient`.
- `deployment/` — установка службы `CoreX.System` в образ (новый `installer/vm/system.cmd`; `answer-full.xml` — запуск; NT Backend: SCM create).
- `tests/` — интеграционные: `tests/system-api.ps1`/`.py` (запуск хоста на хосте/в VM, вызовы API, kill/restart).

**Интерфейсы:** System API v1 (этап 1); IPC JSON-RPC (`pipe\corex.system`); `ICoreXClient` (C#).
**Зависимости:** этап 1; .NET 8 SDK для SDK; Rust-крейты.
**Тесты:** unit (service registry, config schema, pipe framing), integration (start/stop службы, config rollback, diagnostics snapshot), отказоустойчивость (pipe закрыт, хост перезапущен).
**DoD:**
1. `CoreX.System` стартует на B13/C16-подобной установке (SCM/service) и отвечает на `ping`/`snapshot` через pipe.
2. Своя тестовая служба Core X управляется через API (start/stop/restart), статус и журнал видны.
3. Config пишет/читает/откатывает; Diagnostics отдаёт снимок (процессы/RAM/службы/диски) — замена `Measure-Session`.
4. `CoreX.Sdk` собирается и выполняет те же вызовы из C#.
5. B13 и C16 продолжают ставиться/работать (хост не ломает профили).
**Риски:** права SYSTEM; гонки при старте; зависимости от `cx-init`/Glass.

---

## Этап 3. Module Manager (C# + System API) — приоритет 3 ⬜

**Цель:** управление модулями/компонентами: install/remove/disable/enable/restore, зависимости, совместимость, журнал, restore point.

**Файлы:**
- `desktop/CoreX.Modules/` (C#): `CoreX.Modules.csproj`, `ModuleManifest.cs` (схема v2), `ModuleManager.cs`, `DependencyGraph.cs`, `Compatibility.cs`, `Restore.cs`.
- `system/modules/manifests/*.json` — миграция 26 манифестов на схему v2 (тип, deps, capabilities, signature, source, requirements), скрипт `scripts/migrate-manifests.ps1`.
- `platform/system/src/modules.rs` (бэкенд-операции: DISM/WIM/MSI/EXE через NT Backend; журнал).
- `tests/modules/` — unit (граф, циклы, конфликты) + integration (install/remove/disable/restore на VM).

**Интерфейсы:** System API `modules` (list/info/install/remove/disable/enable/restore/verify); манифест v2; журнал `%ProgramData%\CoreX\modules\journal.jsonl`; restore point через `New-CxRestorePoint`/API.
**Зависимости:** этапы 1–2; DISM (NT Backend); подпись — позже.
**Тесты:** граф зависимостей (циклы, каскад, protected), отказ install/remove на несовместимости (build/arch/capability), rollback, миграция 26 манифестов (валидация), интеграция на VM (минимум: установить/удалить тестовый модуль).
**DoD:**
1. Все 26 манифестов валидны в v2 (скрипт + тест).
2. Операции install/remove/disable/enable/restore работают через API и C#-модуль; журнал пишется; откат работает.
3. UI (Settings → Модули) показывает список/статусы/зависимости (или CLI `CoreX.Modules` — до Desktop).
4. DISM-путь покрыт интеграционным тестом (хотя бы в VM/смонтированном образе).
**Риски:** опасные удаления (только protected/whitelist); подпись; Windows-компоненты.

---

## Этап 4. Package Manager (C# + System API) — приоритет 4 ⬜

**Цель:** перенос модели `Packages.psm1` в Core X System: локальный стор, ревизии, sha256, зависимости, rollback, запуск.

**Файлы:** `desktop/CoreX.Packages/` (C#): `PackageStore.cs`, `PackageManifest.cs`, `Revision.cs`; `platform/system/src/packages.rs`; `tests/packages/`.
**Интерфейсы:** System API `packages`; формат `%ProgramData%\CoreX\packages\`, `objects\<sha256>.exe`, `state-<rev>.json`, `events.jsonl`, lock.
**Зависимости:** этапы 1–2; этап 3 (общий граф зависимостей/журнал).
**Тесты:** unit (ревизии, rollback, lock, sha256), integration (install/repair/remove/start), отказы (битый файл, занят, зависимый).
**DoD:** операции из API/C#; ревизии и rollback; запуск проверяет sha256; тесты зелёные; PS-версия остаётся офлайн-совместимостью.

---

## Этап 5. Core X Desktop MVP (WinUI 3 + C#) — приоритет 5 ⬜

**Цель:** собственная оболочка в привычном Windows-11 layout: панель задач, «Пуск», трей, уведомления, проводник, настройки, Control Center; тёмное стекло; без доков/островков/гигантских часов.

**Файлы (новое):**
- `desktop/CoreX.Shell/` — `CoreX.Shell.csproj`, `App.xaml`, `ShellWindow.xaml`, `Taskbar.xaml`, `StartMenu.xaml`, `Tray.xaml`, `Notifications.xaml`, `VirtualDesktops.cs`, `Launcher.cs`, `Hotkeys.cs`.
- `desktop/CoreX.Files/` — проводник: `FilesWindow.xaml`, `Navigation.cs`, `FileOperations.cs` (copy/move/delete/undo), `Search.cs`, `ContextMenu.cs`.
- `desktop/CoreX.Settings/` — `SettingsWindow.xaml`, разделы (System/Modules/Packages/Services/Performance/Appearance/Diagnostics/Recovery).
- `desktop/CoreX.ControlCenter/` — быстрые переключатели + статус.
- `desktop/CoreX.Desktop/` — хост рабочего стола (обои/тема, иконки, контекстное меню, окна-хосты).
- `installer/vm/desktop.cmd` (новый) — Shell → `CoreX.Desktop` (аналог `glass.cmd`, но для WinUI-Desktop); `answer-full.xml` — RunOnce.
- `tests/desktop/` — WinAppDriver/ручные сценарии (`tests/desktop-corex.py`).

**Интерфейсы:** `CoreX.Sdk` (System API); WinUI 3/XAML; Win32-интероп только для запуска внешних приложений/окон (через отдельный адаптер).
**Зависимости:** этапы 1–2 (.NET 8, Windows App SDK); этап 5 не блокирует 3–4.
**Тесты:** unit (view-model, навигация, поиск, раскладка), integration (запуск Shell в C-профиле, открытие окна, «Пуск», трей, уведомление, проводник: копирование/отмена), ручные: DPI, клавиатура, малый экран.
**DoD:**
1. WinUI-Desktop запускается как Shell в C-профиле (новый `CoreX-...-c` ISO) без Explorer.
2. Панель снизу, «Пуск»/закреплённые по центру, трей справа, окна с кнопками справа вверху; тёмное стекло; RU/EN.
3. «Пуск» ищет приложения/файлы/настройки; трей: часы/сеть/звук/уведомления; уведомления работают.
4. Проводник: навигация, копирование/перемещение/удаление/отмена, запуск EXE.
5. Настройки/Control Center читают/меняют System API (модули/службы/пакеты/профили).
6. Замеры boot/idle10m (≥3 повтора) — не хуже Glass и с целью ≤1,2 ГиБ (пересмотр цели — см. «Открытые решения»).
**Риски:** зрелость WinUI 3/Shell; DWM/прозрачность; окна чужих приложений; время.

---

## Этап 6. Performance Engine (Rust) — приоритет 6 ⬜

**Файлы:** `platform/perf/src/{cpu.rs, memory.rs, gpu.rs, storage.rs, latency.rs, profiles.rs}` (из `performance/engine`), `performance/bench` → `platform/bench`; `desktop/CoreX.Settings`/`CoreX.ControlCenter` UI; `tests/perf/`.
**Интерфейсы:** System API `performance` (counters + профили: get/set/apply/rollback); JSON-схема `core-x/perf.v1`.
**Зависимости:** этапы 1–2; ETW/PresentMon-подобный источник для FPS.
**Тесты:** unit (алгоритмы/перцентили), integration (профиль применяется/откатывается), замеры ≥3 повторов.
**DoD:** 6 движков с API/UI/журналом; профили обратимые; FPS/1%/0,1% из реального источника; отчёты JSON; замеры соответствуют методике.

---

## Этап 7. Gaming Engine — приоритет 7 ⬜

**Файлы:** `platform/perf/src/gaming.rs`, `gaming/profiles.hpp` → миграция; `tests/gaming/`; `desktop/CoreX.Settings` (игровые профили).
**Интерфейсы:** System API `gaming` (обнаружение, профиль, запуск, стоп, восстановление); ETW/PresentMon.
**Зависимости:** этап 6; этап 8 (совместимость).
**Тесты:** обнаружение Steam/Epic, запуск/останов, восстановление после сбоя; реальные игровые сцены (3 повтора, FPS/1%/0,1%).
**DoD:** автопрофили, замеры FPS, восстановление при выходе/сбое/перезапуске; без внедрения в чужие процессы.

---

## Этап 8. Совместимость — приоритет 8 ⬜

**Файлы:** `tests/compatibility/` (матрица: Win32 x86/x64, DLL, COM, .NET, MSI, MSIX, Store, графика/звук/сеть/драйверы, Steam/Epic, игры/античиты), `docs/COMPATIBILITY.md` (переписать).
**Зависимости:** B/C; Native — позже.
**DoD:** матрица с версиями и результатами; «не проверено» честно; регрессий безопасности/обновлений нет.

---

## Этап 9. Установщик — приоритет 9 🟡

**Файлы:** `installer/pe/main.cpp` (выбор профиля B/C, выбор компонентов, манифесты), `image_builder/{pe.ps1, vm.ps1}` (фикс зависания oscdimg, манифесты ISO/`sha256`), `installer/vm/*`.
**Тесты:** `tests/vm-iso.ps1` (после появления `.json`), `tests/boot-vm.py`; установка B/C/Desktop в чистую VM.
**DoD:** воспроизводимая сборка ISO с манифестом; выбор профиля/компонентов; recovery; установка ≤5 мин (B) — цель этапа 10; подпись — позже.
**Сейчас:** B13/C17 — вручную, без `.json/.sha256`; `vm.ps1` зависает на `oscdimg` (KNOWN_ISSUES #28) — исправить/задокументировать.

---

## Этап 10. Дальнейшая оптимизация — приоритет 10 ⬜

**Файлы:** `PERFORMANCE.md` (свести A/B/C/Desktop, оговорки), `docs/measurements` (≥3 повторов, без коллектора в отдельном снимке), `performance/bench`.
**DoD:** 3+ повтора каждого профиля; 5 ГиБ измерено (DISM/disk usage); 500 МиБ — либо достигнуто, либо зафиксирован честный разрыв и реалистичная цель (см. «Открытые решения»); время установки ≤5 мин или отчёт с разрывом.

---

## Этап 11 (долгосрочно). Native Kernel Backend (Rust, no_std) ⬜

**Файлы:** `platform/native_backend/` (UEFI boot, память, прерывания, планировщик, IPC, VFS, драйверы); `Cargo.toml` workspace; `tests/qemu/`.
**DoD (по подсистемам):** загрузка в QEMU, память/планировщик, потом IPC/VFS/драйверы; в образ Core X не включать; Win32-подсистема — отдельный проект.

---

## Сквозные задачи

- **Документация:** актуализировать `README.md` (битые ссылки, 26 манифестов, PE-установщик, B/C), `BUILD.md` (PE-путь, `-WindowsShell`, `Stage.ps1`, ручной oscdimg), `SECURITY.md` (VM-only answer-full, пароль, нет audit.ps1), `PERFORMANCE.md` (цели vs 500 МиБ/5 ГиБ), `KNOWN_ISSUES.md` (закрыть #1/#26–27/#30–31/#37; добавить отсутствие манифестов ISO), `COMPATIBILITY.md`, `verification/README.md`, `docs/NT_07.md` (архив/переписать), `shell/README.md` (egui — архив), `docs/design/GLASS.md` (C-профиль/история).
- **Архив:** `shell/app` (egui) — вынести из актуальных доков (не в поставке).
- **CI/тесты:** `cargo test --workspace`, `cl` C++, PowerShell-парсер, `tests/run.ps1`; без зависимости от хостовых PDH — где возможно.

---

## Открытые решения (нужны от пользователя)

1. (решено 20.12.2026) Defender отключается; от Windows — только NT-фундамент; цель 500 МиБ и 5 ГиБ — в силе. Core-профиль: без Defender/Security Center, Appx-модули Windows, гибернация off, Compact OS + cleanup; замер после пересборки C.
2. Glass (C16/C17) — заморозить как C-профиль до WinUI-Desktop? (по умолчанию — да, не трогаем).
3. `shell/app` (egui) — в архив? (по умолчанию — да).
4. Module Manager на C#: объём/срок; PS-версия остаётся офлайн-инструментом для образов?
5. System API: Rust host (`CoreX.System`) + C# SDK; транспорт — named pipe + JSON (предложение по умолчанию) или MessagePack?
6. **(решено 20.12.2026, уточнено) Core X Desktop** — **стоковый Windows 11 explorer + тема Core X**: тёмная тема, акрил/прозрачность, обои Core X Blue 1920×1080 (суммит/волны), панель по центру, виджеты/новости off, поиск без веба, sync-уведомления off, стандартные иконки Windows. Оболочка-замена (WinUI `desktop/CoreX.Shell`) собрана и починена (`dotnet publish` не кладёт `.pri`/`.xbf`), но по решению пользователя отложена в архив: целевой Shell — стоковый explorer.
7. Коммит текущего дерева (9 modified + 6 untracked) — отдельным снимком?
8. 5 ГиБ: методика измерения (DISM / disk usage после установки).

# Core X — AGENT_STATE

Обновлено: 2026-12-25 (Europe/Minsk). Состояние: **C80 + M0 (атрибуция памяти)**; теги `vC80` и `vM0` (см. `git tag`). Рабочее дерево после коммита чистое.

## 1. Текущие факты

- **ISO:** `build/out/CoreX-11-0_80-c.iso`, 6 036 285 440 байт, SHA-256 `a6991fc719d21112d6a720ef66d953c07c932328fd5149ce3bbc6431598c7895` (сверен 25.12.2026).
- **База:** Windows 11 Enterprise LTSC 2024 Evaluation x64, 26100.1742 (UBR 1742). X-Lite: 26100.2 (UBR 2), 24H2, Professional.
- **M0 (главное):**
  - C80 первый бут после `postsetup`: **1701,69 МБ** `Used` (GetPerformanceInfo), 44 `svchost` / 595,58 МБ; после перезагрузки: **1339,59 МБ**, 25 `svchost` / 454,80 МБ.
  - C79 (тот же ISO, галочка WinRust снята) первый бут: **1825,96 МБ**, 49 `svchost` / 766,30 МБ; после перезагрузки: **1322,75 МБ**, 48 `svchost` / 671,33 МБ.
  - X-Lite (BIOS): **997,25 МБ**, 24 `svchost` / 485,77 МБ.
  - После ребута разница C80 vs X-Lite: **+342,3 МБ** `Used` (+340,8 без self-коллектора): ядро +105,1, `svchost` −31,0, остальное ≈ +268 МБ (WinRust-стек 133,1, `StartMenuExperienceHost` 98,9 vs 9,3, `Registry` 98,9 vs 13,8, `TiWorker` 70,5 vs 0 и т.д.).
  - **Первый бут завышен остаточным kernel pool после `postsetup`:** C80 `KernelPaged` 409,84 → 170,91; C79 396,36 → 104,21; `KernelNonpaged` 179,66 → 75,24 и 176,02 → 55,92. Замеры для отчётов и решений снимать после перезагрузки (или холодным стартом).
  - **WinRust при установке ставит `SvcHostSplitThresholdInKB = 0x4000000` (64 ГБ)** в `HKLM\SYSTEM\CurrentControlSet\Control` (`run/WinRust/src/install/explorer.rs`, `apply_service_trim`, свой бэкап в `RX_STATE`); эффект после ребута: 48 → 25 `svchost`, −216,5 МБ WS `svchost`. C79 — дефолт `0x380000`; X-Lite — `0x8000000`.
  - **VBS/HVCI в C80/C79 уже выключены** (`VirtualizationBasedSecurityStatus = 0`, `hypervisorlaunchtype` отсутствует), **`MemoryCompression = False` и `PageCombining = False` у всех трёх** — пункты M1 по VBS/HVCI/`Disable-MMAgent` экономии не дадут (сжатие памяти уже выключено).
  - **X-Lite не грузится под OVMF UEFI** (таймаут DVD, PXE); замерен в BIOS, C80/C79 — UEFI. Зафиксировано в `xlite.json` (`note`) и отчёте.
  - **`poolmon.exe` отсутствует** во всех трёх; per-tag pool не собирался. Топ драйверов по paged pool одинаков (DXGKrnl 2,70; Ntfs 2,18; …) — разница ядра не от драйверов.
  - **Per-user службы** нормализованы (`baseName` без `_<hex>`): C80/C79 — 24 экземпляра (`_4e87f`), X-Lite — 22 (`_213b8`).
- **Скриншоты/отчёт M0:** `docs/measurements/M0/README.md`, `environment.json`, `summary.md`, JSON (`c80.json`, `c79.json`, `c79-firstboot.json`, `xlite.json`, `xlite-reg.json`, `xlite-svchost-probe.json`), логи `postsetup`, 4 PNG.
- **qcow2 сохранены:** `run/m0-vms/c80/disk.qcow2` (13 015 515 136 Б), `run/m0-vms/c79/disk.qcow2` (14 589 100 032 Б), `run/m0-vms/xlite/disk.qcow2` (8 325 562 368 Б). Свободно на D: ~29 ГБ.
- **MAS_AIO.cmd** всё ещё отсутствует в `run/shellpayload-c56` (карантин Defender хоста 25.12 в 01:44); в ISO C80 есть; для пересборки нужно скачать заново и закрепить SHA-256.

## 2. Сделано на Этапе 1 (M0, 25.12.2026)

1. `scripts/measure-memory.ps1` (ASCII, PS 5.1, 27 434 байт, SHA-256 `590a49f4…c546`): `GetPerformanceInfo` (P/Invoke psapi, сэмпл до CIM/WMI), все процессы (`PID`, имя, WS, private, session, `isCollector`), маппинг `svchost PID -> службы`, нормализованные имена служб (`baseName`) и `svchostSplitDisable`, `Win32_SystemDriver` + `driverquery /v` (топ paged pool), `poolmon` (наличие/причина), `Win32_DeviceGuard` + `bcdedit` + реестр DeviceGuard, `SvcHostSplitThresholdInKB` из `HKLM\SYSTEM\CurrentControlSet\Control` и `Get-MMAgent`, `osRelease` (UBR/BuildLabEx), pagefile, `GetFirmwareType`/`$env:firmware_type`/Secure Boot, самоповышение прав (UAC) и `-NoElevate`, POST JSON на хост.
2. `scripts/m0-report-server.py` — раздача `scripts/*.ps1` и приём JSON в `run/m0-reports/`.
3. `scripts/m0-diff.py` — сводные таблицы (система, userland/kernel, топ процессов, дельты, группы svchost, per-user, запущенные службы, драйверы) → `docs/measurements/M0/summary.md`.
4. `scripts/m0-probe-svchost.ps1`, `scripts/m0-probe-reg.ps1` — зонды механизма `svchost` и реестра (применены на X-Lite).
5. Свежие VM (QEMU 11.2, WHPX, q35, 4 vCPU, 8 ГБ, `-cpu host`, UEFI для C80/C79, BIOS для X-Lite): установка C80 (по умолчанию), C79 (тот же ISO, WinRust снят), X-Lite (Enter на выборе ОС/диска). Замеры: C80 02:34 (1-й бут) и 03:42 (после ребута); C79 03:02 (1-й бут, `c79-firstboot.json`) и 03:58 (после ребута); X-Lite 03:27.
6. Отчёт `docs/measurements/M0/README.md` + артефакты, обновлены `KNOWN_ISSUES.md`, `README.md`, этот файл. Локальный коммит и тег `vM0`.

Проверки: синтаксис PS 5.1/PS 7 для `scripts/measure-memory.ps1` и зондов — OK; ASCII — 0 не-ASCII строк; смоук-тест коллектора на хосте (`-NoPost -NoElevate`) — JSON валиден PS 5.1, `SvcHostSplitThresholdInKB` прочитан из `Control` (3 670 016, `0x380000` на хосте); `scripts/m0-diff.py` отработал на трёх JSON. Rust-код не менялся; предыдущий полный `tests/run.ps1` (C80) — Rust 37/37, необязательный `Build-NT.ps1 -Preflight` падает на ACL `build\logs`.

## 3. Изменённые файлы (M0)

- `scripts/measure-memory.ps1`, `scripts/m0-report-server.py`, `scripts/m0-diff.py`, `scripts/m0-probe-svchost.ps1`, `scripts/m0-probe-reg.ps1`.
- `docs/measurements/M0/` (README.md, environment.json, summary.md, 6 JSON, 2 лога, 4 PNG).
- `README.md`, `KNOWN_ISSUES.md`, `docs/AGENT_STATE.md`.

## 4. Риски и открытые вопросы

- **WinRust — второй владелец настроек:** при установке меняет `SvcHostSplitThresholdInKB`, `DoSvc`, `InventorySvc` и хранит бэкапы в собственном state-ключе (`RX_STATE`). На этапе A решить, как `CoreXEngine`/`baseline-offline.json` с этим уживаются (кто владеет порогом и службами; не перезаписывать бэкап WinRust; либо отключить его сервисный трим в пользу движка).
- **Методика замеров:** первый бут после `postsetup` завышен (~300 МБ paged pool); для M1/M2/E мерить после перезагрузки/холодным стартом; 3 холодных старта на 8 и 4 ГБ — этап E.
- **C80 после ребута снят при работающем `TiWorker` (70,5 МБ) и `Registry` 98,9 МБ** — возможное завышение; перепроверить в E.
- **X-Lite — BIOS, C80/C79 — UEFI**; UEFI-загрузка X-Lite под OVMF не удалась.
- **`MAS_AIO.cmd`** отсутствует в payload (карантин Defender хоста); вернуть перед сборкой ISO.
- **Дефекты 1–11** из `KNOWN_ISSUES.md` (раздел C73–C80) открыты; закрываются на Этапах A–B.
- **Доки старше C80:** `ARCHITECTURE.md`, `BUILD.md`, `PERFORMANCE.md`, `DEVELOPMENT_LOG.md`, `ROADMAP.md`, `verification/README.md`, `docs/CORE_X_HANDOFF_C55.md`, `docs/CORE_X_FINISH_PLAN.md`.
- **Скрипты M0 на хосте:** `scripts/measure-memory.ps1` без BOM (ASCII) — ок для PS 5.1; `docs/measurements/M0/README.md` и JSON — UTF-8, читаются инструментами, не PS 5.1 напрямую.

## 5. Следующий этап — A (движок, Vault, `corex-offline.exe`). План

Цель (DoD): `components.json` (4 тира, `requires`, `tags`, шаблоны per-user), `vault.wim`, `corex-offline.exe` с unit-тестами и `baseline-offline.json` (Defender — `Start=4` + политики, **без удаления бинарей**), `CoreXEngine.ps1` (`baseline-online.json`, атомарный `state.json`/`history.json`, `-ApplyPlan`, `-UndoLast`, `-RestoreAll`, `-VerifyAll`, `-VerifyDrift`, TrustedInstaller), тонкие `provision`/`postsetup`; закрыть дефекты #1–5, #8, #11; Pester-тесты. В QEMU: `remove all -> Restore All -> VerifyAll` = diff 0 по обоим baseline, `-UndoLast`, сбой без `vault.wim` не портит `state.json`.

Шаги:
1. Спроектировать `catalog/components.json` по данным M0: модули `svchost`-порог (Tier 1, baseline-ключ `Control\SvcHostSplitThresholdInKB`), оболочка/Shell (3 режима), StartMenu/SearchHost, WinRust-стек, службы по батчам, Defender (без удаления бинарей), WU, Edge, Store/Xbox/Apps (vault), BitLocker/фичи, per-user шаблоны (`WpnUserService`, `CDPUserSvc`, `cbdhsvc`, `OneSyncSvc`, `UdkUserSvc` и т.д. без суффикса). Поля: `id`, `name`, `description`, `category`, `tier`, `phase`, `reversible`, `requires`, `conflicts`, `tags`, `ramCostMb` (из M0, честно помечать одиночные снимки), `rebootRequired`, `restoreSource`, `detect/remove/restore/verify`.
2. `shell/offline` (Rust CLI `corex-offline.exe`, без PS/.NET в WinPE): `reg load SYSTEM/SOFTWARE`, снятие `baseline-offline.json` (включая `SvcHostSplitThresholdInKB`, `Winlogon\Shell`, старты служб/шаблонов), применение Фазы 0 по `selection.json` + `components.json`, `reg unload`; unit-тесты на фикстурах (hive-файлы/JSON).
3. `vault.wim` (LZX) из payload (store, OneDriveSetup, WinRust, GameInputRedist, Brave, MAS и т.д.) с манифестом SHA-256; `wimlib-imagex extract` для восстановления.
4. `CoreXEngine.ps1`: split baseline (offline/online), атомарная запись `.tmp -> replace`, `-ApplyPlan` с графом `requires` и одной перезагрузкой, откат транзакции при сбое, `-UndoLast`, `-RestoreAll`, `-VerifyAll`, `-VerifyDrift`, запуск Tier 4 под TrustedInstaller; тонкие `provision.cmd`/`postsetup.cmd` вызывают движок; `components.cmd`/`selection.json` — единый формат.
5. Учесть M0: `keep_defender`, `keep_wu`, `keep_features`, `keep_winrust` должны читаться уже в specialize/офлайн-фазе; `ResetBase`/`/Remove` не в дефолтных профилях; `trim.cmd`/IFEO убрать; порог `svchost` — явный модуль, согласованный с WinRust; замер после перезагрузки.
6. Pester-тесты движка (fake registry/state, vault отсутствует, сбой на середине apply, undo/restore/verify, per-user шаблоны), прогон в QEMU: `remove all -> Restore All -> VerifyAll` diff 0, `-UndoLast`; обновить `KNOWN_ISSUES.md`/`AGENT_STATE.md`, коммит.

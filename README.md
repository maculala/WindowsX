# Core X OS

**Core X** — сборка Windows 11 Enterprise LTSC 2024 Evaluation x64 (build 26100.1742) с собственным установщиком на WinPE (`cx-setup.exe`, без Windows Setup), оболочкой **WinRust v0.8.8** (опционально, включена по умолчанию) и приложением **Core X Components** для удаления и возврата компонентов Windows.

> Текущее состояние: **C80 + M0** (25.12.2026). ISO: `build/out/CoreX-11-0_80-c.iso`, 6 036 285 440 байт, SHA-256 `a6991fc719d21112d6a720ef66d953c07c932328fd5149ce3bbc6431598c7895` (хеш сверен на хосте 25.12.2026).
> **M0 (25.12.2026, GetPerformanceInfo, 8 ГБ VM, WHPX):** после перезагрузки C80 — **1339,6 МБ** (включая коллектор 79,5 МБ; 25 svchost / 454,8 МБ), C79 (тот же ISO, снята галочка WinRust) — **1322,8 МБ** (48 svchost / 671,3 МБ), X-Lite (BIOS) — **997,3 МБ** (24 svchost / 485,8 МБ). Первый бут C80/C79 (~1,70–1,83 ГБ, Task Manager 22 %) завышен остаточным kernel pool после `postsetup`; разница C80 vs X-Lite после ребута +342,3 МБ. Причина разницы в svchost: WinRust при установке сам ставит `SvcHostSplitThresholdInKB = 0x4000000` (64 ГБ) — эффект после перезагрузки.
> Подробности: [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md), [KNOWN_ISSUES.md](KNOWN_ISSUES.md), [docs/AGENT_STATE.md](docs/AGENT_STATE.md). M0: [docs/measurements/M0/README.md](docs/measurements/M0/README.md). Серия C73–C80 и X-Lite: [docs/measurements/2026-12-24-XLite/README.md](docs/measurements/2026-12-24-XLite/README.md).

## Что делает Core X (C80)

- **Свой установщик вместо Windows Setup**: загрузочный WinPE (`boot.wim` index 2) запускает `cx-setup.exe`. Мастер — 3 шага: язык/раскладка (RU+EN или EN) → компоненты → диск. На шаге компонентов 10 флажков, по умолчанию включён только «WinRust shell», остальные вырезаются: Store; Xbox / GamingServices / GameInput; Photos, Calculator, Notepad, Paint, Terminal; Microsoft Defender; Microsoft Edge; OneDrive; BitLocker / Hyper-V / WSL2; Speech; Windows Update. Выбор пишется в `C:\Windows\CoreX\components.cmd` (`keep_store`, `keep_xbox`, `keep_apps`, `keep_defender`, `keep_edge`, `keep_onedrive`, `keep_features`, `keep_speech`, `keep_wu`, `keep_winrust`). Далее автоматически: GPT-разметка (EFI 100 МБ, MSR 16 МБ, Windows), `wimlib-imagex apply`, копирование payload `$OEM$\$$\CoreX`, запись `Unattend.xml`, оффлайн-твики реестра, `bcdboot`, перезагрузка.
- **Первый запуск**: `specialize` → `provision.cmd` (политики, `Pagefile.ps1`, `Optimize.ps1`, `Strip.ps1 -Apply`, `wublock.cmd`, пользователь `corex`, задача `CoreXPostSetup`). `components.cmd` в `provision.cmd` **не читается**: Defender-бинари, `WSearch` и WU-блок применяются безусловно. `RunOnce` → `theme.cmd` → `theme.ps1`.
- **Постнастройка** (`postsetup.cmd`, лог `C:\Windows\CoreX\postsetup.log`): WU-блок (пропускается при `keep_wu=1`), `DISM /Disable-Feature ... /Remove` для BitLocker/Hyper-V/WSL2/VirtualMachinePlatform/Speech (пропускается при `keep_features=1` / `keep_speech=1`), `StartComponentCleanup /ResetBase`, удаление WinRE, `compact /compactos:always`, `Strip.ps1 -Apply -Aggressive`, отключение `Spooler`/`WerSvc`/`RemoteRegistry`/`WMPNetworkSvc`, GameDVR, 18 фоновых служб (плюс Store/Xbox/per-user по флагам), `tasks-off.cmd`, Store/Xbox/Apps из payload (`store.ps1` под `/it`-задачей), WinRust (`winrust.cmd`, если `keep_winrust=1`), Edge-purge (если `keep_edge=0`), Brave, активация MAS AIO (TSforge, 90 дней), снятие Reserved Storage.
- **Core X Components** (`CoreXComponents.exe` + `CoreXComponents.ps1`): 21 строка «Удалить / Вернуть», ярлык на рабочем столе и в меню «Пуск». В C75 добавлены тумблеры Print Spooler, Windows Error Reporting, Remote Registry, Media Sharing, Game DVR / Game Bar, Hibernation, Windows Search и Background services (33 службы). Rust-UI вызывает PowerShell-бэкенд по `-Action`; есть WinForms-фолбэк.
- **Оболочка**: WinRust v0.8.8 (`topbar`, `rust-explorer`, `rust-search`, `rtaskmgr-win32`, `rust-settings`, `rust-shortcuts`, `debloat`, `purge`). В режиме `keep_winrust=0` WinRust не ставится, остаётся стоковый Explorer, но `shortcuts.ps1` всё равно создаёт ярлыки WinRust, а `postsetup.cmd` в конце безусловно пишет IFEO для `SearchHost.exe`. `trim.cmd` (задача `CoreXTrim`, `/rp` с паролем) делает 3 прохода `taskkill` StartMenu/SearchHost/ShellExperienceHost/WindowsTerminal с интервалом ~30 с и снова глушит `wuauserv`.
- **Сохранено**: Store, GamingServices, GameInput, Xbox Identity/TCUI, DirectX, VC++/.NET/WebView2 (EdgeWebView), Brave, Notepad/Calculator/Paint, стандартные утилиты.
- **Удалено в C80**: Microsoft Edge (каталоги `Edge`, `EdgeUpdate`, `EdgeCore`; EdgeWebView не трогается), Windhawk, лишние Appx (Teams, Cortana, WordPad, WMP legacy, Xbox Gaming Overlay и др.), лишние фоновые задачи; Defender-бинари удаляются в `specialize` (`Strip.ps1`).
- **Своя системная платформа**: Rust-крейты `kernel_interfaces`, `kernel/nt_backend`, `platform/system`, `performance/engine`, `performance/bench`; PowerShell-модули управления модулями/службами/пакетами; VM-стенд и сборщик метрик.

## Память: честные цифры (8 ГБ VM, 4 vCPU, WHPX)

| Сборка | Память в простое | Детали |
|---|---|---|
| C75 | ~1,8 ГБ (22 %) | svchost 751 МБ; topbar 92,5; ShellAppRuntime 75,2; RuntimeBroker 71,4; ShellHost 37,4; rust-explorer 33,2 МБ |
| C77 | ~1,9 ГБ (24 %) | 3-проходный kill-loop в `trim.cmd`; StartMenu 99,4 МБ всё равно возвращается; svchost 856 МБ / 53 службы |
| C79 | ~1,8 ГБ (22 %) | стоковый Explorer без WinRust; svchost 856 МБ / 53 службы — выбор оболочки память не меняет |
| C80 | ~1,8 ГБ (22 %) | svchost 713 МБ / 49 служб (было 856 МБ / 53); SearchHost 176 МБ и StartMenuExperienceHost 100 МБ возвращаются |
| C80 (M0, после перезагрузки) | 1339,6 МБ `Used` (1260,1 без коллектора) | 25 svchost / 454,8 МБ; 64 процесса; kernelPaged 170,9 / nonpaged 75,2 МБ; `SearchHost` отсутствует; активны `TiWorker` 70,5 и `Registry` 98,9 МБ |
| C79 (M0, после перезагрузки) | 1322,8 МБ `Used` (1243,3 без коллектора) | 48 svchost / 671,3 МБ; 83 процесса; `SearchHost` 175,0 и `explorer` 149,1 МБ; kernelPaged 104,2 / nonpaged 55,9 МБ |
| X-Lite (M0) | 997,3 МБ `Used` (919,4 без коллектора) | 24 svchost / 485,8 МБ; 54 процесса; BIOS; kernelPaged 82,9 / nonpaged 58,2 МБ |
| X-Lite Micro 11 24H2 V2 SE | 0,8 ГБ (10 %) | 45 процессов; стоковый Explorer; база 26100.1 + NTLite, нет WinRust/Store/UWP/Defender/WU/Search/Component Store |

Подробности и скриншоты — в [docs/measurements/2026-12-24-XLite/README.md](docs/measurements/2026-12-24-XLite/README.md). Цель M0 — разложить разницу ~1 ГБ по userland, svchost, per-user службам и kernel pool до проектирования каталога `components.json`.

## Известные дефекты (кратко)

Полный список — в [KNOWN_ISSUES.md](KNOWN_ISSUES.md). Ключевые на 25.12.2026:

1. `components.cmd` читается только `postsetup.cmd` и `activate.cmd`; `provision.cmd` безусловно сносит Defender-бинари (`Strip.ps1`), блокирует WU, OneDrive и `WSearch`. `keep_defender=1` не восстанавливает бинари.
2. `keep_wu=1` не снимает hosts-блок, firewall-правила `CoreX-WU-Block`/`CoreX-DO-Block`/`CoreX-USO-Block` и отключённые задачи; `trim.cmd` при каждом входе снова глушит `wuauserv`.
3. BitLocker (`BDESVC` disabled + `DisableFVE=1`) отключается безусловно даже при `keep_features=1`.
4. При `keep_winrust=0` всё равно пишутся IFEO `SearchHost.exe` и ярлыки WinRust (через `shortcuts.ps1`); `CoreXTrim` не создаётся.
5. Статус WinSxS в `CoreXComponents.ps1` проверяется по `ClearPageFileAtShutdown`.
6. Нет подтверждения перед `diskpart clean` в установщике и перед удалением компонентов в приложении.
7. `selDisk` использует сжатый индекс массива вместо реального номера `PhysicalDriveN` — при пропуске номера `diskpart` сотрёт не тот диск.
8. Фоновые службы отключаются безусловно и ломают Store/Xbox/Defender; флага в установщике нет.
9. Захардкоженный админ `corex / CoreX!123`, `DefaultPassword` в реестре и `/rp` в задачах.
10. Рассинхрон доков закрыт в C80 (README/IMPLEMENTATION/KNOWN_ISSUES/AGENT_STATE), но воспроизводимого скрипта сборки C80 нет; `image_builder/build.ps1` и `image_builder/vm.ps1` устарели.
11. UTF-8 без BOM в `.ps1` с кириллицей (`settings/CoreXComponents.ps1`, `system/services/Strip.ps1`, `deployment/Stage.ps1`) ломает PS 5.1 при прямом запуске из репозитория; в payload `Stage.ps1` перезаписывает их с BOM.

## Сборка (текущее состояние, C80)

Воспроизводимого скрипта сборки C80 **нет**: ISO собран вручную из staging-дерева (по логу `run/b80-oscdimg.log`: 1076 файлов, 109 каталогов, итог 6 036 285 440 байт). Скрипт `Build-CoreX.ps1` появится на Этапе F.

Известные входные данные ручной сборки:

- Исходный ISO: Windows 11 Enterprise LTSC 2024 Evaluation x64, build 26100.1742, распакован в `run\source07`.
- `run\wimlib145\wimlib-imagex.exe` + `libwim-15.dll`, `tools\oscdimg\oscdimg.exe`, 7-Zip, PowerShell 7 (`run\pwsh\pwsh.exe`), MSVC Build Tools (C++20).
- Payload-каталог `run\shellpayload-c56` (877 МБ): `store\` 693 МБ (27 файлов), `OneDriveSetup.exe` 143 МБ, `WinRust.exe` 35 МБ, `GameInputRedist.msi` 2,9 МБ, `BraveSetup.exe` 1,3 МБ, шрифты Inter, конфиги WinRust, `shortcuts.ps1`, `options.cmd`, `CoreXComponents.exe` 320 000 байт.
- Закреплённые SHA-256 (сверены на хосте 25.12.2026):

| Файл | Байт | SHA-256 |
|---|---|---|
| `WinRust.exe` | 35 865 088 | `45120ae438ce2d620e1a6bbf9eaa1e5a56ac0c5d5a9952b6f7ede60fe8a7194c` |
| `BraveSetup.exe` | 1 276 768 | `69c5595f8bf42327f039e870d264fdc93c34367329cc8ef6e47d913ef4c15085` |
| `CoreXComponents.exe` | 320 000 | `cf6c80e2aa3715a6eb4550b0e11b5e0b02bb50666c555e1edd0c55d427e9e178` |
| `OneDriveSetup.exe` | 149 628 264 | `4e52168fb4795e968b9b588ef8e0610c86affa4d0f859887e1b868333eee8212` |
| `GameInputRedist.msi` | 2 965 504 | `6bccbc74cde5bcfbcdd3ec642f45301244ce9ced036cb24c77961d3543e0f20a` |

- `MAS_AIO.cmd` (764 880 байт на 25.12.2026 01:44) был удалён антивирусом хоста из `run\shellpayload-c56` в 01:44:45 (журнал Defender: ThreatID 2147916991, ресурс `MAS_AIO.cmd`). В уже собранном ISO C80 файл присутствует; для пересборки его нужно скачать заново и закрепить SHA-256. Хеш в этой рабочей копии не снимался.
- Порядок ручной сборки (подтверждён журналами прошлых сборок, не автоматизирован): `image_builder\pe.ps1` (собирает `cx-setup.exe` и обновляет `boot.wim` index 2) → staging-дерево из `run\source07` с заменой `boot.wim` → `deployment\Stage.ps1 -Bin run\bincheck -Destination <media>\sources\$OEM$\$$\CoreX -Profile minimal -ShellDir run\shellpayload-c56` → `oscdimg`.
- `image_builder\build.ps1` и `image_builder\vm.ps1` относятся к C56 и для C80 не используются.

## Проверка в QEMU

- Замеры C73–C80 и X-Lite сняты на VM: QEMU 8 ГБ RAM, 4 vCPU, WHPX, диск 30–40 ГБ qcow2 (см. `docs/measurements/2026-12-24-XLite/README.md`). Warnings WHPX `Failed to set register 00002095, hr=c0350005` в логах есть, прогоны при этом завершались.
- `scripts\vm-launch.ps1` до сих пор по умолчанию запускает TCG без WHPX, 6144 МБ и ссылается на C55 — для замеров M0 нужен новый скрипт/параметры (8 ГБ, WHPX, 4 vCPU).
- В каталогах `run\CoreX-11-0_79-c`, `run\CoreX-11-0_80-c`, `run\xlite\vm` остались только скриншоты и логи QEMU; диски qcow2 не сохранились. Для M0 потребуется свежая установка C80, C79 и X-Lite.
- Ввод в VM: `run\vm-key.py`, `run\vm-type.py`, `run\vm-click.py`; отчёты — `scripts\vm-report-server.ps1`; в репозитории также есть `verification\collect.ps1` (старый коллектор, не содержит метрик `GetPerformanceInfo`, `svchost -> services`, kernel pool, VBS/HVCI, `SvcHostSplitThresholdInKB`, `MemoryCompression`).
- Тестовый пользователь VM: `corex` / `CoreX!123` (только для одноразовой VM; в продукте должен задаваться установщиком).

## Структура репозитория

| Путь | Назначение |
|---|---|
| `installer/pe/main.cpp` | GUI-установщик WinPE: язык, компоненты (10 флажков), диски, GPT-разметка, wimlib apply, payload, `components.cmd`, Unattend, оффлайн-твики, bcdboot |
| `installer/vm/` | Скрипты первого запуска и постнастройки: `provision.cmd`, `theme.cmd/.ps1`, `postsetup.cmd`, `winrust.cmd`, `store.ps1`, `trim.cmd`, `tasks-off.cmd`, `wublock.cmd`, `activate.cmd`, `answer-full.xml` |
| `installer/vm/shell/` | Конфиги и шрифты WinRust, `options.cmd`, `shortcuts.ps1` |
| `image_builder/pe.ps1` | Сборка `boot.wim` с `cx-setup.exe` и `winpeshl.ini` |
| `image_builder/build.ps1`, `vm.ps1` | Устарели (C56); будут заменены на `Build-CoreX.ps1` на Этапе F |
| `deployment/Stage.ps1` | Формирование allowlist-payload в `sources\$OEM$\$$\CoreX` |
| `settings/CoreXComponents.ps1` | PowerShell-бэкенд Core X Components (21 компонент) |
| `shell/components/src/main.rs` | Rust Win32 UI `CoreXComponents.exe` |
| `system/services/` | `Optimize.ps1`, `Strip.ps1`, `Pagefile.ps1`, `policy.json`, `Services.psm1` |
| `system/modules/`, `system/packages/` | Менеджер модулей и пакетов |
| `platform/system/` | Rust-сервис Core X: API/диагностика/IPC/службы |
| `kernel/`, `kernel_interfaces/`, `performance/` | NT-бэкенд, контракты, движок производительности и бенчмарки |
| `shell/` | Исходники оболочки/арта (включая legacy `corex-bar`) |
| `scripts/` | Сборка, запуск VM, сервер отчётов, утилиты |
| `verification/` | `collect.ps1`, VM-harness (старый коллектор) |
| `docs/` | Архитектура, планы, handoff, измерения (`docs/measurements/*`), `AGENT_STATE.md` |
| `DEVELOPMENT_LOG.md`, `PERFORMANCE.md`, `KNOWN_ISSUES.md` | Журнал разработки, метрики, известные проблемы |
| `ARCHITECTURE.md`, `BUILD.md`, `COMPATIBILITY.md`, `SECURITY.md`, `ROADMAP.md` | Базовая документация проекта (историческая, до C80) |

`run/`, `build/`, `out/`, `*.iso`, `*.wim`, `*.vhdx`, `target/` и `tools/qemu/` в репозиторий не входят.

## Документация

- [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md) — как всё реализовано по состоянию C80.
- [docs/AGENT_STATE.md](docs/AGENT_STATE.md) — состояние работ, следующий этап (M0), риски.
- [KNOWN_ISSUES.md](KNOWN_ISSUES.md) — дефекты C80 и история.
- [docs/measurements/2026-12-24-XLite/README.md](docs/measurements/2026-12-24-XLite/README.md) — замеры C73–C80 и X-Lite.
- [docs/CORE_X_HANDOFF_C55.md](docs/CORE_X_HANDOFF_C55.md), [docs/CORE_X_FINISH_PLAN.md](docs/CORE_X_FINISH_PLAN.md) — исторические документы.
- [ARCHITECTURE.md](ARCHITECTURE.md), [BUILD.md](BUILD.md), [PERFORMANCE.md](PERFORMANCE.md), [DEVELOPMENT_LOG.md](DEVELOPMENT_LOG.md) — базовая документация (не обновлена до C80).

## Дорожная карта (этапы 0–F)

- **0. Фиксация** — выполнено 25.12.2026: удалён `CON`, закоммичены C73–C80 и замеры X-Lite, README/IMPLEMENTATION/KNOWN_ISSUES обновлены до C80, создан `docs/AGENT_STATE.md`, тег `vC80`.
- **1. M0** — выполнено 25.12.2026: `scripts/measure-memory.ps1` (ASCII, PS 5.1), JSON-срезы C80, C79, X-Lite, diff и отчёт в [docs/measurements/M0/README.md](docs/measurements/M0/README.md); диски VM сохранены в `run/m0-vms/`.
- **2. A** — `components.json`, `vault.wim`, `corex-offline.exe`, `CoreXEngine.ps1`, разделённые baseline, транзакции/Undo/Verify/Drift, закрытие дефектов #1–5, #8, #11.
- **3. B** — установщик читает `components.json`, 4 профиля + «Не убирать», пользователь/пароль без хардкода, реальные `PhysicalDriveN`, подтверждение `diskpart clean`, `selection.json`.
- **4. C** — нативное чтение статусов в `CoreXComponents.exe`, поиск по `tags`, очередь с одной перезагрузкой, Undo Last / Verify Drift / Factory Reset.
- **5. D** — `SvcHostSplitThresholdInKB`, VBS/HVCI off, A/B `MemoryCompression`, 3 чистых режима Shell без IFEO/`trim.cmd`.
- **6. E** — батчи служб, лишние фильтр-драйверы, измеренные `ramCostMb`, 3 холодных старта на 8 и 4 ГБ.
- **7. F** — `Build-CoreX.ps1`, non-Eval база Windows 11 IoT Enterprise LTSC 2024 (26100), `vault.wim`, SHA-256 pinning, QEMU-автотест, CI, финальный ISO.

## Лицензия и примечания

Учебно-исследовательский проект. Windows 11 и её компоненты — собственность Microsoft; исходный образ берётся из Microsoft Evaluation Center. Тестовые учётные данные `corex / CoreX!123` предназначены только для одноразовой VM и должны быть убраны из продукта на Этапе B. Активация в тестовой сборке выполняется MAS AIO (TSforge) исключительно для проверки сценария.

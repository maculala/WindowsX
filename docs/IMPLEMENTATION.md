# Core X — как всё реализовано (C80)

Состояние рабочего дерева на 25.12.2026, сборка **C80**. Документ описывает фактическую реализацию (включая незакрытые дефекты) и не выдаёт желаемое за сделанное. Источник истины по дефектам и планам — [KNOWN_ISSUES.md](../KNOWN_ISSUES.md) и [AGENT_STATE.md](AGENT_STATE.md).

## 1. Общая схема

```
ISO (Windows 11 Enterprise LTSC 2024 Evaluation x64, 26100.1742 + свой boot.wim + payload)
  └─ UEFI → WinPE (boot.wim index 2, winpeshl.ini)
       └─ cx-setup.exe (GUI GDI+): язык → компоненты (10 флажков) → диск
            ├─ wpeinit.exe (PnP/сеть)
            ├─ diskpart: GPT (EFI 100 МБ FAT32 S:, MSR 16 МБ, NTFS C:)
            ├─ wimlib-imagex apply sources\install.wim 1 C:\
            ├─ xcopy sources\$OEM$\$$\* → C:\Windows\ (payload CoreX)
            ├─ C:\Windows\CoreX\components.cmd (10 флагов keep_*)
            ├─ answer-full.xml → C:\Windows\Panther\Unattend.xml
            ├─ ApplyOfflineTweaks: hosts (sdx.microsoft.com), OOBE/autologon (DefaultPassword),
            │  фиксированный pagefile
            ├─ bcdboot C:\Windows /s S: /f UEFI
            └─ wpeutil reboot
  └─ Первый запуск Windows
       specialize: provision.cmd (НЕ читает components.cmd)
            политики Defender/Edge/Search/Copilot/OneDrive/AI/CloudContent,
            Pagefile.ps1, Optimize.ps1, Strip.ps1 -Apply (отключает службы Defender,
            удаляет MsMpEng.exe/MpCmdRun.exe/MpDefenderCoreService.exe, Appx base),
            WSearch disabled, wublock.cmd, corex/CoreX!123, задача CoreXPostSetup (/rp)
       RunOnce: theme.cmd → theme.ps1 (обои, тёмная тема, локаль/форматы RU) → theme.done
       oobeSystem: авто-вход corex → задача CoreXPostSetup (onlogon, highest, /ru corex, /rp)
            └─ postsetup.cmd (лог C:\Windows\CoreX\postsetup.log):
                 wait theme.done + 45 с
                 WU-блок (если keep_wu=0): wublock.cmd + SYSTEM-задача CoreXWUBlock + пауза до 2099
                 DISM /Disable-Feature /Remove (если keep_features=0 / keep_speech=0)
                 BDESVC disabled + FVE\DisableFVE=1 (всегда)
                 StartComponentCleanup /ResetBase, WinRE disable + удаление WinRE.wim,
                 очистка Temp/SoftwareDistribution\Download, compact /compactos:always
                 Strip.ps1 -Apply -Aggressive
                 keep_defender=1: sc config auto для WinDefend/WdNisSvc/Sense + удалить
                     политики Defender (удалённые бинари НЕ возвращаются)
                 keep_onedrive=0: удаление OneDrive
                 отключение Spooler, WerSvc, RemoteRegistry, WMPNetworkSvc; GameDVR off
                 отключение 18 фоновых служб + Xbox/Store/per-user по флагам; ServicesTrim=1
                 tasks-off.cmd
                 store.ps1 в /it-задаче CoreXStore (если keep_store/xbox/apps не все 0)
                 WinRust в /it-задаче CoreXShell (если keep_winrust=1) → winrust.cmd
                     иначе shortcuts.ps1 + ярлыки Core X Components
                 Edge purge (если keep_edge=0), BraveSetup.exe /silent /install
                 активация MAS AIO в /it-задаче CoreXActivate → activate.cmd
                 wublock.cmd повторно (если keep_wu=0)
                 IFEO SearchHost.exe = "cmd.exe /c exit" (ВСЕГДА, независимо от keep_winrust)
                 удаление задачи CoreXPostSetup, Reserved Storage off, очистка SoftwareDistribution
```

## 2. Установщик (`installer/pe/main.cpp`, `image_builder/pe.ps1`)

- Win32/GDI+ приложение без внешних зависимостей; сборка MSVC `/std:c++20 /MT /O2 /Brepro`, линковка `gdiplus.lib user32.lib gdi32.lib advapi32.lib` (`image_builder/pe.ps1`).
- `winpeshl.ini` запускает `cx-setup.exe`; при старте определяется `HKLM\SYSTEM\CurrentControlSet\Control\MiniNT`, вызывается `wpeinit.exe`, затем перечисляются `\\.\PhysicalDrive0..7` (`CreateFileW` + `IOCTL_DISK_GET_LENGTH_INFO`, fallback `IOCTL_DISK_GET_DRIVE_GEOMETRY_EX`, до 10 повторов).
- UI — 3 шага:
  1. язык/раскладка: «Русская и английская» или «English (US)»;
  2. компоненты: 10 чекбоксов в два столбца (Store; Xbox / GamingServices / GameInput; Photos, Calculator, Notepad, Paint, Terminal; Microsoft Defender; Microsoft Edge; OneDrive; BitLocker / Hyper-V / WSL2; Speech; Windows Update; WinRust shell). По умолчанию включён только WinRust (`keepComp[9]=true`), остальные вырезаются;
  3. диск: до 4 строк `PhysicalDrive{i}  ·  N ГБ`, выбор `selDisk` — индекс строки.
  Мышь и клавиатура (Enter, стрелки, Tab/Space, Backspace/Esc). `--render 0|1` рисует кадр в `setup.png`.
- `StartInstall`:
  - ищет `sources\install.wim` на `D:`…`Z:` (индекс WIM жёстко `1`);
  - пишет `disk.txt` и запускает `diskpart /s`: `select disk <selDisk>`, `clean`, `convert gpt`, EFI 100 МБ FAT32 (`S:`), MSR 16 МБ, NTFS primary (`C:`);
  - `wimlib-imagex apply <wim> 1 C:\` с разбором процентов из stdout;
  - проверяет `C:\Windows\System32\ntoskrnl.exe`;
  - `xcopy sources\$OEM$\$$\* C:\Windows\ /e /i /y /q`;
  - пишет `C:\Windows\CoreX\shell.mode = corex`;
  - пишет `C:\Windows\CoreX\components.cmd` (10 строк `set "keep_*="`);
  - копирует `answer-full.xml` → `C:\Windows\Panther\Unattend.xml`;
  - `ApplyOfflineTweaks`: hosts (`127.0.0.1 sdx.microsoft.com`), офлайн-хайв `SOFTWARE` (`SkipMachineOOBE`, `SkipUserOOBE`, `UnattendCreatedUser`, `AutoAdminLogon=1`, `DefaultUserName=corex`, `DefaultDomainName=COREX`, `DefaultPassword=CoreX!123`), офлайн-хайв `SYSTEM` (`PagingFiles` 3072 МБ при RAM < 6 ГБ и 1024 МБ иначе, `AutomaticManagedPagefile=0`);
  - `bcdboot C:\Windows /s S: /f UEFI`, `wpeutil reboot`.
- Логи: `install.log` рядом с `cx-setup.exe` и `C:\install.log` после появления `C:\Windows`.
- Незакрытые дефекты установщика: `selDisk` — индекс в сжатом массиве найденных дисков, а не реальный номер `PhysicalDriveN` (при пропуске номера `diskpart` выберет другой диск); нет подтверждения перед `clean`; нет выбора пользователя/пароля (захардкожены в `answer-full.xml` и офлайн-твиках), языка ОС/раскладки сверх двух вариантов, таймзоны, имени ПК, индекса WIM, драйверов, ключа продукта; SHA-256 образа не проверяется.
- `image_builder/pe.ps1`: копирует исходный `boot.wim`, обновляет index 2 через `wimlib-imagex update --no-acls --threads=2`; в `\CoreXSetup` кладёт `cx-setup.exe`, `wimlib-imagex.exe`, `libwim-15.dll`, `answer-full.xml`, `summit.jpg`, `glass.jpg`, сгенерированные `ru/us-compact/normal.xml`; пишет `winpeshl.ini`.

## 3. Payload (`deployment/Stage.ps1`, каталог `run\shellpayload-c56`)

- `Stage.ps1 -Bin run\bincheck -Destination <media>\sources\$OEM$\$$\CoreX -Profile minimal -ShellDir run\shellpayload-c56`.
- Копирует allowlist: `cx-init.exe`, `cx-desktop.exe`, `cx-bench.exe`, `CoreXBar.exe`, `summit.jpg`, `glass.jpg`; скрипты `provision.cmd`, `recover.cmd`, `theme.cmd/.ps1`, `postsetup.cmd`, `winrust.cmd`, `store.ps1`, `trim.cmd`, `CoreXComponents.ps1`, `activate.cmd`, `wublock.cmd`, `tasks-off.cmd`, `glass.cmd`, `measure.cmd`; модули/манифесты/политики; содержимое `-ShellDir` в `shell\`.
- `.cmd` пишутся ASCII с CRLF, `.ps1` — UTF-8 с BOM (исключение — копии `CoreXComponents.ps1`/`Strip.ps1`/`Stage.ps1` в репозитории без BOM, см. дефект #11).
- Фактический `run\shellpayload-c56` на 25.12.2026: `store\` 693 МБ (27 файлов: Store, StorePurchaseApp, DesktopAppInstaller, Xbox Identity/TCUI, GamingServices, Photos, Calculator, Notepad, Paint, Terminal, VCLibs/.NET Native/UI.Xaml, `Add-Store.cmd`), `OneDriveSetup.exe` 149 628 264 байт, `WinRust.exe` 35 865 088 байт, `GameInputRedist.msi` 2 965 504 байт, `BraveSetup.exe` 1 276 768 байт, `CoreXComponents.exe` 320 000 байт, `CoreXComponents.lnk`, шрифты Inter, конфиги WinRust, `options.cmd`, `shortcuts.ps1`.
- Закреплённые SHA-256 (сверены 25.12.2026): `WinRust.exe` `45120ae438ce2d620e1a6bbf9eaa1e5a56ac0c5d5a9952b6f7ede60fe8a7194c`; `BraveSetup.exe` `69c5595f8bf42327f039e870d264fdc93c34367329cc8ef6e47d913ef4c15085`; `CoreXComponents.exe` `cf6c80e2aa3715a6eb4550b0e11b5e0b02bb50666c555e1edd0c55d427e9e178`; `OneDriveSetup.exe` `4e52168fb4795e968b9b588ef8e0610c86affa4d0f859887e1b868333eee8212`; `GameInputRedist.msi` `6bccbc74cde5bcfbcdd3ec642f45301244ce9ced036cb24c77961d3543e0f20a`.
- `MAS_AIO.cmd` (764 880 байт) удалён антивирусом хоста из `run\shellpayload-c56` 25.12.2026 в 01:44:45 (Defender, ThreatID 2147916991). В ISO C80 файл уже внутри; для пересборки требуется повторная загрузка и пиннинг SHA-256.

## 4. Первый запуск (`installer/vm/answer-full.xml`, `provision.cmd`, `theme.cmd`)

- `answer-full.xml`:
  - `specialize`: ComputerName `COREX`, TimeZone `Russian Standard Time`, политики CloudContent/DataCollection, `RunSynchronous`: `provision.cmd`, задача `CoreXAdmin`, `RunOnce\CoreXTheme = C:\Windows\CoreX\theme.cmd`;
  - `oobeSystem`: локальный администратор `corex / CoreX!123`, `AutoLogon` (`LogonCount=2`), `FirstLogonCommands` — запуск `collect.ps1` при наличии. Пароль и имя захардкожены.
- `provision.cmd` (работает при `SystemSetupInProgress=1`, **`components.cmd` не читает**):
  - политики: Defender off (4 ключа), Edge StartupBoost/BackgroundMode/Metrics off, поиск без веба/Cortana/локации, Copilot off, DSH off, GameDVR off, OneDrive sync off, WindowsAI off, CloudContent off; `hosts` `sdx.microsoft.com`; SystemRestore off, CrashDump off; LockScreen Image `summit.jpg`;
  - `Pagefile.ps1`, `Optimize.ps1 -Apply`, `Strip.ps1 -Apply` (не `-Aggressive`); `WSearch` disabled/stopped; `wlidsvc` demand;
  - создаёт `corex` с паролем `CoreX!123`, добавляет в Administrators и Users;
  - `wublock.cmd` до OOBE (hosts, firewall, задачи, службы WU/DoSvc/UsoSvc/BITS/InstallService);
  - создаёт задачу `CoreXPostSetup` (`onlogon`, `highest`, `/ru corex /rp CoreX!123`) на `postsetup.cmd`.
- `theme.cmd` (HKLM RunOnce): тёмная тема, прозрачность, обои `summit.jpg`, панель задач, скрытие виджетов/поиска/OneDrive, GameDVR off, локаль/форматы ru-RU, вызов `theme.ps1`, запись `theme.done`.

## 5. Постнастройка (`postsetup.cmd`)

Лог: `C:\Windows\CoreX\postsetup.log`. Фазы: `postsetup start → desktop-ready → (wu-block) → winsxs → winre → cleanup → compact → poststrip → tasks-off → store → (winrust) → edge-purge → brave → activation → done → reserved → cleanup → end`.

Флаги из `components.cmd` и их фактический эффект в C80:

| Флаг | Где читается | Фактический эффект |
|---|---|---|
| `keep_store` | postsetup | при 0: службы `InstallService storsvc ClipSVC wlidsvc` → disabled; `store.ps1` не ставит Store-пакеты |
| `keep_xbox` | postsetup | при 0: службы `XblAuthManager XblGameSave XboxNetApiSvc XboxGipSvc GamingServices GameInputSvc` → disabled, GameInput MSI не ставится, Xbox-пакеты не ставятся |
| `keep_apps` | postsetup | при 0: базовые UWP не ставятся |
| `keep_defender` | postsetup | при 1: `sc config WinDefend/WdNisSvc/Sense start= auto` + `reg delete ...\Windows Defender /f`. **Бинари удалены в specialize (`Strip.ps1`), службы не запустятся; реального восстановления нет** |
| `keep_edge` | postsetup | при 1: пропуск `edge-purge` и удаления ярлыков Edge |
| `keep_onedrive` | postsetup | при 0: `OneDriveSetup.exe /uninstall` + `rd` `%LOCALAPPDATA%\Microsoft\OneDrive` |
| `keep_features` | postsetup | при 0: `DISM /Disable-Feature /Remove` для `BitLocker`, `Microsoft-Hyper-V-All`, `Microsoft-Windows-Subsystem-Linux`, `VirtualMachinePlatform`. **`sc config BDESVC start= disabled` + `FVE\DisableFVE=1` выполняются безусловно** |
| `keep_speech` | postsetup | при 0: `DISM /Disable-Feature /Remove` для `Speech`, `Speech_OneCore` |
| `keep_wu` | postsetup, activate | при 1: пропуск WU-политик, `wublock.cmd`, повтора `wublock.cmd` после активации и `sc config wuauserv/UsoSvc disabled` в `activate.cmd`. **`provision.cmd` уже выполнил `wublock.cmd`: hosts, firewall-правила, задачи и отключённые службы остаются; `trim.cmd` снова глушит `wuauserv`** |
| `keep_winrust` | postsetup | при 0: пропуск `winrust.cmd`, вызов `shortcuts.ps1` и копирование ярлыков Core X Components. **`shortcuts.ps1` всё равно создаёт ярлыки WinRust; IFEO `SearchHost.exe` пишется в конце postsetup безусловно** |

Остальные действия (всегда):
- `wu-block` (если `keep_wu=0`): `wublock.cmd` + одноразовая SYSTEM-задача `CoreXWUBlock`; пауза обновлений до 2099. `wublock.cmd`: 15 доменов в hosts, правила firewall `CoreX-WU-Block` / `CoreX-DO-Block` / `CoreX-USO-Block` (svchost + служба), отключение 11 задач UpdateOrchestrator/WaaSMedic/WindowsUpdate, `wuauserv/UsoSvc/WaaSMedicSvc/DoSvc` → `Start=4`.
- `features`/`speech`: `DISM /Remove` (см. таблицу); BitLocker функционально отключается всегда (`BDESVC` disabled, `FVE\DisableFVE=1`).
- `StartComponentCleanup /ResetBase` (необратимо), `reagentc /disable` + удаление `WinRE.wim`, очистка Temp/Download, `compact /compactos:always`.
- `Strip.ps1 -Apply -Aggressive`: службы Defender → 4, политики Defender, удаление Appx по base+extra шаблонам, **удаление `MsMpEng.exe`, `MpCmdRun.exe`, `MpDefenderCoreService.exe`**, гибернация off.
- Отключение `Spooler`, `WerSvc`, `RemoteRegistry`, `WMPNetworkSvc` (→ disabled), GameDVR (HKCU/HKLM).
- 18 фоновых служб → disabled: `CDPSvc WpnService MapsBroker RetailDemo WalletService SCardSvr ScDeviceEnum WbioSrvc SensorService SensorDataService SensrSvc PhoneSvc RmSvc WpcMonSvc DPS WdiServiceHost WdiSystemHost diagtrack`; плюс Xbox-службы при `keep_xbox=0`, Store-службы при `keep_store=0`, per-user `UnistoreSvc UserDataSvc OneSyncSvc PimIndexMaintenanceSvc BcastDVRUserService` при `keep_store+keep_xbox+keep_apps == 000` (по базовым именам, без LUID-суффиксов); `HKLM\SOFTWARE\CoreX\ServicesTrim=1`.
- `tasks-off.cmd`: отключение 18 задач (Application Experience, CEIP, Feedback, DiskDiagnostic, WinSAT, WER QueueReporting, CloudExperienceHost, Autochk, WDI, MemoryDiagnostic, Power Efficiency, Diagnosis).
- Store-стек: `GameInputRedist.msi` (если Xbox), `store.ps1` в `/it`-задаче `CoreXStore` (ожидание `store.done` до 180×5 с); `$pkgs += ,@(...)` и 3 ретрая `Add-AppxPackage`.
- WinRust: `/it`-задача `CoreXShell` → `winrust.cmd` (ожидание `shell.done` до 300×5 с).
- Edge: `edgeupdate`/`edgeupdatem` disabled, `taskkill`, `rd` каталогов `Edge`, `EdgeUpdate`, `EdgeCore` (EdgeWebView не трогается).
- Brave: `BraveSetup.exe /silent /install`.
- Активация: `/it`-задача `CoreXActivate` → `activate.cmd` → `MAS_AIO.cmd /Z-Windows /S` (TSforge, 90 дней), ожидание `activation.done`.
- `IFEO SearchHost.exe` (`Debugger = cmd.exe /c exit`) — всегда.
- Удаление задачи `CoreXPostSetup`; `DISM /Set-ReservedStorageState /State:Disabled`; очистка `SoftwareDistribution\Download` и `DataStore`.

## 6. Core X Components (`shell/components/src/main.rs`, `settings/CoreXComponents.ps1`)

- Rust-UI: окно 780×700, 21 строка. Кнопки «Удалить»/«Вернуть» (`WM_COMMAND` id 100…143) запускают `powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\CoreX\CoreXComponents.ps1 -Action <Remove-…|Restore-…>`. Своих статусов UI не читает — статусы и действия целиком в PowerShell-бэкенде (WinForms-форма с 21 строкой и колонкой статуса используется как fallback).
- PowerShell-бэкенд: самоповышение через `Start-Process -Verb RunAs`, лог `C:\Windows\CoreX\components.log`, `Run`-обёртка с MessageBox при ошибке.
- Компоненты (21): Store; Xbox/GamingServices/GameInput; базовые UWP; Edge; Defender; OneDrive; SmartScreen; BitLocker; Hyper-V; WSL2; Speech; Windows Update; Print Spooler; Windows Error Reporting; Remote Registry; Media Sharing; Game DVR / Game Bar; Hibernation; Windows Search; Background services; Component Store (WinSxS).
- Новые в C75 обработчики: `Remove-PrintSpooler` / `Restore-PrintSpooler`, `-WER`, `-RemoteRegistry`, `-MediaSharing`, `-GameDVR`, `-Hibernation`, `-Search`, `-BackgroundServices` (массив из 33 пар `служба → исходный StartType`, `ServicesTrim` 1/0). `Restore-BackgroundServices` только выставляет `sc config start=`; сервисы не запускает.
- Особенности и дефекты: `Remove-Defender`/`Restore-Defender` работают через `sc config` (для защищённой `WinDefend` это не проходит, а бинари в C80 уже удалены `Strip.ps1`); `Disable-Feature` в приложении использует `-Remove` для Hyper-V/WSL2/Speech (необратимо, противоречит требованию «без `-Remove`»); `Remove-WinSxS` делает `ResetBase`; статус WinSxS проверяется по `ClearPageFileAtShutdown` (неверно); нет подтверждения перед удалением; `Restore-WU` не снимает hosts/firewall/задачи и не включает службы; `Remove-Edge` удаляет каталоги Edge без бэкапа; `Remove-Appx` не сохраняет пакеты в vault (их источник — payload `shell\store`). `CoreXComponents.exe` в фоне ничего не держит (процесс живёт только пока открыто окно).
- Ярлыки: `shortcuts.ps1` создаёт `Core X Components.lnk` на рабочем столе (C75) и в `%ProgramData%\Microsoft\Windows\Start Menu\Programs\Core X\` (ветка `keep_winrust=0` в postsetup). В ветке WinRust ярлык на рабочем столе создаёт сам `shortcuts.ps1`.

## 7. Оболочка WinRust v0.8.8 (`winrust.cmd`, `trim.cmd`)

- `winrust.cmd` запускается из `/it`-задачи `CoreXShell` в сессии `corex`: ждёт `theme.done`, копирует конфиги в `C:\ProgramData\WinRust`, ставит шрифт Inter, `options.cmd`, `WinRust.exe install topbar rust-explorer rust-search rtaskmgr-win32 rust-settings rust-shortcuts debloat purge --yes --lang ru`, при успехе — `shortcuts.ps1`, `topbar`, `rs-overlay`, удаление `HKCU\...\Run\CoreXBar`, `taskkill` StartMenu/SearchHost/ShellAppRuntime/ShellExperienceHost, создание `/it`-задачи `CoreXTrim` (`onlogon`, `/ru %COMPUTERNAME%\corex /rp CoreX!123`, `highest`), запись `shell.done` (rc), удаление `CoreXShell`.
- `trim.cmd` (C77): 3 прохода `taskkill /f` для `StartMenuExperienceHost.exe`, `SearchHost.exe`, `ShellExperienceHost.exe`, `WindowsTerminal.exe` с паузой ~30 с между проходами; затем `sc stop wuauserv`, `sc config wuauserv start= disabled`, `reg add ...\wuauserv Start=4`; установка TCUI и Terminal из payload при отсутствии (лог `trim.log`).
- IFEO `SearchHost.exe` (`cmd.exe /c exit`) пишется в конце `postsetup.cmd`; в C66 отмечено, что Windows всё равно запускает SearchHost при вводе текста в поиске WinRust.
- Режим `keep_winrust=0` (C79): WinRust не устанавливается, остаётся стоковый Explorer; замер ~1,8 ГБ, 53 службы svchost / 856 МБ — выбор оболочки не изменил потребление RAM.

## 8. Rust-платформа, тесты

- Workspace (`Cargo.toml`): `kernel_interfaces`, `kernel/nt_backend`, `platform/system` (HTTP API, диагностика, IPC, менеджер служб), `performance/engine` (`cx-perf`), `performance/bench` (`cx-bench`), `shell/components` (`CoreXComponents.exe`).
- `tests/run.ps1` (PowerShell 7): парсинг всех `.ps1/.psm1`, `system/modules/validate.ps1`, `tests/nt-management.ps1`, `cargo test --workspace --locked --offline --quiet`, `installer/Build-NT.ps1 -Preflight`. По состоянию на 25.12.2026 — 31/31 зелёные (см. [AGENT_STATE.md](AGENT_STATE.md)); `cargo check --manifest-path shell/components/Cargo.toml` — ок с одним warning (`unused import std::ffi::c_void`).

## 9. Сборка ISO и проверка в VM

- Воспроизводимого скрипта сборки C80 нет. ISO собран вручную; лог `run/b80-oscdimg.log`: 1076 файлов, 109 каталогов, итог 6 036 285 440 байт. SHA-256 `a6991fc719d21112d6a720ef66d953c07c932328fd5149ce3bbc6431598c7895` совпал с `build/out/CoreX-11-0_80-c.iso.sha256` и пересчитан на хосте 25.12.2026.
- Ручной конвейер: `image_builder/pe.ps1` (cx-setup.exe + boot.wim index 2) → staging из `run/source07` с заменой `boot.wim` и payload `deployment/Stage.ps1` → `tools/oscdimg/oscdimg.exe`. Точные команды сборки C56 в старом README больше не актуальны; `image_builder/build.ps1` и `vm.ps1` устарели.
- VM-профиль замеров C73–C80 и X-Lite: QEMU, 8 ГБ RAM, 4 vCPU, WHPX; X-Lite — BIOS/SeaBIOS, 30 ГБ qcow2. `scripts/vm-launch.ps1` по умолчанию всё ещё TCG/6144 МБ/C55. Каталоги `run/CoreX-11-0_*` содержат только скриншоты и логи; qcow2-диски не сохранились.
- Существующий коллектор `verification/collect.ps1` снимает `Win32_OperatingSystem`, процессы, службы, Defender/firewall/Appx/features; **нет** `GetPerformanceInfo` (`PhysicalTotal/Available/CommitTotal/KernelPaged/KernelNonpaged/SystemCache`), маппинга `svchost -> services`, среза драйверов/kernel pool, VBS/HVCI, `SvcHostSplitThresholdInKB`, `MemoryCompression`.
- M0 (25.12.2026): написан отдельный коллектор `scripts/measure-memory.ps1` (ASCII, PS 5.1, самоповышение прав, `GetPerformanceInfo` до CIM/WMI, нормализованные шаблоны per-user служб, `svchost -> services`, `driverquery /v`, `poolmon` с явной фиксацией отсутствия, DeviceGuard/bcdedit, `SvcHostSplitThresholdInKB` из `HKLM\SYSTEM\CurrentControlSet\Control`, `Get-MMAgent`, pagefile, `GetFirmwareType`). Отчёт и JSON — `docs/measurements/M0/`; кратко: после перезагрузки C80 1339,6 МБ (25 svchost / 454,8 МБ), C79 1322,8 МБ (48 svchost / 671,3 МБ), X-Lite 997,3 МБ (BIOS, 24 svchost / 485,8 МБ); первый бут C80/C79 завышен остаточным kernel pool после `postsetup`; WinRust при установке сам ставит `SvcHostSplitThresholdInKB = 0x4000000` (64 ГБ). Диски VM сохранены в `run/m0-vms/`.

## 10. Ограничения и следующие шаги

Закрывается на Этапах A–B (см. [KNOWN_ISSUES.md](../KNOWN_ISSUES.md)):
1. `components.cmd` не читается в `provision.cmd`; Defender-бинари удаляются безусловно; `keep_defender=1` не работает.
2. `keep_wu=1` не снимает hosts/firewall/задачи; `trim.cmd` снова глушит `wuauserv`.
3. BitLocker отключается безусловно при `keep_features=1`.
4. `keep_winrust=0` оставляет IFEO и ярлыки WinRust.
5. Статус WinSxS проверяется не по тому ключу.
6. Нет подтверждений перед `diskpart clean` и удалением компонентов.
7. `selDisk` — индекс, а не номер `PhysicalDriveN`.
8. Фоновые службы отключаются безусловно.
9. Захардкоженные `corex/CoreX!123`, `DefaultPassword`, `/rp`.
10. Нет скрипта воспроизводимой сборки; `image_builder/build.ps1`, `vm.ps1` устарели.
11. `.ps1` с кириллицей без BOM в репозитории.

Ближайший этап — **M0 (атрибуция RAM)**: написать отдельный скрипт замера, снять JSON на свежих VM C80, C79 и X-Lite (8 ГБ / 4 vCPU / WHPX, 10 минут простоя), построить diff. План и риски — в [AGENT_STATE.md](AGENT_STATE.md).

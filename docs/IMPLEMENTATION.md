# Core X — как всё реализовано (C56)

Документ описывает текущую реализацию Core X OS: установщик на WinPE, payload, первый запуск, постнастройку, оболочку WinRust, оптимизацию, сборку и VM-проверку. Составлено по состоянию рабочего дерева на 23.12.2026 (C56).

## 1. Общая схема

```
ISO (LTSC 2024 Eval x64 + свой boot.wim + payload)
  └─ UEFI → WinPE (boot.wim index 2, winpeshl.ini)
       └─ cx-setup.exe (GUI GDI+)
            ├─ wpeinit.exe (PnP/сеть)
            ├─ шаг 1: язык/раскладка (RU+EN / EN)
            ├─ шаг 2: выбор PhysicalDriveN (40 ГиБ)
            └─ установка:
                 diskpart: GPT (EFI 100 МБ FAT32, MSR 16 МБ, Windows NTFS)
                 wimlib-imagex apply install.wim 1 C:\
                 xcopy sources\$OEM$\$$\* → C:\Windows\
                 C:\Windows\CoreX\shell.mode = corex
                 answer-full.xml → C:\Windows\Panther\Unattend.xml
                 оффлайн-твики реестра (hosts, OOBE, AutoAdminLogon, pagefile)
                 bcdboot C:\Windows /s S: /f UEFI
                 wpeutil reboot
  └─ Первый запуск Windows
       specialize: provision.cmd (политики, Optimize, Strip, пользователь corex, wublock, задача CoreXPostSetup)
       RunOnce: theme.cmd → theme.ps1 (обои, тёмная тема, локаль RU) → theme.done
       oobeSystem: авто-вход corex → CoreXPostSetup (логoн, elevated, session 0)
            └─ postsetup.cmd:
                 wait theme.done + 45 с
                 WU/CloudContent политики, wublock.cmd + SYSTEM-задача CoreXWUBlock
                 DISM StartComponentCleanup /ResetBase, winre disable/delete
                 очистка Temp/SoftwareDistribution, compact /compactos:always
                 Strip.ps1 -Apply -Aggressive
                 tasks-off.cmd
                 CoreXShell (одноразовая /it-задача) → winrust.cmd в сессии corex
                      ├─ конфиги → C:\ProgramData\WinRust
                      ├─ InterVariable.ttf в topbar и Fonts + реестр шрифтов
                      ├─ options.cmd → %APPDATA%\topbar-no-store.txt
                      ├─ WinRust.exe install topbar rust-explorer rust-search rtaskmgr-win32
                      │    rust-settings rust-shortcuts debloat purge --yes --lang ru
                      ├─ повторная раскладка конфигов, shortcuts.ps1
                      ├─ запуск задач topbar и rs-overlay
                      ├─ удаление legacy HKCU Run\CoreXBar
                      ├─ kill StartMenuExperienceHost/SearchHost/ShellAppRuntime/ShellExperienceHost
                      └─ shell.done + удаление задачи CoreXShell
                 purge.exe --apply --edge + зачистка Edge/EdgeUpdate/EdgeCore
                 BraveSetup.exe /silent /install
                 MAS_AIO.cmd /Z-Windows /S (TSforge, 90 дней)
                 удаление CoreXPostSetup, Reserved Storage off, очистка SoftwareDistribution
```

## 2. Установщик (`installer/pe/main.cpp`)

- Win32/GDI+ приложение без внешних зависимостей, собирается MSVC (`/std:c++20 /MT /O2 /Brepro`, `gdiplus.lib user32.lib gdi32.lib advapi32.lib`) скриптом `image_builder/pe.ps1`.
- `winpeshl.ini`: `[LaunchApp] AppPath = %SYSTEMDRIVE%\CoreXSetup\cx-setup.exe`.
- При старте в WinPE определяется по `HKLM\SYSTEM\CurrentControlSet\Control\MiniNT`; выполняется `wpeinit.exe` (иначе PnP/накопители не инициализированы при обходе стандартного `winpeshl`), затем перечисление `\\.\PhysicalDrive0..7` через `CreateFileW(GENERIC_READ|GENERIC_WRITE)` и `IOCTL_DISK_GET_LENGTH_INFO` (fallback `IOCTL_DISK_GET_DRIVE_GEOMETRY_EX`) с повторами до 10 раз.
- UI: 2 шага. Шаг 0 — выбор языка (русский+английский / English US), шаг 1 — список дисков (размер в ГиБ, до 4 строк) и кнопки «Назад»/«Установить». Навигация мышью и клавиатурой (Enter, стрелки, Backspace/Esc). `--render 0|1` рисует кадр в `setup.png` для проверки вёрстки на хосте.
- `StartInstall`:
  - ищет `sources\install.wim` на `D:`…`Z:`;
  - пишет `disk.txt` и запускает `diskpart /s`: `clean`, `convert gpt`, EFI 100 МБ FAT32 (`S:`), MSR 16 МБ, primary NTFS (`C:`), метка `Windows`;
  - `wimlib-imagex apply <wim> 1 C:\` с разбором процентов из stdout (несколько фаз прогресса);
  - проверяет `C:\Windows\System32\ntoskrnl.exe`;
  - `xcopy sources\$OEM$\$$\* C:\Windows\ /e /i /y /q` — копирование `CoreX` payload в `C:\Windows\CoreX`;
  - пишет `C:\Windows\CoreX\shell.mode` = `corex`;
  - копирует `answer-full.xml` → `C:\Windows\Panther\Unattend.xml`;
  - `ApplyOfflineTweaks`: правит `hosts` (`127.0.0.1 sdx.microsoft.com`), оффлайн-хайвы `SOFTWARE` (`SkipMachineOOBE`, `SkipUserOOBE`, `UnattendCreatedUser`, `AutoAdminLogon`, `DefaultUserName=corex`, `DefaultDomainName=COREX`, `DefaultPassword=CoreX!123`) и `SYSTEM` (размер pagefile 1024/3072 МБ, `AutomaticManagedPagefile=0`);
  - `bcdboot C:\Windows /s S: /f UEFI`, затем `wpeutil reboot`.
- Логи: `install.log` рядом с `cx-setup.exe` (X:) и `C:\install.log` после появления `C:\Windows`.

### Сборка boot.wim (`image_builder/pe.ps1`)

- Копирует исходный `boot.wim`, монтирует/обновляет **index 2** через `wimlib-imagex update --no-acls --threads=2`.
- В `\CoreXSetup` кладутся `cx-setup.exe`, `wimlib-imagex.exe`, `libwim-15.dll`, `answer-full.xml`, `summit.jpg`, `glass.jpg`, сгенерированные `ru/us-compact/normal.xml` (для legacy-сценария Windows Setup).
- В `\Windows\System32\winpeshl.ini` пишется запуск `cx-setup.exe`.
- На хосте компиляция требует доступного `%TEMP%` для `link.exe`; при ошибке `LNK1104 ... lnk{...}.tmp` помогает переназначение `TEMP`/`TMP` на каталог внутри `run\`.

## 3. Payload (`deployment/Stage.ps1`)

- `Stage.ps1 -Bin run\bincheck -Destination <media>\sources\$OEM$\$$\CoreX -Profile minimal -ShellDir run\shellpayload-c56`.
- Копирует allowlist бинарников (`cx-init.exe`, `cx-desktop.exe`, `cx-bench.exe`, `CoreXBar.exe`, `summit.jpg`, `glass.jpg`), скрипты (`provision.cmd`, `recover.cmd`, `theme.cmd/.ps1`, `postsetup.cmd`, `winrust.cmd`, `wublock.cmd`, `tasks-off.cmd`, `glass.cmd`, `measure.cmd`), PowerShell-модули/манифесты/политики, а также всё содержимое `-ShellDir` в `shell\`.
- Чистый `shellpayload-c56` = файлы `installer\vm\shell\` (конфиги WinRust, `options.cmd`, `shortcuts.ps1`, шрифты Inter, `InterVariable.ttf`) + официальный `WinRust.exe` v0.8.8 (`35 865 088` байт, `sha256 45120ae438ce2d620e1a6bbf9eaa1e5a56ac0c5d5a9952b6f7ede60fe8a7194c`) + `BraveSetup.exe` + `MAS_AIO.cmd`. Windhawk (`Engine/`, `Mods/`, `windhawk*.exe`, `start2.bin`, `taskband.reg`) не ставится.

## 4. Первый запуск (`installer/vm/`)

- `answer-full.xml` (копируется в Panther как `Unattend.xml`) задаёт:
  - `specialize`: ComputerName `COREX`, таймзона Russian Standard Time, политики CloudContent/DataCollection, `provision.cmd`, задачу `CoreXAdmin`, `RunOnce\CoreXTheme = C:\Windows\CoreX\theme.cmd`;
  - `oobeSystem`: локальный администратор `corex / CoreX!123`, скрытие OOBE, `AutoLogon` (`LogonCount=2`), `FirstLogonCommands` — запуск `collect.ps1` при наличии.
- `provision.cmd` (от `SystemSetupInProgress=1`):
  - проверяет каталог `%SystemRoot%\CoreX\` и наличие `cx-init.exe`/`cx-desktop.exe`;
  - пишет политики: Defender off, Edge StartupBoost/BackgroundMode/Metrics off, поиск без веба/Cortana, Copilot off, DSH off, GameDVR off (machine + user), OneDrive sync off, WindowsAI off, CloudContent off; `hosts` sdx.microsoft.com; SystemRestore off, CrashDump off; LockScreen Image = `summit.jpg` (CSP + Personalization policy);
  - `Pagefile.ps1` — фиксированный pagefile, `Optimize.ps1 -Apply`, `Strip.ps1 -Apply`;
  - `WSearch` disabled/stopped, `wlidsvc` demand;
  - создаёт `corex` (пароль `CoreX!123`), добавляет в Administrators и Users;
  - `wublock.cmd` — блокировка Windows Update до OOBE;
  - создаёт логoн-задачу `CoreXPostSetup` (highest, `corex`) на `C:\Windows\CoreX\postsetup.cmd`.
- `theme.cmd` (HKLM RunOnce): тёмная тема, прозрачность, обои `C:\Windows\CoreX\summit.jpg`, панель задач, скрытие виджетов/поиска/OneDrive, GameDVR off, локаль/форматы ru-RU (`dd.MM.yyyy`, `HH:mm`), вызов `theme.ps1` (немедленная установка обоев через `SystemParametersInfo`), запись `theme.done`. Никаких ярлыков Edge и `taskband.reg`/`start2.bin`/`shellrestart.vbs` больше нет.

## 5. Постнастройка (`postsetup.cmd`)

Запускается логoн-задачей `CoreXPostSetup` (elevated, сессия 0). Лог — `C:\Windows\CoreX\postsetup.log`, фазы: `postsetup start → desktop-ready → wu-block → winsxs → winre → cleanup → compact → poststrip → tasks-off → winrust → edge-purge → brave → activation → done → reserved → cleanup → end`.

1. Ждёт `theme.done`, затем 45 с (даёт рабочему столу подняться).
2. Политики WU/CloudContent; `wublock.cmd` напрямую и один раз как SYSTEM через одноразовую задачу `CoreXWUBlock`; пауза обновлений до 2099.
3. `dism /StartComponentCleanup /ResetBase`, `reagentc /disable`, удаление `WinRE.wim`, очистка Temp/Download, `compact /compactos:always`.
4. `Strip.ps1 -Apply -Aggressive` (Defender-службы/политики/бинарники, базовые и агрессивные Appx без Store/Xbox Identity/TCUI/GamingServices/GameInput и т.д., гибернация off).
5. `tasks-off.cmd` — отключение фоновых задач.
6. **WinRust** через интерактивную сессию: CLI WinRust определяет пользователя по интерактивной оболочке (explorer/topbar/rust-explorer/rs-shell/WTS), а `CoreXPostSetup` в сессии 0 — поэтому создаётся одноразовая задача:
   `schtasks /create /tn CoreXShell /tr "cmd.exe /c C:\Windows\CoreX\winrust.cmd" /sc once /st 00:00 /ru corex /rp CoreX!123 /rl highest /it /f`, затем `/run`, ожидание `C:\Windows\CoreX\shell.done` до 300×5 с (25 мин), затем удаление задачи.
7. `winrust.cmd` (в интерактивной elevated-сессии corex, лог `C:\Windows\CoreX\shell-install.log`):
   - ждёт `theme.done`, гасит `StartMenuExperienceHost`/`SearchHost`;
   - копирует `style.txt`, `glass.txt`, `colors.txt`, `floating.txt`, `bar-opacity.txt`, `bar-size.txt`, `ui-font.txt`, `lang.txt` в `C:\ProgramData\WinRust`;
   - `InterVariable.ttf` → `C:\Program Files\topbar\` и `C:\Windows\Fonts\`, регистрация `"Inter Variable (TrueType)"`;
   - `shell\options.cmd` пишет `1` в `%APPDATA%\topbar-no-store.txt`;
   - `WinRust.exe install topbar rust-explorer rust-search rtaskmgr-win32 rust-settings rust-shortcuts debloat purge --yes --lang ru` (rc сохраняется; при ошибке `shell.done` всё равно пишется с кодом, а `winrust.cmd` логирует `install-failed`);
   - при успехе: `taskkill topbar`, повторное копирование конфигов/шрифта, `shortcuts.ps1` (ярлыки `Core X` в общем Start Menu + `%APPDATA%\topbar-start.txt`: Explorer=rust-explorer, cmd, PowerShell, Settings=rust-settings, Task Manager=rtaskmgr-win32, Brave, Notepad, Calculator, Control, Registry, Paint; старые Edge/Windows .lnk удаляются), `schtasks /run topbar`, пауза, `/run rs-overlay`, удаление legacy `HKCU\...\Run\CoreXBar`, kill `StartMenuExperienceHost`, `SearchHost`, `ShellAppRuntime`, `ShellExperienceHost`;
   - `shell.done` (содержит rc), затем `schtasks /delete /tn CoreXShell /f`, `exit /b rc`.
8. **Edge**: `C:\Program Files\purge\purge.exe --apply --edge` (выставляет `EdgeUpdateDev\AllowUninstall`, запускает `setup.exe --uninstall --system-level --force-uninstall`), затем `taskkill msedge`, пауза и fallback `rd /s /q` для `%ProgramFiles(x86)%\Microsoft\Edge`, `EdgeUpdate`, `EdgeCore` (EdgeWebView не трогается). Ярлыки Edge удаляются после Strip.
9. **Brave**: `BraveSetup.exe /silent /install`.
10. **Активация**: `MAS_AIO.cmd /Z-Windows /S` (TSforge, 90 дней).
11. `schtasks /delete /tn CoreXPostSetup /f`, `dism /Set-ReservedStorageState /State:Disabled`, очистка `SoftwareDistribution\Download` и `DataStore`, `end`.

## 6. Core X Shell (WinRust v0.8.8)

- Источник поведения — официальный репозиторий WinRust (в рабочем дереве `run\WinRust`, коммит `3d53ee5`); установочный exe — официальный v0.8.8 (`45120ae4:...`).
- Плагины и пути: `topbar` → `C:\Program Files\topbar\topbar.exe`; `rust-explorer` (rs-shell/rust-explorer.exe) → `C:\Program Files\rust-explorer\`; `rust-search` → `rs.exe`; `rtaskmgr-win32` → `rtaskmgr-win32.exe`; `rust-settings` → `C:\Program Files\rust-settings\rust-settings.exe`; `rust-shortcuts` → `C:\Program Files\rust-shortcuts\rust-shortcuts.exe`; `debloat`/`purge` → `C:\Program Files\debloat\`, `C:\Program Files\purge\`.
- WinRust создаёт задачи `topbar` (Logon, Highest, InteractiveToken), `reshell` (Logon, limited), `rs-overlay` (Logon, limited, `rs-shell.exe --overlay`), отключает `AutoRestartShell`, настраивает обработчик папок и `rs-overlay.lnk`.
- Конфиги читаются из `%ProgramData%\WinRust\` (список поддерживаемых файлов в `common/src/style.rs`: `style.txt`, `colors.txt`, `side.txt`, `autohide.txt`, `bar-size.txt`, `icon-size.txt`, `bar-opacity.txt`, `align-left.txt`, `start-left.txt`, `floating.txt`, `themes.txt`, `lang.txt`, `glass.txt`, `dock-apps.txt`, `oxid-welcome.txt`, `icons.txt`, `windows-looks.txt`, `tray-all.txt`, `alttab-monitor.txt`, `ui-font.txt`); `topbar-start.txt` — из `%APPDATA%\WinRust`; `shortcuts.txt` — из `%APPDATA%` или `%ProgramData%`.
- `rust-explorer` ставится после `topbar`; `debloat --apply` и `purge --apply` выполняются в процессе установки WinRust; Edge удаляется отдельно (`--edge`) в postsetup.
- Legacy `CoreXBar.exe` остаётся в payload для совместимости, но не автозапускается; `HKCU\...\Run\CoreXBar` удаляется.

## 7. Оптимизация, безопасность, службы

- `system/services/Strip.ps1`: отключает Defender-службы (`WinDefend`, `WdNisSvc`, `Sense`, `SecurityHealthService`, `wscsvc`, `WdFilter`, `WdNisDrv`), пишет политики Defender, удаляет базовые/агрессивные Appx (включая `XboxGamingOverlay`, `SpeechToTextOverlay`, Teams, Cortana, WordPad, WMP legacy и др.), удаляет exe WinDefend, отключает гибернацию; сохраняет Store, GamingServices, GameInput, Xbox Identity/TCUI, DirectX, VC++/.NET/WebView2/EdgeWebView, Brave.
- `system/services/policy.json`: отключение `edgeupdate`, `edgeupdatem`, `MicrosoftEdgeElevationService`, `WSearch`, `wuauserv`, `UsoSvc`, `WaaSMedicSvc`, `SysMain`, `Spooler`, `PrintNotify`, `DiagTrack` и др.
- `Optimize.ps1`: визуальные эффекты/прозрачность, GameDVR, телеметрия, фоновые приложения, автозапуск лишних задач; `Pagefile.ps1`: фиксированный размер; `wublock.cmd`: службы WU disabled + задачи UpdateOrchestrator; `tasks-off.cmd`: отключение фоновых задач.
- Активация: MAS AIO (`/Z-Windows /S`) → TSforge на 90 дней (проверяется `slmgr /xpr`, `slmgr /dlv`).
- VM-данные: `answer-full.xml` создаёт `corex / CoreX!123` — только для одноразовой тестовой VM.

## 8. Rust-платформа и прочие компоненты

- Workspace (`Cargo.toml`): `kernel_interfaces` (контракты, 19 capabilities), `kernel/nt_backend` (Win32+PDH: CPU, память, диски, службы, сеть, GPU/storage/DPC/ISR), `platform/system` (HTTP API, диагностика, IPC, менеджер служб), `performance/engine` (`cx-perf`), `performance/bench` (`cx-bench`).
- `platform/system`: `api_server.rs`, `config.rs`, `diagnostics.rs`, `ipc.rs`, `service_manager.rs`, `main.rs`.
- PowerShell-модули: `system/modules/ModuleManager.psm1` + manifest'ы (audio, cortana, defender, directx, drivers, firewall, game-input, gaming-services, hal, handwriting-ocr, ie-legacy, mixed-reality, msix-core, netfx, networking, nt-kernel, powershell2, store, teams, win32, windows-installer, windows-update, wmp-legacy, wordpad, xbox), `system/services/Services.psm1`, `system/packages/Packages.psm1`, `settings/Control.ps1`, `gaming/Games.psm1`, `security/Status.psm1`, `diagnostics/Measure-Session.ps1`.
- Арт: `scripts/make-corex-art.py` генерирует `shell/desktop/summit.jpg` и `glass.jpg`; `shell/corex-bar/main.cpp` — legacy Core X Bar.

## 9. Сборка ISO и VM-проверка

### Ручная сборка C56

1. `run\source07` — распакованный LTSC 2024 Eval x64 ISO.
2. `run\shellpayload-c56`: `installer\vm\shell\*` + официальные `WinRust.exe`, `BraveSetup.exe`, `MAS_AIO.cmd`.
3. `image_builder\pe.ps1` (PS7) собирает `cx-setup.exe`, кладёт его в `boot.wim` index 2 (требуется ≥3 ГБ на D:; `TEMP`/`TMP` должны быть доступны для `link.exe`).
4. Staging-дерево: hardlink-копия `run\source07` (969 файлов), замена `sources\boot.wim` на собранный.
5. `deployment\Stage.ps1 -Bin run\bincheck -Destination <media>\sources\$OEM$\$$\CoreX -Profile minimal -ShellDir run\shellpayload-c56`.
6. `tools\oscdimg\oscdimg.exe -m -o -h -u2 -udfver102 -lCOREX_C56 -bootdata:"2#p0,e,b<media>\boot\etfsboot.com#pEF,e,b<media>\efi\microsoft\boot\efisys_noprompt.bin" <media> run\CoreX-11-0_56-c\image.iso`.
7. Проверка: `7z l` (payload, configs, `WinRust.exe`, `boot.wim`), SHA-256, запуск в QEMU.

### QEMU

- `scripts\vm-launch.ps1`: `-machine q35 -accel tcg,thread=multi -cpu max -smp 4 -m 6144`, EDK2 firmware (`tools\qemu\share\edk2-x86_64-code.fd`), диск `if=ide` qcow2, опциональный `-Iso` (CD-ROM + `-boot d`), GTK-окно, HMP `127.0.0.1:4449`, QMP `127.0.0.1:4450`. WHPX на этом хосте падает (`Failed to set register 00002095, hr=c0350005`) — только TCG.
- Ввод: `run\vm-key.py --port 4449 '@sendkey meta_l-r'`, `run\vm-type.py`, `run\vm-click.py` (1280×800, QMP).
- Скриншоты: `scripts\vm-screenshot.ps1 -Name <имя> -Dir <каталог> -MonitorPort 4449`.
- Отчёты: `scripts\vm-report-server.ps1 -Port 18080 -ReportDir <reports>` — `GET /collect.ps1`, `POST /report?phase=NAME`, `GET /ping`; в госте `powershell -NoProfile -Command "iex((iwr('http://10.0.2.2:18080/collect.ps1')).Content)"` даёт `boot.json` (30 с) и `idle10m.json` (600 с).
- Диагностика: python `http.server` на 18081 в `run\WinRust-dl`; `diag.ps1` копируется в `diag.txt` (иначе отдаётся octet-stream), в госте `iex((iwr('http://10.0.2.2:18081/diag.txt')).Content)` → `POST /report?phase=diag`.
- Серверы на хосте нужно запускать фоновыми процессами, переживающими завершение команды; `Start-Process`/`schtasks` серверы умирают вместе с шеллом.

## 10. Известные ограничения и дальнейшие шаги

- C56: на момент составления документа установка в VM проверяется; в C55 `postsetup` прерывался на `poststrip` из-за принудительного выключения VM. Результаты C56 фиксируются отдельно в `docs/measurements/`.
- Новый установщик v2 (C57): выбор редакции WIM, схемы разделов/размеров, драйверы (`drvload` для WinPE и DISM offline-инъекция), ключ продукта; полный отказ от `Unattend.xml`/OOBE — оффлайн-создание пользователя, локали, автологона, темы и задач силами `cx-setup` (служба первого запуска / оффлайн-хайвы), чтобы Windows стартовала сразу в рабочий стол без мастера OOBE.
- Некоторые legacy-файлы (`CoreXBar.exe`, `cx-init.exe`, `cx-desktop.exe`) остаются в payload, но не запускаются; их можно исключить из Stage.ps1 после подтверждения C56.
- Edge removal — best effort: `--edge` может отказать на защищённых компонентах, fallback удаляет каталоги; EdgeWebView сохраняется намеренно.
- В репозиторий не коммитятся `run/`, `build/`, ISO, `tools/qemu/` и виртуальные диски; для сборки нужны локальные исходники ISO и официальные exe.

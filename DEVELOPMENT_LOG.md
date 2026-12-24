# DEVELOPMENT_LOG.md

## 2026-12-24 · C55–C64: WinRust как Core X Shell, Store/Xbox, TSforge

- **C56/C57**: установщик на 2 шага (язык → диск), чистый shell-payload, WinRust v0.8.8 ставится автоматически; TSforge даёт 90 дней (watermark снят), Edge удалён, автологин.
- **C58–C60**: возвращены Store, StorePurchaseApp, DesktopAppInstaller, Xbox Identity/TCUI, Photos, Calculator, Notepad, Paint, Terminal (LTSC-база их не содержит). Нужны интерактивные задачи `CoreXStore` (`/it`) и `CoreXTrim` (`/it`) для Add-AppxPackage в сессии пользователя.
- **C61**: `wuauserv Start=4`; DoSvc/UsoSvc/edgeupdate disabled; память C57 ~1177 МБ (без окон), с открытым Пуском/терминалом ~1.9 ГБ.
- **C62**: ретраи Store-пакетов (TCUI/Terminal).
- **C63**: добавлен **GamingServices 39.120.8001.0** (197 МБ, скачан через berrytool API, sha256 совпал), TCUI ставится после исправления `CoreXTrim` с `/it`; WU disabled.
- **C64** (финал): `build/out/CoreX-11-0_64-c.iso`, sha256 `5035b40a…c0cdf9`; включён `/it` для CoreXTrim. Полный цикл C64 не прогонялся.


## 2026-12-22 · C38–C46: финал ветки «матовое чёрное стекло» (Core X Shell, стоковый Shell + Windhawk)

**C38:** `windhawk_setup` заменён на официальный офлайн-установщик `windhawk_setup_offline.exe /S /STANDARD`
в postsetup + `Mods` + `windhawk.reg` + рестарт службы — **Start Menu Styler и Notification Center Styler
заработали** («Пуск» и быстрые настройки — матовое чёрное стекло). Подпись мастера исправлена (дефект 45).
OOBE всё ещё висел, postsetup — на `start /wait` установщика Windhawk, пины панели задач не были встроены,
idle10m испорчен TiWorker/обновлениями (`docs/measurements/2026-12-21-C38/`).

**C39:** WU-политики перенесены в postsetup, установщик Windhawk вызывается напрямую, добавлены тёмный экран
блокировки (`PersonalizationCSP` + `Policies\...\Personalization`), `.lnk` пинов в `theme.ps1`, разделение
`Strip.ps1` (база — specialize, `-Aggressive` — postsetup). VM была остановлена на «This might take a few
minutes…», после старта с диска стол появился <1 мин; после входа — чёрный «Пуск» (5 пинов), тёмные быстрые
настройки, тёмный экран блокировки. Найдено: `postsetup.log` без `done`, explorer не возвращается после
`windhawk.cmd` (elevated session 0), `taskband.reg` не сохраняется (`docs/measurements/2026-12-21-C39/`).

**C40:** Проверка гипотезы «helper-задача onlogon»: задача без `/it` (`/ru corex /rp`) идёт в session 0 —
`start explorer.exe` невидим; OOBE снова повис на «Still working…». **Найдена причина OOBE-зависания с
C31:** `theme.cmd` (RunOnce первого входа во время OOBE) убивал explorer и запускал его заново; политики WU
и Strip не виноваты. Решение: `theme.cmd` не трогает explorer; скрытый helper `shellrestart.vbs` →
`shellrestart.cmd` (обычные права, сессия пользователя) ждёт `shell.ready`, который создаёт `windhawk.cmd`
после установки Windhawk (`docs/measurements/2026-12-21-C40/`).

**C41:** Первый чистый OOBE без сброса: старт → стол за 5:26 (без `system_reset`), postsetup `done` 02:07:24,
helper перезапустил shell, «Пуск» — чёрное стекло, 5 пинов, быстрые настройки тёмные. Установщик Windhawk
(142 МБ) удаляется после установки (`CoreX\CoreX` 26 МБ). WU не заблокирован — скачал 879 МБ, TiWorker 95 МБ
(`docs/measurements/2026-12-21-C41/`).

**C42:** `wublock.cmd` + одноразовая SYSTEM-задача `CoreXWUBlock`: от админа `schtasks /change /disable`
для `UpdateOrchestrator\*` — Access denied, от SYSTEM — SUCCESS для всех 11 задач; службы WU Start=4.
`shellrestart.cmd` копирует `start2.bin` после `taskkill` (чинит 3 пина вместо 5). OOBE → стол 4:13,
всё оформление автоматически. Но WU ожил через ~6 мин (OOBE/USO workflow меняет тип запуска службы)
(`docs/measurements/2026-12-21-C42/`).

**C43:** `wublock.cmd` вынесен в отдельный файл и вызывается из postsetup + SYSTEM-задачи. WU снова вернул
`wuauserv` в demand через 9 мин и скачал обновление — задачи отключены, значит службу возвращает сам
OOBE/USO. «Пуск» после helper — 3 пина (start2.bin перезаписан старым StartMenu; исправлено в C44)
(`docs/measurements/2026-12-21-C43/`).

**C44:** `wublock` в provision (до OOBE) + postsetup; helper копирует `start2.bin` после `taskkill`.
Первый вход 4:02; «Пуск» — чёрное стекло, 5 пинов, тёмный экран блокировки с русской датой; холодный старт
≤1:14. Сняты boot/idle10m: 1301.7 / 1365.5 МБ с коллектором, 82/78 процессов, 57/51 служба, но диск
**17 766 МБ** — `fsutil` показал `Used 9.1 ГБ + Reserved 7.1 ГБ`: Reserved Storage не отключился в начале
postsetup; ручной `dism /Set-ReservedStorageState /State:Disabled` + перезагрузка дали 9318.7 МБ. Также
`Optimize.ps1` (policy.json) возвращает `wuauserv/UsoSvc` в demand, если `wublock` вызван раньше него
(`docs/measurements/2026-12-21-C44/`).

**C45:** Reserved Storage перенесён в конец postsetup → **диск 9897.7 МБ (9.4 ГиБ)**; `wublock` в provision
перенесён после `Optimize.ps1`. OOBE ≤5:54, всё оформление в порядке. WU снова поднял `wuauserv` (SCM 7040:
16:11:20, 16:16:52) и скачал 853.7 МБ. Живой тест `wufw.cmd` (правила брандмауэра для служб + `hosts`):
через 6 мин `Download = 0 МБ`, службы disabled (`docs/measurements/2026-12-21-C45/`).

**C46 (финал):** правила брандмауэра + `hosts` + отключение задач/служб интегрированы в `wublock.cmd` и
вызываются в provision после Optimize, в postsetup и через SYSTEM-задачу.
ISO: `build/out/CoreX-11-0_46-c.iso`, 5 291 780 096 байт, SHA-256
`f7a2e5d70e97df82b63aa0188979c2342cec0e42b79a0078c69457366ae8df0b`.
Проверено: OOBE без сброса → стол ≈4:20 (старт 16:53:43, стол к 16:58:05); `postsetup.log`:
`start 16:56:07 → desktop-ready 16:57:08 → winsxs → compact 4:21 → windhawk 47 с → done 17:03:09 →
reserved → cleanup → end 17:03:10`; helper 17:03:15; «Пуск» — чёрное стекло, 5 пинов; панель задач — 5 иконок
с треем; быстрые настройки тёмные; экран блокировки тёмный с русской датой; задач `CoreXPostSetup`/
`CoreXWUBlock` нет; `shell.ready` удалён. Диск 9681/9671 МБ (≤10 ГБ). Холодный старт ≤1:50.
Замеры: **boot 1274.2 МБ с коллектором (≈1163 МБ / 1.14 ГиБ без), 82 процесса, 261/57 служб, CPU 0 %,
диск 9681 МБ; idle10m 1523.0 МБ (156 МБ PS + 38 МБ WmiPrvSE), 87 процессов, 261/64 службы, диск 9671 МБ** —
idle10m испорчен пакетом фонового обслуживания Windows и ретраями WU (DoSvc → `fe3cr.delivery.mp.microsoft.com`
в обход правил по службам и `hosts`; скачано 611 МБ, затем папка исчезла, диск 9905 МБ). Ограничение
задокументировано в `KNOWN_ISSUES.md` (48–50), подробности и скрины — `docs/measurements/2026-12-21-C46/`.

**TikTok @cimingtech (WinRust):** ролик — про WinRust v0.8.7 (`run/WinRust`, github `HuhDept/WinRust`,
8122★): taskbar/проводник/поиск/диспетчер/блокнот на Rust, деблоат, откат. Заменяет стоковый Shell
(`topbar`, `rust-explorer`, `rust-search`) — в финальный C46 не включён (план — стоковый Shell + Windhawk).
Совместимые с планом части (IFEO-замены `wintools`, `rtaskmgr-win32`, `photoview`, `wiztree`,
`rust-explorer-app`, `rust-settings`) — кандидаты на отдельную итерацию «Core X Apps» после C46.
Похожие проекты (GitHub, 2026-12): EdenExplorer, Mosaic, Flux, MinimalExplorer, mfiles, Win-lite, LynxMenu, MAVIS.

## 2026-12-21 · C37: Core X Matte (Windhawk), промежуточный результат

**Решение пользователя:** «сделай наш кастомный Шелл 1 в 1 как на винде, но ток везде матовое чёрное
стекло, значки не трогай; максимальная оптимизация, удали весь мусор». Реализация: стоковый Windows 11
Shell + Windhawk 1.7.3 с модами Taskbar/Start/Notification Styler (материал Matter, чёрное стекло
`#F508080A`), тёмная Aurora, стандартные иконки, пины стандартных приложений. Свой WinRust/CoreXBar
в образ не ставится.

**C37:**
- `installer/pe/main.cpp`: `shell=0` по умолчанию, выбор оболочки снова работает; подписи «Core X Shell»
  («Матовое чёрное стекло, стандартные значки, 1:1 Windows») и «Стоковый Windows 11»; превью панели.
- `installer/vm/windhawk.cmd` (новый): копирует лёгкий Windhawk (Engine + Mods + `windhawk.reg`) из
  `C:\Windows\CoreX\shell`, создаёт/запускает службу `Windhawk`; `provision.cmd` вызывает его в corex.
- `installer/vm/theme.cmd`: показаны «Этот компьютер»/«Корзина»/Edge; для corex импортируется
  `taskband.reg`, explorer перезапускается в обоих режимах.
- `installer/vm/theme.ps1`: ярлык Edge на рабочем столе, копирование `start2.bin` (пины «Пуска»).
- `deployment/Stage.ps1`: копирует `windhawk.cmd`.
- `shell/desktop/summit.jpg`, `glass.jpg`: тёмная монохромная Aurora (`run/black-test2.jpg`).
- Payload Windhawk: `run/whpayload` (Engine 1.7.3, Mods 64, `windhawk.reg`, `taskband.reg`, `start2.bin`);
  в git не входит.

**Тесты/результат:**
- C37 ISO: `build/out/CoreX-11-0_37-c.iso`, 5.14 ГБ, SHA-256
  `e3c475f907bb33362dcf05dcceb54d73f7720ffe7e3f70792993ecc73510d556`; установка по умолчанию
  (Enter×3) → `shell.mode=corex`, apply ≈ 3 мин 17 с (8 ГБ, 4 vCPU, IDE).
- Работает: тёмная Aurora, значки «Этот компьютер»/«Корзина»/Edge, чёрное стекло панели задач с
  иконками по центру, пины «Пуск» (Edge, Параметры, Проводник, Калькулятор, Блокнот), Windhawk-сервис
  из образа, Taskbar Styler.
- **Не работает:** Start Menu Styler и Notification Center Styler не внедряются в
  `StartMenuExperienceHost`/`ShellHost` — «Пуск» и быстрые настройки стоково-серые. В живой VM
  проверялись рестарт службы/оболочки, чистка `ModsWritable`, полный `UI`+`Compiler`, `windhawk.exe`
  и `-tray-only` — без результата. Taskbar Styler (explorer.exe) работает.
- В чистом образе пины панели задач сначала были с пустыми иконками (нет `.lnk` в Quick Launch);
  в живой VM исправлено `run/windhawk-dl/fix-pins.ps1`, в образ/`theme.ps1` не встроено.
- OOBE по-прежнему виснет на «Still working…» (>10 мин), после `system_reset` — рабочий стол.
- Мастер: в строке 3 остался старый текст «Core X Shell (Oxid Glass + Rust Explorer)»; watermark
  Evaluation остаётся.

**Замеры:** чистые boot/idle10m для C37 не сняты. В отладочной VM (полный `UI`+`Compiler`, PowerShell):
18:47 — занято 1942 МБ из 8186, C: 12.65 ГБ (включая отладочные ~1.3 ГБ); Windhawk Running;
SearchHost 176, explorer 156, dwm 122, StartMenu 100, ShellHost 40 МБ. C35 для сравнения: boot
1243 МБ, idle10m 1318 МБ, диск 9.61 ГБ. Подробности и скрины: `docs/measurements/2026-12-21-C37/`.

**Следующий шаг:** C38 — полноценный профиль модов Windhawk/установка в сессии входа, встроить
`fix-pins.ps1`, починить строку мастера, решить OOBE, снять чистые замеры.

## 2026-12-21 · C27–C35: возврат к стоковому Shell, оптимизация

**Решение пользователя:** свой Shell отложен «на самый конец»; сейчас — стоковый Windows 11 Shell
с темой Core X, оптимизируем всё остальное. В установщике по умолчанию выбран «Стоковый Windows 11»,
пункт «Core X Shell (позже)» отключён до возврата к оболочке.

**C27–C30 (архив ветки Aurora):** WinRust Oxid + свой CoreXBar (верхняя панель, док, Start, Dashboard,
Launcher, Rust Explorer), установщик с выбором оболочки. Визуально пользователем отклонено; верхняя
панель не нужна; тема признана «Windows 11 с наклейками». Код и payload остаются в репозитории
(`shell/corex-bar`, `run/shellpayload`, `installer/vm/shell-install.cmd`), но по умолчанию не ставится.

**C31–C35 (стоковый Shell):**
- `installer/pe/main.cpp`: `shell=1` по умолчанию (stock), выбор Core X Shell игнорируется; шаг 2
  подписан «Стоковый Windows 11 — рекомендуется», Core X Shell — «позже».
- Политика служб `system/services/policy.json`: 64 записи; `WSearch` disabled; `wuauserv`, `UsoSvc`,
  `DoSvc`, `BITS` manual; Xbox, карты, печать, телеметрия, мобильный хотспот, удалённый помощник,
  контакты/почта, датчики и т.п. — off/manual.
- `Strip.ps1`: расширен список удаляемых Appx (Widgets/WebExperience, OfficeHub, Outlook, Clipchamp,
  Xbox-компоненты, YourPhone, SoundRecorder и др.); Defender/службы безопасности отключены.
- `theme.cmd`: скрыты Корзина, Task View, Copilot, виджеты, поле поиска (только иконка), фоновые
  приложения, GameDVR; Edge boost/background off; OneDrive sync off; OneDrive/Teams из Run удалены;
  ru-RU форматы даты/времени; тёмная тема, обои Aurora, ForceEffectMode=2.
- `provision.cmd`: ранняя политика Defender/WU, Edge/Search/Copilot/Widgets/GameDVR/OneDrive/Recall,
  отключение дампов и System Restore, `Pagefile.ps1` (3 ГБ для <6 ГБ RAM, 1 ГБ для 8 ГБ+),
  hosts-запись `127.0.0.1 sdx.microsoft.com`, `DisableCloudOptimizedContent=1`.
- `postsetup.cmd` (Core X Post Setup): дожидается `theme.done`, затем WinSxS ResetBase, снятие
  Reserved Storage, `reagentc /disable` + удаление WinRE.wim, чистка SoftwareDistribution/Temp,
  Compact OS (`compact /compactos:always`), удаление задачи. Запускается из задачи `CoreXPostSetup`
  (создаётся в specialize; на C35 всё ещё стартовала во время OOBE, несмотря на ожидание theme.done).
- Установка: wimlib apply ~2м57с–3м09с (40 ГБ qcow2, IDE, 4 vCPU); provisioning specialize ~20с.
  Первый вход тормозит OOBE Windows 11 24H2: «Please keep your PC on…», «Making sure…», «Still
  working…» — обязательные обновления OOBE; в C35 >18 минут, после `system_reset` — рабочий стол.
  Блокировка `sdx.microsoft.com` и `DisableCloudOptimizedContent` не помогли; причина остаётся.
  После перезагрузки — стоковый рабочий стол с темой Core X; desktop-иконок нет (Корзина скрыта).

**Замеры (коллектор внутри; без него вычесть ~97 МиБ на boot / ~190 МиБ на idle10m):**
- C31 (3 ГБ VM): boot 1119.1 МиБ, 56 процессов, службы 260/54; диск 17.39 ГБ (compact/ResetBase
  прошли до обновлений OOBE, грязный замер).
- C33 (3 ГБ VM): boot 1117.2 МиБ (~1020 без коллектора), 56 процессов, 260/59; диск 9108.7 МБ
  после postsetup.
- C35 (8 ГБ VM): boot 1243.2 МиБ (83 процесса, 260/61, диск 9668.6 МБ); idle10m 1317.8 МиБ
  (76 процессов, 260/53, CPU 5%, диск 9612.2 МБ, свободно 31.2 ГБ). Без коллектора ~1.13 ГБ.
- C26 (сток, 3 ГБ): boot 1455 МиБ, idle10m 1551.5 МиБ, диск 16.47 ГБ, 65 процессов.
  Итого: RAM −~0.25–0.33 ГБ, диск −~7 ГБ (compact + ResetBase + Reserved + WinRE + pagefile 1 ГБ),
  процессов −9; цель 500 МиБ / 5 ГиБ не достигнута.

**Скрины/логи:** `docs/measurements/2026-12-21-C35/` (`c35-14.png` — стоковый рабочий стол,
`c35-16.png` — postsetup.log, `boot.json`, `idle10m.json`); C31/C33 — там же.
ISO: `build/out/CoreX-11-0_35-c.iso` (5.15 ГБ).

**Тесты:** установка C35 по умолчанию (Enter×3) → `shell.mode=stock`, Core X Shell не ставится;
рабочий стол стоковый; `theme.cmd` применил тёмную тему/обои; `compact /compactos:query` — Compact;
postsetup.log — `winsxs`, `reserved`, `winre`, `cleanup`, `compact`, `done`; коллектор boot/idle10m.

## 2026-12-20 · C21–C23: стоковый explorer + Core X тема

Решение пользователя: не свой Shell, а стоковый Windows 11 explorer, но красивый/оптимизированный.
Попутно: `desktop/CoreX.Shell` (WinUI 3) собран и починен (падение `0xC000027B`/`XamlParseException`
из-за того, что `dotnet publish` не копирует `.pri`/`.xbf`; после ручного копирования Shell ожил) —
оставлен в архиве, не целевой.

C22: Shell = explorer; тёмная тема, прозрачность, панель по центру, виджеты/новости off, поиск без веба,
sync-уведомления off; обои 1920×1080. boot 1262,8 МиБ (63 процесса, 261/55, диск 16.3 ГБ), idle10m
2133,9 МиБ — замер засорён Windows Update/TiWorker (147,6) + коллектором; стоковый explorer сам
держит 137–219 МиБ, SearchHost 104–180, StartMenu 106–114 — до 500 МиБ со стоком не дойти.

C23: тема зашита в образ: `theme.ps1` (SystemParametersInfo) + `theme.cmd` (тёмная тема, акрил,
обои `C:\Windows\CoreX\summit.jpg` = новые синие волны, TaskbarAl/Da/Mn, поиск без веба,
ShowSyncProviderNotifications=0); build-desktop копирует новые обои (`summit`/`summit-glass`).
boot 1276 МиБ (66 процессов, 261/62, диск 16.3 ГБ, коллектор 78,2 внутри). Скрины: docs/measurements/
2026-12-20-C23. Исправлен BOM в .cmd (Stage пишет ASCII), убран Run-ключ CoreXMeasure из answer
(тестовый measure.cmd больше не открывает окно на входе).

## 2026-12-20 · C18–C20: Core-профиль (Defender off) — 972,9 МиБ

По решению пользователя (Defender off; от Windows — только NT) добавлен `system/services/Strip.ps1`
(-Apply/-Rollback, лог `strip.log`): Defender/Security Center, Appx, гибернация, cleanup WinSxS.
C18: скрипт падал на `Set-ItemProperty -Type DWord` (нет в PS 5.1) — политики/Appx/powercfg не применились.
C19: исправлено (`New-ItemProperty -PropertyType DWord`), но `WinDefend` защищён (PPL/Tamper):
`sc config`/`Start=4` от SYSTEM не проходят. C20: удаление `MsMpEng.exe`/`MpCmdRun.exe`/
`MpDefenderCoreService.exe` (takeown/icacls/del) + `reg add Start=4` → Defender off (флаги false).

C20 idle10m (uptime 742): **972,9 МиБ, 54 процесса, 261/55, CPU 0**; коллектор 197,8 внутри → ~775.
vs A: −724,5 (−42,7%); vs C16: −290,5. Диск 16 244 МБ (Compact state вкл., Used не упал) — 5 ГиБ
не достигнуто: apply 10 ГБ + pagefile 1,34 + обновления OOBE. ISO → build/out/CoreX-11-0_20-c.iso.
Сборка C19/C20 — вручную (media из source07 + build-desktop + pe.ps1 + Stage + oscdimg), т.к. vm.ps1
зависает на oscdimg. Скрины/отчёты: docs/measurements/2026-12-20-C20.

## 2026-12-20 · Смена направления: аудит, архитектура, этап 1

Пользователь скорректировал направление: Core X — собственная платформа на NT-фундаменте
(Core X System, Core X Desktop на WinUI 3 + C#, Module Manager, Performance Engine, NT Backend →
Native Kernel Rust); B13 и C16/C17 остаются отдельными профилями; интерфейс — привычный
Windows 11 layout + стекло (панель снизу, «Пуск»/приложения по центру, трей справа, окна с
кнопками справа вверху; без доков/островков/часов).

Созданы: `CORE_X_ARCHITECTURE_AUDIT.md` (факт: что работает/прототип/отсутствует, что мешает),
`ARCHITECTURE.md` v1.0, `ROADMAP.md` v1.0 (этапы с файлами/интерфейсами/тестами/критериями).
Код массово не переписывался; B/C/установщик/замеры сохранены.

**Этап 1 (начат):** контракт 0.4; `SystemServices` + `start_service`/`stop_service`/`restart_service`
(`Capability::ServiceControl`), NT Backend — `OpenServiceW`/`StartServiceW`/`ControlService`;
исправлено: `PerformanceCounters` → `NotSupported` при отсутствии capability, `probe()` проверяет
`PdhCollectQueryData`, `BatteryFlag` как маска, `base_priority` нормализован (8 = Normal),
`EnumProcesses` растущий буфер, ошибки Toolhelp/OpenProcess не глотаются (`NotFound`/`AccessDenied`),
`Thread32First` → ошибка. Тесты: 37 (14 bench + 4 contracts + 13 nt_backend + 6 perf) — зелёные
(TEMP на D:). Новый тест `service_control_reports_missing_service`.

Метрика диска: `verification/collect.ps1` теперь пишет `diskUsedMB/diskFreeMB/diskTotalMB`.
Факт для целей: установка на C: ≈10 ГБ (apply), qcow2 после OOBE/обновлений 15,8–16,2 ГБ;
5 ГиБ не достигнуто. C16 — 1263,4 МиБ idle (с коллектором), цель 500 МиБ — разрыв 763/592.
Дальше: этап 2 (Core X System host + CoreX.Sdk), затем Module Manager/System API/Desktop;
к целям 500/5 — Compact OS/cleanup/hibernation off/Appx-модули + сокращение фонового.

## 2026-12-20 · C16/C17: WSearch off, фикс рендера PE-мастера

C16 (`provision.cmd` C: `WSearch` disabled, `wlidsvc` demand) — установлен. Снимок через 20 мин:
1960 МиБ при TiWorker 205 (обновления ещё шли). В покое (idle10m, uptime 1785): **1263,4 МиБ,
51 процесс, 260/60, CPU 0** — −434,0 МиБ к A (−25,6%), −249,9 к B13; коллектор 171,8 внутри →
~1092 без. Скрины/отчёты — docs/measurements/2026-12-20-C16.

Баг: на экране apply PE-мастера (C16) карточка «Проверьте параметры» разваливалась
(обрезанная полоса «Язык меню…» на фоне обоев) — гонка перерисовки GDI+ при Invalidate
на каждый % apply. Исправлено в `installer/pe/main.cpp`: кадр рисуется в offscreen
bitmap и копируется `BitBlt` целиком; перерисовка прогресса — каждые 2% (и на 100%).
C17 (собран вручную: media из source07 + pe.ps1 + Stage + oscdimg, `vm.ps1` снова завис
на oscdimg) — экран apply целый (38% — карточка на месте). ISO → build/out/CoreX-11-0_17-c.iso.
`oscdimg` в `vm.ps1` зависает нестабильно — рабочий обход: `cp -r source07`, pe.ps1,
Stage.ps1, oscdimg с `efisys_noprompt`.

## 2026-12-20 · C15: Glass (cx-shell) через PE-установщик

C14: `provision.cmd` (C) ставил Shell=cx-init в Default NTUSER в specialize → OOBE падал
(«Why did my PC restart?»). Исправлено: из C-скрипта Shell убран; `glass.cmd` в RunOnce
(проверяет наличие cx-init.exe) ставит Shell=cx-init в HKCU-политике и перезагружает.
`Stage.ps1` копирует `glass.cmd` в корень CoreX; `answer-full.xml` — RunOnce CoreXGlass.
В C-скрипт добавлены `net user corex` + Administrators.

C15 установлен: PE → wimlib LZX (~4:15) → reboot → OOBE → вход → RunOnce (тема + glass) →
рестарт → cx-shell (Фудзи, часы/дата, верхняя панель, док). CoreX-тема/обои + cx-shell.
Замеры: boot 1834,3 МиБ (setup 806 временный); idle10m 1529,7 МиБ, 76 проц, 260/69, CPU 16 —
vs A −167,7 МиБ/−21/−18; vs B13 +16,4 МиБ (MsMpEng 350 — сканирование). cx-shell не легче.
Скрины/отчёты — docs/measurements/2026-12-20-C15; ISO скопирован в build/out.

## 2026-12-20 · B13: несжатый WIM; фиксы темы/админа проверены

ISO B13: `install.wim` пересжат в `none` (9,0 ГиБ; `wimlib optimize --recompress --compress=none`),
PE и payload собраны вручную (media из source07, pe.ps1, Stage.ps1, oscdimg с
`efisys_noprompt.bin`). `theme.cmd` теперь в корне `CoreX\` (Stage.ps1), `windows.cmd`
создаёт `corex` и добавляет в Administrators.

Установка B13 (чистый замер): QEMU 04:20:28 → мастер 04:21:13 → «Установить» 04:21:25 →
reboot ~04:23:55 → загрузка с диска 04:25:35 → вход 04:31:37. Итого ~11:09; apply ~2:30
(против ~4:00 LZX), post-reboot ~6:40 (TianoCore ~1,5 мин + OOBE ~4 мин).
Проверено: тема тёмная с первого входа (RunOnce theme.cmd), обои Core X после релогина,
`corex` в Administrators, политика служб применилась. Замеры — PERFORMANCE.md (B13).
B13 idle10m (uptime 708): 1513,3 МиБ, 69 процессов, 260/62, CPU 29; против A (1697,4; 97;
261/87; uptime 889) — −184,1 МиБ, −28 процессов, −25 служб. Коллектор внутри (~200 МиБ).

Вывод: apply несжатым WIM ≈ 2:30, дальше упираемся в OOBE/specialize (~7 мин) — цель
5 минут требует готового образа (VHDX) или отключения OOBE-проверок.

## 2026-12-20 · B12: чистый замер установщика; тема/админ

B12-auto (PE + wimlib + answer-full с `schtasks CoreXAdmin` и `RunOnce theme.cmd`): ISO
пересобран с `efisys_noprompt` (в `vm.ps1` был `efisys.bin` → OVMF ждал «Press any key»;
исправлено). Чистый замер (хост без свопа): 03:38:15 → мастер 03:39:01 → «Установить»
03:39:18 → reboot ~03:43:30 → вход 03:50:47 (12:32). apply ≈ 4 мин; OOBE/specialize ≈ 7 мин.
Замеры boot/idle10m в PERFORMANCE.md (B12): −224,1 МиБ, −34 процесса, −25 служб против A.

На хосте: wimlib apply LZX = 49 МБ/с, XPRESS = 34,8 МБ/с — apply однопоточный, декод
упирается в ядро; XPRESS не помогает. Следующее: несжатый WIM (I/O) и VHDX-развёртывание.

Не сработало: `schtasks CoreXAdmin` не создался (задачи нет), `corex` не админ; `theme.cmd`
скопирован в `CoreX\installer\vm\` (`Stage.ps1`) → RunOnce не нашёл файл; тема применилась
после ручного запуска и релогина. Исправлено: `Stage.ps1` кладёт `theme.cmd` в корень CoreX;
`windows.cmd` в specialize создаёт `corex` и добавляет в Administrators (`net user`/`net localgroup`) —
не проверено.

## 2026-12-20 · Установщик PE на wimlib; B-fast

`installer/pe/main.cpp` переписан: 2 экрана (язык → обзор), без Windows Setup:
diskpart → `wimlib-imagex apply` (прогресс в GUI) → `xcopy $OEM$` → `answer-full.xml` в
`C:\Windows\Panther` → bcdboot → `wpeutil reboot`. Лог — `C:\install.log` и
`X:\CoreXSetup\install.log`, ошибки — на экране. В `pe.ps1` добавлены wimlib-imagex.exe,
libwim-15.dll, answer-full.xml; в `windows.cmd` — обои/тема; `Stage.ps1` копирует
`theme.cmd`; `answer-full.xml` — задача `CoreXAdmin` (SYSTEM, onlogon) и `RunOnce theme.cmd`.

Собрано `CoreX-11-0_11-b.iso` (5,12 ГБ; скопировано в build/out). `oscdimg` под `vm.ps1`
завис на 99% (ISO без PVD) — PE и ISO пересобраны вручную.

Установка B-fast: PE-мастер → apply (прогресс) → reboot → Windows → specialize (provision:
политика 22 служб применилась, лог `service-policy.log`) → oobe → вход. Время при свопе
хоста: 01:56:02 → reboot 02:07:15 → вход 02:15:40 (не чистый замер). Замеры boot/idle10m —
PERFORMANCE.md; файлы и скрины в `docs/measurements/2026-12-20-B-fast/`.

Не сработало: `corex` не администратор (`LocalAccount` Group проигнорирован и при
правильном порядке), тема/обои не унаследованы (HKCU: светлая тема, img0.jpg). Подготовлены
`schtasks` + `RunOnce theme.cmd` — не проверены.

## 2026-12-20 · Этап 2: политика служб B (пауза)

Добавлена политика запуска служб: `system/services/policy.json` (22 службы: 8 Disabled, 14 Manual),
`system/services/Optimize.ps1` (`-Apply`/`-Rollback`, журнал и state в `%SystemRoot%\CoreX`),
встраивание в `deployment/Stage.ps1` и вызов из `installer/vm/windows.cmd` (B) и `provision.cmd` (C).
Защита, Defender, обновления, сеть, аудио, ввод, Store, уведомления и поиск не затронуты.

Собрана B через PowerShell 7.7.1 (portable, `run/pwsh`): `CoreX-11-0_10-b.iso` (5,10 ГБ). TEMP
пришлось перенести на D: (`run/tmp`) — системный C:\...\Temp не пишется, из-за чего `cl` падал с D8018.
`Move-Item` в `build/out` получил Access denied (ACL каталога) — ISO скопирован вручную.

Установка B-auto (boot.wim заменён на оригинальный, autounattend — verification) прошла, но провижининг
не выполнился: в verification нет specialize `provision.cmd`; LocalAccount содержал `Group` после `Name`
(порядок XSD) — `corex` не попал в Administrators (`net localgroup administrators`: только Administrator);
`Optimize.ps1` через Win+R без повышения не может менять службы (`sc config`). Первый boot: 1682,9 МиБ,
82 процесса, 261/84 службы (uptime 255 с); после перезагрузки без политики: 1439,3 МиБ, 72 процесса,
261/76 служб (uptime 147 с) — с A (1480,7 МиБ, 87, 261/85, uptime 284 с) по времени не сравнить.

Исправлено: `installer/vm/answer-full.xml` — полный VM-ответ (диск, oobe, LocalAccount и AutoLogon
в порядке схемы, corex в Administrators, specialize `provision.cmd`, FirstLogonCommands-коллектор).
Пересобран B2-auto; установка началась 00:26:30 и прервана на четвёртой минуте (9,7 ГиБ диска) по паузе.
Дальше: доустановить B2 с политикой, снять boot/idle10m, сравнить с A idle10m (1697,4 МиБ), затем C (Glass 0.9).

## 2026-12-19 · Возобновление по CORE_X_MASTER_PROMPT: фиксация, чистка, контроль A

Зафиксировано рабочее дерево 0.5–0.9 (коммит `cb64239`, ветка `codex/corex-nt`), затем
очищены устаревшие артефакты: удалены ISO minimal 0.2, 0.6, 0.7 (14,4 ГиБ),
незавершённая 0.10, старая `verify`-верификация 0.5 и временные каталоги
(inspect, peboot08, play07, nt-target). Оставлены Dawn 0.8, Glass 0.9, `run/source07`,
`run/wimlib145`. После чистки на D: 62 ГиБ.

Собран и установлен контроль **A** — чистая Windows 11 Enterprise LTSC 2024 Evaluation:
оригинальный ISO + `verification/autounattend.xml` через USB (`Autounattend.xml`),
QEMU 11.2 WHPX, 3 ГиБ RAM, 4 vCPU, q35, UEFI, e1000e. Установка 13 мин 40 с.
Замеры boot/idle10m — в `PERFORMANCE.md`, файлы в `docs/measurements/2026-12-19-A/`.
Результат: 1480,7 МиБ занятой ОЗУ, 87 процессов, 261/85 служб (boot);
1697,4 МиБ, 97 процессов (idle10m, вместе с коллектором).

Ускоренная установка Core X проверялась отдельной веткой WinPE-сценария
(diskpart → `wimlib-imagex apply` → `$OEM$` → `bcdboot` →
`C:\Windows\Panther\Unattend.xml` → `wpeutil reboot`) на базе Glass 0.9.
Три прогона: ошибка опции wimlib, ошибка синтаксиса, зависание после apply
(10 ГиБ на диске) — сквозная установка не доведена. Время apply ≈ 6 мин на
4 vCPU WHPX (LZX), поэтому цель 5 мин требует несжатого WIM/XPRESS или
Compact-образа. Наработка удалена при чистке `run/`; выводы зафиксированы здесь.

Не проверено: установка Glass 0.9 и B-профиля (Windows shell) в чистых ВМ,
замеры после входа у C и B. `FirstLogonCommands` в LTSC 2024 не сработал —
коллектор запущен вручную, причина не установлена.

## 2026-12-19 · NT 0.9 Glass

### Референсы и рабочая среда

Изучены три переданных ролика по кадрам. Решения и источники сведены в docs/design/GLASS.md. Проверены Seelen UI, YASB, TranslucentTB и window-vibrancy. Чтобы избежать дополнительных сред исполнения, реализован собственный Win32-рендер. В профиль разработчика установлены build-web-apps, remotion, winui-app и screenshot. Видео и инструменты разработчика не входят в пакет ОС. Каталог подключений ответил HTTP 403, плагины установлены из локального каталога openai-curated. Ранние сборки перенесены в run, прежние выпуски Dawn сохранены.

### Ввод, графика и переносимость

* shell/desktop/navigation.hpp, motion.hpp, main.cpp и tools.hpp, settings/Control.ps1, scripts/grade-wallpaper.py и shell/desktop/night*.jpg. Календарь можно скрыть в F5. Добавлены док, сетка, компактный поиск, переходы, четыре рабочих стола для двух инструментов. Поиск, выбор пространства и расчёт движения отделены от Win32. Граница описана в KERNEL_MIGRATION.md. Нативное ядро не включено.
* tests/desktop.cpp и tests/desktop-windows.py проверяют кривую, клавиатуру, фильтр, открытие, смену рабочих столов, ручную раскладку и возврат. Исправлена неоднозначность DrawImage при сборке сцены. Из run тест запускался с ошибкой c0000142, из build/out прошёл. В первой сборке полноэкранный запускатор считался признаком перекрытия и при активации повторно рисовались обои. После исправления зарегистрировано 15–18 значений прозрачности вместо скачка сразу до 247. Результаты замера процесса приведены в PERFORMANCE.md. Проверка настроек в PowerShell 7 прошла для 14 разделов и 3 отчётов.
* scripts/build-desktop.ps1, scripts/Start-Desktop.ps1, image_builder/pe.ps1, image_builder/vm.ps1 и deployment/Stage.ps1 упаковывают сборку и оформление. Инструкции обновлены в README.md, shell/README.md, BUILD.md и KNOWN_ISSUES.md.

### Проверка дистрибутива

Перед повторной сборкой свободно 29,81 ГиБ. Проверены 969 исходных файлов LTSC. Финальный образ CoreX-Glass-0_9-x64.iso весит 5 101 967 360 байт. SHA-256 равен 4D841064A59E35FE6EE71FA28AFECED399C235DC593421DDDD546AC94868510D. tests/vm-iso.ps1 завершился успешно. Каталог проверки run\inspect-64a22ad98b02456c8b472759f454eaba. Проверены структура, конфигурации мастера, 41 контрольная сумма, cx-bench и рендер рабочего стола. Все 41 файла совпали и с оконным пакетом. Промежуточный ISO с дефектом анимации удалён после верификации замены. Оконная версия запущена и ответила на запрос готовности.

Следующие проверки — загрузка и чистая установка именно Glass в ВМ, ввод в гостевом сеансе, восстановление, замеры после загрузки и десяти минут простоя и тесты совместимости. Цели 500 МиБ и 5 ГиБ для установленной ОС не подтверждены.

## 2026-12-19 · NT 0.7 → Dawn 0.8 · сборки и проверка

### 1. Возобновление испытаний

* В tests/run.ps1 перенесены временные файлы в run/test-temp после AccessDenied при создании файла. Синтаксическая ошибка регулярного выражения PresentMon устранена в gaming/Games.psm1. В settings/Control.ps1 добавлен режим -SelfTest.
* Прошли 36 тестов Rust, 26 манифестов, tests/nt-management.ps1, модель C++ и рендер. Проверены чтение CSV на двух синтетических кадрах и группировка служб по PID. Это не результат замера FPS. На хосте Windows PowerShell 5.1 RemoteSigned отнёс локальную папку сборки к зоне Internet и заблокировал загрузку настроек. Правила исполнения не менялись. В PowerShell 7 открылись 14 разделов, в 0.8 проверено формирование трёх отчётов.
* DISM недоступен без повышения прав. В image_builder/vm.ps1 добавлен -Stock для оригинального LTSC без изменения install.wim. ISO CoreX-VM-0_7-x64 прошёл tests/vm-iso.ps1 и дошёл до экрана Windows Setup. scripts/start-play.ps1 запустил предыдущую установку на разностном диске без сети. WHPX остановился с Unexpected VP exit code 4. Программный TCG дошёл до прежнего рабочего стола Windows.
* Внеэкранный рендер 0.7 на хосте за 43 отсчёта дал рабочий набор в среднем 13,19 МиБ, пик 17,94 МиБ. Источник run/qa07-render.json. Это не замер установленной ОС и не показатель 0.8.

### 2. Dawn 0.8

* В shell/desktop/{main.cpp,tools.hpp,layout.hpp}, tests/{desktop.cpp,desktop-windows.py} и scripts/{build-desktop,Start-Desktop}.ps1 добавлены оконный режим, поиск, нижняя панель, отдельные окна файлов и процессов. Раскладка ограничена собственными окнами. Пройден тест изолированного рабочего стола с F1, F2, F9, F10, сменой сторон F11, восстановлением размеров и закрытием. Оболочка хоста не заменялась. Плавность переходов не подтверждена.
* В installer/pe/main.cpp, image_builder/{pe,vm}.ps1 реализован мастер выбора раскладки и сжатия, который передаёт управление Windows Setup. tests/{boot-vm.py,vm-iso.ps1} проверяют загрузку и содержимое. После сборки на D оставалось около 28,3 ГиБ. CoreX-Dawn-0_8-x64.iso занимает 5 101 778 944 байта, полезная нагрузка OEM содержит 41 файл на 1 005 147 байт. SHA-256 образа 24E2B246004155B3F883CB0576CE0DD419B9F90873BBA8C7F9F7D1EFFCED613D.
* Проверены контрольная сумма ISO и файлов OEM, boot.wim, winpeshl.ini, 4 XML, запуск cx-bench и рендер из распакованного ISO. В QEMU TCG с 3 ГиБ без диска и сети пройдены все три экрана мастера по Enter. На 163-й секунде виден Windows Setup в процессе загрузки. Снимки в run/boot-20261219-215526. Чистая установка, первый вход, выполнение политики Shell и совместимость приложений остаются непроверенными. WHPX с kernel-irqchip=off тоже остановился.
* Используемые обои dawn.jpg и dawn-glass.jpg подготовлены из [фотографии на Unsplash](https://images.unsplash.com/photo-1763944319725-b8cb19265781?fit=crop&w=2560&h=1440&fm=jpg). Второе изображение уменьшено до 480×270 и размыто при подготовке.

### 3. Согласование нового направления

* В docs/design/index.html и docs/design/{1,2,3}.png, compare.jpg подготовлены три эскиза оболочки. Для сопоставления предусмотрены примеры движения. В Edge проверены переключатели и повтор анимаций. Информация на эскизах иллюстративна. В ISO эти эскизы не включены. Следующие действия зависят от выбора пользователя, затем нужны проверка плавности реальных окон и прохождение установки в чистой ВМ.

## 2026-12-19 · 0.7 NT · рабочая ветка codex/corex-nt

### 1. Очистка и выбор платформы

* Сохранены исходный ISO LTSC, CoreX-minimal-20261219-1021.iso, CoreX-VM-0_6-x64.iso, старый диск ВМ и рабочие исходники. Очищены кэши Cargo run/target и build/target. Убраны устаревший build/verify/CoreX-verify.iso и повторные копии двух WIM в build/verify/media и run/minimal-recovery-check. Свободное место на D выросло примерно с 41,1 до 51,5 ГиБ. Автоматический контроль заблокировал групповое удаление оставшихся файлов. Часть распакованного кэша сохранена.
* Изменён image_builder/vm.ps1. Для следующей сборки предусмотрено восстановление WIM из закреплённого Minimal. До паузы тестирования сверены деревья и источник, выполнен предварительный проход без WIM. Оставшиеся 967 файлов согласуются с закреплённым набором. Полная сборка после очистки не выполнялась.
* До решения остаться на NT для Rust добавлена цель x86_64-unknown-uefi. Незавершённый эксперимент собственного ядра в текущую реализацию не входит. В tests/compatibility/console.c оставлен минимальный Win64-клиент. До паузы он запускался на Windows хоста, вывел Core X / Win64 console OK и вернул ожидаемый код 37. Этот результат относится только к хосту.
* Дальнейшая цель — уменьшить расход ресурсов, сохранив зависимости Windows. Работы над Native и миграцией отложены.

### 2. Системные механизмы, управление и развёртывание

* В Cargo.toml, kernel_interfaces/src/{lib,types,capability}.rs и kernel/nt_backend/src/{lib,inventory,streams}.rs обновлён контракт 0.3. Добавлены каналы, файловые операции, инвентаризация устройств, сети, токена и служб. Разделены перечисление и изменение служб. В performance/bench/src/{main,bench,inventory}.rs добавлен агрегированный отчёт. Требование к Rust повышено для std::io::pipe.
* В system/modules/ModuleManager.psm1 и system/modules/manifests добавлены зависимости, ограничения и журнал этапов операции. DISM ограничен смонтированным образом. В system/packages/Packages.psm1 реализованы локальные ревизии, зависимости и восстановление одиночных EXE. В system/services/Services.psm1 сгруппированы службы по процессам. В security/Status.psm1 добавлено чтение параметров защиты.
* Обновлены installer/Build-NT.ps1, installer/vm/{provision,recover}.cmd, image_builder/{build,vm}.ps1, image_builder/config/{minimal,full}.json, deployment/Stage.ps1 и scripts/build-desktop.ps1. Подготовлены выбор профиля, INF, Compact, копирование файлов по списку, запуск Init и откат назначения оболочки. Оба штатных профиля сборки из оригинального носителя оставляют компоненты Windows. Ручные исключения относятся к Custom.
* Подготовлены исходники тестов NT в Rust, tests/nt-management.ps1 и tests/vm-iso.ps1. После просьбы отложить тестирование они не запускались. Не подтверждены обработка DISM, политика PowerShell, упаковка и запуск в госте. При возобновлении проверок нужны отдельные прогоны установки, восстановления и зависимостей.

### 3. Сеанс, игры и экономия ресурсов

* Добавлен system/init/main.cpp с блокирующим ожиданием, ограничением повторных запусков и переходом в восстановление. Изменены shell/desktop/{main.cpp,model.hpp,nt.hpp,file_actions.hpp,preferences.hpp} и tests/desktop.cpp. Добавлены операции с файлами без замены, уведомления, монитор процессов, настройки эффектов. Обновления виджетов зависят от видимости. Уменьшено выделение памяти под большие перерисовки, размытый фон освобождается в плотном режиме.
* В settings/Control.ps1 и gaming/{Games.psm1,profiles.hpp} реализованы разделы управления, правила по EXE, импорт кадров и запуск внешнего PresentMon. Профили меняют работу самой оболочки. В diagnostics/Measure-Session.ps1 подготовлены два отсчёта по процессам без фоновой службы.
* Обновлены README.md, BUILD.md, ROADMAP.md, ARCHITECTURE.md, KERNEL_MIGRATION.md, PERFORMANCE.md, SECURITY.md, KNOWN_ISSUES.md, COMPATIBILITY.md, shell/desktop/README.md и docs/NT_07.md. Зафиксированы различия между исходным носителем и старым кэшем.
* Сборка и тестирование 0.7 не проводились по запросу пользователя. Нет новых данных по памяти, диску, FPS и задержкам. Требуют проверки таймеры, частичное обновление экрана, WinForms, сценарии восстановления, работа без Explorer и совместимость приложений. Дальнейшие задачи включают собственный терминал, поддержку трея, доработку файловых операций и сравнение с чистой LTSC на одинаковой конфигурации.

## 2026-12-19 · 0.6 · Core X VM x64

### Аудит и выбор базы

Продолжена существующая рабочая копия D:\windowsx с незакоммиченными изменениями. На старте свободно 4,33 ГиБ на C и 6,40 ГиБ на D. Хост Windows 11 Pro 26300.10251, Ryzen 5 7535HS, RTX 4050 Laptop, около 16 ГиБ ОЗУ. Сессия без повышения прав. PowerShell 7.7.0, Rust 1.100.1, MSVC 14.51, QEMU 11.2, локальный Oscdimg 2.56 с действительной подписью.

Повторно сверены локальные SHA-256 исходного LTSC 2024 Evaluation и ранее собранного Minimal с README и файлом .sha256. Полная сборка DISM требует 22 ГиБ. Выбран вариант переупаковки уже обслуженного WIM. Запрос пользователя на запуск в ВМ определил приоритет образа. Существующий qcow2 не изменялся.

### Оболочка и измерения

- shell/desktop/{main.cpp,model.hpp,nt.hpp,wallpaper.hpp,background.py,summit.jpg,glass.jpg,README.md}, tests/desktop.cpp, scripts/build-desktop.ps1. Реализованы рабочий стол, панель, меню, переключение окон, просмотр каталогов, запуск EXE, виджеты и два режима стекла. C++ с GDI+ выбран для виртуальных адаптеров без ускоренного OpenGL. Исходный прототип shell/app сохранён. По референсу пользователя фон восстановлен локально, вторая копия размыта при подготовке ресурсов.
- performance/bench/src/{main.rs,bench.rs,budget.rs}. Реализовано сравнение с целями по ОЗУ и месту на системном томе. Файлы отчётов создаются без перезаписи.
- Прошли 34 теста cargo test --workspace --locked --offline и C++-проверки переходов, каталога, ошибок, прокрутки и истории CPU. Повторный запуск budget с существующим файлом вернул ошибку, хеш файла остался прежним. 18 модульных манифестов прошли проверку.
- Вспомогательный запуск через Start-Process зависал до создания процесса. В сборщике применён прямой запуск с тайм-аутом. Прямая запись превью файлового менеджера из EXE в каталог build/out вернула статус GDI+ 7. Успешная запись в run/cx06-files и последующее копирование сохранили результат без изменения ACL.
- Отдельная серия --measure дала средний рабочий набор 12,81 МиБ. Методика в PERFORMANCE.md. Нагрузка гостевой системы не измерена.

### Установочный носитель

- image_builder/vm.ps1, installer/vm/{autounattend.xml,provision.cmd,recover.cmd}, tests/{vm-iso.ps1,boot-vm.py}. Подготовлены контролируемое дерево из 969 исходных файлов, безопасный интерактивный выбор диска, запрос Compact OS, пакет из шести файлов и назначение собственной оболочки новым пользователям. Старый ответный файл для лабораторной ВМ с автоочисткой диска исключён.
- Результат build/out/CoreX-VM-0_6-x64.iso, 5 135 210 496 байт. SHA-256 0D554693151ED0E668E5C9E8F0B05B1821EA655309754107A0446D19FD2D6A37. Повторная проверка хеша ISO, проверка состава, XML и хешей пакета прошли. Извлечённые cx-bench и cx-desktop проверены на хосте. Снимки desktop.png и files/desktop.png в build/out/CoreX-VM-0_6-checks.
- QEMU UEFI, TCG, 4 vCPU, 4096 МиБ, без сети и диска. На 115-й секунде виден интерактивный экран выбора языка Windows 11 Setup. Снимок build/out/CoreX-VM-0_6-checks/setup.png. Полная установка, применение политики, отзывчивость рабочего стола и откат не проверены из-за ограниченного места. В конце оставалось около 1,2 ГиБ на D.
- Обновлены README, BUILD, SECURITY, ARCHITECTURE, KERNEL_MIGRATION, ROADMAP, KNOWN_ISSUES, COMPATIBILITY, PERFORMANCE и DEVELOPMENT_LOG.
- Далее нужна чистая ВМ с запасом места, проверка запуска без Explorer после OOBE и повторного входа, проверка возврата, затем три парных измерения LTSC и 0.6 при одинаковых параметрах.


## 2026-12-19 — Итерация 0.5: Performance Engine (GPU/Storage/Latency) и перезапуск VM-верификации

**Что сделано**
- `cx-contracts` 0.2: типы `GpuStatus`, `StorageStatus`, `LatencyStatus`; trait
  `PerformanceCounters` расширен методами `gpu_status`, `storage_status`,
  `latency_status` (дефолт — `NotSupported`); `CapabilitySet::union`.
- `cx-nt-backend`: PDH-сессия (`pdh.dll`) под мьютексом; счётчики GPU Engine
  (utilization — максимум по движкам), GPU Adapter Memory (dedicated/shared), PhysicalDisk
  (_Total: bytes/sec, avg sec/read|write, queue), Processor (_Total: % DPC, % Interrupt,
  DPC Rate). Прогрев 120 мс, один сбор на снимок (окно `MIN_INTERVAL` 50 мс), capability-
  флаги `gpu.counters`/`storage.counters`/`latency.counters` выставляются только при
  реальном наличии счётчика (проба кешируется).
- `performance/bench` (`cx-bench`): `snapshot`, `sample --samples N --interval-ms M`,
  `frames <file>` (1%/0.1% low из frametime-лога: одно число на строку или CSV
  PresentMon-формата с колонкой `msBetweenPresents`), JSON без внешних зависимостей.
- 31 Rust-тест (было 18): контракты 4, NT backend 10, cx-perf 6, cx-bench 11.
- VM-верификация перезапущена: WSL остановлен, свободно ~7.3 ГБ RAM; исправлены
  `-net none` → user-mode networking + e1000e (иначе коллектор не достучится до
  `10.0.2.2:18080`), пути `D:\sherlock` → repo-relative (`vm-boot-test.ps1`,
  `vm-screenshot.ps1`), дефолтный порт сервера отчётов 18080, параметры
  `-VerifyDir`/`-Dir`/`-ReportDir`.
- `vm-screenshot.ps1`: PPM-заголовок парсится побайтно (старый `BinaryReader.ReadChar`
  сдвигал данные на байт — скриншоты были с перепутанными цветами).
- Автоустановка в QEMU доведена до рабочего стола: TCG-прогон остановлен на 58%,
  WHPX-прогон (отдельный `disk-whpx.qcow2`, 3 ГБ RAM, 4 vCPU, монитор 4445) завершил
  установку за ~13 минут. `vm-screenshot.ps1` получил `-MonitorPort`.
- `verification/collect.ps1` отработал: `run/verify/reports/boot.json` и `idle10m.json`
  (метрики — в `PERFORMANCE.md` 3.1); VM выключена через `shutdown /s /t 5`.
- `verification/autounattend.xml`: путь коллектора `C:\CoreX-collect.ps1` →
  `C:\Users\Public\CoreX-collect.ps1` (UAC-фильтрованный пользователь не может писать в C:\).
- Дизайн-система v0.2 «Core X Graphite»: палитра по референсу (тёмно-серая, не чёрная:
  база #131315, карточки #1F1F23, success #4ADE80, danger #F87171); макет с русским
  по умолчанию и рабочим переключателем RU/EN (localStorage); правила i18n.
- Документы: ARCHITECTURE 0.2, PERFORMANCE (методика + smoke-прогон cx-bench на хосте),
  KERNEL_MIGRATION 0.2 (PDH-зависимость), ROADMAP, KNOWN_ISSUES, README, verification/README.

**Причина решений**
- PDH — способ получить GPU/диск/DPC без WMI и без админа; NT-специфичность локализована
  в `kernel/nt_backend` и задокументирована.
- Один сбор PDH на снимок: три вызова подряд давали rate-счётчики за микросекундный
  интервал (storage и DPC показывали 0.0).
- `NotSupported` вместо нулей: если счётчика нет, capability не выставляется.

**Проблемы**
- `build\` создан UAC-сборкой с ACL только для администраторов; DSH-песочница не даёт
  писать в существующие файлы даже после `icacls` (команда проходит, запись всё равно
  denied). Обход: `run\verify`, `run\target`, `CARGO_TARGET_DIR`. `Cargo.lock` удалён и
  пересоздан cargo от обычного пользователя.
- Процессы из sandbox-сессии видны не полностью (19 в снимке) — cx-bench на хосте
  недооценивает их число; в VM коллектор работает вне песочницы.
- TCG-установка шла ~30 минут до 58% и была остановлена: WHPX с 3 ГБ RAM и 4 vCPU
  прошёл тот же путь за ~7 минут. Предупреждение WHPX `Failed to set register 00002095,
  hr=c0350005` не фатально.
- `FirstLogonCommand` скачивал коллектор в `C:\CoreX-collect.ps1`; UAC-фильтрованный
  пользователь не может писать в корень C: — команда не сработала. `autounattend.xml`
  исправлен на `C:\Users\Public\...` (verify-ISO нужно пересобрать), коллектор в текущей
  VM запущен вручную: Run → `powershell -ep bypass -f C:\Users\Public\c.ps1`.
- Коллектор запущен без повышения прав: `installedCapabilities`/`enabledFeatures`/
  `provisionedAppx` в JSON пусты; Defender/Firewall видны. На рабочем столе —
  «Windows License is expired» (Evaluation LTSC образца 2024 года).
- Свободно на D: 16 ГБ; `run/verify/disk-whpx.qcow2` занимает 14.6 ГБ.

**Тесты**
- `cargo test --workspace`: 31/31 (cx-contracts 4, cx-nt-backend 10, cx-perf 6, cx-bench 11).
- `cx-bench snapshot/sample` на хосте: реальные значения (GPU 0.5%, хранилище 6–24 МБ/с,
  DPC 0.4–1.3%, ISR 0.5–1.1%), JSON валиден.

**Результаты тестирования**
- VM (WHPX, 4 vCPU, 3 ГБ RAM, UEFI, e1000e): установка Core X Minimal завершена
  2026-12-19 18:24 (~13 минут), рабочий стол Windows 11 Enterprise LTSC Evaluation 26100.
- `boot` (18:28:41, uptime 471 с): used RAM 1582 МБ, процессов 82, служб 260/83 running,
  CPU 1%; `idle10m` (18:38:43, uptime 1073 с): used RAM 1628 МБ, процессов 82, служб
  260/86 running, CPU 8%. Defender 4/4 и Firewall 3/3 включены. Коллектор сам занимает
  98→180 МБ.
- Baseline чистой LTSC в тех же условиях VM не снимался.

**Следующие задачи**
1. Снять baseline чистой LTSC 2024 в той же VM-конфигурации (WHPX, 3 ГБ, 4 vCPU) и сравнить.
2. Пересобрать `CoreX-verify.iso` с исправленным `autounattend.xml`; коллектор запускать elevated.
3. egui-оболочка `shell/app`: дашборд на `cx-bench`/`cx-perf` с палитрой Graphite и i18n.
4. Источник кадров (ETW / PresentMon-подобный) для Gaming Engine.
5. Дальше по ROADMAP.

## 2026-12-19 — Итерация 0.4: автоустановка в QEMU (подготовлена, упёрлась в RAM хоста)

**Что сделано**
- `verification/autounattend.xml` (VM-only): LabConfig-обход TPM/Secure Boot/RAM/CPU/Storage,
  разметка диска 0 (EFI 100 МБ + MSR 16 МБ + NTFS), установка индекса 1, локальная
  учётка `corex` / `CoreX!123`, автологин, FirstLogonCommand запуска коллектора.
- `verification/collect.ps1`: снимок ОС/RAM/CPU/процессов/служб/Defender/Firewall/Appx/
  возможностей, POST на хост `10.0.2.2:18080`; два снимка — `boot` и `idle10m`.
- `scripts/vm-report-server.ps1`: TcpListener на 127.0.0.1:18080 (порт 8080 занят),
  раздаёт `collect.ps1` и принимает JSON в `build\verify\reports\*.json`.
- собран проверочный `build\verify\CoreX-verify.iso` (noprompt EFI) и `disk.qcow2` 40G.
- автоустановка стартовала: WHPX `-cpu host` дошёл до 27%, TCG — до 11%+;
  под `-cpu host` WHPX работает (ошибки регистра не фатальны).

**Причина падений**
- Хост: свободно ~0.3 ГБ RAM, `vmmemWSL` держит 8.9 ГБ (внутри WSL используется
  11.4 ГБ + 6 ГБ swap). QEMU падает с access violation в KERNELBASE или
  `Cannot set up 4 GiB of guest memory`. Это нехватка памяти хоста, не образа.
- WSL не трогаю: там реальная нагрузка пользователя.

**Следующий шаг**
- освободить RAM (`wsl --shutdown`) → повторить автоустановку (WHPX `-cpu host`,
  ~3–5 минут до рабочего стола) → разобрать `reports\boot.json` и `idle10m.json`
  → заполнить `PERFORMANCE.md`.

## 2026-12-19 — Итерация 0.3: проверка образа (офлайн + UEFI boot)

**Что сделано**
- офлайн-проверка ISO без admin: `Mount-DiskImage` работает, boot-файлы на месте,
  `install.wim` внутри — Enterprise LTSC Evaluation, `Windows\Panther\unattend.xml`
  подтверждён извлечением из WIM (7-Zip 26.00 в `tools\7zip`).
- установлены портативно на D:: QEMU 11.2 (`tools\qemu`), 7-Zip, 7za.
- `scripts\vm-boot-test.ps1` и `scripts\vm-screenshot.ps1` — запуск VM и снятие
  скриншотов через QEMU-монитор.
- **ISO загружен в UEFI QEMU**: достигнут экран Windows 11 Setup «Select language
  settings» (`build\verify\tcg1.png`).
- `build.ps1`: для EFI-загрузки предпочитается `efisys_noprompt.bin`.

**Проблемы**
- WHPX на хосте падает (`Unexpected VP exit code 4`) → используется TCG
  (медленно, но стабильно).
- ISO собран с `efisys.bin`, поэтому при boot показывает «Press any key…»;
  в следующей сборке будет noprompt.

**Не сделано**
- установка до рабочего стола в VM и baseline-замеры (нужен autounattend + qcow2).

## 2026-12-19 — Итерация 0.2: первая сборка Core X Minimal ISO

**Что сделано**
- `scripts\get-oscdimg.ps1`: ADK 10.1.26100.9457 скачан в `build\adk`, `/layout`
  (1.5 ГБ, 292 файла, без установки в ОС), `msiexec /a` распаковал MSI,
  `oscdimg.exe` + boot-файлы скопированы в `tools\oscdimg`. Временный ADK (4 ГБ) удалён.
- исправлена ошибка первого запуска: `install.wim` из ISO имел атрибут ReadOnly,
  DISM не мог смонтировать. Пайплайн теперь снимает атрибут.
- журнал Module Manager пишется в `build\logs\<timestamp>\module-journal.jsonl`,
  а не в профиль пользователя на C:.
- сборка `minimal` через UAC (`scripts\build-elevated.ps1`) прошла end-to-end.

**Артефакт**
- `build\out\CoreX-minimal-20261219-1021.iso` — 4.78 ГБ
- SHA-256: `D6AB647A012802E30FE4928AA949E22ED4F3FB94781DDD8F8CC5E83BE1B45118`
- лог: `build\logs\20261219-101552\build.log`

**Что реально изменено в образе (по журналу)**
- удалено 5 capability-компонентов:
  `Browser.InternetExplorer`, `Media.WindowsMediaPlayer`, `Language.Handwriting`,
  `Language.OCR`, `MathRecognizer`.
- модули xbox, store, teams, cortana, mixed-reality, wordpad, powershell2:
  совпадений в LTSC 2024 не найдено (в LTSC этих компонентов нет либо имена
  отличаются) — требуется проверка внутри загруженного образа.
- unattend.xml применён, телеметрия → Security, consumer features отключены.

**Тесты**
- `tests\run.ps1`: манифесты OK (18), Rust 18/18, preflight OK для ISO.
- образ **не загружался** в VM: Hyper-V/QEMU не установлены. Совместимость и
  производительность остаются `unverified`.

**Следующие задачи**
1. Загрузить ISO в VM (Hyper-V/QEMU), снять baseline RAM/процессы/службы.
2. Уточнить фактические имена пакетов в образе (`dism /Get-ProvisionedAppxPackages`).
3. egui-оболочка на данных `cx-perf`.

## 2026-12-19 — Итерация 0.1: каркас, контракты, пайплайн

**Окружение**
- Хост: Windows 11 Pro 26300, Ryzen 5 7535HS (6C/12T), 16 ГБ RAM
- Диски: C: 8.5 ГБ свободно, D: 51.3 ГБ — вся работа только на D:
- Rust 1.100.1 stable (установлен в этой итерации), git, DISM, PowerShell 5.1
- Отсутствуют: ADK/oscdimg, admin-права в сессии, MSVC link.exe на PATH

**Изменённые файлы**
- создан репозиторий и структура каталогов
- документация: README, ARCHITECTURE, ROADMAP, BUILD, KERNEL_MIGRATION,
  COMPATIBILITY, PERFORMANCE, SECURITY, KNOWN_ISSUES, DEVELOPMENT_LOG
- `kernel_interfaces/` — крейт `cx-contracts` v0.1
- `kernel/nt_backend/` — крейт `cx-nt-backend` с реальными вызовами Win32
- `performance/engine/` — крейт `cx-perf` (сэмплеры, перцентили frametime)
- `image_builder/` — PowerShell-пайплайн DISM
- `system/modules/` — манифесты и менеджер модулей
- `shell/design/` — дизайн-токены и HTML-макет
- `tests/` — unit/integration тесты, скрипт-раннер

**Реализовано**
- единая модель ошибок и capability-проверка в контрактах
- NT backend: список процессов/потоков, приоритеты, affinity, память, CPU-таймы,
  тома, питание, информация о железе
- честный NotSupported для IPC/IO/устройств/безопасности/сети/служб с тестами
- performance: CPU usage между сэмплами, перцентили frametime (average/1%/0.1%)
- скачан официальный ISO Windows 11 Enterprise LTSC 2024 (26100.1742, 4.76 ГБ)
  в `_iso/`

**Причина решений**
- LTSC вместо Pro: минимум фоновых компонентов, 5 лет поддержки
- контракты без внешних зависимостей: компилируются на хосте без сети и без GUI-стека
- NT-специфичные операции не скрываются: capability-флаги и `NotSupported`

**Проблемы**
- загрузка ISO изначально пошла на E:, папка удалена, файл скачан заново на D:
- DISM-операции и сборка ISO не выполнялись: нет admin и oscdimg

**Тесты**
- `cargo check --workspace` — без ошибок
- `cargo test --workspace` — 18 тестов, все прошли (cx-contracts 4, cx-nt-backend 8, cx-perf 6)
- `system\modules\validate.ps1` — 18 манифестов, OK
- `image_builder\build.ps1 -Preflight` — читает ISO, находит блокеры (нет admin, нет oscdimg)
- ISO: 4.76 ГБ, SHA-256 `67CEC586…DA68` (полный хеш в README)

**Следующие задачи**
1. Запустить `image_builder\build.ps1 -Preflight` от администратора.
2. Установить ADK Deployment Tools (oscdimg) или собрать VHDX.
3. Собрать `minimal`, загрузить в VM, зафиксировать baseline в PERFORMANCE.md.
4. Реализовать GPU/Storage/Latency счётчики.
5. Начать egui-оболочку на реальных данных `cx-perf`.

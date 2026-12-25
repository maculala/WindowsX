# KNOWN_ISSUES.md

## 2026-12-24 · Core X WinRust C55–C64

* **GameInput (GameInputRedist/GameInputSvc) отсутствует**: базовая LTSC его не содержит, пакет в Store/berrytool не найден. GamingServices, Xbox Identity, TCUI, Store установлены.
* **TCUI автоматически**: `store.ps1` в session 0 не может `Add-AppxPackage`; исправлено установкой TCUI/Terminal из `trim.cmd` в задаче `CoreXTrim` с `/it` (проверено в C63 вручную; C64 не тестировался).
* **StartMenuExperienceHost/SearchHost (100+174 МБ) возвращаются** при открытии «Пуска» WinRust; `CoreXTrim` убивает их только при входе.
* **C64 не прогнан** полным циклом после последней правки; предыдущий C63 проверен (GamingServices OK, WU Start=4, TCUI после ручного trim /it OK).


## 2026-12-22 · Core X Matte C38–C46 (финал C46)

* **OOBE «Still working…» (дефект 44) — причина найдена и закрыта в C41–C46.** `theme.cmd` (RunOnce первого
  входа, выполняется ещё во время OOBE) делал `taskkill /f /im explorer.exe` + `start explorer.exe`; убийство
  оболочки во время OOBE ломает переход к рабочему столу. Политики WU и Strip тут ни при чём (проверено C39–C40).
  Решение: `theme.cmd` не трогает explorer, а запускает скрытый helper `shellrestart.vbs` → `shellrestart.cmd`
  (обычные права, сессия пользователя); postsetup (elevated, session 0) после установки Windhawk создаёт
  `C:\Windows\CoreX\shell.ready`, helper перезапускает StartMenu/SearchHost/explorer и копирует `start2.bin`.
  C46: OOBE → рабочий стол за ≈4:20 без `system_reset`, всё оформление применяется автоматически.
* **Start/Notification Styler (42)** — закрыто в C38: официальный `windhawk_setup_offline.exe /S /STANDARD`
  в postsetup + `Mods` + `windhawk.reg` + рестарт службы/оболочки. «Пуск» и быстрые настройки — матовое
  чёрное стекло (C46 `c46-09.png`, `c46-10.png`).
* **Пины панели задач (43)** — закрыто: `theme.ps1` создаёт `.lnk`, helper в конце импортирует
  `taskband.reg` и перезапускает shell; трей и 5 иконок на месте (C46 `c46-08.png`).
* **Мастер, строка 3 (45)** — закрыто в C38: «Core X Shell (Matte Black + Windhawk)».
* **Watermark Evaluation (46)** — остаётся: лицензии нет; на C46 в правом нижнем углу «Windows 11 Enterprise
  LTSC Evaluation / License expired / Build 26100…».
* **Reserved Storage 7,1 ГБ** — `dism /Online /Set-ReservedStorageState /State:Disabled` в начале postsetup
  (до compact) отчитывался об успехе, но резерв оставался (C44: диск 17,7 ГБ по `Get-PSDrive`). В C45–C46
  команда перенесена в конец postsetup (после Windhawk) — резерв снят, диск 9,45 ГиБ (≤10 ГБ).
* **48. WU до конца не остановлен (C42–C46).** `NoAutoUpdate=1` и `DisableCloudOptimizedContent=1`
  применяются в postsetup и сохраняются, задачи `UpdateOrchestrator/WaaSMedic/WindowsUpdate` отключаются
  (`wublock.cmd` + одноразовая SYSTEM-задача `CoreXWUBlock`; от админа `schtasks /change /disable` для
  `UpdateOrchestrator\*` — Access denied), службы `wuauserv/UsoSvc/WaaSMedicSvc` переводятся в Start=4.
  **Но** OOBE/USO workflow сам возвращает `wuauserv` в Manual (SCM 7040: C45 16:11:20, 16:16:52; C46 16:55:56,
  17:01:45) и запускает сканы/загрузки. В C46 `Download = 0` сразу после postsetup, но позже `DoSvc`
  (Start=2, Automatic) соединяется с `fe3cr.delivery.mp.microsoft.com:443` в обход правил брандмауэра по
  службам (`CoreX-DO-Block` не сработал) — в 14:44–14:46 скачано 611 МБ `608d1e…` (затем папка исчезла,
  диск 9905 МБ). Следующий шаг: добавить региональные хосты доставки (`fe3cr/fe3er.delivery.mp.microsoft.com`
  и др.) в `hosts`, отключать `DoSvc` после OOBE и/или настраивать metered-подключение; проверить на ≥30 мин.
* **49. idle10m C46 испорчен фоновым обслуживанием Windows.** Через ~10 мин после старта срабатывают
  «StartWhenAvailable» задачи (`ScheduledDefrag`, `SystemRestore\SR` → VSS/swprv, `SilentCleanup`, `WinSAT`,
  `.NET NGEN`, `Power Efficiency Diagnostics`) + ретраи WU: служб 64 вместо 57, ОЗУ 1523 МБ (с коллектором).
  Чистый boot C46: 1274 МБ с коллектором / ≈1163 МБ без (1,14 ГиБ). Нужен чистый idle-прогон после
  отключения обслуживания/WU или повторный замер после завершения пакета.
* **50. Windhawk UI+Compiler ≈794 МБ на диске** (`C:\Program Files\Windhawk`) остаются: моды (DLL в
  `ProgramData\Windhawk\Engine\Mods`) работают, но удаление Compiler/UI не проверялось; установщик
  `windhawk_setup_offline.exe` (142 МБ) после установки удаляется. Диск C46 9,45 ГиБ — в пределах цели.
* **51. Иконка Windhawk в трее** появляется не в каждом входе (C44 — была, C45–C46 — нет); служба и моды
  работают. Косметика.
* **52. WinRust (TikTok @cimingtech, v0.8.7, github HuhDept/WinRust) в финальный образ не входит** —
  topbar/rust-explorer/rust-search заменяют стоковый Shell и противоречат согласованному плану. Совместимые
  части (wintools: Notepad/Calculator/regedit/… через IFEO, rtaskmgr-win32, photoview, wiztree,
  rust-explorer-app) можно проверить отдельной итерацией после C46 (см. DEVELOPMENT_LOG).
* **53. Часы VM после синхронизации уходят в UTC** (на хосте +03), в логах C44–C46 встречаются метки +03 и UTC;
  на выводы не влияет.

## 2026-12-21 · стоковый Shell и оптимизация (C35)

* **Свой Shell отложен** решением пользователя до конца проекта. В установщике выбор есть, но
  «Core X Shell (позже)» отключён; по умолчанию ставится стоковый Windows 11 (`shell.mode=stock`).
  Наработки Aurora (CoreXBar/WinRust/rust-explorer) лежат в репозитории и не удаляются.
* **Первый вход / OOBE 24H2**: Windows 11 24H2 ставит обязательные обновления в OOBE; в VM первый
  вход C35 не завершился за 18 минут («Still working on a few things»), после перезагрузки — рабочий
  стол. Блокировка `sdx.microsoft.com` в hosts и `DisableCloudOptimizedContent=1` не помогли.
  Причина и обход не найдены; на реальном железе время не измерено. Следующий шаг — разобраться
  с OOBE-обновлениями или собрать предустановленный (pre-baked) WIM.
* **Цели 500 МиБ / 5 ГиБ не достигнуты**: idle10m C35 ~1.13 ГБ без коллектора, диск ~9.6 ГБ.
  Стоковый Shell сам держит ~0.5 ГБ (SearchHost 177, explorer 150, StartMenu 100, dwm 90 МиБ).
* **Pagefile**: `Pagefile.ps1` ставит 3 ГБ при RAM <6 ГБ и 1 ГБ при RAM ≥ 8 ГБ. На 3 ГБ VM без
  pagefile OOBE зависал; значения проверены на C33 (3 ГБ) и C35 (8 ГБ).
* **Postsetup** запускается задачей `CoreXPostSetup`; на C35 она всё ещё отрабатывала во время
  OOBE, несмотря на ожидание `theme.done`. Похоже, `theme.cmd` RunOnce выполняется до входа в
  рабочий стол. Нужно переносить триггер на реальный вход (например, запуск из `theme.cmd`).
* **Windows 11 Enterprise LTSC Evaluation 26100.1742**: на экране «Windows License is valid for 90
  days» (Evaluation); для релиза нужна лицензия. Build 26100.ge_release.240331-1435.
* **Compact OS и ResetBase** выполняются после входа (postsetup, ~5 минут); до их завершения диск
  больше на ~4 ГБ. Принудительное выключение VM во время postsetup оставляет систему без очистки.
* **CoreXBar/WinRust**: в стоковом режиме не устанавливаются; их задачи (`CoreXBar`, `CoreXShell`,
  `topbar`, `reshell`, `rs-overlay`) в образ C35 не попадают.

## Glass 0.9 · 19.12.2026

* В текущей сборке четыре рабочих стола управляют окнами «Файлы» и «Процессы». Приложения Windows остаются в общем сеансе. Сетка содержит девять встроенных команд. Установка сторонних программ не добавляет в неё ярлыки автоматически.
* За стеклом отображается размытая копия обоев. Окна других программ в эту текстуру не попадают. Плавность в гостевой ОС и на дисплеях с высокой частотой пока не измерена.
* Новое оформление получили рабочий стол, док, поиск, окна инструментов и фон первого мастера. Заголовки окон, отдельные системные диалоги и дальнейшие этапы Windows Setup используют компоненты Windows. Установленная 0.9 в ВМ ещё не проверена.
* Первая попытка тестового запуска с отдельным рабочим столом из run завершилась с 0xc0000142. Проверки упакованной версии из build/out прошли. Причина зависимости от расположения не установлена.

### История предыдущих выпусков

Обновлено: 2026-12-19

## Блокеры

После частичной очистки на D оставалось около 51,5 ГиБ. Перед каждой крупной операцией требуется свежий замер. Сборка, загрузка, установка, первый вход и откат версии 0.7 отложены по запросу пользователя. Предыдущий ISO 0.6 проверялся только до Windows Setup.

В 0.7 не проверены компиляция Rust и C++, разрешение политики запуска Windows PowerShell, WinForms на LTSC, настройка Shell для профиля, интеграция драйверов и чтение счётчиков. Прямой вывод GDI+ при больших перерисовках требует визуальной проверки на мерцание. Панель не заменяет весь API системного трея. Сравнение FPS, RAM и занятого диска отсутствует.

## Ограничения и история замеров до 0.7

| # | Ограничение | Комментарий |
|---|---|---|
| 1 | Baseline чистой LTSC 2024 не снят | Core X minimal в VM измерен (`PERFORMANCE.md` 3.1), но сравнивать пока не с чем: нужен второй прогон с оригинальным ISO в тех же условиях (WHPX, 3 ГБ, 4 vCPU) |
| 2 | Evaluation LTSC, 90 дней | на рабочем столе «Windows License is expired»: образ 2024 года; для релиза нужна лицензия |
| 3 | Core X Desktop 0.6 | Только основной экран, RU, запуск EXE и навигация. Нет полного управления файлами и трея. Обои восстановлены из небольшого референса, возможны артефакты на крупных дисплеях. |
| 4 | FPS / 1% low / 0.1% low без источника кадров | `cx-bench frames` считает статистику из готового лога (plain или PresentMon CSV с `msBetweenPresents`); ETW-сборщик — задача Gaming Engine |
| 5 | Input latency не измеряется | нужен LDAT-класс оборудования или ETW-источник; в контрактах поля нет |
| 6 | Старый диск ВМ сохранён | Перед созданием следующего диска повторно оценить свободное место и резерв для роста |
| 7 | 7 модулей minimal-профиля не дали совпадений при удалении | в LTSC 2024 компоненты отсутствуют или имеют другие имена; проверить в загруженной системе не удалось — коллектор работал без прав админа |
| 8 | `build\` создан UAC-сборкой с ACL только для администраторов | обычный шелл не может писать в `build\`; обход: `run\verify`, `run\target`, `CARGO_TARGET_DIR`; лечится `icacls` от админа вне песочницы |
| 9 | DSH-песочница не даёт писать в существующие файлы репозитория | `Cargo.lock` пересоздан cargo; новые файлы в корне и `run/` пишутся. На проект не влияет, только на локальные запуски |
| 10 | Процессы из sandbox-сессии видны не полностью (19 в снимке cx-bench) | число процессов на хосте из песочницы не показательно; в VM коллектор работает вне песочницы |
| 11 | WHPX: предупреждение `Failed to set register 00002095, hr=c0350005` | не фатально; с 3 ГБ RAM и 4 vCPU WHPX-прогон завершился за ~13 минут (TCG остановлен на 58%) |

## Известные дефекты

| # | Дефект | Статус |
|---|---|---|
| 12 | `build-elevated.ps1` возвращал exit 1 при успешной сборке | код выхода переписан на `$?`; повторно не проверялось |
| 13 | Список процессов NT-бэкенда не отдаёт память защищённых процессов | by design: `restricted = true` |
| 14 | `vm-screenshot.ps1` давал перепутанные цвета (R/B) | исправлено: байтовый разбор PPM-заголовка (`ReadChar` сдвигал данные на байт) |
| 15 | Коллектор VM не мог достучаться до хоста: `-net none` | исправлено: user-mode networking + e1000e, порт сервера 18080 |
| 16 | Жёсткие пути `D:\sherlock` после переименования папки | исправлено на repo-relative/`D:\windowsx` |
| 17 | `FirstLogonCommand` не сработал: скачивание коллектора в `C:\CoreX-collect.ps1` запрещено UAC-фильтрованному пользователю | `autounattend.xml` исправлен на `C:\Users\Public\CoreX-collect.ps1`; verify-ISO нужно пересобрать. В текущей VM коллектор запущен вручную (Run → `powershell -ep bypass -f C:\Users\Public\c.ps1`) |
| 18 | Коллектор без прав администратора: `installedCapabilities`/`enabledFeatures`/`provisionedAppx` пусты | запускать коллектор elevated или собирать эти данные офлайн из WIM |
| 19 | Коллектор сам попадает в замер (`powershell` 98→180 МБ) | учитывать при сравнении; в следующей версии — измерить без него или вычитать |

| 20 | `LocalAccount`/`AutoLogon` в unattend: порядок элементов XSD | `Group` после `Name` проигнорирован → `corex` не администратор; исправлено в `installer/vm/answer-full.xml` |
| 21 | `vm.ps1`: `Move-Item` ISO в `build/out` — Access denied | ACL каталога; ISO копируется вручную, манифест `.json`/`.sha256` не создаётся |
| 22 | `cl` D8018 при сборке | системный `C:\...\Temp` не пишется; задавать `TEMP`/`TMP` = `D:\windowsx\run\tmp` |
| 23 | `FirstLogonCommands` в LTSC 2024 не сработали (A и B) | причина не установлена; коллектор запускается вручную через Win+R |
| 24 | `Optimize.ps1` из Win+R без повышения | `sc config` требует администратора; в specialize запускается от SYSTEM |

| 25 | Установщик PE (wimlib) ставит Windows, но ~11 мин при 4 vCPU | LZX-apply ~6 мин; цель 5 мин не достигнута; варианты — XPRESS/несжатый WIM или VHDX-развёртывание |
| 26 | `corex` не в Administrators (`LocalAccount` Group игнорируется) | обход: `schtasks CoreXAdmin` (SYSTEM, onlogon), не проверен |
| 27 | Тема/обои не применяются из Default NTUSER | обход: `RunOnce theme.cmd` в HKCU, не проверен |
| 28 | `oscdimg` под `vm.ps1` зависает на 99% (ISO без PVD) | собирать ISO вручную; `FirstLogonCommands` снова не сработали |
| 29 | wimlib apply однопоточный: LZX 49 МБ/с на хосте, ~42 в VM; XPRESS медленнее (34,8) | apply ≈4 мин; несжатый WIM или VHDX |
| 30 | `schtasks CoreXAdmin` не создался в specialize | заменено на `net user corex` + `net localgroup administrators` в `windows.cmd` (не проверено) |
| 31 | `theme.cmd` копировался в `CoreX\installer\vm\` | исправлено: в `CoreX\theme.cmd` (не проверено) |
| 32 | `vm.ps1` использовал `efisys.bin` → OVMF ждал «Press any key» | исправлено на `efisys_noprompt.bin` |
| 33 | Установка B13 из несжатого WIM: apply ~2:30, всего ~11:09 (post-reboot ~6:40) | цель 5 мин не достигнута; VHDX-режим или отключение OOBE-проверок |
| 34 | B13: фиксы проверены — тема (RunOnce), обои (после релогина), `corex` в Administrators (`net user`/`net localgroup`), политика | 26–27, 30–31 закрыты; обои только после релогина |
| 35 | C: Shell=cx-init в Default NTUSER (specialize) ломает OOBE («Why did my PC restart?») | Shell ставится `RunOnce glass.cmd` после OOBE + рестарт (C15 — работает) |
| 36 | C15 boot: `setup.exe` 806 МиБ (временный OOBE-остаток) | к idle10m ушёл; C-замеры — по idle10m |
| 37 | PE-мастер: на экране apply карточка «Проверьте параметры» разваливалась (обрезанная полоса, фон обоев) | гонка перерисовки GDI+ при частом прогрессе; исправлено offscreen-буфером + перерисовкой каждые 2% (C17 — проверено) |
| 38 | WinDefend защищён (PPL/Tamper): `sc config`/Start=4 не проходят даже от SYSTEM | обход: удалить MsMpEng.exe/MpCmdRun.exe/MpDefenderCoreService.exe в specialize (C20 — Defender off); служба WinDefend остаётся в ошибке |
| 39 | Цель 5 ГиБ: диск 16,2 ГБ; Compact state вкл., но Used не упал | разобрать по папкам (WinSxS/обновления/pagefile/Edge), WU-обновления в OOBE, уменьшить pagefile |
| 40 | Цель 500 МиБ со стоковым explorer недостижима: SearchHost 180 + explorer 145 + StartMenu 113 + dwm 85 + svchost ~105 = >600 только в топе | либо 500 МиБ только с собственным лёгким Shell (CoreX.Shell/cx-shell), либо принять ~1,2–1,4 ГиБ для стокового explorer |
| 41 | `measure.cmd` (VM-замер) зависал: BOM в .cmd + `iwr -UseBasicParsing`; на входе открывалось окно cmd | Stage пишет .cmd ASCII без BOM; Run-ключ CoreXMeasure убран из answer-full; коллектор запускается вручную |

| 42 | C37: Start Menu Styler и Notification Center Styler не внедряются в `StartMenuExperienceHost`/`ShellHost` — «Пуск» и быстрые настройки серые; Taskbar Styler работает | **закрыто в C38**: `windhawk_setup_offline.exe /S /STANDARD` в postsetup + Mods + `windhawk.reg` + рестарт; подтверждено C41–C46 |
| 43 | C37: в чистом образе закреплённые на панели задач приложения с пустыми иконками (нет `.lnk` в Quick Launch) | **закрыто в C42–C46**: `.lnk` в `theme.ps1`, `taskband.reg` в helper после `taskkill`, копирование `start2.bin` |
| 44 | C37: OOBE виснет на «Still working…» (>10 мин), нужен `system_reset` | **закрыто в C41–C46**: причина — `theme.cmd` убивал explorer во время OOBE; helper в сессии пользователя. C46: OOBE → стол ≈4:20 |
| 45 | C37: в строке 3 мастера старый текст «Core X Shell (Oxid Glass + Rust Explorer)» | **закрыто в C38**: «Core X Shell (Matte Black + Windhawk)» |
| 46 | C37: watermark «Windows 11 Enterprise LTSC Evaluation» остаётся | нет лицензии; честно указано (остаётся в C46) |
| 47 | C37: нет чистых замеров boot/idle10m; `mem-debug.json` снят в отладочной VM с полным `UI`+`Compiler` и PowerShell | **boot C46 чистый** (1274 МБ с коллектором / ≈1163 без, 82 проц., 261/57 служб, диск 9681 МБ); idle10m 1523 МБ испорчен обслуживанием/WU — см. дефекты 48–49 |

## Правило

Любой новый блокер обязан попасть сюда в тот же день, когда обнаружен.


## 2026-12-24 · C65

* **GameInput решён**: GameInputRedist.msi из NuGet Microsoft.GameInput 4.0.302 установлен в postsetup; GameInputSvc Running.
* **TCUI решён**: CoreXTrim с `/it` ставит TCUI/Terminal в сессии пользователя; C65 проверен, TCUI Status OK.
* C65 проверен полным циклом; GameInput/TCUI/Store/GamingServices/WU подтверждены. StartMenu/SearchHost всё ещё возвращаются при открытии «Пуска» WinRust (память с Пуском ~1.9 ГБ).

* C66: IFEO для SearchHost установлен, но Windows всё равно запускает SearchHost при поиске в «Пуске» WinRust; в покое CoreXTrim его убивает.

## Ultra (C69/C70)
- Кнопка «Вернуть Store»: исправлен `store.ps1` (`$pkgs += ,@(...)`), иначе пакеты не находились (`missing M`). Проверено в C69 после подмены скрипта.
- C70: `build/out/CoreX-11-0_70-c.iso`, SHA-256 `e7baba74524c533521cf2557e74032fd45bdf37638ff5cc1276997c92208bac4`.
- C70 показал BitLocker Enabled: feature-блок postsetup выполнялся после WinSxS ResetBase. В C71 блок перенесён до ResetBase; проверить BitLocker/Speech на C71.
- BitLocker: DISM /Disable-Feature (с /Remove и без) даёт 0x800f0813 на LTSC. Функционально отключён: BDESVC disabled + FVE\DisableFVE=1 (C72); feature state остаётся Enabled. WinSxS не удаляется полностью — только StartComponentCleanup /ResetBase.

## 2026-12-25 · C73–C80 и открытые дефекты (перед Этапами A–B)

Замеры C73–C80 и X-Lite на одной VM (8 ГБ RAM, 4 vCPU, WHPX) — в [docs/measurements/2026-12-24-XLite/README.md](docs/measurements/2026-12-24-XLite/README.md):
- X-Lite Micro 11 24H2 V2 SE: 0,8 ГБ, 45 процессов; C75 ~1,8 ГБ; C77 ~1,9 ГБ (kill-loop не удерживает StartMenu); C79 ~1,8 ГБ (стоковый Explorer без WinRust — память не изменилась, 53 службы svchost / 856 МБ); C80 ~1,8 ГБ, 49 служб svchost / 713 МБ, `SearchHost` 176 МБ и `StartMenuExperienceHost` 100 МБ возвращаются.
- C80 собран из базы Windows 11 Enterprise LTSC 2024 Evaluation x64, build 26100.1742. ISO `build/out/CoreX-11-0_80-c.iso`, 6 036 285 440 байт, SHA-256 `a6991fc719d21112d6a720ef66d953c07c932328fd5149ce3bbc6431598c7895` (сверено 25.12.2026).
- В C73–C80 изменены (закоммичены в C80): `installer/pe/main.cpp` (10-й флажок «WinRust shell», включён по умолчанию; запись `keep_winrust`), `installer/vm/postsetup.cmd` (чтение `keep_winrust`; пропуск WU-блока при `keep_wu=1`; пропуск Edge-purge при `keep_edge=1`; отключение 18 фоновых служб + Xbox/Store/per-user по флагам; `ServicesTrim=1`; ярлыки Core X Components при `keep_winrust=0`), `installer/vm/activate.cmd` (не глушит `wuauserv` при `keep_wu=1`), `installer/vm/trim.cmd` (3-проходный kill-loop, C77), `installer/vm/shell/shortcuts.ps1` (ярлык Core X Components на рабочем столе, C75), `settings/CoreXComponents.ps1` и `shell/components/src/main.rs` (+8 тумблеров: Print Spooler, WER, Remote Registry, Media Sharing, Game DVR, Hibernation, Windows Search, Background services; всего 21 строка).
- `MAS_AIO.cmd` удалён антивирусом хоста из `run\shellpayload-c56` 25.12.2026 в 01:44:45 (Defender ThreatID 2147916991). В ISO C80 файл есть; для пересборки нужна повторная загрузка и SHA-256 pin.

Открытые дефекты (закрыть на Этапах A–B; нумерация этапов из плана 0–F):
1. `components.cmd` читает только `postsetup.cmd` и `activate.cmd`; `provision.cmd` (specialize) безусловно сносит Defender-бинари (`Strip.ps1`), блокирует WU (`wublock.cmd`), `OneDrive` и `WSearch`. `keep_defender=1` не восстанавливает удалённые бинари (только `sc config auto` + удаление политик). **Закрыт в C (25.12.2026):** `Strip.ps1`, `wublock.cmd`, `trim.cmd`, `winrust.cmd`, `windows.cmd`, `CoreXComponents.ps1`, `Control.ps1`, `Status.psm1`, `Services.psm1`, `Optimize.ps1`, `policy.json`, `Pagefile.ps1` удалены из репозитория и payload; активный путь — `cx-setup.exe` → `corex-offline apply` → `CoreXEngine.ps1`/каталог; Defender только `Start=4`+политики, без файловых операций.
2. `keep_wu=1` и `Restore-WU` не снимают hosts-блок, firewall-правила `CoreX-WU-Block`/`CoreX-DO-Block`/`CoreX-USO-Block` и отключённые задачи; `trim.cmd` при каждом входе снова глушит `wuauserv`; `provision.cmd` вызывает `wublock.cmd` до чтения флагов. **Закрыт в C (25.12.2026):** legacy `wublock.cmd`/`trim.cmd`/`winrust.cmd`/`windows.cmd` удалены; WU-блок/разблокировка, задачи и hosts/firewall выполняются симметричными ops каталога (`windows_update`) через движок; Pester проверяет возврат hosts/служб при UndoLast/RestoreAll.
3. BitLocker (`BDESVC` disabled + `DisableFVE=1`) отключается безусловно даже при `keep_features=1`. **Закрыт в C (25.12.2026):** безусловный legacy-`Strip.ps1` удалён; BitLocker — модуль каталога (`bitlocker`) с явным выбором и обратимыми ops.
4. При `keep_winrust=0` всё равно пишутся IFEO `SearchHost.exe` (в конце `postsetup.cmd`) и ярлыки WinRust (`shortcuts.ps1`); `CoreXTrim` не создаётся. **Закрыт в C (25.12.2026):** IFEO/`trim.cmd`/`CoreXTrim` отсутствуют в активном пути и payload; WinRust и ярлыки ставит модуль `shell_winrust_only`/движок только при выбранном shell-режиме.
5. Статус WinSxS в `CoreXComponents.ps1` проверяется по `ClearPageFileAtShutdown` вместо реального состояния Component Store. **Закрыт в C (25.12.2026):** `CoreXComponents.ps1` удалён; UI читает `state.json`/нативные статусы и показывает источник, WinSxS-статус больше не выдумывается.
6. Нет подтверждения перед `diskpart clean` в установщике и перед удалением компонентов в приложении. **Закрыт в B (25.12.2026) и C:** модальное подтверждение с именем/размером `PhysicalDriveN` перед `diskpart clean`; в приложении — подтверждение перед Apply (список включаемых/отключаемых модулей, ISO, необратимые, перезагрузка), UndoLast и RestoreAll (25.12.2026).
7. `selDisk` в `installer/pe/main.cpp` — сжатый индекс массива найденных дисков, а не реальный номер `PhysicalDriveN`; при пропуске номера `diskpart clean` сотрёт не тот диск. **Закрыт в B (25.12.2026):** UI и `diskpart` используют реальный номер `PhysicalDriveN`; проверено на Run A/B (`select disk 0`, PhysicalDrive0).
8. Фоновые службы отключаются безусловно (18 служб + Store/Xbox/per-user) и ломают Store/Xbox/Defender; флага в установщике нет. **Закрыт в C (25.12.2026):** legacy-`postsetup.cmd`/`Strip.ps1`/`wublock.cmd` больше не управляют службами; фоновые/per-user/Store/Xbox — модули каталога и профили, UI позволяет включать/выключать их пакетно с учётом `conflicts` (Store снимает `app_user_services`); в свежей B-установке Store восстанавливается из vault.
9. Захардкоженный админ `corex/CoreX!123` в `answer-full.xml`, `provision.cmd`, `postsetup.cmd`, `winrust.cmd`, `DefaultPassword` в офлайн-хайве (`main.cpp`), `/rp CoreX!123` в задачах. **Закрыт в B (25.12.2026):** учётные данные вводятся в `cx-setup.exe`; шаблон `answer-full.xml` использует токены, `provision.ps1` создаётся установщиком и самоудаляется, задача `CoreXPostSetup` регистрируется без `/rp` (AtLogOn, Interactive, Highest, SID); автологин — отдельная опция; `DefaultPassword`/`DefaultUserName` при выключенном автологине отсутствуют, при включённом `DefaultPassword` тоже отсутствует после входа; legacy `windows.cmd`/`winrust.cmd` очищены.
10. Рассинхрон README/IMPLEMENTATION/KNOWN_ISSUES закрыт в C80 (обновлены), но воспроизводимого скрипта сборки C80 нет; `image_builder/build.ps1` и `image_builder/vm.ps1` устарели; `scripts/vm-launch.ps1` по умолчанию TCG/6144 МБ/C55. **Открыт частично (доки — закрыто, сборка — Этап 7/F):** Stage C не менял сборку ISO; полный C-ISO/`build/out` и единый `Build-CoreX.ps1`/CI — Stage F.
11. UTF-8 без BOM в `.ps1` с кириллицей (`settings/CoreXComponents.ps1`, `system/services/Strip.ps1`, `deployment/Stage.ps1`) ломает PS 5.1 при прямом запуске из репозитория; в payload `Stage.ps1` перезаписывает их с BOM. **Закрыт в C (25.12.2026):** проблемные legacy-`.ps1` удалены; `CoreXEngine.ps1/.psm1`, `Stage.ps1` и thin-cmd — ASCII, `theme.ps1` пишется с BOM; `tests/run.ps1` синтаксис/модули/Pester зелёные.

**Stage B (25.12.2026):** помимо #6/#7/#9 в `cx-setup.exe` реализованы каталог прямо в WinPE, 4 профиля + «Не убирать», 3 shell-режима, детали модулей, выбор WIM-индекса, опциональные драйверы/ключ продукта, SHA-256 до разметки, подтверждение очистки, защита установочного носителя, `corex-offline apply` в WinPE. Приёмка — две чистые установки из финального B-ISO (ultra_light/WinRust-only/автологин выкл и custom+Store/Light Explorer/автологин вкл): `VerifySelection ok=true, 96 условий, diffs=0`. Подробно — [docs/measurements/B/README.md](docs/measurements/B/README.md). На момент B открывались #1–5, #8, #11 (Stage C) и #10 (сборка, Stage F); в C закрыты #1–5, #8, #11, остаётся #10 (сборка, Stage F); ограничения B (WIM 2 только UI, драйверы/ключ без реальных данных, USB-HDD защита не проверялась в QEMU) — в README B.

**Stage C (25.12.2026):** закрыты #1–5, #8, #11; `CoreXComponents.exe` переписан на нативный Rust/Win32-центр (каталог, зависимости/конфликты, три shell-режима, RAM-дельта, «Требуется ISO», подтверждения, история, прогресс; ноль фона), действия идут через `corex-ti.exe`/`CoreXEngine.ps1` с `-Phases all`, `-VerifyDrift`, `-UndoLast`, `-RestoreAll`, `-VerifyAll`. Приёмка — свежая B-установка в QEMU (видимое окно): `VerifyDrift mode=state 96/0`; после `RestoreAll` и повторного `RestoreAll` (Windows сбросил `DoSvc` 3→2 после ребута) — `VerifyAll 135/0`, `VerifyDrift mode=baseline 135/0`; `UndoLast` возвращает изменения и сохраняет `restoredAll`; после закрытия окна процессов/служб/задач нет. Отчёты/скриншоты — [docs/measurements/C/README.md](docs/measurements/C/README.md). Ограничения C: полный C-ISO не собирался (payload доставлен тестовым ISO, Stage.ps1 проверен стейджингом; `build/out` — Stage F); UAC на каждое действие; `feature_get`/appx нативно могут быть Unknown (fallback `state.json`); per-user `Name_<hex>` эфемерны и не проверяются в baseline (checked=135); после ребута Windows может сбросить Start служб — Apply лечит self-heal, для RestoreAll нужен повторный RestoreAll/VerifyDrift; `tests/run.ps1` advisory preflight всё ещё печатает ACL `build\logs`, но exit 0; `tag=self-heal` не выводится в UI-истории.

Дополнительно (вне списка 11): legacy-`CoreXComponents.ps1` с `Disable-Feature -Remove`, `Restore-BackgroundServices` без запуска служб, `Remove-Edge` без бэкапа и `Remove-Defender` через `sc config` удалён в C; активный путь — каталог/`CoreXEngine.ps1`/`corex-offline` (feature_disable без `/Remove`, Edge через quarantine-бэкап, Defender только `Start=4`+политики).

## 2026-12-25 · M0 (атрибуция RAM) — факты и ловушки

Отчёт: [docs/measurements/M0/README.md](docs/measurements/M0/README.md), срезы и `environment.json` — там же.

* **Первый бут после `postsetup` завышен.** C80 `Used` 1701,69 → 1339,59 МБ после перезагрузки; C79 1825,96 → 1322,75 МБ; `KernelPaged` 409,84 → 170,91 и 396,36 → 104,21 МБ. Причина — остаточный kernel paged pool после DISM `/ResetBase`, `compact` и удаления компонентов. Замеры для решений (M1/M2/E) снимать после перезагрузки или холодным стартом; «1,8 ГБ» первого бута — не устойчивое состояние.
* **WinRust — второй владелец настроек.** При установке WinRust ставит `HKLM\SYSTEM\CurrentControlSet\Control\SvcHostSplitThresholdInKB = 0x4000000` (64 ГБ), меняет `DoSvc`, `InventorySvc` и хранит бэкапы в своём state-ключе (`run/WinRust/src/install/explorer.rs`, `apply_service_trim`). После перезагрузки C80: 25 `svchost` / 454,8 МБ против C79 48 / 671,3 МБ (−216,5 МБ WS, −23 процесса). На этапе A нужно согласовать это с `baseline-offline.json`/`CoreXEngine`, иначе два движка будут перезаписывать настройки друг друга.
* **Расположение `SvcHostSplitThresholdInKB`:** `HKLM\SYSTEM\CurrentControlSet\Control` (не `...\Memory Management`). Первая версия коллектора читала не тот ключ; исправлено (SHA-256 коллектора `590a49f4…c546`). Значения: C80 `0x4000000`, C79 `0x380000` (дефолт), X-Lite `0x8000000`.
* **VBS/HVCI в C80/C79 уже выключены** (`VirtualizationBasedSecurityStatus = 0`, `SecurityServicesRunning = [0]`, строки `hypervisorlaunchtype` в `bcdedit` нет) — ожидаемых 150–300 МБ из M1 там нет. `MemoryCompression = False`, `PageCombining = False` у всех трёх; A/B `Disable-MMAgent -MemoryCompression` на C80 не даст эффекта. X-Lite: запрос `Win32_DeviceGuard` завершается `Provider load failure`.
* **WinRust vs стоковый Explorer (C80 vs C79 после ребута):** `Used` 1339,59 vs 1322,75 МБ (+16,8). Порог экономит 216,5 МБ WS в `svchost`, `trim.cmd` убивает `SearchHost` (175,0 МБ), нет `explorer` (149,1 МБ), но WinRust-стек добавляет 133,1 МБ (`topbar` 35,4, `rs-launcher` 28,6, `ShellAppRuntime` 27,3, `rust-explorer` 17,2, `rs` 13,1, `rs-shell` 7,2, `reshell` 4,2), ядро +86,0 МБ, `TiWorker` +34,2, `Registry` +20,5. **Сумма WS не аддитивна с `Used`:** экономия оболочечных WS в значительной мере приходится на общие страницы. В M2 измерять `Used`, а не сумму WS.
* **X-Lite грузится только в BIOS** (UEFI под OVMF: `failed to start Boot0002 UEFI QEMU DVD-ROM ... Time out`, затем PXE). C80/C79 — UEFI. Зафиксировано в `xlite.json` (`note`) и `environment.json`; скриншот `xlite-uefi-boot-fail.png`.
* **`poolmon.exe` отсутствует** в C80, C79 и X-Lite — per-tag pool не собирался (в JSON `poolmon.available=false`). Топ драйверов по `driverquery /v` (Paged Pool) одинаков: DXGKrnl 2,70 МБ, Ntfs 2,18, cht4vbd 1,37 (Stopped), ReFS 0,78 (Stopped), PEAUTH 0,55, fvevol 0,52. Разница kernel pool — системный paged pool, не драйверы.
* **Per-user службы** нормализованы (`baseName` без `_<hex>`); C80/C79 — 24 экземпляра, X-Lite — 22. X-Lite держит `CDPUserSvc` и `cbdhsvc` запущенными, Core X их отключает.
* **Артефакты M0:** `c80.json`, `c79.json`, `c79-firstboot.json`, `xlite.json`, `xlite-reg.json`, `xlite-svchost-probe.json`, `summary.md`, `environment.json`. Полный JSON C80 первого бута не сохранён (перезаписан замером после ребута); его значения — только в отчёте (из консольного вывода 02:34) и в `c80-postsetup.txt`.
* **C80 после ребута снят при работающем `TiWorker` (70,5 МБ) и `Registry` 98,9 МБ** — возможное завышение kernel pool/`Used`; проверить в E (3 холодных старта на 8 и 4 ГБ).
* **qcow2 сохранены:** `run/m0-vms/{c80,c79,xlite}/disk.qcow2` (13,0 / 14,6 / 8,3 ГБ). Свободно на D: ~29 ГБ.
* **`MAS_AIO.cmd`** всё ещё отсутствует в `run/shellpayload-c56` (карантин Defender хоста 25.12 в 01:44:45, ThreatID 2147916991); перед сборкой нового ISO вернуть и закрепить SHA-256.

# Core X — передача состояния C55 (23.12.2026, ~18:25)

Кратко: ветка Core X OS с оболочкой **WinRust v0.8.8** (Core X Shell). Построена и установлена тестовая сборка **C55**,
но пост-установка не завершена, а в payload C55 не попали конфиги WinRust. Ниже — что лежит в архиве,
как запустить VM и что осталось сделать до финального ISO.

## Что в архиве `D:\CoreX-C55-backup.zip` (корень `CoreX-C55/`)

| Путь | Что это |
|---|---|
| `README.md` | этот файл |
| `VM/disk.qcow2` | диск установленной VM C55 (40 GiB виртуально, ~10.15 GiB файл) |
| `VM/launch-vm.ps1`, `VM/run-vm.cmd` | запуск VM в видимом окне QEMU (TCG) с монитором 4449 и QMP 4450 |
| `VM/reports/boot.json`, `diag.json` | замер загрузки и диагностика гостя (на 18:09) |
| `VM/screenshots/c55-*.png` | скриншоты прогона C55 |
| `VM/logs/` | логи QEMU и report-сервера |
| `VM/tools/vm-key.py`, `vm-type.py`, `vm-click.py` | управление гостем через HMP/QMP (клавиши, ввод текста, мышь) |
| `ISO/CoreX-11-0_55-c.iso` | тестовый ISO C55 (= `run/CoreX-11-0_55-c/image.iso`) |
| `ISO/CoreX-11-0_55-c.iso.sha256` | SHA-256 ISO C55 |
| `Payload/WinRust-v0.8.8-official.exe` | официальный WinRust v0.8.8, 35 865 088 байт, sha256 `45120ae4…a7194c` |
| `Payload/shellpayload/` | конфиги и скрипты WinRust из `run/shellpayload` (без старого WinRust.exe) |
| `Payload/BraveSetup.exe`, `Payload/MAS_AIO.cmd` | установщик Brave (стаб 1.2 МБ) и MAS AIO |
| `Payload/diag.txt` | гостевая диагностика (загружается через http-сервер 18081) |
| `Source/` | снимок исходников проекта (без `run/`, `build/`, `tools/`, `target/`, `_iso/`, `.git/`), включая `git-diff.patch` и `git-status.txt` |

## Текущее состояние

- **Задача**: заменить стоковый Shell на WinRust v0.8.8 (Core X Shell), одна оптимизированная игровая/рабочая
  конфигурация (без пресетов), сохранить Store, GamingServices, GameInput, Xbox Identity/TCUI, DirectX,
  VC++/.NET/WebView2, Brave; убрать Edge, Windhawk, лишние Appx/службы/фоновые задачи, SearchHost;
  Defender и Windows Update выключены; установщик — 2 шага (язык → выбор диска), без выбора оболочки;
  активация TSforge на 90 дней; все тесты/установка — в видимом окне VM; на выходе финальный ISO,
  замеры и документация.
- **C55 ISO** (`run/CoreX-11-0_55-c/image.iso`, 5 330 839 552 байт, sha256 `94bb9e0e…12a206a7`):
  - ядро: LTSC 26100 (`run/source07`), кастомный `boot.wim` с установщиком `cx-setup.exe`
    (`installer/pe/main.cpp` в C55 был ещё со старым выбором оболочки; в рабочем дереве уже переписан на 2 шага);
  - payload `sources\$OEM$\$$\CoreX` собран из **`run/whpayload`** (эпоха Windhawk): внутри мусор
    (`Engine/`, `Mods/`, `windhawk*.exe`, 149 МБ `windhawk_setup_offline.exe`, `start2.bin`, `taskband.reg`),
    **нет** конфигов WinRust (`style.txt`, `glass.txt`, `colors.txt`, `floating.txt`, `bar-opacity.txt`,
    `bar-size.txt`, `ui-font.txt`, `lang.txt`, `options.cmd`, `shortcuts.ps1`, `corexbar-task.ps1`, шрифтов Inter).
    Поэтому `shell-install.cmd` при запуске вышел бы с кодом 3 (`no-config`), а задача `CoreXShell` вообще
    нигде не регистрируется — файл `shell-install.cmd` сейчас мёртвый код.
- **VM C55**: установлена и загружается до рабочего стола (TCG). Вход: пользователь `corex`, пароль `CoreX!123`.
  - Windows 11 Enterprise LTSC Evaluation, build 26100, RAM 8 ГБ (в TCG запускали с `-m 6144`), занято ~15.6 ГБ диска.
  - `C:\Windows\CoreX\provision.log` — ОК (WSearch отключён, задачи созданы, `shell.mode=corex`).
  - `postsetup.log`: 15:00:06 start → 15:00:52 desktop-ready → wu-block → winsxs → winre → cleanup →
    compact (28426 файлов, 1.7:1) → 15:02:48 `poststrip` (`Strip.ps1 -Apply -Aggressive`), и на этом всё:
    QEMU был убит 18:19 (гость ~15:19). До `tasks-off`, `winrust`, `brave`, `activation`, `done`, `reserved`,
    `cleanup`, `end` дело **не дошло**. Задача `CoreXPostSetup` не удалена (удаляется только на `done`),
    поэтому при следующем входе в систему она запустится заново с начала (лог перезапишется).
  - `Program Files` на 18:09 — только стоковые папки; `C:\ProgramData\WinRust` и Brave отсутствуют; Edge ещё на месте.
  - VM погашена жёстко (Stop-Process). При следующей загрузке возможен replay NTFS-журнала/экран восстановления.
- **Что уже поправлено в рабочем дереве, но не собрано в ISO**:
  - `installer/pe/main.cpp` переписан на 2 шага (Язык → Диск и установка), диски перечисляются через
    `\\.\PhysicalDriveN`, `shell.mode` всегда `corex`; `--render` принимает шаги 0..1. Не компилировался.
  - `installer/vm/shell/` содержит конфиги WinRust (без WinRust.exe).
  - `run/shellpayload/` содержит конфиги, `shortcuts.ps1`, `options.cmd`, `corexbar-task.ps1`, шрифты Inter —
    но там лежит **другой** `WinRust.exe` (30 177 280 байт, sha256 `c48d9800…`), не официальный v0.8.8 (35 865 088 байт).
  - `run/winrust-dl/WinRust.exe` и `run/whpayload/WinRust.exe` — официальный v0.8.8
    (sha256 `45120ae438ce2d620e1a6bbf9eaa1e5a56ac0c5d5a9952b6f7ede60fe8a7194c`).

## Как запустить VM

Нужны QEMU 11.2 (`D:\windowsx\tools\qemu\qemu-system-x86_64.exe` + `share\edk2-x86_64-code.fd`).
Из распакованного архива:

```powershell
cd CoreX-C55\VM
powershell -NoProfile -ExecutionPolicy Bypass -File .\launch-vm.ps1
```

или двойной клик по `run-vm.cmd`. Параметры скрипта: `-Qemu <путь>` (если QEMU в другом месте),
`-Disk`, `-MemoryMB 6144`, `-Cpus 4`, `-MonitorPort 4449`, `-QmpPort 4450`.

Важно:
- **Только TCG**: `-accel tcg,thread=multi -cpu max -smp 4 -m 6144 -machine q35`. WHPX на этой машине
  либо висит на TianoCore (`-cpu max`), либо молча умирает через ~10.5 минут (`-cpu host`,
  в логах `WHPX: Failed to set register 00002095, hr=c0350005`). TCG грузится ~3 минуты до логина и надёжен.
- Окно `-display gtk` должно быть видимым (требование задачи — все тесты в видимом окне).
- Логин: `corex` / `CoreX!123`. Раскладка по умолчанию РУС → перед вводом команд `Alt+Shift` (в трее должно быть ENG).
- После входа автоматически стартует `CoreXPostSetup` (перезапуск postsetup с начала).

### Управление гостем с хоста

- HMP-монитор: `127.0.0.1:4449`, QMP: `127.0.0.1:4450`.
- `python VM\tools\vm-key.py --port 4449 '@sendkey alt-shift' WAIT '@sendkey meta_l-r'` — Win+R и т.п.
- `python VM\tools\vm-type.py --port 4449 --delay 0.08 'текст'` — заменить содержимое поля ввода.
- `python VM\tools\vm-click.py 1073 775` — клик мышью по координатам окна 1280×800 (через QMP).
- Скриншоты: `powershell -File D:\windowsx\scripts\vm-screenshot.ps1 -Name shot -Dir <папка> -MonitorPort 4449`.

### Серверы на хосте (гость видит хост как `10.0.2.2`)

- **18080**: `powershell -NoProfile -ExecutionPolicy Bypass -File D:\windowsx\scripts\vm-report-server.ps1 -Port 18080 -ReportDir <папка reports>`
  — отдаёт `/collect.ps1`, принимает POST `/report?phase=NAME` → `<ReportDir>\NAME.json`, `/ping` → `pong`.
- **18081**: `cd D:\windowsx\run\WinRust-dl; C:\Python314\python.exe -m http.server 18081 --bind 0.0.0.0`
  — отдаёт `diag.txt`. Важно: `.ps1` этот сервер отдаёт как octet-stream, поэтому использовать `diag.txt`
  (`Copy-Item diag.ps1 diag.txt`) и `iex((iwr('http://10.0.2.2:18081/diag.txt')).Content)`.
- **Грабля**: серверы, запущенные через `Start-Process -WindowStyle Hidden` или `schtasks /create ... /ru SYSTEM`
  из командной строки агента, умирают/не создаются после завершения вызова. Запускать в отдельном
  видимом окне PowerShell/cmd или фоновой задачей агента (`background: true`).

Примеры команд в госте (через Win+R, раскладка ENG):
- замеры: `powershell -NoProfile -Command "iex((iwr('http://10.0.2.2:18080/collect.ps1')).Content)"`
  — `collect.ps1` через 30 с шлёт `boot.json`, через 600 с — `idle10m.json`;
- диагностика: `powershell -NoProfile -Command "iex((iwr('http://10.0.2.2:18081/diag.txt')).Content)"`
  — шлёт `reports\diag.json` (логи CoreX, задачи, Program Files и т.д.).

## Что осталось сделать

1. **Дождаться/проверить завершение postsetup в C55 (для диагностики)** — залогиниться в VM C55, дождаться
   прохождения `poststrip → tasks-off → winrust → brave → activation → done → reserved → cleanup → end`
   в `C:\Windows\CoreX\postsetup.log` (Strip.ps1 -Apply -Aggressive идёт долго, >6 мин; TCG медленный).
   Через 18081/18080 собрать `diag.json`, проверить:
   - `shell-install.log` — ожидаемо отсутствует/не запускался; `ProgramData\WinRust` — пусто (в C55 нет конфигов);
   - `winrust.cmd` установил ли WinRust без конфигов и с какими кодами;
   - Brave: `BraveSetup.exe` 1.2 МБ — стаб, проверьте, установился ли (`Program Files\BraveSoftware`) и есть ли сеть в госте
     (в трее был значок сети с X — проверить `ping 10.0.2.2` / `ipconfig`);
   - активация: `MAS_AIO.cmd /Z-Windows /S` — проверить `slmgr /xpr`, `slmgr /dlv` (TSforge, 90 дней);
   - удалены ли Edge/Windhawk/SearchHost/лишние задачи, выключены ли Defender и WU.

2. **Сделать чистый shell payload для C56** (главная причина провала C55):
   - собрать отдельный каталог (например `run\shellpayload-c56`): официальный `WinRust.exe` v0.8.8
     (35 865 088, sha256 `45120ae4…`), `BraveSetup.exe`, `MAS_AIO.cmd`, конфиги и скрипты из `run\shellpayload`
     (или `installer\vm\shell`), шрифты Inter*; **без** Engine/Mods/windhawk*;
   - `deployment\Stage.ps1` вызывать с `-ShellDir` на этот чистый каталог (а не на `run\whpayload`);
   - пересмотреть `installer\vm\shell\shortcuts.ps1` и `run\shellpayload\shortcuts.ps1`: убрать пины Edge и
     стокового `explorer.exe` (`Windows`), заменить на Brave и `rust-explorer`, проверить пути `rust-settings`,
     `rtaskmgr`, `rust-shortcuts`; в `%APPDATA%\topbar-start.txt` не должно быть Edge.

3. **Починить скрипты первого входа/WinRust**:
   - `installer\vm\winrust.cmd` и `installer\vm\shell-install.cmd` дублируют установку WinRust; выбрать один путь.
     Сейчас `postsetup.cmd` вызывает `winrust.cmd` (без `--lang ru`, без копирования конфигов в
     `C:\ProgramData\WinRust`, без `options.cmd` → `%APPDATA%\topbar-no-store.txt`, без шрифтов Inter,
     без `shortcuts.ps1`, без `CoreXBar`/`topbar`/`rs-overlay`). Task `CoreXShell` никто не регистрирует —
     либо встроить всё в `winrust.cmd`, либо явно ставить/удалять задачу;
   - `installer\vm\theme.cmd` и `theme.ps1` — наследие Windhawk: создают ярлык Edge, импортируют `taskband.reg`,
     запускают `shellrestart.vbs`. Убрать Edge/Windhawk-хвосты, оставить обои/тёмную тему/локаль;
   - при необходимости удалить из `Stage.ps1`/`postsetup.cmd`/`answer-full.xml` упоминания Windhawk;
   - `installer\vm\shell-install.cmd` сейчас падает в `no-config`, если нет конфигов — после чистого payload
     проверить, что путь работает или удалить мёртвый код.

4. **Пересобрать установщик и ISO C56**:
   - проверить компиляцию `installer\pe\main.cpp` (2 шага, без выбора оболочки):
     `image_builder\pe.ps1 -SourceWim run\source07\sources\boot.wim -NewWim <out boot.wim> -Work <work>`
     (нужно ≥3 ГБ на D:, сейчас после распаковки архива места мало);
   - staging ISO: hardlink-копия `run\source07`, заменить `sources\boot.wim`, создать
     `sources\$OEM$\$$\CoreX` через `deployment\Stage.ps1 -Bin run\bincheck -Destination <...> -Profile minimal -ShellDir <чистый payload>`;
   - собрать: `tools\oscdimg\oscdimg.exe -m -o -h -u2 -udfver102 -lCOREX_C56 -bootdata:2#p0,e,b<media>\boot\etfsboot.com#pEF,e,b<media>\efi\microsoft\boot\efisys_noprompt.bin <media> <out.iso>`
     (как в `run\b55-oscdimg.log`), проверить `7z l` (payload, конфиги, `cx-setup.exe`), sha256;
   - установить в VM: в установщике должны быть 2 шага (язык → выбор диска), `shell.mode=corex`.

5. **Проверка после установки C56 (видимая VM, TCG)**:
   - Core X Shell реально активен: topbar, rust-explorer, rust-search, rtaskmgr-in32, rust-settings,
     rust-shortcuts, rust-explorer-app, CoreXBar; конфиги в `C:\ProgramData\WinRust`; язык RU;
   - Edge, Windhawk, SearchHost, лишние Appx/службы/задачи/фоновые задачи удалены;
   - Defender и Windows Update выключены; Store, GamingServices, GameInput, Xbox Identity/TCUI, DirectX,
     VC++/.NET/WebView2 сохранены; Brave установлен и работает; активация TSforge 90 дней;
   - стабильность после перезагрузки (WinRust поднимается сам, `CoreXPostSetup` и `CoreXShell` удалены).

6. **Замеры и финализация**:
   - поднять report server 18080 и в госте выполнить `collect.ps1` → `boot.json` (через 30 с) и
     `idle10m.json` (через 10 мин);
   - снять скриншоты (рабочий стол с Core X Shell, Пуск/поиск, проводник, настройки, диспетчер задач);
   - финальный ISO положить в `build\out\` + `.sha256`; написать `docs/measurements/2026-12-23-CNN/README.md`;
     обновить `DEVELOPMENT_LOG.md`, `PERFORMANCE.md`, `KNOWN_ISSUES.md`; прибрать временные файлы в `run\`;
     остановить QEMU и серверы; **коммит не делать** без явной просьбы.

## Известные грабли

- WHPX нестабилен (см. выше) — только TCG, иначе потеря времени и прогонов.
- `Start-Process`/`schtasks` для серверов не живучи при запуске из инструмента агента; в архиве серверы
  надо запускать отдельными окнами (или фоном).
- Python `http.server` отдаёт `.ps1` как octet-stream → используйте `.txt`.
- Раскладка в госте по умолчанию РУС; `vm-type.py` шлёт `ctrl-a`, `delete`, затем текст.
- Свободное место: до упаковки на D: было ~18.87 ГБ, архив занимает почти всё; после распаковки/удаления
  старого (`_iso` 4.76 ГБ, `run/CoreX-11-0_49..54`, `build/out/CoreX-11-0_52-c.iso`, `tools/qemu10`)
  место нужно освободить под сборку C56 (boot.wim + ISO ~5.3 ГБ + staging).
- Архив — не замена git-репозиторию; коммитов не делалось (ветка `codex/corex-nt`, HEAD `618434d`).

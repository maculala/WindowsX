# Core X OS

**Core X** — сборка Windows 11 Enterprise LTSC 2024 Evaluation x64 (build 26100) с собственным установщиком на WinPE (`cx-setup.exe`, без Windows Setup) и оболочкой **WinRust v0.8.8** (Core X Shell: topbar, rust-explorer, поиск, диспетчер задач, настройки) вместо стандартного Explorer.

> Текущее состояние: **C66** (24.12.2026). WinRust v0.8.8, Store/Xbox/GamingServices, TSforge 90 дней. ISO: `build/out/CoreX-11-0_64-c.iso` (SHA-256 `5035b40a…c0cdf9`). C66 проверен в VM полным циклом. Измерения: `docs/measurements/2026-12-24-C63/ и C66/`.  
> Подробное описание реализации: [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md).

## Что делает Core X

- **Свой установщик вместо Windows Setup**: загрузочный WinPE (`boot.wim`) запускает `cx-setup.exe`; мастер — 2 шага: язык/раскладка (RU+EN или EN) → выбор диска (`\\.\PhysicalDriveN`). Далее автоматически: GPT-разметка (EFI 100 МБ, MSR 16 МБ, Windows), применение образа `wimlib-imagex apply`, копирование payload `$OEM$\$$\CoreX`, запись ответного файла, оффлайн-твики реестра, `bcdboot`, перезагрузка.
- **Core X Shell на WinRust v0.8.8**: `topbar`, `rust-explorer` (замена Explorer и обработчик папок), `rust-search`, `rtaskmgr-win32`, `rust-settings`, `rust-shortcuts`, `debloat`, `purge`. Конфиги (стиль, стекло, цвета, панель, шрифт Inter, язык RU) кладутся в `C:\ProgramData\WinRust`; задачи `topbar`, `rs-overlay`, `reshell` создаёт сам WinRust. Старый `CoreXBar` не запускается.
- **Первый запуск и постнастройка**: `CoreXPostSetup` (логoн-задача) ждёт тему, отключает Windows Update (включая SYSTEM-задачу `CoreXWUBlock`), делает `ResetBase`, удаляет WinRE, сжимает систему Compact OS, запускает `Strip.ps1 -Apply -Aggressive`, гасит лишние задачи, ставит WinRust в интерактивной сессии через задачу `CoreXShell`, удаляет Edge (`purge --apply --edge` + зачистка каталогов), ставит Brave, активирует Windows через MAS AIO (TSforge, 90 дней), отключает Reserved Storage.
- **Оптимизация и приватность**: Defender и Windows Update отключены политиками и службами; убраны лишние Appx, фоновые задачи и телеметрия; урезаны службы по `system/services/policy.json`; Compact OS, отключён гибернация/восстановление.
- **Сохранено**: Store, GamingServices, GameInput, Xbox Identity/TCUI, DirectX, VC++/.NET/WebView2 (EdgeWebView), Brave, Notepad/Calculator/Paint, стандартные утилиты.
- **Удалено**: Microsoft Edge (каталоги `Edge`, `EdgeUpdate`, `EdgeCore`), Windhawk и его моды, SearchHost/WSearch, лишние Appx (Teams, Cortana, WordPad, WMP legacy, Xbox Gaming Overlay и др.), лишние фоновые задачи.
- **Своя системная платформа**: Rust-крейты `kernel_interfaces`, `kernel/nt_backend`, `platform/system` (API, диагностика, IPC, менеджер служб), `performance/engine`, `performance/bench`; PowerShell-модули управления модулями/службами/пакетами; VM-стенд и сборщик метрик.

## Быстрый старт (сборка ISO C56)

Требуется: Windows 10/11 x64, MSVC Build Tools (C++20), PowerShell 7 (`run\pwsh\pwsh.exe`), `wimlib 1.14.5`, `oscdimg`, исходный ISO LTSC 2024 Eval x64, распакованный в `run\source07`, официальный `WinRust.exe` v0.8.8 (`sha256 45120ae438ce2d620e1a6bbf9eaa1e5a56ac0c5d5a9952b6f7ede60fe8a7194c`), `BraveSetup.exe`, `MAS_AIO.cmd`.

```powershell
# 1. payload оболочки (без Windhawk)
#    installer\vm\shell\* + WinRust.exe + BraveSetup.exe + MAS_AIO.cmd -> run\shellpayload-c56

# 2. boot.wim с cx-setup.exe
run\pwsh\pwsh.exe -NoProfile -File image_builder\pe.ps1 `
  -SourceWim run\source07\sources\boot.wim `
  -NewWim run\CoreX-11-0_56-c\boot.wim `
  -Work run\CoreX-11-0_56-work

# 3. staging-дерево (hardlink-копия source07, замена boot.wim) и payload
run\pwsh\pwsh.exe -NoProfile -File deployment\Stage.ps1 `
  -Bin run\bincheck -Destination "<media>\sources\`$OEM`$\`$`$\CoreX" `
  -Profile minimal -ShellDir run\shellpayload-c56

# 4. ISO
tools\oscdimg\oscdimg.exe -m -o -h -u2 -udfver102 -lCOREX_C56 `
  -bootdata:"2#p0,e,b<media>\boot\etfsboot.com#pEF,e,b<media>\efi\microsoft\boot\efisys_noprompt.bin" `
  <media> run\CoreX-11-0_56-c\image.iso
```

Подробные команды и пояснения — в [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md) и [BUILD.md](BUILD.md).

## Проверка в QEMU

```powershell
# видимая VM, только TCG (WHPX на этом хосте нестабилен)
scripts\vm-launch.ps1 -Disk run\CoreX-11-0_56-c\disk.qcow2 `
  -Iso run\CoreX-11-0_56-c\image.iso -Name CoreX-C56

# хостовые серверы для сбора отчётов/диагностики из гостя
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\vm-report-server.ps1 `
  -Port 18080 -ReportDir run\CoreX-11-0_56-c\reports
cd run\WinRust-dl; C:\Python314\python.exe -m http.server 18081 --bind 0.0.0.0
```

Гость: `corex` / `CoreX!123` (только для тестовой VM), хост доступен по `10.0.2.2`. Скриншоты — `scripts\vm-screenshot.ps1` (HMP 4449), управление — `run\vm-key.py`, `run\vm-type.py`, `run\vm-click.py`.

## Структура репозитория

| Путь | Назначение |
|---|---|
| `installer/pe/main.cpp` | GUI-установщик WinPE: язык, диски, GPT-разметка, wimlib apply, payload, Unattend, оффлайн-твики, bcdboot |
| `installer/vm/` | Скрипты первого запуска и постнастройки: `provision.cmd`, `theme.cmd/.ps1`, `postsetup.cmd`, `winrust.cmd`, `tasks-off.cmd`, `wublock.cmd`, `answer-full.xml` |
| `installer/vm/shell/` | Конфиги и шрифты WinRust, `options.cmd`, `shortcuts.ps1` |
| `image_builder/pe.ps1` | Сборка `boot.wim` с `cx-setup.exe` и `winpeshl.ini` |
| `deployment/Stage.ps1` | Формирование allowlist-payload в `sources\$OEM$\$$\CoreX` |
| `system/services/` | `Optimize.ps1`, `Strip.ps1`, `Pagefile.ps1`, `policy.json`, `Services.psm1` |
| `system/modules/`, `system/packages/` | Менеджер модулей и пакетов |
| `platform/system/` | Rust-сервис Core X: API/диагностика/IPC/службы |
| `kernel/`, `kernel_interfaces/`, `performance/` | NT-бэкенд, контракты, движок производительности и бенчмарки |
| `shell/` | Исходники оболочки/арта (включая legacy `corex-bar`) |
| `scripts/` | Сборка, запуск VM, сервер отчётов, утилиты |
| `verification/` | `collect.ps1`, VM-harness |
| `docs/` | Архитектура, планы, handoff, измерения (`docs/measurements/*`), скриншоты |
| `DEVELOPMENT_LOG.md`, `PERFORMANCE.md`, `KNOWN_ISSUES.md` | Журнал разработки, метрики, известные проблемы |
| `ARCHITECTURE.md`, `BUILD.md`, `COMPATIBILITY.md`, `SECURITY.md`, `ROADMAP.md` | Базовая документация проекта |

`run/`, `build/`, `out/`, `*.iso`, `*.wim`, `*.vhdx`, `target/` и `tools/qemu/` в репозиторий не входят.

## Документация

- [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md) — как всё реализовано: установщик, payload, первый запуск, WinRust, оптимизация, сборка, тестирование.
- [ARCHITECTURE.md](ARCHITECTURE.md), [BUILD.md](BUILD.md), [PERFORMANCE.md](PERFORMANCE.md), [KNOWN_ISSUES.md](KNOWN_ISSUES.md), [DEVELOPMENT_LOG.md](DEVELOPMENT_LOG.md)
- [docs/CORE_X_HANDOFF_C55.md](docs/CORE_X_HANDOFF_C55.md) — состояние C55 и план C56
- [docs/CORE_X_FINISH_PLAN.md](docs/CORE_X_FINISH_PLAN.md) — план завершения
- Измерения: `docs/measurements/2026-12-21-C46/` и более ранние серии C26–C46.

## Дорожная карта

- [ ] **C57 — установщик v2**: выбор редакции WIM (index), схемы разделов, загрузка драйверов (`drvload`/DISM), ключ продукта; полный отказ от `Unattend.xml`/OOBE — оффлайн-создание пользователя, локали, автологона и задач силами `cx-setup` (Windows стартует сразу в рабочий стол).
- [ ] Завершить проверку C56 в видимой VM, снять `boot`/`idle10m`, скриншоты, оформить измерения и финальный ISO в `build/out`.
- [ ] Перенести оставшиеся настройки/политики в Core X Control.

## Лицензия и примечания

Учебно-исследовательский проект. Windows 11 и её компоненты — собственность Microsoft; исходный образ берётся из Microsoft Evaluation Center. Тестовые учётные данные `corex / CoreX!123` предназначены только для одноразовой VM и не являются секретом продакшена. Активация в тестовой сборке выполняется MAS AIO (TSforge) исключительно для проверки сценария.

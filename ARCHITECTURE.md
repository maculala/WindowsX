# Core X — Архитектура

**Версия 1.0 · 2026-12-20 · направление после корректировки**
Предыдущая редакция (0.2, 19.12) описывала «урезанную Windows с оболочкой на Rust+egui» и устарела — см. `CORE_X_ARCHITECTURE_AUDIT.md` (факт на 20.12).

> **Core X** — собственная модульная операционная система на базе Windows NT. NT используется как фундамент совместимости на первом этапе; пользовательская и системная среда Core X — собственные.
> Оптимизация Windows, отключение служб, темы и одна оболочка поверх Explorer — **инструменты и промежуточные этапы**, а не конечная цель.

---

## 1. Цели и принципы

1. **Собственная системная среда.** Core X System (Service Manager, Package Manager, Module Manager, System API, Config, Diagnostics) и Core X Desktop (WinUI 3 + C#) — собственные компоненты.
2. **NT как backend совместимости.** Win32/Win64, COM, .NET, драйверы, обновления, античиты — через NT Backend. Ядро NT сейчас не заменяется; будущий Native Kernel (Rust, no_std) проектируется как отдельный backend за теми же контрактами.
3. **Строгое разделение слоёв:** Интерфейс → Бизнес-логика → Системные операции → Backend (NT / Native). UI не вызывает Win32 напрямую; платформенно-специфичное локализовано в адаптерах.
4. **Привычный интерфейс.** Расположение — как в Windows 11: панель задач снизу, «Пуск» и приложения по центру, трей справа, обычные окна с кнопками справа вверху. Тёмное стекло, красиво, но **без доков, верхних островков, гигантских часов и полноэкранных лаунчеров** в основном профиле. Иконки приложений не подменяются.
5. **Ничего не ломать.** Сохраняются: B13 (классический Windows-профиль), C16/C17 (Glass), PE-установщик, система замеров, скрипты оптимизации, документация и результаты испытаний. B и C остаются отдельными профилями.
6. **Сначала измерять.** Прототипы не выдаются за готовые компоненты; статусы — по факту (см. §9).
7. **От Windows — только NT.** По решению пользователя (20.12.2026): Defender и Windows-безопасность (WinDefend, Security Center, SecurityHealthService, Sense) отключаются; Appx-приложения Windows, гибернация и лишние компоненты удаляются. От Windows остаются NT-фундамент (ядро, драйверы, Win32-совместимость). Защита — задача будущего Core X (`corex-security`); сеть/аудио/ввод/обновления-как-сервис не ломать.

---

## 2. Слои

```
+----------------------------------------------------------------------------------+
|  Core X Desktop (WinUI 3 + C#)                                                   |
|  Shell: панель задач · меню запуска · трей · уведомления · рабочие столы          |
|  Files (проводник) · Settings · Control Center                                    |
+----------------------------------------------------------------------------------+
|  Core X System (C# / Rust): Service Manager · Package Manager · Module Manager    |
|  Config · Diagnostics · Performance Engine (CPU/Memory/GPU/Storage/Latency/Gaming)|
+----------------------------------------------------------------------------------+
|  System API: cx-contracts / Core X API v1 (Rust; C ABI + JSON-over-named-pipe)   |
+---------------------------------+------------------------------------------------+
|  NT Backend (Rust)              |  Native Kernel Backend (Rust, no_std) — позже    |
|  platform/nt_backend: Win32,    |  platform/native_backend: Core X Kernel          |
|  SCM, PDH, ETW, DWM, Win32 API  |  (UEFI, память, планировщик, IPC, VFS, драйверы)  |
+---------------------------------+------------------------------------------------+
|  Windows NT (этап 1)            |  Core X Kernel (перспектива)                     |
+---------------------------------+------------------------------------------------+
```

**Правила границ:**
- `cx-contracts` не платформенный: никаких Win32/PDH/SCM/HKCU; `no_std`-совместимые типы для будущего ядра (сегодня требуется `std` — см. §11).
- Отсутствие возможности → `CxError::NotSupported(Capability)`, и флага в `CapabilitySet` нет. Это проверяется тестом для каждой advertised capability.
- NT-специфичные штуки помечаются `NT-SPECIFIC:` и перечисляются в `KERNEL_MIGRATION.md` (PDH, SCM, DWM, WinEvents, HKCU, буквы дисков, SID/ACL…).
- UI (C#) не знает Win32: только Core X SDK (обёртка System API).

---

## 3. Core X System

| Компонент | Ответственность | Состояние |
|---|---|---|
| **Service Manager** | Реестр служб Core X (id, бинарь, автозапуск, зависимости, рестарт-политика, права), start/stop/restart, журнал; для Windows-служб — адаптер SCM (NT Backend) | ✗ нет |
| **Package Manager** | Пакеты приложений: sha256, ревизии, установка/обновление/удаление/rollback, зависимости, запуск из стора | ≈ модель `Packages.psm1` (PS); в C#/API — нет |
| **Module Manager** | Модули/компоненты системы: install/remove/disable/enable/restore, зависимости, проверка совместимости, каталог, журнал, restore point | ≈ `ModuleManager.psm1` (валидация + офлайн-DISM); в C#/API — нет |
| **System API** | Единый контракт для Desktop/инструментов: процессы, память, ФС, службы, пакеты, модули, конфиг, диагностика, перфоманс, IPC | ≈ `cx-contracts` 0.3 + `nt_backend` (мониторинг); Service Control/Packages/Modules/Config/Diagnostics — нет |
| **Config** | Единая конфигурация: `%ProgramData%\CoreX\config\*.json`, схемы, версии, профили, откат | ✗ нет |
| **Diagnostics** | Health, снимки (замена `Measure-Session`), журналы, отчёты, экспорт | ≈ `Measure-Session.ps1` + `cx-bench` (мониторинг); как сервис — нет |

**Процессы (цель):**
- `CoreX.System` — системный хост (Rust, служба под SYSTEM): Service Manager, Config, Diagnostics, IPC-сервер (`\\.\pipe\corex.system`), вызовы NT Backend / Performance Engine.
- `CoreX.Desktop` (C#, пользователь) — оболочка; ходит в `CoreX.System` через `CoreX.Sdk`.
- `cx-init` (C++) — супервизор сеанса (запуск/перезапуск оболочки); сохраняется до появления замены.

---

## 4. Core X Desktop (WinUI 3 + C#)

**Стек:** C# (.NET 8+), WinUI 3 (Windows App SDK), XAML; без WebView2-оболочки как «движка»; для системных окон — стандартный Win32-фрейм (заголовок, кнопки сверху справа), для собственных поверхностей — Mica/Acrylic (тёмное стекло) с уважением системной прозрачности/контраста/уменьшения движения.

**Состав:**
- **Shell:** панель задач (снизу, по центру: «Пуск», поиск, закреплённые/запущенные окна), системный трей (часы, сеть, звук, батарея, уведомления), меню «Пуск» (поиск приложений/файлов/настроек, закреплённые, недавние, профиль, питание), центр уведомлений, рабочие столы, Alt+Tab-подобное переключение (в рамках своего Shell-слоя), Win+X/Win+E-совместимые сочетания.
- **Files:** проводник: диски, каталоги, копирование/перемещение/удаление (отмена), переименование, поиск, контекстное меню, запуск EXE/документов. Не однократная навигация, как в Glass.
- **Settings:** разделы Core X (система, модули, пакеты, службы, производительность, оформление, диагностика, восстановление).
- **Control Center:** быстрые переключатели (сеть, звук, питание, тема) + статус Core X.
- **Рабочий стол:** обои/тема Core X, иконки (не подменяются), контекстное меню рабочего стола.

**UI-правила (обязательны):**
1. Панель задач — одна, снизу, на всю ширину; «Пуск» и закреплённые — по центру; часы/трей — справа.
2. Окна — обычные, свободные, кнопки сворачивания/разворачивания/закрытия справа вверху; не полноэкранный лаунчер, не «островки», не плавающий док, не гигантские часы на рабочем столе.
3. Тёмное стекло: полупрозрачные поверхности панели, меню, боковых областей собственных окон; контраст текста сохраняется; при недоступности композиции — сплошной фон.
4. Никаких перехватов оформления сторонних приложений; свои окна рисуются WinUI, чужие — как есть (DWM).
5. Мышь, клавиатура, DPI, малые экраны VM; локализация RU/EN (русский по умолчанию).
6. Статичное окно не требует непрерывного рендера; никаких фоновых таймеров без необходимости.

**Статус:** ❄ архив/отложено (решение пользователя 20.12, уточнено: оставляем **стоковый Windows 11 explorer** и делаем его красивым/оптимизированным — тёмная тема, акрил/прозрачность, обои Core X Blue, панель по центру, виджеты/новости off, поиск без веба, стандартные иконки). Реализовано в C23 (`installer/vm/theme.cmd` + `theme.ps1`, `build-desktop.ps1` копирует `summit.jpg`/`summit-glass.jpg`). `desktop/CoreX.Shell` (WinUI 3) — собранный MVP, починен (`.pri`/`.xbf` при `dotnet publish` копировать вручную), лежит в архиве. Glass (`shell/desktop`) — тоже архив.

---

## 5. Performance Engine

Домены: **CPU, Memory, GPU, Storage, Latency, Gaming**. Каждый engine — Rust-модуль (`performance/engine` → `platform/perf`), доступный через System API и `cx-bench`; UI (WinUI) показывает данные и управляет профилями. Правила: замеры — первичны; изменения — обратимые, с журналом; без внедрения в чужие процессы; без глобальных твиков таймеров/affinity без воспроизводимого теста.

| Engine | Что делает | Состояние |
|---|---|---|
| CPU | замеры (GetSystemTimes/ETW), приоритеты/фоновые задачи по запросу | ≈ сэмплеры; движка нет |
| Memory | рабочие наборы, commit, бюджеты, отчёты, автоочистка по триггеру | ≈ замеры; движка нет |
| GPU | утилизация/VRAM (PDH), профили питания GPU | ≈ счётчики; движка нет |
| Storage | I/O, очередь, латентность, TRIM, место | ≈ счётчики; движка нет |
| Latency | DPC/ISR, задержка кадра/ввода, отчёт | ≈ счётчики; движка нет |
| Gaming | обнаружение игр (Steam/Epic), профили, запуск, восстановление, FPS/1%/0,1% | ≈ `gaming/profiles.hpp` — заготовка |

---

## 6. Module Manager и Package Manager (цель)

**Манифест модуля (v2, пересмотреть существующие 26):**
```json
{
  "id": "corex.component.example",
  "type": "component|package|system|service",
  "version": "1.0.0",
  "arch": "x64",
  "dependsOn": ["..."],
  "conflicts": ["..."],
  "capabilities": ["..."],
  "source": {"kind": "msix|msi|exe|dism|wim", "path": "...", "sha256": "..."},
  "signature": {"publisher": "...", "sig": "..."},
  "requirements": {"minBuild": 26100, "os": "nt|native"},
  "install": ["..."], "remove": ["..."],
  "protected": true, "removable": false
}
```
**Операции:** install / remove / disable / enable / restore (rollback) / repair; проверка зависимостей (циклы, каскад), совместимости (build/arch/capabilities), подписи (позже); журнал; точки восстановления. **Провайдеры:** NT Backend (DISM/WIM/MSI/EXE), Native Backend (свой формат) — через System API.

**Существующие 26 манифестов** — вход для новой схемы; PowerShell-версию оставить как офлайн-инструмент сборки образов.

---

## 7. System API (контракты)

- Крейт `kernel_interfaces` → `platform/api` (`cx-contracts`), версия 1.0; Rust `#![forbid(unsafe_code)]` для контрактов; C ABI-обёртка + JSON-over-named-pipe для C#/C++.
- Домены: Process (+ start/kill), Thread, Memory, Scheduler, FileSystem (+ навигация, чтение/запись), IO, Devices, Security (identity/права), Network, **Services (list + control)**, **Packages**, **Modules**, **Config**, **Diagnostics**, **Performance (counters + engines)**, **Desktop (shell-уведомления, рабочие столы, трей)**, IPC.
- CapabilitySet + `NotSupported`; ошибки `CxError`; версия контракта; тесты на каждую advertised capability.

---

## 8. Профили

| Профиль | Shell | Назначение | Статус |
|---|---|---|---|
| **A** | Windows Explorer | контроль (чистая LTSC 2024) | замеры есть |
| **B** | Windows Explorer + Core X System (1-в-1 как Windows) | «привычная Windows, оптимизированная»; «Пуск»/поиск/трей — штатные | B13; ISO `build/out/CoreX-11-0_13-b.iso` |
| **C** | Windows Explorer + тема Core X | целевой профиль: стоковый explorer, тема Core X, чистка (Defender off/Appx/Compact) | C23 (`CoreX-11-0_23-c`): тема зашита, idle10m 1444,6 МиБ |

Целевой продукт — **C**; **B** остаётся совместимым/контрольным и «1-в-1» профилем. Профили не смешиваются: B не ставит `cx-init`; C не использует Explorer как Shell (файлы Windows остаются для зависимостей).

---

## 9. Статус по факту (20.12.2026, см. аудит)

| Компонент | Статус |
|---|---|
| Контракты (Rust) | прототип 0.4: 20 capabilities (ServiceControl задействован), 14 трейтов, 4 теста |
| NT Backend (Rust) | прототип: 14 трейтов, 13 тестов, 42 unsafe; ServiceControl (start/stop/restart); дефекты 0.4 исправлены (NotSupported/PDH-probe, BatteryFlag, priority, ошибки) |
| Performance Engine | мониторинг/бенч (cx-perf 6 тестов, cx-bench 14); движков нет |
| Native Kernel | ✗ (пустой крейт) |
| Core X System | ✗ (фрагменты: cx-init C++, PS-модули) |
| Desktop (WinUI 3 + C#) | ✗ (0 строк) |
| Glass (cx-desktop, C++) | работает (C16); монолит, не целевой |
| Module Manager | PS: валидация 26 манифестов, офлайн-DISM; тесты — валидация |
| Packages | PS: стор с ревизиями/rollback; тесты на инертных EXE |
| Services/Optimize | PS/sc.exe: 22 службы, rollback; без тестов |
| PE-установщик | работает (wimlib, B12/B13/C15/C16); без тестов |
| Замеры | A/B/C; 1 прогон, коллектор внутри; 500 МиБ не достигнуто, 5 ГиБ не измерено |

---

## 10. Целевая структура репозитория (без ломки существующего)

```
platform/            # Rust (новое): api (cx-contracts), nt_backend, native_backend,
                     #   system (CoreX.System: Service Manager/Config/Diagnostics/IPC),
                     #   perf, bench
desktop/             # C# + WinUI 3 (новое): CoreX.Shell, CoreX.Desktop, CoreX.Files,
                     #   CoreX.Settings, CoreX.ControlCenter, CoreX.Sdk
shell/               # сохранить: desktop (Glass C++), windows (cx-control), app (egui — архив)
system/              # сохранить: init (cx-init), modules/packages/services (PS — офлайн/совместимость)
installer/           # PE-мастер (cx-setup)
image_builder/       # pe.ps1, vm.ps1, build.ps1
deployment/, scripts/, tests/, docs/, verification/
```
Перенос `kernel_interfaces`/`kernel/nt_backend`/`performance/*` в `platform/` — постепенный, с сохранением путей в Cargo-конфиге до этапа 2.

---

## 11. Будущее ядро (Native Kernel Backend)

- Отдельно: `platform/native_backend` (Rust, no_std, UEFI, QEMU); ядро, память, планировщик, IPC, VFS, драйверы — по очереди; в образ Core X **не включать**, пока не готово.
- `cx-contracts` должен стать `no_std`-совместимым (сейчас требует `std`: `PipeReader/Writer`, `Path`, `Error`) — отдельная задача этапа 1.
- Win32-совместимость (PE-загрузчик, ntdll/win32k-аналог) — подсистема Native, а не свойство ядра; античиты/драйверы — отдельные проверки.
- Миграция — по подсистемам; критерии — `KERNEL_MIGRATION.md`.

---

## 12. Правила работы

- Сначала аудит/факт, потом код; прототип помечается как прототип.
- Замеры: ≥3 повтора, одинаковые условия, коллектор учитывается отдельно; 5 ГиБ — мерить (DISM/disk usage).
- Документация обновляется вместе с кодом (`README`, `BUILD`, `PERFORMANCE`, `KNOWN_ISSUES`).
- B13/C16/C17, PE-путь и `docs/measurements` не удалять.
- Коммиты/снимки — по решению пользователя.

---

## 13. Связанные документы

`CORE_X_ARCHITECTURE_AUDIT.md` (факт на 20.12) · `ROADMAP.md` (этапы, файлы, интерфейсы, тесты, критерии) · `KERNEL_MIGRATION.md` · `CORE_X_MASTER_PROMPT.md` · `PERFORMANCE.md` · `KNOWN_ISSUES.md` · `DEVELOPMENT_LOG.md`.

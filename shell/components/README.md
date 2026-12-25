# Core X Components (`CoreXComponents.exe`)

Нативный Win32-центр управления Core X (Rust, `windows-sys`, статический CRT). Stage C.

## Факты

- **Ноль фонового присутствия**: нет службы, задачи планировщика, трея и автозапуска. Окно закрывается штатно; после закрытия процесс не остаётся.
- **Мгновенный старт без PowerShell**: окно читает `components.json`, `state.json`, `history.json`, `baseline-online.json` и нативные статусы (реестр, SCM, Task Scheduler XML, Appx) на месте. `powershell.exe` при открытии не запускается.
- **Действия — только по кнопкам** и всегда через `corex-ti.exe` (`ShellExecuteExW` `runas` → UAC → SYSTEM/TI-хелпер): `CoreXEngine.ps1` с `-NoTi`, потому что сам процесс уже под TrustedInstaller. `corex-ti` в Stage C ждёт результат до 1800 с.
- Вызовы: «Применить план» (`-ApplyPlan -Selection ... -Phases postsetup,runtime -InteractiveUser ...`, один запрос перезагрузки в конце, если он нужен), «Отменить последнее» (`-UndoLast`), «Проверить дрейф» (`-VerifyDrift`), «Вернуть всё (Windows 11)» (`-RestoreAll`), «Проверить всё (baseline)» (`-VerifyAll`), «Проверить выбранное» (`-VerifySelection`).
- `selection.json` для UI пишется в `%LOCALAPPDATA%\CoreX\selection.json` (атомарно); результат движка — `%LOCALAPPDATA%\CoreX\ui-result.json`.
- **Поиск по симптому** идёт по `tags[]`, имени, id и описанию (`принтер`, `wifi`, `pin`, `store`, …).
- **Граф зависимостей и очередь**: чекбоксы в ListView; при включении автоматически добавляются `requires` (например, `wsl2` → `virtual_machine_platform`), конфликты с default-оптимизациями снимаются с предупреждением (например, `store` снимает `app_user_services`), конфликты без возможности снять — ошибка с откатом чекбокса; выключение зависимости, нужной другому включённому модулю, блокируется. Всё применяется одним вызовом движка.
- **Оболочка**: три radio-кнопки из `shellModes.options` (`Stock Explorer` / `Light Explorer` / `WinRust-only`), ровно один shell-модуль в selection.
- **RAM-дельта**: знак берётся из `ramCostMb` (`kind=saving` → минус, `cost` → плюс), считаются только измеренные модули (`value != null`). Показываются сумма выборки и изменение к текущему нативному состоянию. Данные M0 одиночные, не выдаются за точные замеры.
- **Безопасность**: перед применением подтверждение со списком включаемых/отключаемых модулей, пометкой «Требуется ISO» для `restoreSource=feature` (Hyper-V, VMP, WSL2, Speech), необратимых и перезагрузки; перед `UndoLast` и `RestoreAll` — отдельные подтверждения.
- **История**: кнопка «История» показывает `state.json`, последние 30 транзакций `history.json` и хвост `engine.log`; во время операции статусная строка показывает последнюю строку `engine.log` и время, прогресс-бар — marquee.
- Статусы модулей: `detect[]` вычисляется нативно (реестр, SCM, файлы, Task XML, Appx, shell); для `feature_get`/недоступных проверок используется fallback из `state.json`; источник показывается в деталях.

## Сборка и тесты

```powershell
. scripts\devshell.ps1; Initialize-MsvcEnv
cd shell\components
cargo test --offline
cargo build --release --offline
# бинарь: build\target\release\CoreXComponents.exe -> run\components-target\release\CoreXComponents.exe
```

`deployment/Stage.ps1` копирует его в `shell\CoreXComponents.exe` payload; старый `CoreXComponents.exe` из `run/shellpayload-c56` пропускается. `tests/run.ps1` запускает `cargo test` компонентов.

## Ограничения

- Нет самоповышения без UAC: каждое действие показывает UAC (процесс запускает `corex-ti.exe` через `runas`), потому что окно не требует постоянных прав администратора при старте.
- Нет фонового мониторинга дрейфа: проверка только по кнопке.
- `feature_get` не читает DISM API нативно (fallback на `state.json`), чтобы старт окна оставался быстрым; фактические изменения фиксируются движком.
- `VerifySelection` проверяет текущий выбор UI, даже если он ещё не применён (полезно как предпросмотр).

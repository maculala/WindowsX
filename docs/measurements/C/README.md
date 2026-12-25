# Stage C — `CoreXComponents.exe` (25.12.2026)

Нативный Win32-центр управления Core X (Rust, `windows-sys`, статический CRT): каталог, зависимости/конфликты, очередь изменений, RAM-дельта, три shell-режима, нативные статусы, подтверждения, история, одно действие — один вызов `CoreXEngine.ps1` через `corex-ti.exe`.

## Сборка и артефакты

| Файл | Размер | SHA-256 |
|---|---:|---|
| `run/components-target/release/CoreXComponents.exe` | 623 104 Б | `f2ab3d0a6ae87b4217b62697e6ef8b072cc2da0a60a0c4ff088d8bc1d485c563` |
| `system/engine/CoreXEngine.psm1` | 133 801 Б | `60c2c219430aad98db46b773a0eb61f54a5da618629226460423b4ac26c53ae0` |
| `system/engine/CoreXEngine.ps1` | 2 191 Б | `67ab9f669d83bd86e49541be2938c462cee623d13ace4bb459a6fe281840768c` |
| `run/ti-target/release/corex-ti.exe` | 347 648 Б | `e00bdc647290319c24f6d6b2abd73eb298aaf43639cd0e0d17121861745956f0` |

Каталог не менялся: `2026-12-25-a2`, SHA-256 `d675c3c5d065b7faec1a584eac25a193ecc5017b2d65d528ff4d20eee2cb538f`. `deployment/Stage.ps1` проверен на реальном стейджинге (`run/c-stage`, удалён): payload содержит `shell/CoreXComponents.exe` (новый бинарь), `system/engine`, `bin/corex-ti.exe`, `catalog`, `vault.wim`, `summit.jpg/glass.jpg`, `provision.cmd/postsetup.cmd/theme.cmd/theme.ps1`; legacy-скриптов, `settings/`, `security/`, `system/services/`, `ModuleManager`, `cx-desktop.exe`, `cx-init.exe` в payload нет.

`CoreXComponents.exe` также проверен после закрытия: процессов `CoreXComponents/corex-ti/rs-shell/rust-explorer/topbar`, служб `CoreXComponents` и задачи `CoreXSelfHeal` нет (`probe-after-close.json`; окно закрывается штатно, фонового процесса/трея/автозапуска нет). Во время открытого окна процесс один (`CoreXComponents`), служб нет.

## Стенд

- QEMU 11.2, WHPX, q35, 4 vCPU, 8 ГБ, UEFI/OVMF, **видимое окно SDL** (не headless), USB tablet для QMP-кликов.
- База: свежая установка из B-ISO `run/b-pe/CoreX-11-0_81-b.iso` (профиль `ultra_light`, WinRust-only, пользователь `bob`, автологин вкл). Полный C-ISO 6.9 ГБ не собирался (экономия диска); C-бинарник/движок/`corex-ti` доставлялись на этот стенд малым тестовым ISO (`apply-c.ps1`, UAC) — тот же payload, что Stage.ps1 кладёт в ISO.
- Финальный отчёт: `runC-final.json` (снят `final-report.ps1`), скриншоты — `shots/`.

## Что проверено

1. **Мгновенный старт без PowerShell.** Окно читает `components.json`, `state.json`, `history.json`, `baseline-online.json` и нативные статусы (реестр, SCM, Task Scheduler XML, Appx, shell); при открытии `powershell.exe` не запускается. В `engine.log` на старте только старые записи; статусы в списке/деталях — из Win32 (`✔ WlanSvc: WlanSvc Start=3 ...`).
2. **Поиск по симптому.** `wifi` → только `wi-fi` (теги `wifi, wi-fi, сеть, вайфай, wlan`); `store` → Store + связанные модули (`app_user_services`, `base_uwp`, `gaming_services`, `windows_update`, `xbox`).
3. **Зависимости/конфликты.** `wsl2` автоматически добавляет `virtual_machine_platform` (предупреждение «Добавлена зависимость…»); оба помечены «Требуется ISO». Включение `store` при включённом `app_user_services` снимает `app_user_services` с предупреждением «Снят конфликт…»; конфликт без default-оптимизации блокируется с откатом чекбокса. Выключение зависимости, нужной другому включённому модулю, блокируется.
4. **Shell-радио и RAM.** Переключение `WinRust-only` → `Light Explorer` меняет shell-модуль в selection; RAM-выборка `−216.5 МБ` (измерено 2), изменение к текущему `−133.1 МБ` (убрана стоимость `shell_winrust_only` 133.1). Рамка «Требуется ISO» — у `restoreSource=feature` (Hyper-V, VMP, WSL2, Speech).
5. **Пакетное применение.** 4 включённых + 1 выключенный модуль + смена оболочки → одно подтверждение (список, «Требуется ISO», предупреждение о перезагрузке) → один вызов `CoreXEngine.ps1 -ApplyPlan -Selection <ui-selection> -Phases all -InteractiveUser COREX\bob -NoTi` через `corex-ti.exe` (UAC, TI-токен) → прогресс по `engine.log` → один `shutdown /r /t 15` в конце. После ребута: Light Explorer активен, `VerifyDrift` (`mode=state`) — `ok=true`, 96 условий, 0 отличий.
6. **`RestoreAll`.** Кнопка «Вернуть всё (Windows 11)» → подтверждение → UAC → 119 изменений, `shellMode=stock_explorer`, стоковый рабочий стол. После ребута Windows сбросила `Start` отдельных служб (`DoSvc` наблюдался 2 вместо baseline 3); повторный `RestoreAll` исправил 1 изменение. `VerifyAll` — `ok=true`, 135 условий, 0 отличий; `VerifyDrift` — `mode=baseline`, `ok=true`, 135, 0 (итог `runC-final.json`).
7. **`UndoLast`.** Кнопка «Отменить последнее» → подтверждение → UAC → `-UndoLast`; в истории появляется транзакция `undo` с числом возвращённых изменений. При действии на состоянии после `RestoreAll` сохраняется `restoredAll` (поле `prevRestoredAll`). Транзакции self-heal помечаются `tag=self-heal`; `UndoLast` их пропускает и снимает ожидающую задачу `CoreXSelfHeal`.
8. **История/журнал.** Кнопка «История» показывает `state.json`, последние 30 транзакций `history.json`, последний результат окна и хвост `engine.log`.

## Исправления движка/обвязки, найденные приёмкой C

- UI передаёт `-Phases all`: без этого offline-модули (Wi-Fi, порог svchost и др.) молча пропускались при online-применении, а состояние писало их включёнными.
- `Invoke-CxApplyPlan`: `-SkipIfNoChange` (self-heal без изменений не пишет пустую транзакцию/state и не перезаписывает `lastTransaction`).
- Self-heal задача создаётся с `-HistoryTag self-heal`; `UndoLast` пропускает такие транзакции; `UndoLast`/`RestoreAll` удаляют ожидающую `CoreXSelfHeal`.
- `UndoLast` сохраняет `restoredAll` (`prevRestoredAll` в history apply/restore_all), возвращает `changesReversed`/`changes`; история undo содержит число возвращённых изменений.
- `VerifyAll`/`RestoreAll` не считают дрейфом отсутствующие эфемерные per-user инстансы `Name_<hex>` (шаблоны создаются/удаляются Windows при входе/выходе); базовые шаблоны проверяются. Поэтому `checked` в baseline-проверке 135, а не 157.
- Идемпотентность операций: `Set-CxTaskDisabled`/`Restore-CxTaskBaseline`/`Set-CxHostsBlock` не пишут change, если уже в целевом состоянии (нужно для self-heal без ложных транзакций).
- `corex-ti.exe`: ожидание результата SYSTEM-хелпера увеличено 180 → 1800 с, чтобы через него можно было запускать длинные действия движка (Apply/RestoreAll).
- `CoreXComponents.exe`: status/selection после `RestoreAll` строится по фактическим нативным статусам (baseline LTSC не содержит Store-приложений/OneDrive/гибернации и т.п.), поэтому после восстановления нет ложных «ожидаемых изменений»; `VerifyDrift` в `restoredAll` использует baseline-режим.

## Тесты

- `tests/CoreXEngine.Tests.ps1` (Pester 3.4/PS 5.1): **12/12** (добавлены `VerifyDrift`, `SkipIfNoChange`, self-heal tag/`restoredAll` undo).
- `cargo test --offline`: `shell/components` **11/11**, `shell/ti` **3/3**, `shell/offline` **13/13**, root workspace — ok.
- `tests/run.ps1` (PS7): **exit 0**; `PASS: PowerShell syntax`, модули/манифесты, `PASS: modules, package integrity and rollback`, Rust-тесты, Pester. Необязательный `Build-NT.ps1 -Preflight` по-прежнему печатает ACL-ошибку `build\logs\<timestamp>` (известна с C80) и теперь не является гейтом.

## Честные ограничения C

- Полный C-ISO не собирался: Stage.ps1 и payload проверены стейджингом и доставкой тестовым ISO на свежую B-установку; финальный `build/out` не обновлялся (это Stage F).
- Каждое действие требует UAC (запуск `corex-ti.exe` через `runas`); окно на старте не повышается и не запускает PowerShell.
- `feature_get` нативно не читается (нет DISM API в окне), используется fallback `state.json`; appx-детект на неадминистративном окне может быть Unknown и также падает в `state.json`. После `RestoreAll` выборка строится по фактическим статусам, поэтому Unknown-модули не создают ложных изменений.
- После перезагрузки Windows может сбросить `Start` отдельных служб (`DoSvc` 3→2 наблюдался после RestoreAll). Apply ставит self-heal на вход и исправляет это; `RestoreAll` перезагрузку не планирует — при дрейфе после ребута нужно повторить RestoreAll/VerifyDrift.
- История в окне показывает action/status/changes/errors/даты и хвост `engine.log`; `tag=self-heal` в UI не выводится (виден в JSON).
- `tests/run.ps1`: advisory preflight всё ещё пишет ACL-ошибку `build\logs`, но не влияет на exit code.
- Скриншоты сняты в QEMU через HMP `screendump`; окно QEMU было видимым (SDL) на протяжении всех прогонов.

# Core X — каталог компонентов (`corex/components.v2`)

`catalog/components.json` — единый источник правды для выбора компонентов, фаз и отката. Версия каталога `2026-12-25-a2`, 34 модуля (Tier 1 — 19, Tier 2 — 4, Tier 3 — 6, Tier 4 — 5), 4 профиля, 3 режима оболочки.

Данные о памяти — из M0 (`docs/measurements/M0`), снимки одиночные. Поэтому `ramCostMb.source` = `m0-single` только у четырёх модулей (`svchost_split_threshold` 216,5 МБ saving, `vbs_hvci_off` 0,0, `windows_search` 175,03, `shell_winrust_only` 133,1 cost); у остальных `unmeasured`, `value=null` и текстовая заметка с фактами M0.

## Поля

- `schema` = `corex/components.v2`, `catalogVersion`, `base`, `semantics`.
- `perUserServiceTemplates` — 11 базовых имён per-user служб без LUID/`_<hex>`: `WpnUserService`, `CDPUserSvc`, `cbdhsvc`, `UdkUserSvc`, `UnistoreSvc`, `UserDataSvc`, `OneSyncSvc`, `PimIndexMaintenanceSvc`, `BcastDVRUserService`, `BluetoothUserService`, `PrintWorkflowUserSvc`. Валидатор запрещает имена с hex-суффиксом и `template:true` вне этого списка.
- `shellModes` — радиогруппа `shell_mode`: `stock_explorer` → `shell_stock_explorer`, `light_explorer` → `shell_light_explorer`, `winrust_only` → `shell_winrust_only`. Ровно один модуль группы должен быть включён.
- `profiles[]` — `id`, `name`, `description`, `shellMode`, `keep[]`, `default`. Профили: `ultra_light` (default), `gaming`, `laptop_office`, `custom`. Резолвер `selection_from_profile()` транзитивно добавляет `requires` и снимает конфликтующие default-оптимизации: например, при `store`/`xbox`/`base_uwp` из выбора уходит `app_user_services` (его per-user шаблоны возвращаются к baseline).
- `selections/*.json` — готовые селекции (`corex/selection.v1`), сгенерированы `corex-offline resolve-profile`: `ultra_light` 6 модулей, `gaming` 11, `laptop_office` 11, `custom` 6.
- `modules[]` — `id`, `name`, `description`, `category`, `kind` (`component`|`optimization`), `tier` 1–4, `phase` (`offline`|`specialize`|`postsetup`|`runtime`), `reversible`, `default`, `requires[]`, `conflicts[]`, `group`, `tags[]` (по симптому: `["принтер","печать","pdf"]`, `["pin","отпечаток","hello"]`, …), `ramCostMb {value, kind: cost|saving, source: m0-single|unmeasured, note}`, `rebootRequired`, `restoreSource` (`baseline`|`vault`|`feature`|`quarantine`|`iso`), `detect[]`, `remove[]`, `restore[]`, `verify[]`.

## Семантика состояний

- Модуль **включён** = компонент присутствует / оптимизация применена.
- `restore` — операции перевода во включённое состояние, `remove` — в выключенное.
  - `component`: enabled → restore возвращает компонент (baseline/vault/feature), disabled → remove отключает.
  - `optimization` (5 модулей: `svchost_split_threshold`, `vbs_hvci_off`, `background_services`, `app_user_services`, `winrust_update_off`): enabled → restore применяет оптимизацию (например `service_start_set=4`), disabled → remove возвращает baseline.
- `detect` — условия включённого состояния (все должны быть истинны), `verify` — условия с `when: enabled|disabled`. Для offline-модулей включённое состояние проверяется через `baseline_equals`/`service_baseline_equals` (без хардкода оригинала Windows), выключенное — явными значениями (`Start=4`, `NoAutoUpdate=1`, …).
- `verify` в `CoreXEngine` (A2): `service_start_get` для реально отсутствующей службы считается выполненным (`Start=4`/`not_equals` нечего проверять), `task_enabled` для отсутствующей задачи — выполненным; `feature_get` с неизвестным именем фичи возвращает `Unknown`, операция `feature_disable` пропускается с warning (LTSC 26100 не содержит `Speech`/`Speech_OneCore`).
- `phase`: у операции может быть собственная `phase`; иначе наследуется `phase` модуля. Только операции с эффективной фазой `offline` исполняет `corex-offline.exe`; `postsetup`/`runtime` исполняет `CoreXEngine.ps1` (этап 2A2).

## Offline-фаза

- Активный ControlSet определяется **только** через `SYSTEM\Select\Current` (DWORD → `ControlSet<NNN>`, обычно `ControlSet001`). Если значения нет — ошибка, `ControlSet001` не подставляется. Плейсхолдер `{ControlSet}` в ключах заменяется на вычисленный ControlSet.
- Offline ops: `registry_set`, `registry_delete`, `registry_restore_baseline`, `service_start_set` (с `template`), `service_restore_baseline`.
- Offline conditions: `registry_get` (`equals`/`not_equals`/`absent`), `service_start_get`, `baseline_equals`, `service_baseline_equals`.
- Per-user шаблоны: при `template:true` движок перечисляет `ControlSet<NNN>\Services\<base>` и `<base>_<hex>` (hex 4–12). `Start` пишется во все найденные ключи; в baseline каждый конкретный ключ фиксируется с `baseName` и `template:true`. Если шаблон в offline-кусте ещё не инстанцирован — запись `existed:false`, Start не пишется, предупреждение в отчёте, verify для шаблона в выключенном состоянии считается выполненным (нечего отключать).
- `baseline-offline.json` (schema `corex/baseline-offline.v1`) снимается **до** любых изменений по всем offline-целям каталога (remove и restore) и пишется атомарно (`.tmp` → `MoveFileExW(REPLACE_EXISTING|WRITE_THROUGH)`) до применения. Повторный apply не перезаписывает оригиналы; при смене ControlSet существующий baseline отвергается.
- Defender (Tier 4): только `Start=4` для `WinDefend`, `WdFilter`, `WdNisDrv`, `WdNisSvc`, `Sense`, `MDCoreSvc`, `SecurityHealthService` и 7 политик (`DisableAntiSpyware`, `DisableRealtimeMonitoring`, `DisableBehaviorMonitoring`, `DisableIOAVProtection`, `DisableScriptScanning`). Никаких удалений/переименований бинарей. Примечание: на старых образах C80/C79 бинари Defender уже удалены прежним `Strip -Aggressive`; полная файловая обратимость возможна только на новых образах, движок A2 ничего не удаляет.
- WinRust: единственный владелец `SvcHostSplitThresholdInKB`, `DoSvc`, `InventorySvc` и служб — CoreXEngine. `shell_winrust_only.restore`: `winrust_install` с `plugins=[topbar, rtaskmgr-win32, rust-settings, rust-shortcuts]`, `explorer_plugin=rust-explorer`, `exclude=[rust-search, debloat, purge]`, затем `winrust_shell(enable)`. `rust-search` (IFEO на SearchHost), `debloat`, `purge` не устанавливаются. Preseed `AutoRestartShell` отключён: он делает WinRust `rx_installed()=true` и на чистой системе пропускает установку `rust-explorer.exe`; вместо этого CoreXEngine сразу после `winrust_install`/`winrust_remove` принудительно выставляет свои значения `SvcHostSplitThresholdInKB`, `DoSvc` (по модулю `windows_update`) и `InventorySvc` (по модулю `background_services`) — WinRust `apply_service_trim` не остаётся владельцем. Задача `WinRust-update` выключается модулем `winrust_update_off`.

## Tier-состав

- **Tier 1 (19):** `svchost_split_threshold`, `vbs_hvci_off`, `background_services` (18 служб + 4 шаблона), `app_user_services` (5 шаблонов), `bluetooth`, `audio`, `wifi`, `print_spooler`, `windows_search`, `wer`, `remote_registry`, `media_sharing`, `hello_biometrics`, `bitlocker`, `windows_update`, `game_dvr`, `hibernation`, `smart_screen`, `winrust_update_off`.
- **Tier 2 (4):** `virtual_machine_platform`, `wsl2` (requires VMP), `hyperv`, `speech` — `feature_disable` с `remove:false` (обратимо из WinSxS без ISO).
- **Tier 3 (6):** `store`, `gaming_services` (requires store), `gameinput`, `xbox` (requires store+gaming_services+gameinput), `base_uwp`, `onedrive` — восстановление из `vault.wim`.
- **Tier 4 (5):** `defender`, `edge` (карантин в `C:\Windows\CoreX\quarantine\edge`), `shell_stock_explorer`, `shell_light_explorer`, `shell_winrust_only`.

`windows_update`: offline — `Start=4` для `wuauserv`, `UsoSvc`, `WaaSMedicSvc`, `DoSvc`, `NoAutoUpdate=1`, `DisableCloudOptimizedContent=1`; postsetup — hosts-блок 15 доменов (`# CoreX-WU-Block`), 3 правила firewall (`CoreX-WU-Block`, `CoreX-DO-Block`, `CoreX-USO-Block`), 11 задач UpdateOrchestrator/WaaSMedic/WindowsUpdate, пауза обновлений. `BITS` не отключается (нужен другим загрузкам), `InstallService` принадлежит модулю `store`.

## CLI `corex-offline.exe`

```
corex-offline validate --catalog <components.json> [--selection <file>] [--profile <id>]
corex-offline resolve-profile --catalog <components.json> --profile <id> [--out <selection.json>]
corex-offline apply  --catalog <components.json> (--selection <file> | --profile <id>) --baseline <file>
                     [--system-hive <file> --software-hive <file> | --registry-fixture <in.json> [--registry-fixture-out <out.json>]]
                     [--dry-run] [--report <file>]
corex-offline verify --catalog <components.json> (--selection <file> | --profile <id>) --baseline <file> (тот же выбор кустов)
```

Коды выхода: 0 — успех/verify ok; 1 — ошибка/verify mismatch; 2 — ошибка аргументов. В Windows-режиме кусты монтируются `RegLoadKeyW` во временные подключи `HKLM\CoreXOfflineSYSTEM<pid>`/`HKLM\CoreXOfflineSOFTWARE<pid>` и выгружаются при завершении (нужны права администратора/`SeRestorePrivilege`). Без PowerShell/.NET. Для тестов и стендов без монтирования кустов есть JSON-фикстуры (`corex/registry-fixture.v1`) с той же семантикой регистронезависимости.

## vault.wim

`scripts/make-vault.py` собирает `vault.wim` (WIM, LZX, threads=2, `--no-acls`) из `run/shellpayload-c56` через hardlink-стейджинг, считает SHA-256 каждого файла, `treeSha256` и SHA-256 WIM, проверяет `info`/`dir`/`verify` и отказывается публиковать образ, если в листинге найден `MAS_AIO.cmd`. Исключение `MAS_AIO.cmd` действует по имени (case-insensitive) на любом уровне дерева; на момент сборки файл в payload отсутствовал. Манифест — `catalog/vault.manifest.json` (schema `corex/vault-manifest.v1`); копия кладётся рядом с WIM.

Сборка от 2026-12-25: `run/vault/vault.wim` — 882 860 159 байт, SHA-256 `f1df08e04ac1e34c0c3e54553f8f14a7fe0db58e9feaf0263424ebc732c232a8`, 48 файлов (21 в корне + 27 в `store/`), суммарно 918 497 939 байт, `treeSha256` `0e2e01540337ccf1a20a3fc8bae235269d4d75e04a494f7567dd568c4aa60d7b`, `excluded: []`.

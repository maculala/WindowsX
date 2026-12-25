# CoreXEngine — исполнение каталога Core X (PowerShell 5.1)

`CoreXEngine.ps1` + `CoreXEngine.psm1` (ASCII, PS 5.1, без PS7-синтаксиса). Единый движок фаз `offline` (в WinPE — `corex-offline.exe`), `postsetup`/`runtime`.

## CLI

```
CoreXEngine.ps1 -ApplyPlan -Selection <selection.json> -Phases postsetup,runtime [-UseTi] [-NoReboot]
CoreXEngine.ps1 -ApplyPlan -Profile <id> -Phases all [-DryRun]
CoreXEngine.ps1 -VerifySelection -Selection <selection.json>
CoreXEngine.ps1 -VerifyAll | -VerifyDrift | -UndoLast | -RestoreAll
```

Параметры: `-Catalog` (default `C:\Windows\CoreX\catalog\components.json`), `-StateDir`/`-CoreXRoot` (default `C:\Windows\CoreX`), `-VaultPath`, `-ManifestPath`, `-OfflineBaseline`, `-FakeSystem <fixture.json>` (режим без изменений системы, используется Pester), `-NoTi`, `-VerboseTi`, `-OutFile`.
Результат — JSON в stdout; код выхода 0/1.

## Состояние

- `state.json` (`corex/state.v1`), `history.json` (`corex/history.v1`), `baseline-online.json` — в `StateDir`; пишутся атомарно (`.tmp` → `[IO.File]::Replace`).
- `baseline-online.json` снимается до изменений по всем целям каталога; при наличии `baseline-offline.json` (WinPE) offline-записи импортируются в online-baseline (`existed/start`).
- При сбое операции — откат по журналу изменений, запись failed-транзакции, `state.json` не коммитится. Отсутствие/несоответствие SHA-256 `vault.wim` — ошибка до изменений state/history.

## Операции

`registry_set/delete/restore_baseline`, `service_start_set/restore_baseline` (per-user шаблоны `<base>` и `<base>_[0-9a-f]{4,12}`), `task_disable/restore_baseline` (XML-снимок в baseline/транзакции), `hosts_block/unblock`, `firewall_block/unblock`, `feature_disable/enable` (`Enable/Disable-WindowsOptionalFeature -NoRestart`, без `/Remove`), `appx_remove/restore_vault` (проверка SHA-256 по манифесту, `wimlib-imagex extract` из `bin`), `onedrive_uninstall/restore_vault`, `msi_uninstall/install_vault` (GameInputRedist), `edge_quarantine/restore` (карантин `C:\Windows\CoreX\quarantine\edge`), `hibernate_off/on`, `winrust_install/remove/shell`, `shell_explorer`.
`VerifySelection` проверяет условия `verify` выбранных/невыбранных модулей (`registry_get`, `service_start_get`, `baseline_equals`, `service_baseline_equals`, `appx_get`, `feature_get`, `path_exists`, `task_enabled`, `shell_get`).
`VerifyAll` сравнивает все baseline-записи с текущим состоянием (после `ApplyPlan` ожидаемы отличия от baseline — это не ошибка движка).
`VerifyDrift` — проверка дрейфа относительно `state.json`: для каждого модуля берётся желаемое состояние (enabled/disabled из `state.modules`) и проверяются его `verify`-условия. Если в state стоит `restoredAll=true`, проверка переключается в режим фабричного baseline (`mode=baseline`) и сравнивает baseline записи, чтобы не считать заводское состояние дрейфом. Возвращает `{ok, drift, mode, checkedConditions, diffs[], shellMode, activeControlSet, source}`; exit code 1 при отличиях. Используется кнопкой «Проверить дрейф» в `CoreXComponents.exe`.

`-ApplyPlan` из-под TrustedInstaller (через `corex-ti.exe`) поддерживает `-InteractiveUser DOMAIN\User`: от него создаётся лог-он задача самовосстановления `CoreXSelfHeal` (иначе берётся текущий пользователь). При запуске движка под TI остальные операции идут с `-NoTi`, чтобы не вкладывать TI-обёртку.

## Особенности A2

- **TrustedInstaller**: Tier-4 записи (`module=defender`, защищённые службы/политики, restore/undo Defender-ключей) выполняются через `bin\corex-ti.exe`; при отсутствии бинаря/сбое — fallback с предупреждением. Временные задачи `\WinRust-update`, `topbar`, `rs-overlay` и защищённые WU-задачи создаются/удаляются через TI-хелпер с fallback.
- **Каталог задач**: `Invoke-CxSchtasks` направляет мутации `schtasks` через `corex-ti` (нужно для WU-задач в защищённых папках), читает состояние напрямую.
- **Defender**: только `Start=4` + 7 политик; бинари не удаляются. В LTSC 26100 `MDCoreSvc` и `PrintNotify` отсутствуют — warning/verify-tolerant.
- **WinRust**: preseed `AutoRestartShell` отключён (он делал `rx_installed()=true` и на чистой системе не ставил `rust-explorer.exe`). Признак установленного плагина — `C:\Program Files\rust-explorer\rust-explorer.exe`; после `winrust_install`/`winrust_remove` вызывается `Restore-CxTrimOwnership`, который восстанавливает владение движка над `SvcHostSplitThresholdInKB`, `DoSvc` (по модулю `windows_update`) и `InventorySvc` (по модулю `background_services`), компенсируя `apply_service_trim` WinRust первого запуска. `rs-shell --enable/--disable` включается/выключается через HKCU `Winlogon\Shell`; `WinRust-update` удаляется после каждой установки.
- **Edge**: перед карантином останавливаются службы `edgeupdate/edgeupdatem/MicrosoftEdgeElevationService`, завершаются `MicrosoftEdgeUpdate.exe`/`msedge.exe`, перенос каталогов выполняется с 4 попытками; при блокировке — warning и продолжение (не срыв всего apply).
- **Первый ребут**: на 26100 первый вход после WinRust/offline может сбросить `Start` защищённой службы (`wuauserv` наблюдался 4→3). `ApplyPlan` при планировании ребута ставит одноразовую задачу `CoreXSelfHeal` (AtLogOn, highest, текущий пользователь `DOMAIN\User`), которая после ребута запускает `-ApplyPlan -Phases all -NoReboot` (идемпотентно переприменяет и offline-операции online), затем удаляет задачу. RunOnce не использован: под WinRust rs-shell он не исполнялся.
- **Verify-толерантность**: отсутствующая служба в `service_start_get` и отсутствующая задача в `task_enabled` считаются выполненными; неизвестная фича (`Speech`, `Speech_OneCore` в LTSC) → `Unknown`, операция `feature_disable` пропускается с warning.

## Тесты

`tests/CoreXEngine.Tests.ps1` (Pester 3.4, PS 5.1): 10 тестов на in-memory `FakeSystem` (`tests/fixtures/fake-system.json`) — DryRun, ApplyPlan (remove_all_winrust/stock), VerifyAll, VerifyDrift, UndoLast, RestoreAll, отсутствие vault не меняет state/history, baseline/undo/rollback, WinRust-плагины без `debloat/purge/rust-search`, Defender без файловых операций. Запуск:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '$env:TEMP="D:\windowsx\run\test-temp"; $env:TMP=$env:TEMP; Import-Module Pester -Force; Invoke-Pester -Script D:\windowsx\tests\CoreXEngine.Tests.ps1 -PassThru'
```

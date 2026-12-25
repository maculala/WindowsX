# Core X — A2: CoreXEngine, TrustedInstaller, тонкие provision/postsetup, QEMU и свежая установка

Дата: 25.12.2026. Хост: Windows 11, QEMU WHPX + OVMF (UEFI), 8 ГБ RAM, 4 vCPU. Базовые диски `run/m0-vms/*` не изменялись; использовались overlay и новый пустой диск для свежей установки.

## Артефакты и хэши

| Артефакт | Размер | SHA-256 |
|---|---|---|
| `catalog/components.json` (`2026-12-25-a2`, 34 модуля) | 115 610 Б | `d675c3c5d065b7faec1a584eac25a193ecc5017b2d65d528ff4d20eee2cb538f` |
| `system/engine/CoreXEngine.psm1` | — | `05603cb21a3e3cdc4d70c5c33e075a8e33e38ecce0b36b8976983112189dce9e` |
| `system/engine/CoreXEngine.ps1` | — | `997cf009d46e26d1018b22fb23eb5e898d4035a264253893e3a530271a624769` |
| `run/offline-target/release/corex-offline.exe` (static CRT) | 601 600 Б | `613cf3e3997003e1ac44a6b401b77d335d48017500bf2a2fee3f499935af325c` |
| `run/ti-target/release/corex-ti.exe` (static CRT) | 347 648 Б | `9ebad72c589011aed56142ad433fd6094f6bba6577cc007ce9d51712e071b8bd` |
| `run/a2-pe/boot.wim` (WinPE, cx-setup + RunCoreXOffline) | 541 260 630 Б | — |
| `run/a2-pe/CoreX-11-0_81-a2.iso` (метка `COREX_11_0A2`) | 6 905 769 984 Б | `0a1176eb9801916fd812012d43a266b21947e5a48fdb1cd55cdec628044fa4c1` |

`corex-offline.exe` A2: добавлен `build-selection`, перед `RegLoadKeyW` включаются `SeRestorePrivilege`/`SeBackupPrivilege`/`SeTakeOwnershipPrivilege`, существующие ключи реестра открываются с `KEY_SET_VALUE` до `RegCreateKeyExW` (иначе `DPS`, `WdiServiceHost`, `WdiSystemHost`, `SecurityHealthService` давали win32=5 администратору).

## Хост-тесты (финальное дерево)

- `corex-offline`: 13/13 (на фикстуре `registry-mini.json`, 60 служб, добавлен `InventorySvc`).
- `corex-ti`: 3/3 unit-теста.
- Pester `tests/CoreXEngine.Tests.ps1`: 9/9 (PS 5.1, Pester 3.4, `FakeSystem` без изменений хоста).
- `corex-offline validate --catalog catalog/components.json`: `version=2026-12-25-a2 modules=34 tiers=[19,4,6,5] profiles=4 shellModes=3 perUserTemplates=11`; все 6 селекций валидны.
- `python -m py_compile scripts/a2-http.py`: ok.
- `tests/run.ps1` дополнен шагами `shell/ti` и Pester; сам скрипт целиком не перезапускался (нужен PS7 + DISM preflight, известный ACL-квирк).

## Overlay-тесты QEMU (C80 и C79)

Скрипты `run/a2-serve/c80.ps1`, `c79.ps1` (не входят в поставку): локальный payload-root + обновлённые engine/ti/catalog по HTTP; применяли селекции `remove_all_winrust.json` (C80, shell `winrust_only`) и `remove_all_stock.json` (C79, shell `stock_explorer`), затем `-VerifySelection`, `-UndoLast` + `-VerifyAll`, повторный `-ApplyPlan`, `-RestoreAll` + `-VerifyAll`, и проверку отсутствия vault (state/history не должны меняться), плюс `corex-ti --check` и запуск `cmd.exe /c "whoami > file"` под TI.

| Шаг | C80 (overlay, базовый M0) | C79 (чистый overlay) |
|---|---|---|
| apply remove_all | ok, ops=118, changes=16 | ok, ops=118, changes=32 |
| VerifySelection | ok, 95 условий, diffs=0 | ok, 95 условий, diffs=0 |
| UndoLast + VerifyAll | ok, diffs=0 | ok, diffs=0 |
| apply + RestoreAll + VerifyAll | ok, diffs=0, restoreChanges=12 | ok, diffs=0, restoreChanges=18 |
| нет vault → apply fail, state/history неизменны | ok | ok |
| `corex-ti --check` / `whoami` | true / `nt authority\system` | true / `nt authority\system` |

Отчёты: `c80.json`, `c79.json`. Примечание: C80 — overlay после предыдущих тестов; C79 для чистого прогона пересоздавался из базового `m0-vms/c79/disk.qcow2`. `whoami` показывает `nt authority\system`, потому что служба `TrustedInstaller` запускается от `LocalSystem`; `sc qc TrustedInstaller` подтверждает `SERVICE_START_NAME : localSystem`, а запись `WinDefend\Start` (2→4) и `WdFilter\Start` (4→0→4) под TI подтверждает реальные права.

## Офлайн-фаза (WinPE) и свежая установка

1. **Offline apply на сохранённых кустах под SYSTEM** (`offline-apply-system-test.json`): `sysCode=0`, baseline создан, ошибок нет; под администратором остались только ACL-отказы четырёх ключей служб, что и привело к исправлению `winreg.rs` (см. выше). В реальном WinPE (SYSTEM) `offline-report.json`: `errors: []`, warnings только `print_spooler: PrintNotify` и `defender: MDCoreSvc` (шаблоны отсутствуют в LTSC 26100).
2. **Свежая установка (финальный ISO, WinPE):** 3 шага cx-setup (RU+EN, WinRust shell, диск 40 ГБ), `wimlib-imagex apply` + `corex-offline` в WinPE, перезагрузка; Unattend создаёт `corex`, AutoLogon 2; `CoreXPostSetup` (AtLogOn, highest) выполнил `CoreXEngine.ps1 -ApplyPlan -Selection selection.json -Phases postsetup,runtime -UseTi`: `postsetup.done` → `done rc=0` (12:31:38), `state.json` создан, shell `winrust_only`.
   - `postsetup.log`/`engine.log`: edge-карантин с останосом EdgeUpdate, `winrust install exit=0` (topbar, rtaskmgr-win32, rust-settings, rust-shortcuts, rust-explorer), `trim ownership enforced: DoSvc/InventorySvc/SvcHostSplitThresholdInKB`, `winrust_shell enable`.
   - В системе: `rs-shell`/`rust-explorer`/`topbar` запущены; `HKCU\...\Winlogon\Shell = C:\Program Files\rust-explorer\rs-shell.exe`; задачи `topbar`, `rs-overlay` есть, `WinRust-update` и `CoreXPostSetup` отсутствуют; `C:\Program Files\rust-explorer\{rust-explorer.exe,rs-shell.exe}`, `rtaskmgr`, `rust-settings`, `rust-shortcuts` на месте.
   - Defender: `C:\Program Files\Windows Defender\MsMpEng.exe` на месте (бинари не удалялись); службы `WinDefend/WdFilter/WdNisDrv/WdNisSvc/Sense/SecurityHealthService` = Start 4, `MDCoreSvc` отсутствует; 7 политик = 1.
   - `SvcHostSplitThresholdInKB = 67108864`; per-user шаблоны `WpnUserService`, `CDPUserSvc`, `BcastDVRUserService` и их LUID-инстансы = Start 4; `DoSvc=4`, `InventorySvc=4`, `wuauserv=4` после self-heal.
   - **Первый ребут и wuauserv:** сразу после первого ребута Windows 11 26100 сбрасывает `Start` службы `wuauserv` с 4 на 3 (наблюдалось на двух чистых прогонах и на промежуточных). Ручная установка 4 переживает последующие ребуты. Для автоматического устранения `ApplyPlan` при планировании ребута регистрирует одноразовую задачу `CoreXSelfHeal` (AtLogOn, highest) с `-ApplyPlan -Phases all -NoReboot`; на финальном стенде задача выполнилась после входа, переприменила offline-операции online (`wuauserv := 4`), удалила себя. RunOnce-вариант отвергнут: под WinRust `rs-shell` ключ `HKLM\...\RunOnce` не исполнялся.
   - `VerifySelection`: **ok=true, 96 условий, diffs=0** (после self-heal); `shellMode=winrust_only`.
3. **Ограничение доказательства:** свежая установка выполнялась с ISO, собранным из исправленного `corex-offline` и движка до финальных правок self-heal/каталога; окончательный ISO `0a1176eb…` пересобран уже после них. Правки (`CoreXSelfHeal`, удаление неиспользуемого `preseed_autorestart`) проверены на том же чистом стенде через HTTP-доставку engine/catalog; в `fresh.json` `state.catalogSha256 = 9cfcaa…` (каталог того момента; финальный `d675c3c5…` отличается только удалением неиспользуемого поля preseed). Полный цикл установки на окончательном ISO не повторялся.

## Известные ограничения A2

- `MDCoreSvc`, `PrintNotify`, `GamingServices`, `Speech`/`Speech_OneCore` отсутствуют в LTSC 26100: движок пишет warning, verify для отсутствующих служб/задач толерантен; `feature_disable` для неизвестной фичи пропускается.
- Хэши LUID-инстансов per-user служб меняются после первого входа; движок раскрывает шаблоны по маске `<base>(_[0-9a-f]{4,12})?`.
- `C:\Windows\CoreX\bin\corex-ti.exe` при массовых Tier-4 операциях создаёт SYSTEM-задачу на каждый вызов (≈1–2 с при уже запущенной службе); batch-режим — этап C.
- На старых C80/C79 бинари Defender уже удалены прежним `Strip -Aggressive`; на свежей A2 установке они на месте.
- В `fresh.json` `postsetup.done` от автоматического прогона `rc=0`; последующие ручные `fresh-fix`/self-heal его не перезаписывали (файл создаётся только `postsetup.cmd`).
- Свободное место на D: после сборок ~6,6 ГБ; `run/a2-media` и overlay-диски можно чистить, ISO лежит в `run/a2-pe/CoreX-11-0_81-a2.iso`.

## Файлы

- `fresh.json` — отчёт коллектора со свежей установки (verify, службы, задачи, логи, selection/baseline).
- `c80.json`, `c79.json` — отчёты overlay-прогонов.
- `offline-apply-system-test.json` — прогон `corex-offline apply` под SYSTEM на сохранённых кустах.
- `fresh-setup-step3.png`, `fresh-before-postsetup.png`, `fresh-winrust-desktop.png` — скриншоты свежей установки (шаг 3, первый вход до postsetup, рабочий стол WinRust после).

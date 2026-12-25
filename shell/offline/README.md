# corex-offline — offline CLI Core X (WinPE)

Standalone Rust crate (edition 2021, собственный `Cargo.lock`, пустая `[workspace]` — в корневой workspace не входит). Без PowerShell и .NET: только Win32 registry API (`RegLoadKeyW`, `RegOpenKeyExW`, `RegCreateKeyExW`, `RegQueryValueExW`, `RegSetValueExW`, `RegDeleteValueW`, `RegUnLoadKeyW`) + `MoveFileExW` для атомарной записи.

Зависимости закреплены точно: `serde =1.0.230`, `serde_json =1.0.157`, `windows-sys =0.59.0` (features: `Win32_Foundation`, `Win32_System_Registry`, `Win32_Security`, `Win32_System_Threading`, `Win32_Storage_FileSystem`). `.cargo/config.toml` задаёт `-C target-feature=+crt-static` — бинарь зависит только от системных DLL и работает в WinPE.

## Сборка и тесты (Windows, offline)

```powershell
$env:CARGO_TARGET_DIR = 'D:\windowsx\run\offline-target'
$env:TEMP = 'D:\windowsx\run\test-temp'; $env:TMP = $env:TEMP
. D:\windowsx\scripts\devshell.ps1; Initialize-MsvcEnv
cargo test  --manifest-path D:\windowsx\shell\offline\Cargo.toml --locked --offline
cargo build --manifest-path D:\windowsx\shell\offline\Cargo.toml --locked --offline --release
```

Бинарь: `run/offline-target/release/corex-offline.exe` (сборка A2 2026-12-25: 601 600 байт, SHA-256 `613cf3e3997003e1ac44a6b401b77d335d48017500bf2a2fee3f499935af325c`).

Примечание по хосту: `run/pwsh/pwsh.exe` (PS7) в этой среде периодически получает `Access denied` при создании новых файлов в `shell\offline` (ACL каталога), поэтому сборка/тесты запускались через Windows PowerShell 5.1 (`powershell.exe`) с `scripts\devshell.ps1; Initialize-MsvcEnv`. После появления `Cargo.lock` и с `--locked` шаг `cargo test` из `tests/run.ps1` (PS7) работает; при изменении `Cargo.toml` генерировать lock лучше из PS5 или `bash`.

## Устройство

- `src/model.rs` — схема каталога и селекции, валидатор, резолвер профиля (`requires`-замыкание, снятие конфликтов, ровно один shell-режим, per-user шаблоны без hex-суффиксов, проверка offline-операций).
- `src/registry.rs` — трейт `RegistryBackend`, `MemoryRegistry` и JSON-фикстуры (`corex/registry-fixture.v1`).
- `src/winreg.rs` — Windows-бэкенд: монтирование offline-кустов SYSTEM/SOFTWARE (перед `RegLoadKeyW` включаются `SeRestorePrivilege`/`SeBackupPrivilege`/`SeTakeOwnershipPrivilege`; существующие ключи открываются с `KEY_SET_VALUE` до попытки создания — ключи служб `DPS`/`Wdi*`/`SecurityHealthService` запрещают `KEY_CREATE_SUB_KEY` администратору), атомарные чтение/запись/удаление значений и перечисление подключей.
- `src/engine.rs` — определение ControlSet, снятие/слияние `baseline-offline.json` (schema `corex/baseline-offline.v1`), применение offline-операций, `verify`, `detect_module`.
- `src/util.rs` — атомарная запись файлов (`.tmp` → `MoveFileExW`), чтение JSON.
- `src/main.rs` — CLI: `validate`, `resolve-profile`, `build-selection` (`--profile`, `--shell`, `--keep`, `--no-defaults`, `--out`), `apply`, `verify`; коды выхода 0/1/2.

## Тесты

`tests/offline.rs` (13 тестов) на фикстуре `tests/fixtures/registry-mini.json`: активный ControlSet = `ControlSet002` (ловушка `ControlSet001` не затрагивается), отсутствие `Select\Current` → ошибка, снятие baseline до apply, отсутствующие политики в baseline (`existed:false`), per-user шаблоны (`WpnUserService`, `WpnUserService_4e87f`, `CDPUserSvc_4e87f`, …), Defender только `Start=4`+политики (без файловых операций), применение профиля `ultra_light`, сохранение аудио и отмена `app_user_services` в `gaming`, идемпотентность/неперезапись baseline, `verify` ловит дрейф, dry-run без побочных эффектов, валидация селекций (requires/conflicts/две shell-оболочки), `resolve_selection_from_keep_flags`, JSON-фикстуры round-trip.

Фикстура — синтетическая: 60 служб в `ControlSet002` (включая `InventorySvc` для `background_services`), `Select\Current=2`, у `HELLO`/`Defender` значения Start соответствуют реальным дефолтам Windows 11; это не слепок хоста.

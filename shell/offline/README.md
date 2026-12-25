# corex-offline — offline CLI Core X (WinPE)

Standalone Rust crate (edition 2021, собственный `Cargo.lock`, пустая `[workspace]` — в корневой workspace не входит). Без PowerShell и .NET: только Win32 registry API (`RegLoadKeyW`, `RegOpenKeyExW`, `RegCreateKeyExW`, `RegQueryValueExW`, `RegSetValueExW`, `RegDeleteValueW`, `RegUnLoadKeyW`) + `MoveFileExW` для атомарной записи.

Зависимости закреплены точно: `serde =1.0.230`, `serde_json =1.0.157`, `windows-sys =0.59.0` (features: `Win32_Foundation`, `Win32_System_Registry`, `Win32_Security`, `Win32_Storage_FileSystem`).

## Сборка и тесты (Windows, offline)

```powershell
$env:CARGO_TARGET_DIR = 'D:\windowsx\run\offline-target'
$env:TEMP = 'D:\windowsx\run\test-temp'; $env:TMP = $env:TEMP
. D:\windowsx\scripts\devshell.ps1; Initialize-MsvcEnv
cargo test  --manifest-path D:\windowsx\shell\offline\Cargo.toml --locked --offline
cargo build --manifest-path D:\windowsx\shell\offline\Cargo.toml --locked --offline --release
```

Бинарь: `run/offline-target/release/corex-offline.exe` (сборка 2026-12-25: 501 248 байт, SHA-256 `18dd347effd7168f704f7092e8b6ec447119c40c7b2aacf0edcb704b0b470c75`).

Примечание по хосту: `run/pwsh/pwsh.exe` (PS7) в этой среде периодически получает `Access denied` при создании новых файлов в `shell\offline` (ACL каталога), поэтому сборка/тесты запускались через Windows PowerShell 5.1 (`powershell.exe`) с `scripts\devshell.ps1; Initialize-MsvcEnv`. После появления `Cargo.lock` и с `--locked` шаг `cargo test` из `tests/run.ps1` (PS7) работает; при изменении `Cargo.toml` генерировать lock лучше из PS5 или `bash`.

## Устройство

- `src/model.rs` — схема каталога и селекции, валидатор, резолвер профиля (`requires`-замыкание, снятие конфликтов, ровно один shell-режим, per-user шаблоны без hex-суффиксов, проверка offline-операций).
- `src/registry.rs` — трейт `RegistryBackend`, `MemoryRegistry` и JSON-фикстуры (`corex/registry-fixture.v1`).
- `src/winreg.rs` — Windows-бэкенд: монтирование offline-кустов SYSTEM/SOFTWARE, атомарные чтение/запись/удаление значений и перечисление подключей.
- `src/engine.rs` — определение ControlSet, снятие/слияние `baseline-offline.json` (schema `corex/baseline-offline.v1`), применение offline-операций, `verify`, `detect_module`.
- `src/util.rs` — атомарная запись файлов (`.tmp` → `MoveFileExW`), чтение JSON.
- `src/main.rs` — CLI: `validate`, `resolve-profile`, `apply`, `verify`; коды выхода 0/1/2.

## Тесты

`tests/offline.rs` (12 тестов) на фикстуре `tests/fixtures/registry-mini.json`: активный ControlSet = `ControlSet002` (ловушка `ControlSet001` не затрагивается), отсутствие `Select\Current` → ошибка, снятие baseline до apply, отсутствующие политики в baseline (`existed:false`), per-user шаблоны (`WpnUserService`, `WpnUserService_4e87f`, `CDPUserSvc_4e87f`, …), Defender только `Start=4`+политики (без файловых операций), применение профиля `ultra_light`, сохранение аудио и отмена `app_user_services` в `gaming`, идемпотентность/неперезапись baseline, `verify` ловит дрейф, dry-run без побочных эффектов, валидация селекций (requires/conflicts/две оболочки), JSON-фикстуры round-trip.

Фикстура — синтетическая: 59 служб в `ControlSet002`, `Select\Current=2`, у `HELLO`/`Defender` значения Start соответствуют реальным дефолтам Windows 11; это не слепок хоста.

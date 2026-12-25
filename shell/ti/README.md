# corex-ti — запуск команды под токеном службы TrustedInstaller

Компактный Rust CLI (edition 2021, windows-sys 0.59.0, статический CRT в `.cargo/config.toml`). Используется `CoreXEngine` для Tier-4 операций (Defender, защищённые службы/ключи) и будет переиспользован `CoreXComponents.exe` на этапе C.

## Сборка и тесты (Windows, offline)

```powershell
$env:CARGO_TARGET_DIR = 'D:\windowsx\run\ti-target'
. D:\windowsx\scripts\devshell.ps1; Initialize-MsvcEnv
cargo test --manifest-path D:\windowsx\shell\ti\Cargo.toml --locked --offline
cargo build --manifest-path D:\windowsx\shell\ti\Cargo.toml --release --locked --offline
```

Бинарь A2: `run/ti-target/release/corex-ti.exe`, 347 648 байт, SHA-256 `9ebad72c589011aed56142ad433fd6094f6bba6577cc007ce9d51712e071b8bd`. Unit-тестов 3 (разбор аргументов, кавычки MSVC/cmd).

## CLI

```
corex-ti.exe --check                         # проверить получение токена, напечатать сообщение
corex-ti.exe [--verbose] -- <exe> [args...]  # запустить команду под токеном TrustedInstaller
```

Код возврата: код дочерней команды; 1 — ошибка токена/запуска; 2 — ошибка аргументов.

## Как получается токен

- Включаются привилегии `SeDebugPrivilege`, `SeImpersonatePrivilege`, `SeAssignPrimaryTokenPrivilege` (если есть), `SeIncreaseQuotaPrivilege`.
- При необходимости стартует служба `TrustedInstaller` (`OpenSCManagerW`/`OpenServiceW`/`StartServiceW`, ожидание `RUNNING`), затем через `CreateToolhelp32Snapshot` ищется `TrustedInstaller.exe` (fallback `TiWorker.exe`).
- `OpenProcess(PROCESS_QUERY_INFORMATION)` (fallback `PROCESS_QUERY_LIMITED_INFORMATION`) → `OpenProcessToken(TOKEN_DUPLICATE|TOKEN_QUERY)` → `DuplicateTokenEx(MAXIMUM_ALLOWED, SecurityImpersonation, TokenPrimary)` → `CreateProcessAsUserW` (fallback `CreateProcessWithTokenW`), ожидание и возврат кода.
- Важно: DACL токена службы TrustedInstaller не даёт администратору дублировать токен (`OpenProcessToken` → win32=5 даже с включённым `SeDebugPrivilege`). Поэтому при ошибке прямого получения CLI создаёт одноразовую задачу планировщика от SYSTEM (`CoreXTi_<pid>`, `/ru SYSTEM`, `/sc once`, `/tr "cmd.exe /c C:\Windows\Temp\cxti_<pid>.cmd"`), запускает её, ждёт файл результата `C:\Windows\Temp\cxti_<pid>.res` (до 1800 с; таймаут увеличен в Stage C, чтобы через `corex-ti.exe` можно было запускать длинные действия `CoreXEngine.ps1`, включая RestoreAll) и удаляет задачу/временные файлы. Внутри SYSTEM-хелпера (`--system-helper <res>`) тот же код дублирует токен и запускает дочернюю команду.
- Служба `TrustedInstaller` на Windows 11 запускается от `LocalSystem` (`sc qc TrustedInstaller` → `SERVICE_START_NAME : localSystem`), поэтому `whoami` дочернего процесса показывает `nt authority\system`; это токен процесса TrustedInstaller с его привилегиями, что подтверждено записью `WinDefend\Start=4` и `WdFilter\Start=0/4` (см. `docs/measurements/A2`).
- Временные файлы: `C:\Windows\Temp\cxti_<pid>.cmd/.res/.out`; имена без пробелов, PID процесса, удаляются после запуска.

## Ограничения

- Требуются права администратора для создания SYSTEM-задачи и запуска службы.
- Каждый вызов с бутстрапом добавляет задачу планировщика; при массовых Tier-4 операциях это заметно по времени (в A2 ~1–2 с на вызов при уже запущенной службе). В этапе C возможен batch-режим.

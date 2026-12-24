# Core X — AGENT_STATE

Обновлено: 2026-12-25 (Europe/Minsk). Зафиксированное состояние: **C80**, тег `vC80` (хеш — `git rev-parse vC80`). Рабочее дерево после коммита чистое.

## 1. Текущие факты

- **ISO:** `build/out/CoreX-11-0_80-c.iso`, 6 036 285 440 байт, SHA-256 `a6991fc719d21112d6a720ef66d953c07c932328fd5149ce3bbc6431598c7895`. Хеш сверен на хосте 25.12.2026 командой `sha256sum build/out/CoreX-11-0_80-c.iso` и совпал с `build/out/CoreX-11-0_80-c.iso.sha256`.
- **База:** Windows 11 Enterprise LTSC 2024 Evaluation x64, build `26100.1742`.
- **Оболочка:** WinRust v0.8.8 (по умолчанию включена в установщике). В C80 добавлен 10-й флажок установщика «WinRust shell».
- **Память (8 ГБ VM, 4 vCPU, WHPX; Task Manager):** C80 **~1,8 ГБ (22 %)**, 49 служб в svchost = **713 МБ**, `SearchHost` 176 МБ и `StartMenuExperienceHost` 100 МБ возвращаются. Ориентир X-Lite Micro 11 24H2 V2 SE на той же VM: **0,8 ГБ, 45 процессов**.
- **Компоненты:** `CoreXComponents.exe` (Rust Win32 UI, 21 строка «Удалить/Вернуть») + `CoreXComponents.ps1`. В C75 добавлены 8 тумблеров, включая Background services (33 службы).
- **Payload:** `run/shellpayload-c56` (877 МБ). Закреплённые SHA-256: WinRust.exe `45120ae4…7194c`, BraveSetup.exe `69c5595f…15085`, CoreXComponents.exe `cf6c80e2…e178`, OneDriveSetup.exe `4e52168f…e8212`, GameInputRedist.msi `6bccbc74…f20a`.
- **MAS_AIO.cmd:** удалён антивирусом хоста из `run/shellpayload-c56` 25.12.2026 в 01:44:45 (Defender, ThreatID 2147916991, ресурс `MAS_AIO.cmd`). В ISO C80 файл присутствует; для пересборки требуется повторная загрузка и SHA-256 pin. Хеш в рабочей копии не снимался.

## 2. Сделано на Этапе 0 (Фиксация, 25.12.2026)

1. Удалён файл `CON` (`\\?\D:\windowsx\CON`) — через `[IO.File]::Delete` из PowerShell; после удаления `Test-Path` = False, `git status` его не показывает.
2. Закоммичены изменения C73–C80 в 7 файлах и замеры `docs/measurements/2026-12-24-XLite/` (README + 9 PNG).
3. Обновлены до C80: `README.md`, `docs/IMPLEMENTATION.md`, `KNOWN_ISSUES.md` (добавлен раздел «2026-12-25 · C73–C80 и открытые дефекты»).
4. Создан этот файл — `docs/AGENT_STATE.md`.
5. Поставлен аннотированный тег `vC80` на коммит фиксации.
6. Проверки:
   - `sha256sum build/out/CoreX-11-0_80-c.iso` → совпал.
   - `run/pwsh/pwsh.exe -NoProfile -ExecutionPolicy Bypass -File tests/run.ps1`:
     - `PASS: PowerShell syntax`;
     - `Modules: 26`, `Manifest validation: OK`, `PASS: modules, package integrity and rollback`;
     - Rust: `14 + 4 + 13 + 6 = 37` тестов passed, 0 failed;
     - `Local tests passed. Checking optional DISM prerequisites separately.` — затем `installer/Build-NT.ps1 -Preflight` упал на `New-Item: image_builder/build.ps1:117 Access to the path 'D:\windowsx\build\logs' is denied` (известное ограничение ACL каталога `build\`, дефект #8 в старом списке). Итоговый exit code `tests/run.ps1` — 1 из-за этого необязательного шага; Rust/Pester-часть зелёная.

## 3. Изменённые файлы (C73–C80 + Этап 0)

Код C73–C80 (закоммичен на Этапе 0):
- `installer/pe/main.cpp` — 10-й флажок «WinRust shell» (по умолчанию включён), запись `keep_winrust`.
- `installer/vm/postsetup.cmd` — чтение `keep_winrust`; пропуск WU-блока при `keep_wu=1`; пропуск Edge-purge и удаления ярлыков Edge при `keep_edge=1`; отключение 18 фоновых служб + Xbox/Store/per-user по флагам; `ServicesTrim=1`; ветка `keep_winrust=0` (ярлыки Core X Components).
- `installer/vm/activate.cmd` — не глушит `wuauserv` при `keep_wu=1`.
- `installer/vm/trim.cmd` — 3-проходный цикл `taskkill` (C77).
- `installer/vm/shell/shortcuts.ps1` — ярлык Core X Components на рабочем столе (C75).
- `settings/CoreXComponents.ps1` — 8 новых тумблеров и функций.
- `shell/components/src/main.rs` — 21 строка, окно 780×700, шаг 28 px.

Документация Этапа 0:
- `README.md`, `docs/IMPLEMENTATION.md`, `KNOWN_ISSUES.md`, `docs/AGENT_STATE.md`.
- `docs/measurements/2026-12-24-XLite/` (README + `c73-06.png`, `c75-04.png`, `c75-06.png`, `c77-05.png`, `c79-05.png`, `c79-07.png`, `c80-04.png`, `xlite-08.png`, `xlite-10.png`).

## 4. Риски и открытые вопросы

- **qcow2-диски прошлых VM не сохранились:** в `run/CoreX-11-0_79-c`, `run/CoreX-11-0_80-c`, `run/xlite/vm` только скриншоты и логи. Для M0 нужны свежие установки C80, C79 и X-Lite.
- **MAS_AIO.cmd** отсутствует в локальном payload (карантин Defender хоста). ISO C80 не затронут. Без файла пересборка ISO невозможна; нужно скачать заново и закрепить SHA-256.
- **Воспроизводимой сборки C80 нет:** `image_builder/build.ps1` и `image_builder/vm.ps1` устарели (C56), `scripts/vm-launch.ps1` по умолчанию TCG/6144 МБ/C55. Скрипт `Build-CoreX.ps1` — Этап F.
- **Доки старше C80:** `ARCHITECTURE.md`, `BUILD.md`, `PERFORMANCE.md`, `DEVELOPMENT_LOG.md`, `ROADMAP.md`, `verification/README.md`, `docs/CORE_X_HANDOFF_C55.md`, `docs/CORE_X_FINISH_PLAN.md` — исторические, не обновлялись.
- **Открытые дефекты 1–11** (полный список — в `KNOWN_ISSUES.md`, раздел «2026-12-25»); закрываются на Этапах A–B. Дополнительно: `Disable-Feature -Remove` в `CoreXComponents.ps1` для Hyper-V/WSL2/Speech; `Restore-BackgroundServices` не запускает службы; `Remove-Edge` удаляет каталоги без бэкапа; `Remove-Defender` через `sc config` не проходит PPL.
- **`.ps1` без BOM** с кириллицей (`settings/CoreXComponents.ps1`, `system/services/Strip.ps1`, `deployment/Stage.ps1`) — дефект #11.
- **Проверка тестов:** `tests/run.ps1` завершается с кодом 1 на необязательном `build.ps1 -Preflight` из-за ACL `build\logs`; это не ошибка Rust/Pester-части.
- **WHPX:** в логах QEMU повторяются `WHPX: Failed to set register 00002095, hr=c0350005`, прогоны при этом завершались (не фатально, но фиксировать в M0).

## 5. Следующий этап — M0 (Атрибуция RAM). План

Цель: до проектирования каталога `components.json` точно разложить разницу между ~1,8 ГБ (C80) и ~0,8 ГБ (X-Lite) по userland, svchost, per-user службам и kernel pool.

1. **Скрипт замера** `scripts/measure-memory.ps1` (совместим с PS 5.1, ASCII или UTF-8 BOM, без внешних зависимостей; вывод — JSON в `C:\Windows\CoreX\measure\*.json` и POST на хост-коллектор):
   - `GetPerformanceInfo` через P/Invoke: `PhysicalTotal`, `PhysicalAvailable`, `Used = Total - Available`, `CommitTotal`, `KernelPaged`, `KernelNonpaged`, `SystemCache`;
   - процессы: `PID`, имя, `WorkingSet`, `PrivateBytes` (`Win32_Process` / `Get-Process`), плюс маппинг `svchost PID -> список служб` (`Win32_Service.ProcessId`);
   - драйверы и kernel pool: `Win32_SystemDriver`, счётчики `\Memory\Pool Paged Bytes`, `Pool Nonpaged Bytes`, `Cache Bytes`; срез загруженных модулей (`driverquery`/`EnumDeviceDrivers`, если доступно);
   - `VBS/HVCI`: `Win32_DeviceGuard` (`VirtualizationBasedSecurityStatus`, `SecurityServicesRunning`), `bcdedit /enum {current}` (`hypervisorlaunchtype`);
   - `HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\SvcHostSplitThresholdInKB`; `Get-MMAgent` (`MemoryCompression`); версия ОС/build.
2. **Стенд:** QEMU 8 ГБ RAM / 4 vCPU / WHPX (и отдельно проверить, что WHPX-прогон стабилен; при падении — зафиксировать команду и точный вывод, не подменять цифры). Свежая установка C80, C79 и X-Lite (`run/xlite/Micro11-24H2-V2SE.iso`, 30 ГБ qcow2, BIOS). Вход, 10 минут простоя без открытых окон, затем снятие JSON.
3. **Анализ и отчёт:** `docs/measurements/M0/` — JSON-срезы `c80.json`, `c79.json`, `xlite.json`, сводная таблица и diff «где потерян 1 ГБ» (userland-процессы, svchost по группам служб, per-user процессы, kernel paged/nonpaged/cache, вклад VBS/HVCI, эффект `SvcHostSplitThresholdInKB` и `MemoryCompression`).
4. **Критерий готовности:** JSON-отчёты и сводный diff-отчёт в `docs/measurements/M0/`; понятен список главных потребителей RAM; обновлены `docs/AGENT_STATE.md` и при необходимости `KNOWN_ISSUES.md`; локальный коммит.

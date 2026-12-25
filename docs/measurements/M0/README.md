# Core X M0 — атрибуция памяти (25.12.2026)

Цель: до проектирования каталога `components.json` разложить разницу между Core X и X-Lite по userland, `svchost`, per-user службам и kernel pool. Замеры сняты `scripts/measure-memory.ps1` (ASCII, PS 5.1, SHA-256 `590a49f45f2e1bd325907ce53d749d6f013468ea5a347dee0550f02ab322c546`, 27 434 байт) в QEMU 11.2, WHPX, 4 vCPU, 8 ГБ RAM, на дисках, сохранённых в `run/m0-vms/`.

## 0. Главные выводы

1. **«1,8 ГБ» у C80/C79 — это состояние первого бута после `postsetup`.** После перезагрузки `GetPerformanceInfo.Used` падает: C80 **1701,69 → 1339,59 МБ**, C79 **1825,96 → 1322,75 МБ**. Причина — kernel paged pool, раздутый обслуживанием (`DISM /ResetBase`, `compact`, удаление компонентов): C80 `KernelPaged` 409,84 → 170,91 МБ, C79 396,36 → 104,21 МБ; `KernelNonpaged` 179,66 → 75,24 и 176,02 → 55,92 МБ.
2. **Стабильная разница C80 (после ребута) с X-Lite — +342,3 МБ `Used`** (1339,59 vs 997,25; без учёта процесса-коллектора +340,8 МБ). Вклад: ядро **+105,1 МБ** (paged +88,0, nonpaged +17,0), `svchost` **−31,0 МБ** (C80 454,8 vs X-Lite 485,8), остальное (userland и перекрытие общих страниц) ≈ **+268 МБ** по `Used`.
3. **WinRust при установке сам ставит `SvcHostSplitThresholdInKB = 0x4000000` (64 ГБ)** в `HKLM\SYSTEM\CurrentControlSet\Control` (`run/WinRust/src/install/explorer.rs`, `apply_service_trim`, с бэкапом в своём state-ключе). Значение начинает работать после перезагрузки: C80 после ребута — **25 `svchost` / 454,8 МБ**, C79 (стоковый Explorer, порог по умолчанию `0x380000` = 3,5 ГБ) — **48 `svchost` / 671,3 МБ**. Эффект порога: **−216,5 МБ WS и −23 процесса**, в пределах ожиданий M1 (250–400 МБ; здесь нижняя граница).
4. **C80 (WinRust) vs C79 (стоковый Explorer) после ребута по общему `Used` почти равны:** 1339,59 vs 1322,75 МБ (+16,8 МБ). Порог экономит 216,5 МБ в `svchost`, `trim.cmd` убирает `SearchHost` (175,0 МБ), нет `explorer` (149,1 МБ) — но добавляются процессы WinRust (133,1 МБ), kernel pool (+86,0 МБ) и на этом снимке `TiWorker` (+34,2), `Registry` (+20,5) и др. **Вывод: экономия WS не равна экономии `Used` — общие страницы оболочек остаются в памяти/кэше.**
5. **VBS/HVCI в C80 уже выключены** (`Win32_DeviceGuard.VirtualizationBasedSecurityStatus = 0`, `SecurityServicesRunning = [0]`, строки `hypervisorlaunchtype` в `bcdedit` нет). Выигрыша 150–300 МБ из M1 на C80 взять неоткуда. **`MemoryCompression = False` и `PageCombining = False` у всех трёх систем** — A/B `Disable-MMAgent -MemoryCompression` на C80 бессмысленен (уже выключено); включение потребует pagefile (сейчас фиксированный 1024 МБ).
6. **X-Lite грузится под OVMF только в BIOS.** Попытка UEFI-загрузки: `BdsDxe: failed to start Boot0002 "UEFI QEMU DVD-ROM ...": Time out`, затем `failed to load Boot0003 "UEFI QEMU HARDDISK ...": Not Found` и PXE (скриншот [xlite-uefi-boot-fail.png](xlite-uefi-boot-fail.png)). C80/C79 — UEFI. Разница зафиксирована в `xlite.json` (поле `note`, `firmware.firmware = "BIOS"`).
7. **`poolmon` отсутствует во всех трёх системах** (`poolmon.available = false`, per-tag pool в JSON не собирался). Топ драйверов по `Paged Pool` (`driverquery /v`) одинаков: `DXGKrnl` 2,70 МБ, `Ntfs` 2,18 МБ, `cht4vbd` 1,37 МБ (Stopped), `ReFS` 0,78 МБ (Stopped), `PEAUTH` 0,55, `fvevol` 0,52. Разница kernel pool — системный paged pool, а не сторонние драйверы.
8. **Per-user службы нормализованы** (`_<hex>`-суффикс срезается): C80/C79 — 24 шаблонных экземпляра (`_4e87f`), X-Lite — 22 (`_213b8`). C80/C79 держат `CDPUserSvc`, `CDPSvc`, `cbdhsvc`, `OneSyncSvc`, `UnistoreSvc`, `UserDataSvc`, `PimIndexMaintenanceSvc`, `UdkUserSvc` в Disabled/Stopped; X-Lite держит `CDPUserSvc` (в одном `svchost` с `WpnUserService`, 42,9 МБ) и `cbdhsvc` (18,9 МБ) запущенными.

## 1. Стенд и методика

| Параметр | Значение |
|---|---|
| QEMU | 11.2.0, `-machine q35 -accel whpx -cpu host -smp 4 -m 8192` |
| Дисплей | `-display none`, снимки через HMP `screendump` |
| Сеть | `-netdev user,id=net0 -device e1000e` (гость видит хост как 10.0.2.2) |
| Прошивка | C80/C79: UEFI (`edk2-x86_64-code.fd`, pflash readonly); X-Lite: BIOS (SeaBIOS) |
| Диски | `run/m0-vms/c80/disk.qcow2` 13 015 515 136 Б; `run/m0-vms/c79/disk.qcow2` 14 589 100 032 Б; `run/m0-vms/xlite/disk.qcow2` 8 325 562 368 Б |
| C80 | ISO `build/out/CoreX-11-0_80-c.iso` (SHA-256 `a6991fc7…c7895`), выбор по умолчанию: только WinRust; `postsetup` завершён 02:08:04; замер №1 — 02:34 (первый бут); перезагрузка; замер №2 — 03:42 (после 10 мин простоя) |
| C79 | тот же ISO, **снята галочка WinRust** (`keep_winrust=0`), остальные 9 тоже сняты; `postsetup` завершён 02:51:12; замер №1 — 03:02 (`c79-firstboot.json`); перезагрузка; замер №2 — 03:58 (10 мин простоя) |
| X-Lite | `run/xlite/Micro11-24H2-V2SE.iso` (BIOS); `AutoUnattend.xml` создаёт `Admin` с пустым паролем и автологином, установка — Enter на выборе ОС и диска; рабочий стол ~03:10; замер 03:27 (10+ мин после входа) |
| Мониторинг | `-monitor tcp:4449`, `-qmp tcp:4450`; WHPX-предупреждения `Failed to set register 00002095, hr=c0350005` повторяются, но не фатальны |
| Коллектор | запускался elevated (UAC подтверждён), self WS на момент `GetPerformanceInfo`: C80 79,47; C79 79,44; X-Lite 77,90 МБ |

**Важно о методике.** `GetPerformanceInfo` снимается до любых CIM/WMI-запросов. Процессы и службы собираются после, поэтому в суммах WS присутствуют `WmiPrvSE`, запущенные коллектором (3 процесса, ~72 МБ, во всех трёх снимках), а сам процесс коллектора помечен `isCollector = true`. Сумма WS процессов не аддитивна с `Used` (общие страницы). В JSON есть `usedExcludingCollectorSelfMB`, но без вычета WMI-провайдеров.

## 2. Сводная таблица (МБ, если не указано иное)

| Метрика | C80 1-й бут | C80 после ребута | C79 1-й бут | C79 после ребута | X-Lite |
|---|---:|---:|---:|---:|---:|
| `Used` (GetPerformanceInfo) | 1701,69 | **1339,59** | 1825,96 | **1322,75** | **997,25** |
| `Used` без self-коллектора | 1621,83 | 1260,12 | 1746,82 | 1243,31 | 919,36 |
| self-коллектор на момент замера | 79,86 | 79,47 | 79,13 | 79,44 | 77,90 |
| `CommitTotal` | 1632,66 | 1131,78 | 1498,88 | 999,54 | 805,92 |
| `KernelPaged` | 409,84 | 170,91 | 396,36 | 104,21 | 82,89 |
| `KernelNonpaged` | 179,66 | 75,24 | 176,02 | 55,92 | 58,21 |
| `KernelTotal` | 589,50 | 246,15 | 572,38 | 160,13 | 141,10 |
| `SystemCache` | 6378,62 | 1338,09 | 6240,71 | 777,25 | 923,64 |
| `PoolPagedBytes` (счётчик) | н/д | 172,2 | н/д | 106,4 | 83,1 |
| `PoolNonpagedBytes` (счётчик) | н/д | 75,9 | н/д | 56,9 | 58,3 |
| Процессов (`Get-Process`) | 84 | 64 | 85 | 83 | 54 |
| Служб запущено | 60 | 60 | 61 | 59 | 60 |
| `svchost`: процессов | 44 | **25** | 49 | **48** | **24** |
| `svchost`: сумма WS | 595,58 | **454,80** | 766,30 | **671,33** | **485,77** |
| `svchost`: служб привязано | 50 | 55 | 55 | 54 | 56 |
| `SvcHostSplitThresholdInKB` | н/д (не читался) | 67 108 864 (`0x4000000`) | н/д (не читался) | 3 670 016 (`0x380000`) | 134 217 728 (`0x8000000`) |
| `MemoryCompression` / `PageCombining` | False / False | False / False | False / False | False / False | False / False |
| VBS (`VirtualizationBasedSecurityStatus`) | 0 | 0 | 0 | 0 | н/д (сбой провайдера) |
| Прошивка | UEFI | UEFI | UEFI | UEFI | BIOS |

Полные срезы: [c80.json](c80.json), [c79.json](c79.json), [c79-firstboot.json](c79-firstboot.json), [xlite.json](xlite.json). Детальные таблицы (топ процессов, все группы `svchost`, per-user службы, запущенные службы, топ драйверов) — [summary.md](summary.md), генерируется `scripts/m0-diff.py`.

## 3. Первый бут: откуда взялись «1,8 ГБ»

| Переход | C80 | C79 |
|---|---:|---:|
| `Used`: 1-й бут → после ребута | 1701,69 → 1339,59 (**−362,10**) | 1825,96 → 1322,75 (**−503,21**) |
| `KernelPaged`: 1-й бут → после ребута | 409,84 → 170,91 (**−238,93**) | 396,36 → 104,21 (**−292,15**) |
| `KernelNonpaged`: 1-й бут → после ребута | 179,66 → 75,24 (**−104,42**) | 176,02 → 55,92 (**−120,10**) |
| `svchost` WS: 1-й бут → после ребута | 595,58 → 454,80 (−140,78; процессов 44 → 25) | 766,30 → 671,33 (−94,97; процессов 49 → 48) |

Первый бут C80/C79 против X-Lite (`Used`): **+704,44** и **+828,71 МБ** соответственно. Из них:

- C80 1-й бут − X-Lite: ядро **+448,40** (paged +326,95, nonpaged +121,45), `svchost` **+109,81**, остаток (userland/общие страницы) **+146,23**.
- C79 1-й бут − X-Lite: ядро **+431,28** (paged +313,47, nonpaged +117,81), `svchost` **+280,53**, остаток **+116,90**.

То есть большая часть разрыва «1,8 ГБ против 0,8 ГБ» — это **остаточный kernel pool после `postsetup`** (DISM/ResetBase/compact/удаление компонентов) плюс разбиение `svchost` и оболочка, а не постоянное потребление. Для честных замеров (M1, E) систему нужно либо перезагрузить перед снятием, либо считать «холодным стартом» именно второй бут. Полный JSON C80 первого бута не сохранился (перезаписан замером после ребута); цифры выше — из консольного вывода коллектора в 02:34. JSON C79 первого бута сохранён.

Отдельно: первый замер C80 в 02:19 (не elevated) дал 1872,48 МБ `Used` и 49 `svchost` / 764,1 МБ — разброс первого бута 1702–1872 МБ в зависимости от момента снятия (в 02:19 ещё шли фоновые задачи после `end`).

## 4. После ребута: C80 против X-Lite (+342,3 МБ `Used`, +340,8 без self-коллектора)

| Компонент | C80 | X-Lite | Δ (C80 − X-Lite) |
|---|---:|---:|---:|
| `Used`, МБ | 1339,59 | 997,25 | **+342,34** |
| `Used` без self, МБ | 1260,12 | 919,36 | **+340,76** |
| `KernelPaged`, МБ | 170,91 | 82,89 | +88,02 |
| `KernelNonpaged`, МБ | 75,24 | 58,21 | +17,03 |
| `svchost` WS, МБ | 454,80 | 485,77 | −30,97 |
| Сумма WS всех процессов без коллектора, МБ | 1347,1 | 1169,6 | +177,5 |
| … из них не-`svchost`, МБ | 892,3 | 683,8 | +208,5 |
| `CommitTotal`, МБ | 1131,78 | 805,92 | +325,86 |

По процессам (сумма WS по имени, без коллектора; вклад в сумму, не в `Used`):

| Процесс | C80 | X-Lite | Δ |
|---|---:|---:|---:|
| `StartMenuExperienceHost` | 98,9 | 9,3 | **+89,6** |
| `Registry` | 98,9 | 13,8 | **+85,2** |
| `TiWorker` | 70,5 | 0 | **+70,5** |
| `topbar` | 35,4 | 0 | +35,4 |
| `rs-launcher` | 28,6 | 0 | +28,6 |
| `ShellAppRuntime` | 27,3 | 0 | +27,3 |
| `taskhostw` | 41,8 | 16,2 | +25,6 |
| `rust-explorer` | 17,2 | 0 | +17,2 |
| `rs` | 13,1 | 0 | +13,1 |
| `conhost` | 28,9 | 17,6 | +11,3 |
| `VSSVC` | 10,7 | 0 | +10,7 |
| `TrustedInstaller` | 9,4 | 0 | +9,4 |
| `RuntimeBroker` | 26,9 | 19,5 | +7,4 |
| `rs-shell` / `reshell` | 7,2 / 4,2 | 0 | +11,4 |
| `explorer` | 0 | 123,0 | **−123,0** |
| `ShellExperienceHost` | 0 | 72,6 | **−72,6** |
| `svchost` | 454,8 | 485,8 | −31,0 |
| `MoUsoCoreWorker` | 0 | 29,4 | −29,4 |
| `sppsvc` | 0 | 15,3 | −15,3 |
| `dwm` | 89,8 | 95,8 | −5,9 |

Остаток `Used` после ядра и `svchost` (≈ +268 МБ) больше суммы не-`svchost` WS (+208,5 МБ) — разница объясняется общими страницами, кэшем и тем, что `Used` снят до CIM-запросов. **Ориентироваться нужно на `Used`.**

Оговорки к снимку C80: сразу после ребута активны `TiWorker` (70,5 МБ), `TrustedInstaller` (9,4), `VSSVC` (10,7), `wlms` (4,4), а `Registry` показывает 98,9 МБ (у C79 — 78,5, у X-Lite — 13,8). Это похоже на остаточное обслуживание/аномалию WS, а не на устойчивое состояние; для финальных цифр нужны 3 холодных старта (этап E).

## 5. C80 против C79 после ребута: что даёт WinRust и порог

| Метрика | C80 (WinRust) | C79 (стоковый Explorer) | Δ |
|---|---:|---:|---:|
| `Used`, МБ | 1339,59 | 1322,75 | +16,84 |
| `svchost` процессов / WS, МБ | 25 / 454,80 | 48 / 671,33 | **−23 / −216,53** |
| `SearchHost`, МБ | 0 (убит `trim.cmd`) | 175,03 | −175,03 |
| `explorer`, МБ | 0 | 149,14 | −149,14 |
| `RuntimeBroker`, МБ | 26,9 | 62,4 | −35,5 |
| WinRust-стек (`topbar`, `rs-launcher`, `ShellAppRuntime`, `rust-explorer`, `rs`, `rs-shell`, `reshell`), МБ | 133,1 | 0 | **+133,1** |
| `TiWorker` | 70,5 | 36,3 | +34,2 |
| `Registry` | 98,9 | 78,5 | +20,5 |
| `KernelPaged` / `KernelNonpaged`, МБ | 170,91 / 75,24 | 104,21 / 55,92 | +66,70 / +19,32 |
| `CommitTotal`, МБ | 1131,78 | 999,54 | +132,24 |

Итог: порог `svchost` экономит 216,5 МБ WS и 23 процесса, но **общий `Used` в этом снимке даже на 16,8 МБ выше**, чем у стокового Explorer: экономия оболочечных WS (SearchHost/explorer/RuntimeBroker) в значительной мере приходится на общие страницы, а WinRust добавляет 133,1 МБ собственных процессов и ядро +86,0 МБ. Это ключевой факт для M2: «убить UWP-оболочку» ≠ «получить ту же экономию в `Used`». При этом `trim.cmd`/IFEO нарушают требование обратимости и в M2 заменяются чистыми режимами Shell.

## 6. Механизм `svchost`: `SvcHostSplitThresholdInKB`

- Правильное место значения — **`HKLM\SYSTEM\CurrentControlSet\Control`**, имя `SvcHostSplitThresholdInKB` (DWORD, КБ). Первая версия коллектора читала `...\Session Manager\Memory Management` и получала `null`; коллектор исправлен, значение из `Control` проверено на хосте (3 670 016 = `0x380000`) и во всех трёх гостях.
- **C80:** `0x4000000` = 67 108 864 КБ = 64 ГБ. Установлено WinRust в `apply_service_trim()` (`run/WinRust/src/install/explorer.rs`), бэкап — в state-ключе WinRust (`RX_STATE`). На первом буте значение записывается во время `postsetup` и действует не полностью (44 `svchost` / 595,6 МБ); после ребута — 25 / 454,8 МБ.
- **C79:** 3 670 016 (`0x380000`, 3,5 ГБ — дефолт Windows) → 48 `svchost` / 671,3 МБ.
- **X-Lite:** 134 217 728 (`0x8000000`, 128 ГБ) → 24 `svchost` / 485,8 МБ. Дополнительный зонд: `SvcHostSplitDisable = 1` стоит на 12 ключах служб (RpcSs, RpcEptMapper, RasMan, UserDataSvc, UnistoreSvc, SystemEventsBroker, DcomLaunch, BrokerInfrastructure, BFE, Power, PlugPlay, mpssvc) — это стандартный набор ядерных служб, а не механизм X-Lite.
- Вывод для M1: порог нужно выставлять явно в офлайн-фазе (`corex-offline.exe`) и **согласовать с WinRust**, который уже меняет его и хранит собственный бэкап; иначе движок и WinRust будут перезаписывать baseline друг друга.

## 7. VBS/HVCI, MemoryCompression, pagefile

- **C80/C79:** `Win32_DeviceGuard`: `VirtualizationBasedSecurityStatus = 0`, `SecurityServicesConfigured = [0]`, `SecurityServicesRunning = [0]`, `CodeIntegrityPolicyEnforcementStatus = 2`; в реестре `EnableVirtualizationBasedSecurity`, `HVCI\Enabled`, `CredentialGuard\Enabled` отсутствуют; `Lsa\RunAsPPL = 2`; `bcdedit /enum {current}` строки `hypervisorlaunchtype` не содержит. VBS/HVCI уже выключены — экономить нечего.
- **X-Lite:** запрос `Win32_DeviceGuard` падает с `Provider load failure` (зафиксировано в `errors`); в реестре только `CachedDrtmAuthIndex = 0`, `RequireMicrosoftSignedBootChain = 1`; VBS-ключей нет; LSA `RunAsPPL = 2`; прошивка BIOS.
- **`Get-MMAgent` (elevated):** `MemoryCompression = False`, `PageCombining = False`, `ApplicationLaunchPrefetching = False`, `ApplicationPreLaunch = False`, `OperationAPI = False`, `MaxOperationAPIFiles = 512` — одинаково у всех трёх.
- **Pagefile:** C80/C79 — фиксированный `C:\pagefile.sys 1024 1024`; X-Lite — `c:\pagefile.sys 16 4096`, фактически выделено 16 МБ.
- Вывод: A/B `Disable-MMAgent -MemoryCompression` из M1 на C80 не даст эффекта (уже выключено). Если проверять включение сжатия — только вместе с pagefile и отдельным замером.

## 8. Per-user службы (нормализованные имена)

| Шаблон | C80 | C79 | X-Lite |
|---|---|---|---|
| `WpnUserService` | Running/Auto (pid 2560) | Running/Auto (pid 3244) | Running/Auto (pid 1096) |
| `CDPUserSvc` | Stopped/Disabled | Stopped/Disabled | **Running/Auto** (pid 1096) |
| `cbdhsvc` | Stopped/Disabled | Stopped/Disabled | **Running/Auto** (pid 3496) |
| `webthreatdefusersvc` | Running/Auto (pid 2512) | Running/Auto (pid 3216) | Stopped/Disabled |
| `NPSMSvc` | Running/Manual (pid 4700) | Stopped/Manual | Stopped/Manual |
| `OneSyncSvc`, `UnistoreSvc`, `UserDataSvc`, `PimIndexMaintenanceSvc`, `UdkUserSvc` | Stopped/Disabled | Stopped/Disabled | Stopped/Manual (кроме `OneSyncSvc`/`PimIndexMaintenanceSvc` — отсутствуют) |
| `BcastDVRUserService` | Stopped/Disabled | Stopped/Disabled | Stopped/Manual |
| Всего экземпляров | 24 | 24 | 22 |

Суффиксы: Core X — `_4e87f`, X-Lite — `_213b8`. Коллектор режет суффикс регуляркой `^(.+)_([0-9a-fA-F]{4,12})$` в `baseName`; полные имена сохранены рядом.

## 9. Драйверы и kernel pool

- `poolmon.exe` отсутствует в C80, C79 и X-Lite (`poolmon.available = false`, `note = "poolmon.exe not present; per-tag pool attribution unavailable"`). RAMMap на VM не ставился.
- Топ `Paged Pool` по `driverquery /v` одинаков во всех системах: `DXGKrnl` 2,70 МБ, `Ntfs` 2,18, `cht4vbd` 1,37 (Stopped), `ReFS` 0,78 (Stopped), `PEAUTH` 0,55, `fvevol` 0,52, `Acx01000` 0,48 (Stopped), `Vid` 0,42, `BTHPORT` 0,37 (Stopped), `HdAudAddService` 0,37 (Stopped). Полные списки драйверов (State, StartMode, PathName) — в JSON.
- Разница `KernelPaged` между системами (C80 170,9; C79 104,2; X-Lite 82,9 после ребута) не объясняется драйверами и их кодом; это системный paged pool (обслуживание, реестр, WMI, загрузка оболочки). Для точной атрибуции по тегам нужен `poolmon`/RAMMap (не установлены; установка в гостя — отдельное решение).

## 10. Ограничения, риски, следующий шаг

- **Один снимок на состояние** (3 холодных старта на 8 и 4 ГБ — этап E). C80 после ребута снят при работающем `TiWorker`, что могло завысить kernel pool и `Used`; C79 после ребута — при `TiWorker` 36,3 МБ.
- **Коллектор сам влияет на замер:** self 77,9–79,5 МБ в `Used` (вычтен в `usedExcludingCollectorSelfMB`), `WmiPrvSE` ~72 МБ в суммах WS (не вычтен; одинаково у всех трёх).
- **Первый бут C80:** полный JSON не сохранён, в отчёте — только записанные значения консоли (02:34) и отдельный не-elevated снимок 02:19.
- **X-Lite — BIOS, C80/C79 — UEFI:** разница зафиксирована; на UEFI-загрузку X-Lite повлиять не удалось (OVMF timeout). Для M0 это принято; при строгом сравнении в E это надо учитывать.
- **WinRust меняет службы и `SvcHostSplitThresholdInKB` сам** (плюс `DoSvc`, `InventorySvc` и бэкап в своём state-ключе) — на этапе A нужно решить, как `CoreXEngine`/baseline уживаются с этим (двойной владелец настроек).
- **`MAS_AIO.cmd`** в `run/shellpayload-c56` всё ещё отсутствует (карантин Defender хоста 25.12 в 01:44); для M0 не требовался.

**Что это значит для M1 (предложения по фактам):**

1. `SvcHostSplitThresholdInKB` — подтверждённый рычаг: −216,5 МБ WS `svchost`, −23 процесса (25 vs 48) на 8 ГБ. Сделать явным в офлайн-фазе и отвязать от скрытого твика WinRust.
2. VBS/HVCI и `MemoryCompression` на C80 уже выключены — эти пункты M1 не дадут экономии; на 4 ГБ имеет смысл проверить только сжатие памяти с pagefile.
3. Реальные цели после ребута: WinRust-стек 133,1 МБ; `StartMenuExperienceHost` 98,9 МБ (у X-Lite 9,3); `Registry` 98,9 МБ (аномалия?); `TiWorker`/обслуживание 70,5+24,4 МБ; kernel pool +105 МБ относительно X-Lite. Оболочные режимы M2 и M3 (батчи служб) должны мерить `Used`, а не сумму WS.

## 11. Артефакты

- `c80.json` — C80 после ребута (финальный); `c79.json` — C79 после ребута; `c79-firstboot.json` — C79 первый бут; `xlite.json` — X-Lite (финальный).
- `xlite-reg.json` — зонд реестра X-Lite (порог `0x8000000`, версия 26100.2 UBR 2, pagefile); `xlite-svchost-probe.json` — `SvcHostSplitDisable` на 12 службах.
- `c80-postsetup.txt`, `c79-postsetup.txt` — полные логи `postsetup` из гостей.
- `summary.md` — автотаблицы `scripts/m0-diff.py`.
- Скриншоты: `c80-post-reboot-desktop.png`, `c79-post-reboot-desktop.png`, `xlite-desktop.png`, `xlite-uefi-boot-fail.png`.
- `environment.json` — конфигурация стенда, диски, SHA-256, тайминги.
- Диски VM сохранены: `run/m0-vms/c80/disk.qcow2`, `run/m0-vms/c79/disk.qcow2`, `run/m0-vms/xlite/disk.qcow2` (в git не входят).
- Скрипты: `scripts/measure-memory.ps1`, `scripts/m0-report-server.py`, `scripts/m0-diff.py`, `scripts/m0-probe-svchost.ps1`, `scripts/m0-probe-reg.ps1`.

Воспроизведение замера в гостях (пример для C80): на хосте `python scripts/m0-report-server.py --port 18080 --dir run/m0-reports`; в госте под администратором `powershell -NoProfile -ExecutionPolicy Bypass -File C:\Users\Public\m.ps1 -Name c80` (скрипт скачивается с `http://10.0.2.2:18080/measure-memory.ps1`), после замера на хосте `python scripts/m0-diff.py --out docs/measurements/M0`.

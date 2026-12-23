# C46 — финальная сборка Core X Matte (Core X Shell, стоковый Windows 11 Shell + Windhawk)

**Дата:** 2026-12-22 · **Ветка:** `codex/corex-nt` · **Статус:** финальная для ветки «матовое чёрное стекло».

## Паспорт

| | |
|---|---|
| ISO | `build/out/CoreX-11-0_46-c.iso` (5 291 780 096 байт) |
| SHA-256 | `f7a2e5d70e97df82b63aa0188979c2342cec0e42b79a0078c69457366ae8df0b` |
| Установщик | PE-мастер: язык «Русская и английская», оболочка `Core X Shell (Matte Black + Windhawk)` (по умолчанию, Enter×3) |
| apply | 16:47:00 → 16:51:5x (≈2:50), перезагрузка → снова мастер шага 1 → `@quit` → загрузка с диска |
| Конфигурация VM | QEMU 11.2, WHPX, 8 ГБ RAM, 4 vCPU, IDE, q35, UEFI, 40 ГБ qcow2 |
| Диск VM | `run/CoreX-11-0_46-c/` (qcow2 удалён при приборании; скрины и отчёты в `docs/measurements/2026-12-21-C46/`) |

## Что в финале (проверено на C46)

- **OOBE без сброса**: старт ВМ 16:53:43 → рабочий стол (фаза 1, стоковый светлый Shell) к 16:58:05
  (**≈4:20**); `theme.cmd` больше не убивает explorer. Полный автомат: `postsetup` стартует в 16:56:07,
  `desktop-ready` 16:57:08, `winsxs` 16:57:28–16:57:57, `compact` 16:57:57–17:02:18, `windhawk`
  17:02:22–17:03:09, **`done` 17:03:09**, Reserved Storage off 17:03:09, `end` 17:03:10.
- **Матовое чёрное стекло**: helper `shellrestart.cmd` (из `theme.cmd` через `wscript`, обычные права,
  сессия пользователя) в 17:03:15 перезапускает StartMenu/SearchHost/explorer.
  «Пуск» — чёрное стекло, **5 пинов** (Microsoft Edge, Settings, File Explorer, Calculator, Notepad);
  панель задач чёрная, 5 иконок (Start, Search, File Explorer, Edge, Settings); быстрые настройки тёмные;
  тёмный экран блокировки `summit.jpg` с русской датой («вторник, 22 декабря»); обои тёмные, значки
  «Этот компьютер»/«Корзина»/Edge; ярлыков Windhawk нет.
- Задачи: после `end` остались только `CreateExplorerShellUnelevatedTask` и `WindhawkRunUITask`;
  `CoreXPostSetup`/`CoreXWUBlock` удалены, `shell.ready` удалён, `theme.done` на месте.
- **Диск**: `dism /Online /Set-ReservedStorageState /State:Disabled` в конце postsetup снял 7.1 ГБ резерва:
  сразу после postsetup `usedMB 9734` (9.5 ГиБ), в boot/idle-замерах **9681 / 9671 МБ** (≤10 ГБ ✓).
- `wublock.cmd` (provision после Optimize + postsetup + SYSTEM-задача): 11 задач
  `UpdateOrchestrator/WaaSMedic/WindowsUpdate` отключены, `wuauserv`/`UsoSvc`/`WaaSMedicSvc` Start=4,
  правила брандмауэра `CoreX-WU/DO/USO-Block` и записи `hosts` для WU-эндпоинтов, `SoftwareDistribution`
  очищена (в C46 `Download = 0 МБ` сразу после postsetup).
- **Холодная перезагрузка**: старт ВМ 17:12:58 → рабочий стол 17:14:48 (**≤1:50**, авто-вход), затем
  установленные обои/панель/«Пуск»/трей на месте.

## Замеры C46 (8 ГБ RAM, коллектор PowerShell)

| Снимок | Время | Занято ОЗУ, МБ | Без коллектора* | Процессов | Служб всего/running | CPU, % | Диск, МБ |
|---|---|---:|---:|---:|---:|---:|---:|
| boot (`uptimeSec 289`) | 17:17:53 | **1274.2** | ≈1163 (1.14 ГиБ) | 82 | 261 / 57 | 0 | **9681.2** |
| idle10m (`uptimeSec 892`) | 17:27:54 | **1523.0** | ≈1314 (1.25 ГиБ) | 87 | 261 / 64 | 3 | **9671.3** |

\* коллектор: PowerShell 96.1 МБ (boot) / 155.6 МБ + WmiPrvSE 38.3 МБ (idle10m) + conhost ~15 МБ.

Топ boot (МБ): SearchHost 183.0, explorer 155.6, StartMenuExperienceHost 105.8, powershell 96.1, dwm 92.5,
Registry 64.2, svchost 50.1, ShellHost 40.0, RuntimeBroker 35.8, svchost 35.8, svchost 32.0, sihost 31.6.
Defender выключен (4/4 false), брандмауэр Domain/Private/Public включён.

**Честное объяснение отклонений:**
- boot без коллектора ≈1.14 ГиБ — в ориентире ≤1.2 ГБ; с коллектором 1274 МБ (как в C35 — 1243 МБ).
  Windhawk-моды (инъекция в explorer/StartMenu/SearchHost/ShellHost) добавляют ~50 МБ к стоковому Shell.
- **idle10m 1523 МБ** выше ориентира: в 10-минутное окно попал пакет фонового обслуживания Windows
  («StartWhenAvailable» задачи после установки: `ScheduledDefrag`, `SystemRestore\SR` (VSS/swprv),
  `SilentCleanup`, `WinSAT`, `.NET NGEN`, `Power Efficiency Diagnostics` — служб стало 64 вместо 57),
  а также повторные попытки WU. Чистого idle10m без обслуживания в C46 получить не удалось.
- **WU до конца не побеждён**: OOBE/USO workflow сам возвращает `wuauserv` в Manual (SCM 7040:
  16:55:56, 17:01:45) и `DoSvc` (Start=2) качает обновления в обход правил брандмауэра по службам и
  `hosts` (в `hosts` не было регионального имени `fe3cr.delivery.mp.microsoft.com`; в 14:44–14:46
  скачано 611 МБ `608d1e…`, затем папка исчезла, диск 9905 МБ). Подробности — `KNOWN_ISSUES.md`, дефекты 48–50.
  Несмотря на это, диск остался ≤10 ГиБ (9671–9905 МБ).

## Файлы

- `c46-06.png` — рабочий стол OOBE (фаза 1, серый «Пуск»); `c46-08.png` — после helper (чёрная панель задач, трей);
  `c46-09.png` — чёрный «Пуск» 5 пинов; `c46-10.png` — тёмные быстрые настройки; `c46-b1.png` — холодный старт;
  `c46-lock.png` — тёмный экран блокировки.
- `reports/boot.json`, `reports/idle10m.json` — замеры (idle10m с фоновым обслуживанием).
- `reports/boot-first.json`, `reports/idle10m-during-maintenance.json` — те же данные до перезаписи.
- `diag14-postsetup.txt` — журнал postsetup C46, `diag15-wu.txt` — SCM/WU-события, `diag23-wu-bypass.txt` — DoSvc→fe3cr.

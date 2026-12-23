# C45 — Reserved Storage отключён (диск 9.4 ГиБ); WU всё ещё качает через OOBE-процесс

**Дата:** 2026-12-22 · **Статус:** промежуточный; ISO/диск удалены.

## Изменения

- `postsetup.cmd`: `dism /Online /Set-ReservedStorageState /State:Disabled` перенесён в конец (после Windhawk,
  перед чисткой) — сработал: сразу после postsetup `diskUsedMB = 9897.7` (9.4 ГиБ).
- `provision.cmd`: `wublock.cmd` перенесён **после** `Optimize.ps1`/`Strip.ps1` (до создания задач).

## Результат

- OOBE: старт 16:09:10 → рабочий стол 16:15:04 (≤ 5:54), после helper 16:20:52 — чёрный «Пуск» 5 пинов,
  панель задач, трей; `postsetup.log` заканчивается `reserved` → `cleanup` → `end`.
- **WU снова пролез:** SCM 7040: 16:11:20 `wuauserv disabled→demand` (после specialize-запуска wublock),
  затем 16:12:59 postsetup снова отключил, 16:16:52 снова `disabled→demand`; WU-клиент: 16:11:52, 16:17:26/41,
  16:27:15 — скачан `608d1e…` 853.7 МБ, `SoftwareDistribution = 942 МБ`, диск вернулся к 11.2 ГБ.
  Задачи `UpdateOrchestrator` при этом оставались отключёнными — службу возвращает сам OOBE/USO workflow.
- **Живой тест блокировки сети (`wufw.cmd`)**: правила брандмауэра на исходящий трафик для служб
  `wuauserv`/`DoSvc`/`UsoSvc` + записи в `hosts` для WU-эндпоинтов + службы disabled. Через 6 минут:
  `Download = 0 МБ`, `wuauserv Stopped/Disabled regStart=4`. Решение интегрировано в `wublock.cmd` (C46).

## Файлы

- `c45-06.png` — рабочий стол фазы 1; `c45-08.png` — после helper; `c45-09.png` — «Пуск» 5 пинов.
- `diag14-postsetup.txt`, `diag15-wu-still-runs.txt`, `wufw-test.log`.

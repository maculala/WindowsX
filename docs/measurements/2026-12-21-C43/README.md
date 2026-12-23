# C43 — wublock в postsetup; WU оживает через OOBE/OpenUSO; start2.bin всё ещё теряется

**Дата:** 2026-12-22 · **Статус:** промежуточный; ISO/диск удалены.

## Изменения

- `wublock.cmd` вынесен в отдельный файл, вызывается из `postsetup.cmd` напрямую и из SYSTEM-задачи `CoreXWUBlock`
  (в C43 — в начале postsetup, сразу после политик).
- `Stage.ps1` копирует `wublock.cmd`.

## Результат

- `wublock.log`: все 11 задач и службы отключены (03:58:26), `postsetup.log` заканчивается `done` (04:02:26) и `end`.
- **WU снова ожил**: 04:07:22 `wuauserv disabled → demand start`, 04:07:35 «found 1 update», 04:07:42 и 04:15:05
  «An update was downloaded». Т.е. уже запущенный OOBE-процесс обновления (USO) сам возвращает службу и качает
  обновление, даже когда задачи и службы отключены.
- После helper осталось **3 пина** в «Пуске» (StartMenu из OOBE успел перезаписать `start2.bin` до убийства) —
  исправлено в C44 (helper копирует `start2.bin` после `taskkill`, до старта explorer).
- Замечено: `sc config WaaSMedicSvc`/`WaaSMedicSvc` Start=4 — только через реестр/SYSTEM.

## Файлы

- `c43-06.png` — «This might take a few minutes»; `c43-07.png` — рабочий стол фазы 1; `c43-10.png` — «Пуск» после helper (3 пина).
- `diag14-postsetup.txt`, `diag15-wu-reenable.txt` — журналы postsetup и повторного включения WU.

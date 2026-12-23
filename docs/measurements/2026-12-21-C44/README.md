# C44 — wublock до OOBE, start2.bin в helper; первые замеры (с 7 ГБ Reserved Storage)

**Дата:** 2026-12-22 · **Статус:** промежуточный; ISO/диск удалены, замеры сохранены.

## Изменения

- `provision.cmd`: вызов `wublock.cmd` (как SYSTEM, до OOBE) — правда, до `Optimize.ps1`, который тут же вернул
  `wuauserv`/`UsoSvc` в demand (исправлено в C45).
- `shellrestart.cmd`: копирует `start2.bin` после `taskkill` StartMenu/SearchHost/explorer и до старта explorer.

## Результат

- **Чистый первый вход без сброса**: старт 04:35:05 → рабочий стол 04:39:07 (4:02), панель задач 04:41:21,
  `postsetup.log`: start 04:37:45 → desktop-ready 04:38:46 → compact 2:43 → windhawk 46 с → `done` 04:42:53 → `end`;
  helper перезапустил explorer в 04:43:02. «Пуск» — матовое чёрное стекло, **5 пинов**, панель задач с 5 иконками,
  трей с Windhawk; экран блокировки тёмный (`c44-lock.png`, русская дата).
- Холодная перезагрузка (04:57:07 → 04:58:21): рабочий стол ≤ 1:14, авто-вход.
- **Замеры C44 (не финальные):** boot `usedRAM 1301.7 МБ` (uptime 268 с, коллектор PS 97.6 МБ), 82 процесса,
  261 служба (55 запущено); idle10m `1365.5 МБ` (PS 157.8 + WmiPrvSE 36.6), 78 процессов, 51 служба;
  диск по `Get-PSDrive` — **17 766 МБ** в boot и idle10m.
- **Причина раздутого диска:** `fsutil volume diskfree C:` показал `Used 9.1 ГБ` + `Total Reserved 7.1 ГБ` —
  **Reserved Storage**. `dism /Set-ReservedStorageState /State:Disabled` в postsetup (в начале, до compact)
  отчитался об успехе, но резерв остался включён. Ручное выполнение той же команды в живой VM + перезагрузка:
  `usedMB = 9318.7` (9.1 ГиБ), резерв снят. Вывод: отключать Reserved Storage нужно в конце postsetup.
- **WU:** wuauserv снова стал Manual после перезагрузки/логина (SCM 7040), WU-клиент скачивал обновления
  (04:37–04:53). `Optimize.ps1` (policy.json) возвращает wuauserv/UsoSvc в demand, если `wublock` вызван раньше него.

## Файлы

- `c44-06.png` — рабочий стол фазы 1; `c44-07.png` — светлая панель до helper; `c44-08.png` — чёрный «Пуск» 5 пинов;
  `c44-lock.png` — тёмный экран блокировки; `c44-b1.png` — холодный старт.
- `reports/boot.json`, `reports/idle10m.json` — замеры C44 (диск с 7 ГБ резерва — не для отчёта).
- `diag14-postsetup.txt`, `diag15-wu.txt`, `diag18-fsutil-reserved.txt`, `diag19-after-reserved-disable.txt`.

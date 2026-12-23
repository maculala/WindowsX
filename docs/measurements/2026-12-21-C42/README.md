# C42 — защита от WU: SYSTEM-задача для защищённых задач UpdateOrchestrator

**Дата:** 2026-12-22 · **Статус:** промежуточный; ISO/диск удалены при расчистке D:.

## Изменения

- `wublock.cmd` + одноразовая SYSTEM-задача `CoreXWUBlock` (создаётся/запускается/удаляется из postsetup):
  отключает 11 защищённых задач (`UpdateOrchestrator\*`, `WaaSMedic\PerformRemediation`, `WindowsUpdate\*`),
  службы `wuauserv`/`UsoSvc`/`WaaSMedicSvc` (Start=4 в реестре), удаляет `SoftwareDistribution\Download/DataStore`.
- `shellrestart.cmd`: после убийства старого StartMenu копирует `start2.bin` из `C:\Windows\CoreX\shell` в
  LocalState (иначе OOBE-экземпляр StartMenu перезаписывает его 3-пиновой раскладкой).

## Результат

- OOBE: старт 02:32:54 → рабочий стол фазы 1 в 02:37:07 (**4:13**); после helper (02:43:5x) рабочий стол
  с матовой панелью задач, 5 пинов, чёрный «Пуск», тёмные быстрые настройки. `postsetup.log` заканчивается `done`.
- `schtasks /change /disable` для `UpdateOrchestrator\*` от админа — **Access denied**; от SYSTEM
  (`CoreXWUBlock`) — SUCCESS для всех 11 задач (проверено `diag12`, `wutest.cmd`).
- **Но WU всё равно ожил**: в 02:50:33 (через ~6 мин после `wu-off`) `wuauserv` снова `disabled → demand`,
  в 02:50:55–02:53:15 найдено/скачано обновление. Причина: OOBE/USO update-workflow сам меняет тип запуска
  службы (не через задачи), см. C43–C46.
- Найден и исправлен баг `start2.bin` (3 пина вместо 5) — в C42 впервые применено копирование в helper.

## Файлы

- `c42-06.png` — рабочий стол фазы 1 (OOBE, «Пуск» серый, 3 пина); `c42-09.png` — после helper; `c42-10.png` — чёрный «Пуск» 5 пинов;
  `c42-11.png` — быстрые настройки; `c42-23.png` — проверка `CoreXWUBlock` (SYSTEM).
- `diag9-postsetup-wu.txt`, `diag10-wu-reenable.txt`, `diag12-tasks.txt` — доказательства.

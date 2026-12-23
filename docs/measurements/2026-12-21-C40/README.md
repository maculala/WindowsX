# C40 — поиск причины зависания OOBE и неудачный helper-таск

**Дата:** 2026-12-22 · **Статус:** диагностическая итерация (в `build/out` не выкладывалась).

## Что сделано

- В `provision.cmd` создавалась вторая задача `CoreXShellRestart` (onlogon, `/ru corex /rp ...`, без `/rl highest`),
  `shellrestart.cmd` ждал `shell.ready` и перезапускал оболочку; `windhawk.cmd` вместо убийства explorer
  импортировал `taskband.reg`, удалял установщик из payload и создавал `shell.ready`.
- Политики `NoAutoUpdate`/`DisableCloudOptimizedContent` остались в postsetup, добавлена попытка отключить WU-службы.

## Результат

- **OOBE снова повис** на «Still working on a few things. Almost there.» (>13 мин, экран гас по таймауту).
  Ctrl+Alt+Del показывает меню безопасности (сессия corex уже залогинена), Task Manager — нет explorer,
  Windhawk установлен. После «Sign out» → вход: рабочий стол в порядке (чёрный «Пуск», 5 пинов, трей).
- **Причина зависания OOBE найдена:** `theme.cmd` (RunOnce первого входа, выполняется ещё во время OOBE)
  делал `taskkill /f /im explorer.exe` + `start explorer.exe`. Убийство оболочки во время OOBE ломает
  переход OOBE → рабочий стол. Это же было в C31–C39 и не связано с политиками WU.
- **Почему не сработал helper-таск:** задачи, созданные `schtasks /ru corex /rp ...` без `/it`, выполняются
  в session 0 неинтерактивно (как и `CoreXPostSetup`); `start explorer.exe` оттуда невидим в сессии 2.
  Нужен процесс внутри пользовательской сессии (решение C41: скрытый helper из `theme.cmd` через `wscript`).
- **WU:** после `wu-off` службы снова поднялись, `608d1e…` (879 МБ) скачан заново. Плюс `start2.bin`
  перезаписывается экземпляром StartMenu из OOBE (3 пина вместо 5).

## Файлы

- `c40-06.png` — рабочий стол OOBE с открытым «Пуском» (фаза 1, серый, 3 пина); `c40-09.png`, `c40-10.png` —
  OOBE-экраны «This might take a few minutes» / «Still working…»; `c40-20.png` — Task Manager без explorer;
  `c40-37.png` — рабочий стол после перелогина (всё работает).

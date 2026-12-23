# C39 — Core X Matte: перенос политик WU в postsetup, первый OOBE без сброса

**Дата:** 2026-12-21/22 · **Статус:** промежуточный (в `build/out` не выкладывался; ISO/диск VM удалены при расчистке).

## Что изменено в C39

1. `NoAutoUpdate` и `DisableCloudOptimizedContent` перенесены из offline-хайва/`provision.cmd` в `postsetup.cmd`.
2. `windhawk.cmd` вызывает установщик напрямую (без `start /wait`) — postsetup больше не виснет на нём.
3. `provision.cmd`: тёмный экран блокировки (`PersonalizationCSP` + `Policies\...\Personalization LockScreenImage`).
4. `theme.ps1`: создаются `.lnk` пинов панели задач (File Explorer, Edge, Settings).
5. `Strip.ps1` разделён: базовый список Appx — в specialize, агрессивный (`-Aggressive`) — в postsetup.

## Фактический результат проверки

- **OOBE**: VM была остановлена на экране «This might take a few minutes. Don't turn off your PC» (~3 мин
  после старта OOBE). При следующем старте с диска (без CD) рабочий стол появился менее чем за минуту —
  OOBE завершился. То есть перенос политик WU не был причиной зависаний (см. C40: причина — `theme.cmd`,
  убивавший explorer во время первого входа OOBE).
- После входа: «Пуск» чёрный, 5 пинов, быстрые настройки тёмные (официальный установщик Windhawk лечит
  Start/Notification), тёмный экран блокировки работает (`c39-logout1.png`), раскладка на входе РУС.
- **Найденные дефекты C39 (исправлены в C40–C46):**
  - `postsetup.log` заканчивается на `windhawk` без `done`, задача `CoreXPostSetup` при этом удалена.
  - `windhawk.cmd` (запущен из задачи с highest-правами, session 0) убивает explorer и пытается запустить
    его из elevated-контекста — рабочий стол не возвращается (чёрный экран).
  - `taskband.reg`, импортированный в `theme.cmd`, не сохраняется: панель задач без пинов. В живой VM
    вылечено импортом `taskband.reg` и перезапуском explorer из обычного (не elevated) cmd.
  - OOBE на первом проходе всё ещё доходит до «Still working…» (зафиксировано в C40).

## Файлы

- `c39-start1.png` — чёрный «Пуск» с 5 пинами; `c39-quick1.png` — тёмные быстрые настройки;
  `c39-logout1.png` — тёмный экран блокировки; `c39-login1.png` — экран входа; `c39-boot1.png` — рабочий стол
  после перезагрузки (без пинов); `c39-w4.png` — панель задач с пинами после ручного импорта `taskband.reg`.

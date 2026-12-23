# C41 — первый чистый OOBE без сброса: helper в сессии пользователя

**Дата:** 2026-12-22 · **Статус:** промежуточный; ISO/диск удалены при расчистке D:.

## Изменения

- `theme.cmd` больше **не трогает explorer** во время OOBE: импортирует `taskband.reg` и запускает скрытый
  helper `shellrestart.vbs` → `shellrestart.cmd` (обычные права, сессия пользователя), который ждёт
  `C:\Windows\CoreX\shell.ready`.
- `windhawk.cmd` (elevated, session 0): установка Windhawk → `Mods` + `windhawk.reg` → `sc restart` →
  импорт `taskband.reg` → удаление `windhawk_setup_offline.exe` (−142 МБ из `C:\Windows\CoreX`, осталось 26 МБ) →
  создание `shell.ready`. `shellrestart.cmd` убивает StartMenu/SearchHost/explorer и запускает explorer.
- `postsetup.cmd`: пауза 45 с после `theme.done`, чтобы OOBE успел завершиться; в конце — попытка отключить WU.

## Результат

- **OOBE прошёл сам**: старт ВМ 01:57:04 → рабочий стол (фаза 1, серый «Пуск») 02:02:30 = **5:26** (без
  `system_reset`). `postsetup.log`: start 01:59:41 → desktop-ready 02:00:37 → winsxs 30 с → compact 5 мин →
  windhawk 70 с → `done` 02:07:24 → `end` 02:07:31; `CoreXPostSetup` и `CoreXShellRestart` удалены.
- В 02:07 helper перезапустил оболочку; в 02:08:07 рабочий стол уже с чёрной панелью задач, 5 иконками и
  треем; в 02:10 «Пуск» — матовое чёрное стекло, **5 пинов** (Microsoft Edge, Settings, File Explorer,
  Calculator, Notepad), быстрые настройки тёмные.
- **WU не был заблокирован**: `wuauserv` снова включился и к 02:16 скачал 879 МБ; TiWorker 95 МБ,
  svchost 345 МБ — замеры не снимались. `sc config WaaSMedicSvc start= disabled` — Access denied.

## Файлы

- `c41-07.png` — рабочий стол фазы 1 (OOBE); `c41-10.png` — после helper (панель задач); `c41-12.png` — чёрный «Пуск» 5 пинов;
  `c41-13.png` — быстрые настройки.

# C38 — Core X Matte (Windhawk): официальный установщик Windhawk, рабочий «Пуск»

**Дата:** 2026-12-21 · **Ветка:** `codex/corex-nt` · **Статус:** промежуточный, в `build/out` не выкладывался.

## Артефакты

| | |
|---|---|
| ISO | `run/CoreX-11-0_38-c/image.iso` (5 291 763 712 байт; каталог VM удалён при расчистке D:) |
| Установка | PE-мастер, Enter×3 → `Core X Shell (Matte Black + Windhawk)` |

## Что сделано и что подтвердилось

- **Start Menu Styler и Notification Center Styler заработали**: в postsetup Windhawk ставится официальным
  офлайн-установщиком `windhawk_setup_offline.exe /S /STANDARD`, затем копируются `Mods`, импортируется
  `windhawk.reg`, служба перезапускается. «Пуск» — чёрное матовое стекло, 5 пинов (Edge, Settings, File
  Explorer, Calculator, Notepad), быстрые настройки тёмные, панель задач чёрная (`c38-10.png`, `c38-12.png`).
- Подпись в мастере исправлена: «Core X Shell (Matte Black + Windhawk)».
- Taskbar Styler работает; пустые иконки на панели задач в живой VM лечатся `fix-pins.ps1` (иконки корректные).
- Тёмный экран блокировки (`PersonalizationCSP` + `Policies\...\Personalization`) добавлен в `provision.cmd`.

## Что не работало

- **OOBE** виснет на «Still working…» (>10 мин), помогает только `system_reset`.
- **postsetup зависал** на `start "" /wait` при вызове установщика Windhawk (ждал процесс трея).
- **idle10m испорчен**: TiWorker (~240 МБ) и обновления Windows; boot 1242 МБ с коллектором (~1.15 ГБ без),
  80 процессов, 56 служб, диск 11.0 ГБ; idle10m 2737 МБ / 12.4 ГБ — для отчёта не годится.
- Пины панели задач в образ не встроены (лечились вручную в VM).

## Файлы

- `c38-10.png` — рабочий стол после ремонта пинов; `c38-12.png` — чёрный «Пуск»; `c38-05/06/08/09/19.png` — промежуточные шаги.
- `reports/boot.json`, `reports/idle10m.json` — **грязные** замеры (с TiWorker/обновлениями), только для истории.

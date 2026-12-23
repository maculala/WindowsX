# C37 — Core X Matte (Windhawk), промежуточный результат

**Дата:** 2026-12-21 · **Ветка:** `codex/corex-nt` · **Статус:** зафиксирован как промежуточный, не финальный.

## Артефакт

| | |
|---|---|
| ISO | `build/out/CoreX-11-0_37-c.iso` (5 142 841 344 байт) |
| SHA-256 | `e3c475f907bb33362dcf05dcceb54d73f7720ffe7e3f70792993ecc73510d556` |
| Мастер | по умолчанию `Core X Shell` (`shell=0`), выбор пишется в `shell.mode` |
| Диск VM | `run/CoreX-11-0_37-c/disk.qcow2` (после отладки, 12.9 ГБ) |

## Что реально работает в C37

- Мастер установки тёмный; установка apply ≈ 3 мин 17 с (8 ГБ RAM, 4 vCPU, IDE).
- «Core X Shell» = стоковый Windows 11 Shell + Windhawk 1.7.3 (Engine + Taskbar/Start/Notification
  Styler, настройки в `windhawk.reg`) + тёмные обои + тёмная тема.
- Панель задач: чёрное стекло, иконки по центру; закреплены Проводник, Edge, Параметры.
- На рабочем столе: «Этот компьютер», «Корзина», Edge; обои — тёмная монохромная Aurora.
- В «Пуске» закреплены Edge, Параметры, Проводник, Калькулятор, Блокнот (`start2.bin`).
- Установка Windhawk из образа (лёгкий payload `run/whpayload`) — сервис стартует, Taskbar Styler
  применяется.

## Что не работает / не доделано

- **Start Menu Styler и Notification Center Styler не внедряются** в `StartMenuExperienceHost.exe`
  и `ShellHost.exe`; «Пуск» и быстрые настройки остаются стоково-серыми. Taskbar Styler работает.
  В отладочной VM проверены перезапуски сервиса/оболочки, чистка `ModsWritable`, установка полного
  `UI`+`Compiler`, запуск `windhawk.exe` и `-tray-only` — «Пуск» не перекрасился. Нужен перенос
  полноценного профиля модов (установка через UI/БД модов), а не только DLL+reg.
- **Пустые иконки закреплённых на панели задач** в чистом образе: `taskband.reg` импортируется, но
  `.lnk` в `%APPDATA%\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar` отсутствуют.
  В живой VM исправлено `run/windhawk-dl/fix-pins.ps1` (создаёт ярлыки), в образ/`theme.ps1` не встроено.
- **OOBE**: первый вход по-прежнему виснет на «Still working…» (>10 мин); нужен `system_reset` из QEMU.
- В строке 3 мастера остался старый текст «Оболочка: Core X Shell (Oxid Glass + Rust Explorer)».
- Watermark «Windows 11 Enterprise LTSC Evaluation» остаётся.
- Чистые замеры boot/idle10m для C37 не сняты.
- В отладочной VM лежат полный `UI`+`Compiler` Windhawk (≈800 МБ) и `uicomp.zip` (443 МБ) — в ISO их нет.

## Замеры (отладочная VM, не чистый образ)

`mem-debug.json`, 2026-12-21 18:47: 8 ГБ RAM, занято **1942 МБ**, свободно 6244 МБ; C: занято
**12.65 ГБ**, свободно 27.24 ГБ; Windhawk service Running.

| Процесс | RAM |
|---|---|
| SearchHost | 176 МБ |
| explorer | 156 МБ |
| dwm | 122 МБ |
| StartMenuExperienceHost | 100 МБ |
| powershell (замер) | 84 МБ |
| ShellHost | 40 МБ |
| Windhawk (сервис/трей) | < 28 МБ на процесс (в топ-15 не попал) |

Для сравнения C35 (стоковый Shell, до Windhawk): boot 1243 МБ, idle10m 1318 МБ (без коллектора
≈1.13 ГБ), диск 9.61 ГБ. Чистая установка C37 до отладочных копирований: qcow2 ≈ 10.1 ГБ.

## Изменения кода C37

- `installer/pe/main.cpp` — `shell=0` по умолчанию, выбор оболочки снова работает, новые подписи
  «Core X Shell» / «Стоковый Windows 11», превью панели задач.
- `installer/vm/theme.cmd` — показ значков «Этот компьютер»/«Корзина», импорт `taskband.reg` для corex,
  перезапуск explorer в обоих режимах.
- `installer/vm/theme.ps1` — ярлык Edge на рабочем столе, копирование `start2.bin` в профиль.
- `installer/vm/provision.cmd` — вызов `windhawk.cmd` в режиме corex вместо старой задачи CoreXShell.
- `installer/vm/windhawk.cmd` (новый) — копирование Windhawk из `C:\Windows\CoreX\shell`, импорт
  `windhawk.reg`, создание службы `Windhawk`.
- `deployment/Stage.ps1` — копирует `windhawk.cmd`.
- `shell/desktop/summit.jpg`, `shell/desktop/glass.jpg` — тёмная Aurora (`run/black-test2.jpg`).
- Payload Windhawk: `run/whpayload` (в git не входит, собран из C36 VM: `Engine`, `Mods`, `windhawk.reg`,
  `taskband.reg`, `start2.bin`).

## Файлы

- `desktop.png`, `start-gray.png`, `taskbar-pinned.png` — скрины.
- `mem-debug.json` — замер RAM/диска.
- `iso.sha256` — хеш ISO.

## Следующий шаг (C38)

1. Установить Windhawk и моды в пользовательской сессии первого входа или перенести полный профиль
   модов (с источником/БД) — проверить, что Start/Notification Styler внедряются.
2. Встроить создание ярлыков закреплённых приложений (`fix-pins.ps1`) в `theme.ps1`.
3. Починить строку 3 мастера; разобраться с OOBE.
4. Снять чистые boot/idle10m, пересобрать ISO, обновить DEV/PERF/KNOWN_ISSUES.

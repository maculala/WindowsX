# Core X Ultra — 2026-12-24

- Установщик: 3 шага (язык → «Компоненты» → диск); 9 чекбоксов, по умолчанию всё вырезано; выбор пишется в `components.cmd`.
- Core X Components: нативное Rust/Win32 приложение `CoreXComponents.exe` (статический CRT, без OpenGL); 13 компонентов, кнопки «Удалить»/«Вернуть»; backend `CoreXComponents.ps1 -Action ...` с UAC.
- C69: ярлык «Core X Components» находится поиском WinRust; окно открывается; кнопка «Вернуть Store» вызывает UAC.
- Найден и исправлен баг `store.ps1`: пары пакетов добавлялись плоским списком (`$pkgs += @(...)`), из-за чего `$k[0]` брал первую букву имени. Исправлено на `$pkgs += ,@(...)`. После фикса Store установился из payload (проверено в C69: поиск WinRust показывает Microsoft Store).
- C70 — финальная сборка с исправленным `store.ps1`.
- Не снято: RAM/диск Ultra в покое, фактические DISM-удаления BitLocker/Hyper-V/WSL2/Speech, кнопка «Вернуть Store» именно из C70 (логика проверена в C69 после ручного фикса).

## C70: установка и замеры (2026-12-24 09:14–09:22)
- Установка с дефолтом «всё вырезано» прошла; WinRust, Brave, «Пуск» работают.
- `systeminfo`: Total 8186 MB, Available 6308 MB → занято **1878 MB** при открытых PowerShell и «Пуске» (без них не замерялось).
- Диск C: **9.96 GB занято**, 29.92 GB свободно.
- Store отсутствует (`Get-AppxPackage Microsoft.WindowsStore` пусто), Edge отсутствует (`Test-Path ...Edge` = False), `wuauserv` Stopped, `WinDefend` Stopped.
- Кнопка **Component Store → Удалить** работает: в `components.log` запись `winsxs cleanup` (UAC был принят).
- Кнопка Store: в C70 клик по координатам окна попал в «Component Store», поэтому восстановление Store кнопкой из C70 не подтверждено; в C69 после фикса `store.ps1` Store установился (проверено поиском WinRust).

## C70: проверка кнопки Store (2026-12-24 09:23–09:27)
- Запущено Rust-приложение из «Пуск» → «Core X Components»; окно открылось в позиции x=32.
- Нажата «Вернуть» в строке Store (618,84) → UAC → Yes → через ~100 с поиск WinRust показывает **Microsoft Store** (скриншот `c70-27.png`).
- Кнопка «Component Store → Удалить» в C70 ранее отработала: `components.log` → `winsxs cleanup`.
- Итог: восстановление Store кнопкой в C70 подтверждено; фактические DISM-состояния BitLocker/Hyper-V/WSL2/Speech не сняты (окно приложения перехватило ввод при попытке открыть админ-PowerShell).

## C70: состояние DISM-фич (2026-12-24 09:36)
- `Get-WindowsOptionalFeature`: Hyper-V = Disabled, WSL = Disabled, Speech — команда не вернула объект (фича отсутствует), **BitLocker = Enabled**.
- Причина: feature-блок в postsetup стоял после `StartComponentCleanup /ResetBase`; payload уже удалён, поэтому `/Disable-Feature /Remove` не срабатывал.
- Исправление: feature-блок (BitLocker, Hyper-V, WSL, VirtualMachinePlatform, Speech) перенесён **до** ResetBase в `installer/vm/postsetup.cmd`; собрана C71. Требуется повторная проверка.

## C71: BitLocker (2026-12-24 10:01–10:04)
- `Get-WindowsOptionalFeature -FeatureName BitLocker` → **Enabled** даже после переноса блока до ResetBase.
- `postsetup.log`: `dism /Disable-Feature /FeatureName:BitLocker /Remove` → **Error 0x800f0813**, и то же без `/Remove` (проверено вручную в C71). На этом LTSC-образе BitLocker через DISM не отключается.
- Решение: функциональное отключение — `BDESVC` disabled + политика `HKLM\SOFTWARE\Policies\Microsoft\FVE\DisableFVE=1`; feature state остаётся Enabled. Кнопка в Core X Components переведена на тот же механизм; статус показывает «Выключен» по политике.
- Hyper-V/WSL — Disabled; Speech — объект фичи отсутствует. C72 собран с этим исправлением.

## C72: проверка функционального отключения BitLocker (2026-12-24 10:28)
- `Get-Service BDESVC` → **Stopped**; `HKLM\SOFTWARE\Policies\Microsoft\FVE\DisableFVE` → **1**.
- `Get-WindowsOptionalFeature -FeatureName BitLocker` остаётся Enabled (DISM 0x800f0813); BitLocker функционально выключен: служба остановлена/отключена, политика запрещает использование.
- C72 — финальный ISO Ultra; Hyper-V/WSL Disabled, Speech отсутствует, Edge/Store/UWP/OneDrive/Defender/WU вырезаны/отключены по умолчанию.

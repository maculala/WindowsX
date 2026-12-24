# Core X C63/C64 — WinRust, Store, Xbox, TSforge

Дата: 24.12.2026. VM: QEMU 11.2 WHPX, 8 ГБ RAM, 4 vCPU, 40 ГБ qcow2.

## Проверено в видимом окне VM (C57–C63)

- Установщик: 2 шага (язык → диск), диск `PhysicalDrive0 · 40 ГБ`, GPT (EFI 100/MSR 16/Windows), wimlib apply ~3–4 мин.
- Вход: autologon `corex` без экрана пароля; WinRust v0.8.8 ставится задачей `CoreXShell` (нужен `/ru "%COMPUTERNAME%\corex"`), topbar/Пуск/поиск/rust-explorer/rtaskmgr работают.
- Активация: TSforge `/Z-Windows /S` в интерактивной задаче; `slmgr /xpr` — до 24.03.2027 (90 дней), после перезагрузки watermark исчез.
- Edge удалён; Brave установлен; Windhawk не ставится.
- Store 22401, StorePurchaseApp, DesktopAppInstaller, XboxIdentityProvider, Photos, Calculator, Notepad, Paint, Terminal установлены; **GamingServices 39.120.8001.0** установлен в C63; **Xbox.TCUI** в C63 установился вручную (`Add-AppxPackage`), автоматически — после исправления задачи `CoreXTrim` c `/it` (проверено в C63 вручную; вошло в C64).
- Службы: `wuauserv` Start=4 disabled (после CoreXTrim), `DoSvc`/`UsoSvc`/`edgeupdate` disabled, `Spooler`/`SysMain`/`WSearch`/`DiagTrack` disabled; Xbox-службы manual.
- Память C57 (без открытых PowerShell/Терминала/Пуска): **1177 МБ занято, 7009 МБ свободно**. C61 с открытыми PowerShell/терминалом/Пуском: **1897 МБ** — при открытии «Пуска» WinRust снова стартуют `StartMenuExperienceHost` (100 МБ) и `SearchHost` (174 МБ).
- TCUI: в C60/C63 вручную `Add-AppxPackage` — OK; автоматическая установка из `store.ps1` в session 0 падала; CoreXTrim в сессии пользователя ставит TCUI/Terminal при входе.

## Не сделано / оговорки

- **GameInput** (GameInputRedist/GameInputSvc) в базовом LTSC отсутствует; пакет в Store/каталоге не найден — не установлен.
- C64 (ISO `build/out/CoreX-11-0_64-c.iso`, SHA-256 `5035b40afa8abe5be25237543c665202fc3df009295a19e79b8df477fae0cdf9`) — финальная сборка с `/it` для CoreXTrim; полный цикл установки именно C64 не прогонялся (изменение проверено вручную в C63).
- Память с открытым Пуском/терминалом ~1.9 ГБ; цель 500 МБ не достигнута.

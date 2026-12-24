# Core X C65 — финальная проверка (24.12.2026)

Полный видимый цикл установки C65 в QEMU WHPX, 8 ГБ RAM:
- установщик 2 шага, диск PhysicalDrive0 40 ГБ, GPT; apply; загрузка с диска;
- autologin corex без пароля; WinRust topbar/Пуск/поиск; Brave; Edge удалён;
- TSforge: watermark снят, `wuauserv Start=4` (disabled), DoSvc/UsoSvc/edgeupdate disabled;
- Store 22401, StorePurchaseApp, DesktopAppInstaller, XboxIdentityProvider, Xbox.TCUI 1.23.28005.0 (Status OK), GamingServices 39.120.8001.0 (Status OK), Photos, Calculator, Notepad, Paint, Terminal;
- GameInput: GameInputRedist.msi установлен, служба **GameInputSvc Running**;
- postsetup завершён: reserved/cleanup/end (06:16:43).
- Замер C57 (без открытых окон) 1177 МБ; C61 с PowerShell/терминалом/Пуском 1897 МБ.
ISO: `build/out/CoreX-11-0_65-c.iso`, SHA-256 `32eba45be9d47ef2063c79389bd8c0d4723d01995d6248f7990aa99635f69284`.

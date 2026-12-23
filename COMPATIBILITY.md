# COMPATIBILITY.md — матрица совместимости

## 0.7 NT · unverified

Профили из исходного ISO сохраняют состав LTSC по умолчанию. Выборочные исключения доступны только в Custom. Прежний кэш Minimal имеет другой состав. Поддержку Explorer-зависимых расширений, трея, MSIX, Store, DirectX, Vulkan, Steam, античитов и драйверов необходимо проверять на отдельных приложениях. Тестовый исходник tests/compatibility/console.c касается только узкого пути запуска Win64 на хосте. Результаты прежних образов не распространяются на 0.7.

Статусы: `unverified` (не тестировалось), `tested` (проверено, указана дата),
`broken` (известная проблема), `n/a`.

Правило: **ничего не помечается `tested` без записи в журнале тестов.**

## Ядро и подсистемы

| Компонент | Минимальный профиль | Full | Статус |
|---|---|---|---|
| Win32/Win64 EXE/DLL | сохраняется | сохраняется | unverified |
| COM | сохраняется | сохраняется | unverified |
| .NET Framework 4.x | сохраняется | сохраняется | unverified |
| .NET 8+ | через installer | через installer | unverified |
| Windows Installer (MSI) | сохраняется | сохраняется | unverified |
| MSIX / Store | удаляется | сохраняется | unverified |
| DirectX 9–12 | сохраняется | сохраняется | unverified |
| Vulkan / OpenGL | драйверы не трогаем | то же | unverified |
| WDM/WDF/WDDM драйверы | сохраняется | сохраняется | unverified |

## Приложения

| Приложение | Профиль | Статус |
|---|---|---|
| Steam | full | unverified |
| Epic Games Launcher | full | unverified |
| Windows Terminal | оба | unverified |
| PowerShell 7 | оба | unverified |
| Visual Studio Code | full | unverified |
| Office / LibreOffice | full | unverified |

## Игры и античиты

| Игра/AC | Ожидание | Статус |
|---|---|---|
| Игры с EAC | не ломать (не отключать службы/драйверы) | unverified |
| Игры с BattlEye | то же | unverified |
| Игры с Vanguard | требует TPM/Secure Boot — сохраняем | unverified |

## Тестовый набор (минимальный, для этапа 2)

1. Установка Steam, запуск игры из библиотеки.
2. Запуск нативного x64 .exe, .NET-приложения.
3. Установка MSI, MSIX (в full).
4. Проверка Defender/Firewall активны.
5. Windows Update ставит накопительное обновление.

Результаты фиксируются в `DEVELOPMENT_LOG.md` с датой и билдом.

## Матрица среды 0.6

- Windows 11 Pro x64 26300.10251, русский интерфейс хоста. Проверены запуск cx-bench budget и внеэкранная отрисовка cx-desktop.exe из пакета в ISO.
- Windows 11 Enterprise LTSC 2024 Evaluation x64 en-US, образ 0.6. Полный цикл до рабочего стола и совместимость приложений пока не проверены.
- Матрица Minimal выше описывает намерения старого профиля. Наличие Microsoft Store, Xbox, DirectX и античитов нельзя установить по отсутствию ошибок сборки. Изменения 0.6 не удаляют дополнительных пакетов из WIM.

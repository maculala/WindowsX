# Core X — Сборка

## Core X Glass 0.9 · 19.12.2026

Сборка использует инструменты из раздела Dawn. Для новой сборки задавайте свободные имена каталога и ISO. Исходное дерево run\source07 проверяется по закреплённому хешу. Каталог для оконного запуска не должен существовать до упаковки.

~~~powershell
.\image_builder\vm.ps1 -Stock -Media .\run\source07 -CustomSetup -Name Glass-rebuild
.\tests\vm-iso.ps1 -Iso .\build\out\Glass-rebuild.iso
.\scripts\Start-Desktop.ps1 -Bin "$PWD\run\Glass-rebuild\bin" -Directory "$PWD\build\out\Glass-rebuild" -PackageOnly
python .\tests\desktop-windows.py .\build\out\Glass-rebuild\cx-desktop.exe
python .\tests\desktop-windows.py .\build\out\Glass-rebuild\cx-desktop.exe --idle
.\scripts\Start-Desktop.ps1 -Directory "$PWD\build\out\Glass-rebuild"
~~~

В режиме --idle тесту требуется psutil. Тест использует отдельный рабочий стол Windows без переключения текущего сеанса. Для рендера в новый файл desktop.png из пустого каталога передайте cx-desktop.exe один из параметров --preview, --scene, --grid, --start. В --scene показана клиентская область файлового окна без рамки Windows и компактный поиск. Позиции для этого кадра зафиксированы.

Исходные текстуры shell/desktop/night*.jpg входят в проект. Для их повторного создания из dawn.jpg используйте scripts/grade-wallpaper.py с Pillow и NumPy. Эти пакеты не устанавливаются в гостевую систему. Дистрибутив и оконный запуск получают одинаковые бинарные файлы. Оконный запуск добавляет windowed.flag и локальный путь к PowerShell 7.

[Описание и решения по дизайну](docs/design/GLASS.md) · [границы платформы](KERNEL_MIGRATION.md)

## Core X Dawn 0.8 · 19.12.2026

Для повторения сборки используйте Windows x64, PowerShell 7, Rust, MSVC и проектные 7-Zip и Oscdimg. В run\wimlib145 требуется распакованный [wimlib 1.14.5 для Windows x64](https://wimlib.net/downloads/wimlib-1.14.5-windows-x86_64-bin.zip). SHA-256 использованного ZIP — 2F446D6FA3866582175F1A22A7BE198EEEE0AEC7ABA5B4E04AD25C99EAE2D265. Использован [Winpeshl.ini](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpeshlini-reference-launching-an-app-when-winpe-starts?view=windows-11) в новой копии boot.wim с индексом 2. Мастер передаёт выбранный XML в [Windows Setup](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-setup-command-line-options?view=windows-11). Права администратора для этого пути не требуются. Полный цикл DISM остаётся отдельной веткой сборки.

~~~powershell
.\tests\run.ps1
.\image_builder\vm.ps1 -Stock -Media .\run\source07 -CustomSetup -Name CoreX-Dawn-rebuild
.\tests\vm-iso.ps1 -Iso .\build\out\CoreX-Dawn-rebuild.iso
python .\tests\boot-vm.py .\build\out\CoreX-Dawn-rebuild.iso --wizard --seconds 163 --ram 3072
.\scripts\Start-Desktop.ps1 -Bin "$PWD\run\CoreX-Dawn-rebuild\bin" -Directory "$PWD\run\DawnWindow"
python .\tests\desktop-windows.py .\run\DawnWindow\cx-desktop.exe
~~~

Параметр -Media можно опустить для распаковки исходного LTSC из _iso. Выбирайте новые имена для следующих сборок. Готовая оконная версия запускается через build\out\CoreX-Desktop-Dawn\CoreX.cmd. Окно использует реальные файлы и системные команды хоста. Выход закрывает приложение. Для повтора настройки интерфейса используйте F5. Для режима двух окон используйте F10 и F11. Проверенные ограничения описаны в DEVELOPMENT_LOG.md.

## Core X NT 0.7 · подготовка новой сборки

Сценарии 0.7 ещё не запускались в полном цикле. Предпочтителен путь из исходного ISO Microsoft для сохранения зависимостей Windows. Требуются PowerShell 7 x64, MSVC с Windows SDK, Rust 1.87 или новее с целью x86_64-pc-windows-msvc, ADK Oscdimg, DISM и права администратора для работы с WIM. Планируйте от 22 ГиБ рабочего места с дополнительным запасом на драйверы и кэш компилятора. Используйте один из вариантов в корне проекта.

~~~powershell
.\installer\Build-NT.ps1 -Profile minimal -IsoPath .\_iso\win11_ltsc2024_eval_en-us_x64.iso
.\installer\Build-NT.ps1 -Profile full
.\installer\Build-NT.ps1 -Interactive
~~~

В Minimal и Full список автоматического удаления пуст. Minimal добавляет minimal.flag, отключающий виджеты до явного выбора пользователя. Custom принимает массив -RemoveModule. Дополнительные параметры -DriverPath для каталога INF и -Compact для сжатия при установке в гостевой ОС. Сжатие требует отдельной оценки CPU и диска. Драйверы добавляются в устанавливаемую ОС, не в WinPE. Выбор языка из доступных вариантов, диска и пользователя остаётся в Setup и OOBE. Каталог вывода build\out, имя CoreX-NT-0_7 с профилем и уникальным суффиксом. Сборка включает тест модели и пробный рендер, поэтому на этапе без тестов её не запускали.

Альтернативный сценарий .\image_builder\vm.ps1 упаковывает прежний Minimal 0.2. Его исходный состав отличается от чистого LTSC. По умолчанию используется имя CoreX-VM-0_7-x64. Для восстановления двух отсутствующих WIM из сохранённого ISO нужны локальный 7-Zip и 11 ГиБ. Остальные файлы кэша должны совпасть с закреплённым деревом. Предварительная проверка без WIM сверяет частичное дерево. При сборке перед упаковкой проверяется полное дерево. Тест tests\vm-iso.ps1 рассчитан на этот вариант с каталогом OEM, а не на встроенные в WIM файлы.

Установка предназначена для новой ВМ. При проблеме со входом через Ctrl+Shift+Esc откройте диспетчер задач и запустите %SystemRoot%\CoreX\cx-init.exe. Для отмены назначения оболочки используйте %SystemRoot%\CoreX\recover.cmd под тем же пользователем. Подтвердите удаление совпадающего значения политики, выйдите и войдите снова. Возврат шаблона новых пользователей выполняется снимком ВМ до установки.

## Архив 0.6 · команды для исходников той версии

На диске с репозиторием нужен NTFS. Сборка использует PowerShell 7, MSVC x64 с Windows SDK, Rust stable, Cargo.lock и локальный Oscdimg. Исходные данные для этой итерации — распакованный Core X Minimal 0.2. Каталог по умолчанию build\verify\media. При отсутствии кэша распакуйте ранее собранный CoreX-minimal-20261219-1021.iso в пустой каталог на том же диске. Передайте этот каталог параметром -Media. Исходный ISO Microsoft и Minimal имеют разное содержимое.

~~~powershell
.\image_builder\vm.ps1 -Preflight
.\image_builder\vm.ps1 -Name CoreX-VM-0_6-x64
.\tests\vm-iso.ps1 -Iso .\build\out\CoreX-VM-0_6-x64.iso
python .\tests\boot-vm.py .\build\out\CoreX-VM-0_6-x64.iso
~~~

Для повторного запуска укажите новое имя. Минимальный запас рассчитывается из суммы размеров файлов, 64 МиБ на служебные данные и 1 ГиБ резерва. Проверяются SHA-256 путей и содержимого 969 файлов, подпись Oscdimg и свободное место перед записью. Контрольная сумма дерева фиксирует локальный вход 0.2. Полный цикл DISM из исходного ISO и побайтовая повторяемость двух сборок 0.6 в этой итерации не проверялись. Сборка создаёт временные жёсткие ссылки только для чтения. Старый autounattend.xml исключается. Запись завершается переносом ISO в build\out с SHA-256 и JSON-манифестом.

Отдельно можно собрать EXE и проверить модель рабочего стола командой .\scripts\build-desktop.ps1 -Destination .\run\desktop-check в новый каталог. В тесте загрузки нужен Python с Pillow. Тест использует UEFI, TCG, 4 виртуальных ядра, 4096 МиБ по умолчанию, без сети и диска. Он сохраняет снимки в run\boot-*. Проверяйте содержимое экрана, процесс QEMU сам по себе не доказывает успешную загрузку.

### Чистая установка в виртуальной машине

1. Создайте новую ВМ x64 с UEFI, Secure Boot, vTPM 2.0, 4 ГиБ ОЗУ или больше и пустым виртуальным диском не менее 64 ГБ. На хосте нужен запас для его роста. Не подключайте физические диски и старый тестовый носитель CoreX-verify.iso.
2. Загрузитесь с CoreX-VM-0_6-x64.iso, нажмите клавишу по запросу прошивки. Выберите язык и пустой виртуальный диск в Windows Setup. После первого перезапуска загрузитесь с диска.
3. После OOBE проверьте запуск cx-desktop.exe, отсутствие процесса explorer.exe и состояние Compact OS командой compact.exe /CompactOS:query. Откат сжатия возможен через compact.exe /CompactOS:never при достаточном свободном месте.
4. В случае пустого экрана нажмите Ctrl+Shift+Esc. Через новую задачу запустите %SystemRoot%\CoreX\cx-desktop.exe. Для отмены назначения оболочки текущего пользователя запустите %SystemRoot%\CoreX\recover.cmd с правами администратора того же пользователя, подтвердите удаление совпадающего значения политики и войдите повторно. Для полного отката шаблона новых профилей верните снимок ВМ до установки.

### Основания решений

- [Microsoft Compact OS](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/compact-os) описывает установку со сжатием.
- [Windows Setup и каталоги OEM](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/wsim/distribution-shares-and-configuration-sets-overview) определяют копирование файлов в Windows.
- [CustomShell](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-admx-winlogon#customshell) задаёт пользовательский интерфейс. Имя Shell проверено в локальном WinLogon.admx.
- [Oscdimg](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/oscdimg-command-line-options) формирует UDF с загрузочными записями BIOS и UEFI. [DISM](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/what-is-dism) нужен при обслуживании WIM.

## Базовый образ Minimal 0.2 · отдельный цикл DISM

### Требования

| Компонент | Зачем | Статус на машине |
|---|---|---|
| Windows 10/11 x64 | хост сборки | Windows 11 Pro 26300 |
| PowerShell 5.1+ | скрипты | есть |
| DISM | монтирование/обслуживание WIM | есть |
| Windows ADK (Deployment Tools) | `oscdimg.exe` для ISO | добывается скриптом `scripts\get-oscdimg.ps1` без admin → `tools\oscdimg\oscdimg.exe` |
| Права администратора | DISM mount/apply | **нет в текущей сессии** |
| Rust 1.75+ | контракты и бэкенды | 1.100.1 есть |
| MSVC linker (VS Build Tools) | линковка тестов/бинарей | доступен через scripts/devshell.ps1 |
| Свободное место на D: | ISO 4.8 + extracted 5.5 + mount 6 + out 4.8 | 22 ГиБ требуется сборщику |

Если системного ADK нет, `oscdimg.exe` кладётся в проект без прав администратора:

```powershell
.\scripts\get-oscdimg.ps1   # ADK /layout -> msiexec /a -> tools\oscdimg\oscdimg.exe
```

`build.ps1` сначала ищет `oscdimg.exe` в `tools\oscdimg`, затем в системном ADK.

## Размещение

Всё строго в каталоге репозитория (сейчас `D:\windowsx`). Внешние диски не используются.

```
D:\windowsx
├── _iso\            исходный ISO (не в git)
├── build\work\      распакованный ISO, смонтированный WIM
└── build\out\       результат: .iso / .vhd
```

## Порядок

```powershell
# Терминал от администратора, cwd = D:\windowsx

# 0. Проверка окружения (диск, ISO, инструменты) — без изменений
.\image_builder\build.ps1 -Preflight

# 1. Полный цикл minimal
.\image_builder\build.ps1 -Profile minimal

# 2. Только WIM (без oscdimg)
.\image_builder\build.ps1 -Profile minimal -Output Wim

# 3. Полный набор
.\image_builder\build.ps1 -Profile full
```

Скрипт делает: preflight → extract → mount → unattend → модули → Core X payload →
commit → export. На каждом шаге пишет в `build\logs\<timestamp>\`.

## Что меняется в образе (профиль minimal)

Удаляется (обратимо переустановкой пакета):
- Xbox / GameDVR / Mixed Reality / Cortana-компоненты
- Windows Store (по выбору профиля), Teams, OneDrive
- необязательные языки, рукописный ввод, OCR
- Media Player legacy, WordPad

Сохраняется всегда:
- Win32/Win64, .NET, DirectX, Vulkan/OpenGL (через драйверы)
- Defender, Firewall, UAC, Secure Boot, BitLocker, TPM, SmartScreen
- Windows Update, Windows Installer, MSIX
- аудио, сеть, драйверная инфраструктура

Отключается (не удаляется): телеметрия до `Security`, реклама, Copilot, Bing-поиск.

## Проверка результата

```powershell
# в VM
Get-ComputerInfo | Select WindowsProductName, OsBuildNumber
Get-Process | Measure-Object            # количество процессов
Get-Service | Where-Object Status -eq Running | Measure-Object
Get-CimInstance Win32_OperatingSystem | Select FreePhysicalMemory
```

## Как проверить образ

### Уровень 1 — офлайн, без VM и без admin (~1 мин)

```powershell
$iso = 'D:\windowsx\build\out\CoreX-minimal-20261219-1021.iso'
$img = Mount-DiskImage -ImagePath $iso -PassThru
$root = "$(($img | Get-Volume).DriveLetter):\"
# загрузочные файлы и образы
'boot\etfsboot.com','efi\microsoft\boot\efisys.bin','sources\install.wim','sources\boot.wim' |
    ForEach-Object { "$_ : $(Test-Path (Join-Path $root $_))" }
# содержимое WIM (unattend и т.п.) через 7-Zip:
& D:\windowsx\tools\7zip\7z.exe e "${root}sources\install.wim" -oD:\windowsx\build\verify '1\Windows\Panther\unattend.xml' -y
Dismount-DiskImage -ImagePath $iso
```

Уже проверено: boot-файлы на месте, `install.wim` = Windows 11 Enterprise LTSC Evaluation,
внутри `Windows\Panther\unattend.xml` с COREX / телеметрией 0 / consumer features off.

### Уровень 2 — загрузка ISO в QEMU (UEFI, ~2 мин)

QEMU портативно лежит в `tools\qemu` (без установки в систему). WHPX на этом хосте
нестабилен, используется TCG.

```powershell
.\scripts\vm-boot-test.ps1 -SendKey       # старт VM + нажатие клавиши для CD-промпта
.\scripts\vm-screenshot.ps1 -Name shot1   # скриншот в build\verify\shot1.png
Stop-Process -Id (Get-Content .\build\verify\qemu.pid)
```

Уже проверено: экран **Windows 11 Setup → Select language settings** (скриншот
`build\verify\tcg1.png`). То есть ISO загрузочный.

### Уровень 3 — установка и замеры (VM)

Исторические результаты Minimal 0.2 приведены в PERFORMANCE.md. Они не подтверждают установку 0.6.

## Откат

- Изменения образа не касаются хоста (D: — только файлы).
- VHDX-тест: удалить файл VHD, хост не затронут.
- Реальное железо: установка только на отдельный диск, загрузчик — через firmware boot menu.

## Известные блокеры

В текущей сессии нет повышения прав для DISM. Для пути VM 0.6 оно не требуется.

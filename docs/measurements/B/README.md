# Core X — Stage B (установщик `cx-setup.exe`), 25.12.2026

## Сборка

- База: `run/source07` (Windows 11 Enterprise LTSC 2024 Evaluation, 26100.1742; `install.wim` 2 индекса, SHA-256 `9a7bdae645c6cbd579f9b2fd6099c29596118c28106713d3e1ffcc4fa93da2b6`).
- PE: `image_builder/pe.ps1 -SourceWim run\source07\sources\boot.wim -NewWim run\b-pe\boot.wim -Work run\b-pe\work -InstallWim run\source07\sources\install.wim`
  - `boot.wim`: 541 355 364 байт; SHA-256 `412a00cdf8dd7d206391b8740500e59115f9a4b436eaa9b81df2f0c2d50421b1`.
  - `cx-setup.exe`: 552 960 байт; SHA-256 `0311b195894bc378f372583baacc8fb50a28771a0c82681318c380d4f02a22fa`.
  - `pe.ps1` теперь сам копирует `components.json` и пишет `expected-wim.sha256` (SHA-256 `install.wim`); без `-InstallWim` сборка PE завершается ошибкой.
- Payload: `deployment/Stage.ps1 -Bin run\bincheck -ShellDir run\shellpayload-c56 -Destination run\b-media\sources\$OEM$\$$\CoreX` (каталог `2026-12-25-a2`, SHA-256 `d675c3c5d065b7faec1a584eac25a193ecc5017b2d65d528ff4d20eee2cb538f`); `vault.wim` 882 860 159 Б, манифест не менялся.
- ISO: `run/b-pe/CoreX-11-0_81-b.iso`, **6 905 882 624 байт**, SHA-256 **`50703b25a57c7b81d1b372a2231f809ff2e6e0fffb0d5ff54c4ace5740e85d60`**, метка `COREX_11_0B`.
  - В payload добавлен диагностический `tests\b-verify.ps1` (собирает JSON и отправляет его на тестовый HTTP-приёмник отчётов; сам установщик ничего по HTTP не скачивает).
  - A2 ISO `run/a2-pe/CoreX-11-0_81-a2.iso` и временные каталоги A2 удалены; `build/out/CoreX-11-0_80-c.iso` и `run/m0-vms/` не изменялись.

## Что изменено в Stage B

- `installer/pe/main.cpp` переписан: собственный минимальный JSON-парсер читает `catalog/components.json` прямо в WinPE (без PowerShell), 6-страничный UI:
  1. Язык/раскладка (RU+EN или EN-US), локаль, часовой пояс (Москва/Минск/UTC), имя ПК (валидация).
  2. Профили: `Ультра-лёгкий` (по умолчанию), `Игровой`, `Ноутбук / Офис`, `Свой выбор`, плюс `Не убирать`; отдельное радио 3 shell-режимов (`Стоковый Explorer` / `Light Explorer` / `WinRust-only`); показ измеренной оценки RAM M0.
  3. Компоненты: 31 модуль (динамически из каталога), `requires`/`conflicts` и `restoreSource` в панели деталей, разрешение конфликтов/зависимостей при переключении; изменение выборки переводит профиль в `Свой выбор`.
  4. Учётная запись: имя, пароль + подтверждение, опциональный автологин; `DefaultPassword`/`/rp` не используются.
  5. Диск и образ: реальные номера `PhysicalDriveN` (не сжатый индекс), исключение диска установочного носителя (CD-ROM пропускается, для HDD/USB используется `GetVolumeNameForVolumeMountPointW` + `IOCTL_STORAGE_GET_DEVICE_NUMBER`), подтверждение `diskpart clean` отдельным модальным диалогом; выбор индекса WIM (через `wimlib-imagex info`), необязательные папка драйверов (`drvload` + `DISM /Add-Driver /Recurse`) и ключ продукта (формат `XXXXX-...`).
  6. Сводка и установка: прогресс, SHA-256 `install.wim` до разметки диска, `diskpart` по реальному номеру, `wimlib-imagex apply` выбранного индекса, `xcopy` payload, `corex-offline build-selection`, **`corex-offline apply` офлайн-фазы** (SYSTEM/SOFTWARE hives), генерация `provision.ps1`/`Unattend.xml`/`locale.flag`, `bcdboot`, лог в `C:\Windows\CoreX\install.log`.
  - SHA-256 реализован внутри (`bcrypt.dll` не импортируется); результат сверен с эталоном на хосте и в обоих прогонах.
  - `--render N` (0..7) сохранён и формирует PNG страниц/диалога/экрана установки.
- `installer/vm/answer-full.xml`: шаблон с токенами (локаль, раскладка, ПК, часовой пояс, пользователь, пароль, индекс WIM, ключ продукта, блок AutoLogon); хардкод `corex/CoreX!123` удалён.
- `installer/vm/provision.cmd`: тонкий, без кредов и паролей; проверяет `SystemSetupInProgress`, запускает `provision.ps1`.
- `provision.ps1` (генерируется установщиком): создаёт пользователя (штатное предупреждение `net user add` при specialize не фатально, если пользователь существует), добавляет в `Administrators`, регистрирует `CoreXPostSetup` (AtLogOn, `Interactive`, `Highest`, пользователь по SID, без `/rp`), затем удаляет себя. Пароль остаётся только в `Unattend.xml` и временном `provision.ps1`.
- `installer/vm/theme.cmd`: читает `C:\Windows\CoreX\locale.flag` (`ru`/`en`) и ставит локаль/форматы даты-времени.
- `installer/vm/windows.cmd`, `winrust.cmd`: удалены оставшиеся хардкод-креды (`corex/CoreX!123`, `/rp CoreX!123`); legacy-скрипты в payload B не входят.
- `image_builder/pe.ps1`: `-InstallWim`, `-Catalog`, копирование каталога и `expected-wim.sha256`, линковка без `bcrypt.lib`.

## Приёмка: чистые установки из финального B-ISO (без HTTP-доставки payload)

Обе установки: QEMU 11.2, q35, UEFI (OVMF), WHPX, 4 vCPU, 8 ГБ, диск 40 GiB, установка с `CoreX-11-0_81-b.iso`; после `wpeutil reboot` стенд загружал установленный диск (CD не вынимался, поэтому перезапуск с `-boot c`). Проверка гостя — `b-verify.ps1` (elevated) → `run/b-reports/*.json` → копии в этом каталоге.

### Run A — `Ультра-лёгкий`, WinRust-only, автологин ВЫКЛ
- Ввод: пользователь `alice` / `B2!Alice2026`, автологин снят, язык RU+EN, локаль ru-RU, часовой пояс «Москва (UTC+3)», ПК `COREX`, диск PhysicalDrive0, WIM индекс 1, без драйверов/ключа.
- Установка: SHA-256 совпал, `diskpart select disk 0`, WIM apply index 1, `corex-offline apply rc=0` (`offline-report.json`: `errors=[]`, warnings только `PrintNotify`/`MDCoreSvc`), `selection.json` (profile `ultra_light`, shell `winrust_only`, 6 модулей).
- Первый вход: вручную `alice` (автологин выключен) → задача `CoreXPostSetup` (AtLogOn) отработала: `postsetup.log`/`postsetup.done` `rc=0`; движок запросил штатный одиночный ребут (`Core X: single reboot for applied modules`), затем self-heal на следующем входе завершился и удалил себя.
- Итог (`runA.json`): `VerifySelection`: `ok=true`, `checkedConditions=96`, `diffs=[]`, exit 0; `state.appliedPhases=[offline,postsetup,runtime]`, shell `winrust_only`; HKCU `Winlogon\Shell=C:\Program Files\rust-explorer\rs-shell.exe`; WinRust-каталоги все на месте, процессы `rs-shell`/`rust-explorer`/`topbar`; задачи `CoreXPostSetup`/`CoreXSelfHeal` удалены, `topbar`/`rs-overlay` есть, `WinRust-update` нет; `SvcHostSplitThresholdInKB=67108864`; per-user `WpnUserService`/`CDPUserSvc`/`BcastDVRUserService`/`PrintWorkflowUserSvc` (включая LUID) Start=4; `wuauserv`/`UsoSvc`/`WaaSMedicSvc`/`DoSvc`/`InventorySvc` Start=4; Defender: бинари на месте (`MsMpEng.exe`), службы Start=4, 7 политик=1; Edge: `msedge.exe` отсутствует, карантин `Application/EdgeCore/EdgeUpdate`; `AutoAdminLogon` отсутствует, `DefaultUserName` пуст, `DefaultPassword` отсутствует; `provision.ps1` удалён; `Unattend`: `COREX`, `Russian Standard Time`, `0419:00000419;0409:00000409`, `ru-RU`, `AutoLogon=false`, индекс 1.
- Артефакты: `runA.json`, `shots/runA-summary.png`, `shots/runA-reboot-dialog.png`, `shots/runA-login.png`, `shots/runA-winrust-desktop.png`.

### Run B — `Свой выбор` (Store включён), Light Explorer, автологин ВКЛ
- Ввод: пользователь `bob` / `B2!Bob2026`, автологин включён, язык English (US), локаль en-US, часовой пояс UTC, ПК `COREX-B`, PhysicalDrive0, WIM индекс 1 (селектор индекса проверен переключением 1→2→1, `shots/runB-wim-index2.png`), без драйверов/ключа. В компонентах включён `Microsoft Store` (при этом автоматически снят конфликтующий `app_user_services`).
- Установка: SHA-256 совпал, `corex-offline apply rc=0` (`errors=[]`), `selection.json`: profile `custom`, shell `light_explorer`, enabled `[svchost_split_threshold,vbs_hvci_off,background_services,winrust_update_off,store,shell_light_explorer]`.
- Первый вход: автоматический (`AutoLogon` в Unattend, `LogonCount 2`) → `CoreXPostSetup` → движок восстановил Store из vault (`Microsoft.WindowsStore`, `StorePurchaseApp`, `DesktopAppInstaller` — present=True), применил light-explorer политики; штатный ребут; автологин вторым входом; self-heal завершился и удалился.
- Итог (`runB.json`): `VerifySelection`: `ok=true`, `checkedConditions=96`, `diffs=[]`, exit 0; `state.appliedPhases=[offline,postsetup,runtime]`, shell `light_explorer`; WinRust-каталоги отсутствуют/не установлены, процессы WinRust отсутствуют; `HKLM Winlogon\Shell=explorer.exe`, `AutoAdminLogon=1`, `DefaultUserName=bob`, **`DefaultPassword` отсутствует**; `CoreXPostSetup`/`CoreXSelfHeal` удалены, задач WinRust нет; `SvcHostSplitThresholdInKB=67108864`; Defender службы Start=4 + 7 политик; Edge в карантине; `BcastDVRUserService` Start=3 (не отключался, т.к. `app_user_services` снят), `CDPUserSvc`/`WpnUserService`/`PrintWorkflowUserSvc` Start=4; локаль `en-US`, системная локаль `en-US`, `TimeZone=UTC`, `InputLocale=0409:00000409`; `Unattend` `COREX-B`, `AutoLogon=true`, индекс 1; `provision.ps1` удалён; Store-пакеты восстановлены.
- Артефакты: `runB.json`, `shots/runB-lang-tz-name.png`, `shots/runB-custom-light.png`, `shots/runB-store.png`, `shots/runB-account.png`, `shots/runB-wim-index2.png`, `shots/runB-summary.png`, `shots/runB-store-restore.png`, `shots/runB-light-desktop.png`.

### Общие проверки
- Pester 3.4 / PS 5.1 `tests/CoreXEngine.Tests.ps1`: **9/9 passed**.
- `corex-offline validate --catalog catalog/components.json`: `catalog ok: ... modules=34 ... profiles=4 shellModes=3`.
- `cargo test --offline` для `shell/offline` (exit 0) и `shell/ti` (3/3 passed).
- UI-предпросмотр: `--render 0..7` → `shots/final-render-0..7.png` (6 страниц, подтверждение очистки, экран установки).

## Закрытые дефекты (из списка C73–C80)
- **#6** — подтверждение перед `diskpart clean` (модальный диалог с именем/размером PhysicalDriveN) + защита диска установочного носителя.
- **#7** — UI и `diskpart` используют реальный номер `PhysicalDriveN`; проверено в обоих прогонах (`select disk 0`, PhysicalDrive0).
- **#9** — удалены `corex/CoreX!123`, `DefaultPassword` и `/rp` с паролями; учётные данные задаются в установщике, автологин — отдельная опция; при выключенном автологине `CoreXPostSetup` (AtLogOn, Interactive, Highest, SID) сработал на первом ручном входе.

## Ограничения приёмки B
- WIM-индекс 2 выбран и проверен в UI (скриншот), но обе установки выполнялись с индексом 1; установка N-редакции (индекс 2) не проверялась.
- Ветка драйверов (`drvload` + `DISM /Add-Driver`) и ключа продукта реализована и валидируется, но в приёмке не проверялась на реальном INF/ключе.
- Защита установочного носителя-USB-HDD реализована через `IOCTL_STORAGE_GET_DEVICE_NUMBER`, но в QEMU носитель был CD-ROM (диск CD-ROM исключается по `GetDriveTypeW=DRIVE_CDROM`, и в список дисков не попадает).
- Тестовый HTTP-сервер использовался только для приёма JSON-отчётов `b-verify.ps1`; ни установщик, ни engine ничего по HTTP не получали.
- После прогонов `run/b-vms/*/disk.qcow2`, `run/b-media`, старые A2 ISO/работы удалены для освобождения D:; сохранён только финальный ISO и артефакты этого каталога.

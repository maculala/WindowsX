# Verification (VM only)

Автоматическая проверка Core X ISO в QEMU: установка без участия человека,
сбор реальных метрик из гостя и отправка их на хост.

## Файлы

| Файл | Назначение |
|---|---|
| `autounattend.xml` | ответ для Setup: обход TPM/Secure Boot/RAM/CPU, разметка диска 0 (EFI+MSR+NTFS), индекс 1, локальная учётка `corex` / `CoreX!123`, автологин, запуск коллектора |
| `collect.ps1` | выполняется в госте: снимок ОС, RAM, CPU, процессов, служб, Defender, Firewall, Appx, возможностей; POST на `http://10.0.2.2:18080/report?phase=...`; второй снимок через 10 минут простоя |

**Внимание:** `autounattend.xml` стирает диск 0. Использовать только внутри
qemu-диска (`run\verify\disk.qcow2` или `build\verify\disk.qcow2`), никогда — на реальном
железе.

## Запуск (вручную)

Каталог верификации по умолчанию — `build\verify`; если он недоступен на запись
(см. `KNOWN_ISSUES.md` #9), используйте `run\verify`: скрипты принимают `-VerifyDir`,
`-Dir`, `-ReportDir`.

```powershell
# 1. HTTP-приёмник отчётов (порт 18080 по умолчанию)
Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','.\scripts\vm-report-server.ps1','-Port','18080','-ReportDir','.\run\verify\reports' -WindowStyle Hidden

# 2. verify-ISO с autounattend в корне: build\verify\CoreX-verify.iso

# 3. VM: UEFI, TCG, user-mode networking (e1000e), диск qcow2
.\scripts\vm-boot-test.ps1 -Iso .\build\verify\CoreX-verify.iso -DiskPath .\run\verify\disk.qcow2 -VerifyDir .\run\verify -MemoryMB 4096 -Cpus 4

# 4. Скриншоты (QEMU monitor, порт 4444)
.\scripts\vm-screenshot.ps1 -Name step1 -Dir .\run\verify
```

Гость обращается к серверу отчётов по `http://10.0.2.2:18080` (QEMU user-mode
networking; у e1000e есть inbox-драйвер в Windows). Первый снимок — через 30 секунд
после входа в рабочий стол (`boot`), второй — через 10 минут простоя (`idle10m`).
Отчёты: `<каталог отчётов>\boot.json` и `idle10m.json`.

## Замечания по запуску

- `FirstLogonCommands` выполняются от UAC-фильтрованного пользователя: писать в корень
  `C:\` нельзя. Коллектор скачивается в `C:\Users\Public\CoreX-collect.ps1` (исправлено
  в `autounattend.xml`; ранее собранный verify-ISO содержит старый путь).
- Для уже собранного verify-ISO со старым `autounattend.xml` коллектор запускается
  вручную в госте: Win+R →
  `powershell -ep bypass -c iwr http://10.0.2.2:18080/collect.ps1 -OutFile C:\Users\Public\c.ps1`,
  затем Win+R → `powershell -ep bypass -f C:\Users\Public\c.ps1`.
- `Get-WindowsCapability`/`Get-WindowsOptionalFeature`/`Get-AppxProvisionedPackage -Online`
  требуют прав администратора; без них поля `installedCapabilities`/`enabledFeatures`/
  `provisionedAppx` в JSON пусты.
- Коллектор попадает в снимок (процесс `powershell` 98–180 МБ) — учитывать при сравнении.
- В HMP QEMU клавиша Windows называется `meta_l` (`sendkey meta_l-r`), а не `win`.

## Почему TCG

WHPX с `-cpu host` быстрее и стартует установку, но на этом хосте QEMU падает
посреди процесса без сообщения. TCG медленнее (~30–60+ минут на установку), зато
доходит до конца.

## Скриншоты

`vm-screenshot.ps1` снимает кадр через монитор QEMU (`screendump`), парсит PPM-заголовок
побайтно (заголовок `P6`, ширина, высота, maxval, один пробельный байт) и сохраняет PNG
с правильным порядком каналов.

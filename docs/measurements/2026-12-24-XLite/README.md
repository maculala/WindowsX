# Windows X-Lite Micro 11 24H2 V2 SE — замер (2026-12-24)

- ISO: `run/xlite/Micro11-24H2-V2SE.iso`, 1.61 ГБ, SHA-1 `590391ed40cdfca80b7da1817ee8d09692cf5eeb` (совпал с archive.org).
- Установка: BIOS/SeaBIOS, 30 ГБ qcow2, QEMU 8 ГБ RAM, 4 CPU, WHPX — тот же профиль, что Core X.
- После входа, Task Manager → Performance: **Memory 0.8/8.0 GB (10%)**, CPU 1%, **45 процессов**, 565 потоков, 17541 дескриптор, uptime 2:59.
- 400 МБ не подтвердились: на 8 ГБ VM X-Lite Micro занимает ~800 МБ. Это согласуется с обзорами (~800 МБ).
- В сборке нет WinRust, Store-стека, UWP, Defender, WU, Search, Component Store; оболочка — стоковый Explorer с тёмной темой.

## Сравнение с Core X C75 (та же VM: 8 ГБ, 4 CPU, WHPX)

- Core X C75: Task Manager (WinRust rust-taskmgr): **Memory 22% (≈1.8 ГБ)**, 4 активных + 29 фоновых процессов; topbar 92.5 МБ, ShellAppRuntime 75.2 МБ, RuntimeBroker 71.4 МБ, ShellHost 37.4 МБ, rust-explorer 33.2 МБ, svchost-группа 751 МБ.
- X-Lite Micro: **0.8 ГБ (10%)**, 45 процессов; стоковый Explorer, без WinRust/UWP/Store/Defender/WU/Search/Component Store.
- Вывод: 400 МБ не подтверждаются; разница ~1 ГБ — это WinRust-оболочка и UWP-shell-стек (ShellAppRuntime/RuntimeBroker/ShellHost), которые X-Lite не использует. C75 добавил: ярлык Core X Components на рабочем столе, 7 новых безопасных тумблеров, postsetup отключает Spooler/WER/RemoteRegistry/MediaSharing/GameDVR, флаги Edge/WU в установщике.

## C77: попытка сбить StartMenu (trim loop)
- В `trim.cmd` добавлен цикл: 3 прохода taskkill StartMenuExperienceHost/SearchHost/ShellExperienceHost с интервалом ~30 с.
- C77 (та же VM): Memory **24% (≈1.9 ГБ)**, 32 фоновых процесса; Windows Start Experience Host всё равно 99.4 МБ, ShellAppRuntime 72.6, topbar 92.8, svchost-группа 856 МБ (53 службы).
- Вывод: простым kill-loop StartMenu не убрать; разница с X-Lite (0.8 ГБ) — это WinRust + UWP-shell-стек (ShellAppRuntime/ShellHost/RuntimeBroker) и 53 службы в svchost. Чтобы получить 0.8–1.0 ГБ, нужна смена оболочки/базы (стоковый Explorer или X-Lite как база), а не тумблеры.
- C77: `build/out/CoreX-11-0_77-c.iso`, SHA-256 `c0bb11958e6ee024ff204d87b1a9d06843a6d91287e1a1c48e19fc53b0cab835`.

## C79: stock Explorer без WinRust — память не изменилась
- Установка C79 с снятой галкой «WinRust shell»: рабочий стол стокового Windows, ярлык Core X Components есть (после пробуждения экрана).
- Task Manager (стоковый): **Memory 22% (≈1.8 ГБ)**, 1 приложение + 17 фоновых; Start/Search 30.4 МБ, ShellHost 4.0, Search 4.1, COM Surrogate 2.8; нет topbar/ShellAppRuntime/RuntimeBroker.
- Вывод: 1.8 ГБ — не WinRust и не UWP-shell, а базовая LTSC 26100.1742: 53 службы в svchost (856 МБ) и стандартный стек. X-Lite 0.8 ГБ достигнут NTLite-вырезанием служб/компонентов из базы 26100.1. Без смены базы/агрессивного вырезания служб 0.8 недостижим; выбор Explorer память не улучшает, только меняет оболочку.
- C79: `build/out/CoreX-11-0_79-c.iso`, SHA-256 `d55be67275d0a97f8721792901f42eb73ef85d363e76cacc7c67bbdf90b1ab77`.

## C80: агрессивное отключение фоновых служб
- Добавлена строка «Background services» (21-я) и postsetup-отключение: CDPSvc, WpnService, MapsBroker, RetailDemo, WalletService, SCardSvr, ScDeviceEnum, WbioSrvc, Sensor*, PhoneSvc, RmSvc, WpcMonSvc, DPS/Wdi*, diagtrack, Xbox-службы, Store-службы, Unistore/UserData/OneSync/PimIndex/BcastDVR.
- C80 после установки: **Memory 22% (≈1.8 ГБ)**, svchost-группа 713 МБ (49 служб, было 53/856); SearchHost 176 МБ и Start Experience Host 100 МБ снова запущены (trim-loop их не удерживает).
- Итог: сервисный тумблер даёт ~140 МБ в svchost, но не меняет 22%; для 0.8 нужна база X-Lite/NTLite. C80 — финальный ISO с максимальной оптимизацией без смены базы.
- C80: `build/out/CoreX-11-0_80-c.iso`, SHA-256 `a6991fc719d21112d6a720ef66d953c07c932328fd5149ce3bbc6431598c7895`.

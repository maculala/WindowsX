# Core X M0 - memory attribution tables

Snapshots: c80.json = C80 post-reboot; c79.json = C79 post-reboot; xlite.json = X-Lite final (BIOS).
Collector: corex/m0-memory.v1; see docs/measurements/M0/README.md for first-boot numbers and caveats.

## 1. System and memory

| Metric | C80 | C79 | X-Lite |
|---|---:|---:|---:|
| OS caption | Microsoft Windows 11 Enterprise LTSC Evaluation | Microsoft Windows 11 Enterprise LTSC Evaluation | Microsoft Windows 11 Pro |
| Build | 26100 | 26100 | 26100 |
| Firmware | UEFI | UEFI | BIOS |
| Secure Boot | None | None | None |
| RAM total, MB | 8185.7 | 8185.7 | 8191.5 |
| Used (GetPerformanceInfo), MB | 1339.6 | 1322.8 | 997.2 |
| Collector self at sample, MB | 79.5 | 79.4 | 77.9 |
| Used excluding collector self, MB | 1260.1 | 1243.3 | 919.4 |
| Commit total, MB | 1131.8 | 999.5 | 805.9 |
| SystemCache (GetPerformanceInfo), MB | 1338.1 | 777.2 | 923.6 |
| KernelPaged, MB | 170.9 | 104.2 | 82.9 |
| KernelNonpaged, MB | 75.2 | 55.9 | 58.2 |
| KernelTotal, MB | 246.2 | 160.1 | 141.1 |
| PoolPaged (counter), MB | 172.2 | 106.4 | 83.1 |
| PoolNonpaged (counter), MB | 75.9 | 56.9 | 58.3 |
| PoolPagedResident, MB | 164.3 | 101.0 | 73.1 |
| CacheBytes (counter), MB | 90.4 | 77.8 | 34.4 |
| SystemCacheResident, MB | 90.4 | 77.8 | 34.4 |
| SystemDriverTotal, MB | 23.9 | 23.9 | 0.0 |
| SystemDriverResident, MB | 53.1 | 53.1 | 32.2 |
| Processes (Get-Process) | 64 | 83 | 54 |
| PerfProcessCount | 61 | 79 | 52 |
| Threads (sum) | 690 | 856 | 643 |
| Handles (sum) | 23643 | 28636 | 22706 |
| Services total | 263 | 263 | 215 |
| Services running | 60 | 59 | 60 |
| Per-user services (normalized) | 24 | 24 | 22 |
| svchost processes | 25 | 48 | 24 |
| svchost WS, MB | 454.8 | 671.3 | 485.8 |
| svchost services attached | 55 | 54 | 56 |
| SvcHostSplitThresholdInKB | 67108864 | 3670016 | 134217728 |
| MemoryCompression | False | False | False |
| PageCombining | False | False | False |
| VBS status (0 off / 1 on / 2 running) | 0 | 0 | None |
| SecurityServicesRunning | [0] | [0] | None |
| hypervisorlaunchtype | None | None | None |
| Collector elevated | True | True | True |
| DriverQuery ok | True | True | True |
| poolmon available | False | False | False |
| Errors | - | - | deviceGuard |

## 2. Userland / kernel split (MB)

| Metric | C80 | C79 | X-Lite |
|---|---:|---:|---:|
| Sum WS all processes excl. collector | 1347.1 | 1746.5 | 1169.6 |
| Sum WS svchost (excl. collector) | 454.8 | 671.3 | 485.8 |
| Sum WS non-svchost userland (excl. collector) | 892.3 | 1075.2 | 683.8 |
| Sum WS session 1 (userland, excl. collector) | 589.8 | 837.8 | 541.3 |
| Sum WS session 0 (system/services, excl. collector) | 757.3 | 908.7 | 628.2 |
| Sum WS collector PowerShell (all sessions) | 90.6 | 99.3 | 109.4 |

## 3. Top process names by summed WorkingSet (excluding collector process)

### C80 (top 25)

| Process | Count | WS MB | Private MB |
|---|---:|---:|---:|
| svchost | 25 | 454.8 | 156.1 |
| StartMenuExperienceHost | 1 | 98.9 | 38.7 |
| Registry | 1 | 98.9 | 3.9 |
| dwm | 1 | 89.8 | 49.1 |
| WmiPrvSE | 3 | 72.8 | 40.1 |
| TiWorker | 1 | 70.5 | 57.9 |
| taskhostw | 2 | 41.8 | 7.9 |
| ShellHost | 1 | 37.4 | 6.0 |
| topbar | 1 | 35.4 | 131.3 |
| sihost | 1 | 33.4 | 5.1 |
| ctfmon | 1 | 31.2 | 7.7 |
| conhost | 2 | 28.9 | 4.0 |
| rs-launcher | 1 | 28.6 | 6.8 |
| ShellAppRuntime | 1 | 27.3 | 12.6 |
| RuntimeBroker | 1 | 26.9 | 5.5 |
| lsass | 1 | 24.6 | 6.8 |
| rust-explorer | 1 | 17.2 | 9.4 |
| winlogon | 1 | 14.1 | 2.9 |
| csrss | 2 | 13.5 | 4.0 |
| rs | 1 | 13.1 | 9.8 |
| fontdrvhost | 2 | 10.7 | 4.2 |
| VSSVC | 1 | 10.7 | 1.8 |
| WmiApSrv | 1 | 10.6 | 1.9 |
| wininit | 1 | 10.2 | 1.8 |
| services | 1 | 10.1 | 3.8 |

### C79 (top 25)

| Process | Count | WS MB | Private MB |
|---|---:|---:|---:|
| svchost | 48 | 671.3 | 185.6 |
| SearchHost | 1 | 175.0 | 74.2 |
| explorer | 1 | 149.1 | 42.5 |
| StartMenuExperienceHost | 1 | 101.0 | 38.8 |
| dwm | 1 | 96.0 | 55.0 |
| Registry | 1 | 78.5 | 1.4 |
| WmiPrvSE | 3 | 74.4 | 42.2 |
| RuntimeBroker | 2 | 62.4 | 10.7 |
| taskhostw | 2 | 40.5 | 7.8 |
| ShellHost | 1 | 37.3 | 6.0 |
| TiWorker | 1 | 36.3 | 22.5 |
| sihost | 1 | 31.6 | 4.9 |
| ctfmon | 1 | 31.6 | 7.5 |
| lsass | 1 | 20.6 | 5.4 |
| conhost | 1 | 18.5 | 2.3 |
| dllhost | 1 | 15.7 | 4.9 |
| winlogon | 1 | 14.1 | 2.9 |
| csrss | 2 | 13.6 | 4.0 |
| smartscreen | 1 | 11.5 | 2.6 |
| VSSVC | 1 | 10.7 | 1.9 |
| WmiApSrv | 1 | 10.6 | 1.9 |
| services | 1 | 10.6 | 4.3 |
| wininit | 1 | 10.2 | 1.7 |
| fontdrvhost | 2 | 9.8 | 3.0 |
| TrustedInstaller | 1 | 9.4 | 2.2 |

### X-Lite (top 25)

| Process | Count | WS MB | Private MB |
|---|---:|---:|---:|
| svchost | 24 | 485.8 | 132.3 |
| explorer | 1 | 123.0 | 45.0 |
| dwm | 1 | 95.8 | 58.8 |
| ShellExperienceHost | 1 | 72.6 | 16.3 |
| WmiPrvSE | 3 | 71.4 | 37.8 |
| ShellHost | 1 | 38.9 | 7.8 |
| sihost | 1 | 31.8 | 4.8 |
| MoUsoCoreWorker | 1 | 29.4 | 6.3 |
| ctfmon | 1 | 29.2 | 5.4 |
| lsass | 1 | 23.6 | 5.9 |
| RuntimeBroker | 1 | 19.5 | 2.5 |
| conhost | 1 | 17.6 | 2.3 |
| taskhostw | 1 | 16.2 | 4.4 |
| sppsvc | 1 | 15.3 | 4.8 |
| winlogon | 1 | 13.8 | 2.5 |
| Registry | 1 | 13.8 | 4.6 |
| csrss | 2 | 13.3 | 4.0 |
| dllhost | 1 | 10.1 | 2.3 |
| WmiApSrv | 1 | 9.9 | 1.6 |
| services | 1 | 9.6 | 3.6 |
| fontdrvhost | 2 | 9.6 | 2.7 |
| StartMenuExperienceHost | 1 | 9.3 | 7.6 |
| wininit | 1 | 8.5 | 1.3 |
| smss | 1 | 1.5 | 1.1 |
| System | 1 | 0.2 | 0.0 |

## 4. C80 vs X-Lite: process-name WorkingSet delta (MB, excl. collector)

| Process | C80 count | C80 WS | X-Lite count | X-Lite WS | Delta C80-X-Lite |
|---|---:|---:|---:|---:|---:|
| StartMenuExperienceHost | 1 | 98.9 | 1 | 9.3 | +89.6 |
| Registry | 1 | 98.9 | 1 | 13.8 | +85.2 |
| TiWorker | 1 | 70.5 | 0 | 0.0 | +70.5 |
| topbar | 1 | 35.4 | 0 | 0.0 | +35.4 |
| rs-launcher | 1 | 28.6 | 0 | 0.0 | +28.6 |
| ShellAppRuntime | 1 | 27.3 | 0 | 0.0 | +27.3 |
| taskhostw | 2 | 41.8 | 1 | 16.2 | +25.6 |
| rust-explorer | 1 | 17.2 | 0 | 0.0 | +17.2 |
| rs | 1 | 13.1 | 0 | 0.0 | +13.1 |
| conhost | 2 | 28.9 | 1 | 17.6 | +11.3 |
| VSSVC | 1 | 10.7 | 0 | 0.0 | +10.7 |
| TrustedInstaller | 1 | 9.4 | 0 | 0.0 | +9.4 |
| RuntimeBroker | 1 | 26.9 | 1 | 19.5 | +7.4 |
| rs-shell | 1 | 7.2 | 0 | 0.0 | +7.2 |
| wlms | 1 | 4.4 | 0 | 0.0 | +4.4 |
| reshell | 1 | 4.2 | 0 | 0.0 | +4.2 |
| ctfmon | 1 | 31.2 | 1 | 29.2 | +2.0 |
| wininit | 1 | 10.2 | 1 | 8.5 | +1.7 |
| sihost | 1 | 33.4 | 1 | 31.8 | +1.7 |
| WmiPrvSE | 3 | 72.8 | 3 | 71.4 | +1.4 |
| fontdrvhost | 2 | 10.7 | 2 | 9.6 | +1.2 |
| lsass | 1 | 24.6 | 1 | 23.6 | +1.0 |
| WmiApSrv | 1 | 10.6 | 1 | 9.9 | +0.7 |
| services | 1 | 10.1 | 1 | 9.6 | +0.4 |
| winlogon | 1 | 14.1 | 1 | 13.8 | +0.3 |
| csrss | 2 | 13.5 | 2 | 13.3 | +0.2 |
| smss | 1 | 1.6 | 1 | 1.5 | +0.1 |
| System | 1 | 0.2 | 1 | 0.2 | +0.0 |
| Idle | 1 | 0.0 | 1 | 0.0 | +0.0 |
| dllhost | 1 | 8.5 | 1 | 10.1 | -1.6 |
| ShellHost | 1 | 37.4 | 1 | 38.9 | -1.6 |
| dwm | 1 | 89.8 | 1 | 95.8 | -5.9 |
| sppsvc | 0 | 0.0 | 1 | 15.3 | -15.3 |
| MoUsoCoreWorker | 0 | 0.0 | 1 | 29.4 | -29.4 |
| svchost | 25 | 454.8 | 24 | 485.8 | -31.0 |
| ShellExperienceHost | 0 | 0.0 | 1 | 72.6 | -72.6 |
| explorer | 0 | 0.0 | 1 | 123.0 | -123.0 |

## 5. svchost process groups

### C80

| PID | WS MB | Private MB | Services (normalized base names) |
|---:|---:|---:|---|
| 976 | 71.8 | 49.3 | Appinfo, BITS, iphlpsvc, LanmanServer, Schedule, ShellHWDetection, Themes, TokenBroker, UserManager, Winmgmt, wuauserv |
| 2560 | 35.1 | 6.6 | WpnUserService |
| 948 | 31.3 | 6.7 | BrokerInfrastructure, DcomLaunch, LSM, PlugPlay, Power, SystemEventsBroker |
| 1092 | 27.9 | 16.4 | Dhcp, EventLog, lmhosts, TimeBrokerSvc, WinHttpAutoProxySvc |
| 1216 | 26.2 | 6.1 | DispBrokerDesktopSvc, EventSystem, FontCache, LicenseManager, nsi |
| 476 | 23.0 | 9.5 | AudioEndpointBuilder, DisplayEnhancementService, DsSvc, NcbService, TextInputManagementService |
| 1880 | 21.9 | 8.9 | BFE, mpssvc |
| 2148 | 18.4 | 4.1 | CryptSvc |
| 1284 | 17.6 | 4.1 | netprofm |
| 2204 | 17.0 | 6.9 | StateRepository |
| 4700 | 14.5 | 1.9 | NPSMSvc |
| 2532 | 13.9 | 3.8 | AppXSvc, ClipSVC |
| 1380 | 13.3 | 2.5 | ProfSvc |
| 580 | 12.9 | 4.2 | RpcEptMapper, RpcSs |
| 2520 | 12.9 | 5.3 | defragsvc |
| 1804 | 11.7 | 2.4 | Wcmsvc |
| 4076 | 11.6 | 2.1 | camsvc |
| 1512 | 11.5 | 2.2 | Audiosrv |
| 1560 | 10.6 | 2.9 | Dnscache |
| 5032 | 10.0 | 1.9 | swprv |
| 1984 | 9.5 | 1.9 | LanmanWorkstation |
| 3780 | 9.4 | 1.8 | W32Time |
| 5088 | 8.4 | 1.7 | gpsvc |
| 2140 | 7.6 | 1.7 | CoreMessagingRegistrar |
| 2512 | 6.9 | 1.3 | webthreatdefusersvc |

### C79

| PID | WS MB | Private MB | Services (normalized base names) |
|---:|---:|---:|---|
| 3752 | 47.1 | 21.4 | wuauserv |
| 3244 | 34.6 | 6.3 | WpnUserService |
| 956 | 28.7 | 6.2 | BrokerInfrastructure, DcomLaunch, PlugPlay, Power, SystemEventsBroker |
| 4460 | 24.1 | 3.2 | TokenBroker |
| 1888 | 23.5 | 9.5 | BITS |
| 2244 | 22.0 | 9.1 | BFE, mpssvc |
| 1364 | 21.5 | 15.9 | EventLog |
| 4248 | 21.1 | 3.5 | LicenseManager |
| 2728 | 20.4 | 7.8 | Winmgmt |
| 2640 | 18.3 | 4.1 | CryptSvc |
| 1316 | 17.6 | 4.2 | netprofm |
| 2700 | 15.9 | 5.9 | StateRepository |
| 3812 | 15.4 | 2.2 | ShellHWDetection |
| 1656 | 15.2 | 5.4 | Schedule |
| 2660 | 13.9 | 2.9 | iphlpsvc |
| 5592 | 13.7 | 6.9 | DsSvc |
| 1408 | 13.2 | 2.5 | ProfSvc |
| 668 | 13.2 | 4.5 | RpcEptMapper, RpcSs |
| 3332 | 12.7 | 3.6 | AppXSvc |
| 2460 | 12.1 | 2.2 | NcbService |
| 1648 | 11.9 | 2.5 | UserManager |
| 1324 | 11.9 | 4.3 | defragsvc |
| 2176 | 11.7 | 2.4 | Wcmsvc |
| 3484 | 11.5 | 3.1 | DisplayEnhancementService |
| 1680 | 11.4 | 2.2 | Audiosrv |
| 3156 | 11.3 | 2.4 | LanmanServer |
| 4444 | 10.9 | 1.9 | camsvc |
| 860 | 10.8 | 2.3 | LSM |
| 1864 | 10.6 | 3.0 | Dnscache |
| 2652 | 10.1 | 2.2 | EventSystem |
| 1168 | 10.1 | 1.8 | TimeBrokerSvc |
| 4968 | 10.0 | 1.9 | swprv |
| 1856 | 9.9 | 2.4 | Dhcp |
| 2328 | 9.5 | 1.9 | LanmanWorkstation |
| 1916 | 9.4 | 1.9 | W32Time |
| 1548 | 9.4 | 2.2 | WinHttpAutoProxySvc |
| 1488 | 9.0 | 1.9 | FontCache |
| 1496 | 8.8 | 1.6 | AudioEndpointBuilder |
| 1768 | 8.7 | 1.6 | TextInputManagementService |
| 2632 | 8.6 | 1.5 | DispBrokerDesktopSvc |
| 5552 | 8.5 | 1.8 | gpsvc |
| 1268 | 8.4 | 3.1 | nsi |
| 3132 | 8.0 | 1.5 | ClipSVC |
| 3572 | 7.9 | 1.5 | Appinfo |
| 1764 | 7.6 | 1.7 | CoreMessagingRegistrar |
| 1396 | 7.2 | 1.4 | Themes |
| 3216 | 6.9 | 1.3 | webthreatdefusersvc |
| 1148 | 6.7 | 1.4 | lmhosts |

### X-Lite

| PID | WS MB | Private MB | Services (normalized base names) |
|---:|---:|---:|---|
| 1068 | 79.5 | 29.8 | Appinfo, BITS, DsmSvc, iphlpsvc, LanmanServer, Schedule, SENS, ShellHWDetection, Themes, TokenBroker, UserManager, UsoSvc, Winmgmt, WpnService |
| 1096 | 42.9 | 8.5 | CDPUserSvc, WpnUserService |
| 1264 | 35.2 | 8.0 | CDPSvc, DispBrokerDesktopSvc, EventSystem, LicenseManager, nsi |
| 2284 | 35.1 | 5.1 | InstallService |
| 920 | 31.6 | 7.0 | BrokerInfrastructure, DcomLaunch, LSM, PlugPlay, Power, SystemEventsBroker |
| 1168 | 28.0 | 17.0 | Dhcp, EventLog, lmhosts, TimeBrokerSvc, WinHttpAutoProxySvc |
| 1980 | 21.0 | 8.3 | BFE, mpssvc |
| 1076 | 19.7 | 4.3 | AudioEndpointBuilder, NcbService, StorSvc, TextInputManagementService |
| 3496 | 18.9 | 3.1 | cbdhsvc |
| 1344 | 17.5 | 4.1 | netprofm |
| 2332 | 16.7 | 6.3 | StateRepository |
| 2308 | 13.3 | 2.9 | CryptSvc |
| 508 | 13.1 | 4.2 | RpcEptMapper, RpcSs |
| 1336 | 13.1 | 2.4 | ProfSvc |
| 3836 | 12.2 | 2.2 | camsvc |
| 1856 | 12.1 | 2.5 | Wcmsvc |
| 1548 | 12.1 | 2.1 | Audiosrv |
| 1612 | 11.1 | 3.5 | Dnscache |
| 2708 | 10.3 | 2.2 | RmSvc |
| 2044 | 9.4 | 1.9 | LanmanWorkstation |
| 2192 | 9.4 | 2.1 | SSDPSRV |
| 4032 | 8.4 | 1.7 | gpsvc |
| 1724 | 7.6 | 1.6 | CoreMessagingRegistrar |
| 1604 | 7.5 | 1.5 | DusmSvc |

## 6. Per-user services: normalized names (state Running / pid)

| Base name | C80 | C79 | X-Lite |
|---|---|---|---|
| AarSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| BcastDVRUserService | Stopped/Disabled | Stopped/Disabled | Stopped/Manual |
| BluetoothUserService | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| CDPUserSvc | Stopped/Disabled | Stopped/Disabled | Running/Auto pid 1096 |
| CaptureService | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| CloudBackupRestoreSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| ConsentUxUserSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| CredentialEnrollmentManagerUserSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| DeviceAssociationBrokerSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| DevicePickerUserSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| DevicesFlowUserSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| MessagingService | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| NPSMSvc | Running/Manual pid 4700 | Stopped/Manual | Stopped/Manual |
| OneSyncSvc | Stopped/Disabled | Stopped/Disabled | - |
| P9RdrService | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| PenService | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| PimIndexMaintenanceSvc | Stopped/Disabled | Stopped/Disabled | - |
| PrintWorkflowUserSvc | Stopped/Manual | Stopped/Manual | Stopped/Manual |
| UdkUserSvc | Stopped/Disabled | Stopped/Disabled | Stopped/Manual |
| UnistoreSvc | Stopped/Disabled | Stopped/Disabled | Stopped/Manual |
| UserDataSvc | Stopped/Disabled | Stopped/Disabled | Stopped/Manual |
| WpnUserService | Running/Auto pid 2560 | Running/Auto pid 3244 | Running/Auto pid 1096 |
| cbdhsvc | Stopped/Disabled | Stopped/Disabled | Running/Auto pid 3496 |
| webthreatdefusersvc | Running/Auto pid 2512 | Running/Auto pid 3216 | Stopped/Disabled |

## 7. Running service names (sorted)

| Service | C80 | C79 | X-Lite |
|---|---|---|---|
| AppXSvc | run | run | - |
| Appinfo | run | run | run |
| AudioEndpointBuilder | run | run | run |
| Audiosrv | run | run | run |
| BFE | run | run | run |
| BITS | run | run | run |
| BrokerInfrastructure | run | run | run |
| CDPSvc | - | - | run |
| CDPUserSvc | - | - | run |
| ClipSVC | run | run | - |
| CoreMessagingRegistrar | run | run | run |
| CryptSvc | run | run | run |
| DcomLaunch | run | run | run |
| Dhcp | run | run | run |
| DispBrokerDesktopSvc | run | run | run |
| DisplayEnhancementService | run | run | - |
| Dnscache | run | run | run |
| DsSvc | run | run | - |
| DsmSvc | - | - | run |
| DusmSvc | - | - | run |
| EventLog | run | run | run |
| EventSystem | run | run | run |
| FontCache | run | run | - |
| InstallService | - | - | run |
| KeyIso | - | - | run |
| LSM | run | run | run |
| LanmanServer | run | run | run |
| LanmanWorkstation | run | run | run |
| LicenseManager | run | run | run |
| NPSMSvc | run | - | - |
| NcbService | run | run | run |
| PlugPlay | run | run | run |
| Power | run | run | run |
| ProfSvc | run | run | run |
| RmSvc | - | - | run |
| RpcEptMapper | run | run | run |
| RpcSs | run | run | run |
| SENS | - | - | run |
| SSDPSRV | - | - | run |
| SamSs | run | run | run |
| Schedule | run | run | run |
| ShellHWDetection | run | run | run |
| StateRepository | run | run | run |
| StorSvc | - | - | run |
| SystemEventsBroker | run | run | run |
| TextInputManagementService | run | run | run |
| Themes | run | run | run |
| TimeBrokerSvc | run | run | run |
| TokenBroker | run | run | run |
| TrustedInstaller | run | run | - |
| UserManager | run | run | run |
| UsoSvc | - | - | run |
| VSS | run | run | - |
| W32Time | run | run | - |
| WLMS | run | run | - |
| Wcmsvc | run | run | run |
| WinHttpAutoProxySvc | run | run | run |
| Winmgmt | run | run | run |
| WpnService | - | - | run |
| WpnUserService | run | run | run |
| camsvc | run | run | run |
| cbdhsvc | - | - | run |
| defragsvc | run | run | - |
| gpsvc | run | run | run |
| iphlpsvc | run | run | run |
| lmhosts | run | run | run |
| mpssvc | run | run | run |
| netprofm | run | run | run |
| nsi | run | run | run |
| sppsvc | - | - | run |
| swprv | run | run | - |
| webthreatdefusersvc | run | run | - |
| wmiApSrv | run | run | run |
| wuauserv | run | run | - |

## 8. Top drivers by Paged Pool (driverquery /v)

### C80

| Module | Paged Pool MB | Code MB | State | Start |
|---|---:|---:|---|---|
| DXGKrnl | 2.70 | 0.61 | Running | Boot |
| Ntfs | 2.18 | 0.39 | Running | Manual |
| cht4vbd | 1.37 | 0.20 | Stopped | Manual |
| ReFS | 0.78 | 1.89 | Stopped | Manual |
| PEAUTH | 0.55 | 0.14 | Running | Auto |
| fvevol | 0.52 | 0.16 | Running | Boot |
| Acx01000 | 0.48 | 0.13 | Stopped | Manual |
| Vid | 0.42 | 0.21 | Running | System |
| BTHPORT | 0.37 | 1.39 | Stopped | Manual |
| HdAudAddService | 0.37 | 0.04 | Stopped | Manual |

### C79

| Module | Paged Pool MB | Code MB | State | Start |
|---|---:|---:|---|---|
| DXGKrnl | 2.70 | 0.61 | Running | Boot |
| Ntfs | 2.18 | 0.39 | Running | Manual |
| cht4vbd | 1.37 | 0.20 | Stopped | Manual |
| ReFS | 0.78 | 1.89 | Stopped | Manual |
| PEAUTH | 0.55 | 0.14 | Running | Auto |
| fvevol | 0.52 | 0.16 | Running | Boot |
| Acx01000 | 0.48 | 0.13 | Stopped | Manual |
| Vid | 0.42 | 0.21 | Running | System |
| BTHPORT | 0.37 | 1.39 | Stopped | Manual |
| HdAudAddService | 0.37 | 0.04 | Stopped | Manual |

### X-Lite

| Module | Paged Pool MB | Code MB | State | Start |
|---|---:|---:|---|---|
| DXGKrnl | 2.70 | 0.61 | Running | Boot |
| Ntfs | 2.18 | 0.38 | Running | Manual |
| cht4vbd | 1.37 | 0.20 | Stopped | Manual |
| ReFS | 0.76 | 1.89 | Stopped | Manual |
| PEAUTH | 0.55 | 0.14 | Running | Auto |
| fvevol | 0.52 | 0.15 | Running | Boot |
| Acx01000 | 0.48 | 0.13 | Stopped | Manual |
| HdAudAddService | 0.37 | 0.04 | Stopped | Manual |
| BTHPORT | 0.37 | 1.38 | Stopped | Manual |
| ReFSv1 | 0.33 | 0.39 | Stopped | Manual |


param([ValidateRange(0,13)][int]$Section=0,[switch]$SelfTest)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=Split-Path -Parent $PSScriptRoot
$bench=Join-Path $root 'cx-bench.exe'
$windowsShell=Test-Path -LiteralPath (Join-Path $root 'windows.flag')
$edition=if($windowsShell){'0.10   /   Windows 11'}else{'0.9'}
$defaultWidgets=if(Test-Path -LiteralPath (Join-Path $root 'minimal.flag')){0}else{1}
$pref='Software\CoreX\Desktop'
foreach($module in 'system\services\Services.psm1','gaming\Games.psm1','system\modules\ModuleManager.psm1','system\packages\Packages.psm1','security\Status.psm1'){
    Import-Module (Join-Path $root $module) -Force
}

$sections=@('Система','Персонализация','Производительность','Игры','Модули','Приложения','Автозагрузка','Сеть','Защита','Накопители','Устройства','Обновления','Восстановление','Дополнительно')
$modes=@('Balanced Gaming','Maximum Performance','Low Latency','Battery Gaming','Custom')
$win=[Windows.Forms.Form]::new()
$win.Text='Core X   /   Настройки'
$win.Size=[Drawing.Size]::new(1090,710)
$win.MinimumSize=[Drawing.Size]::new(930,640)
$win.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None
$win.StartPosition='CenterScreen'
$win.Font=[Drawing.Font]::new('Segoe UI',10)
$win.BackColor=[Drawing.Color]::FromArgb(22,25,34)
$win.ForeColor=[Drawing.Color]::WhiteSmoke
$nav=[Windows.Forms.ListBox]::new()
$nav.Dock='Left'
$nav.Width=236
$nav.DrawMode='OwnerDrawFixed'
$nav.ItemHeight=41
$nav.add_DrawItem({
    param($sender,$eventArgs)
    $i=$eventArgs.Index
    if($i -lt 0){return}
    $r=$eventArgs.Bounds
    $chosen=($eventArgs.State -band [Windows.Forms.DrawItemState]::Selected) -ne 0
    $g=$eventArgs.Graphics
    $back=[Drawing.SolidBrush]::new($sender.BackColor)
    $g.FillRectangle($back,$r)
    $back.Dispose()
    $symbols=@(0xE770,0xE790,0xE9D9,0xE7FC,0xE74C,0xE71D,0xE768,0xE839,0xEA18,0xEEDA,0xE772,0xE895,0xE777,0xE713)
    if($chosen){
        $fill=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(47,61,83))
        $g.FillRectangle($fill,7,($r.Top+2),($r.Width-14),($r.Height-4))
        $fill.Dispose()
        $g.FillRectangle([Drawing.Brushes]::LightSteelBlue,7,($r.Top+10),3,21)
    }
    $g.DrawString(([string][char]$symbols[$i]),$script:glyphFont,[Drawing.Brushes]::LightSteelBlue,19,($r.Top+11))
    $g.DrawString($sections[$i],$sender.Font,[Drawing.Brushes]::WhiteSmoke,52,($r.Top+9))
})
$script:glyphFont=[Drawing.Font]::new('Segoe MDL2 Assets',13)
$nav.BorderStyle='None'
$nav.IntegralHeight=$false
$nav.BackColor=[Drawing.Color]::FromArgb(29,33,45)
$nav.ForeColor=$win.ForeColor
$nav.Font=[Drawing.Font]::new('Segoe UI',11)
foreach($s in $sections){[void]$nav.Items.Add("  $s")}
$content=[Windows.Forms.Panel]::new()
$content.Dock='Fill'
$content.Padding=[Windows.Forms.Padding]::new(22)
$title=[Windows.Forms.Label]::new()
$title.Font=[Drawing.Font]::new('Segoe UI Semibold',18)
$title.Height=64
$title.Dock='Top'
$actions=[Windows.Forms.FlowLayoutPanel]::new()
$actions.Dock='Top'
$actions.Height=176
$actions.AutoScroll=$true
$info=[Windows.Forms.TextBox]::new()
$info.ReadOnly=$true
$info.Multiline=$true
$info.ScrollBars='Both'
$info.WordWrap=$false
$info.Dock='Fill'
$info.BackColor=[Drawing.Color]::FromArgb(22,25,34)
$info.ForeColor=[Drawing.Color]::FromArgb(221,231,228)
$info.Font=[Drawing.Font]::new('Segoe UI',11)
$info.BorderStyle='None'
$content.Controls.AddRange(@($info,$actions,$title))
$win.Controls.AddRange(@($content,$nav))

$chart=[Windows.Forms.Panel]::new()
$chart.Dock='Bottom'
$chart.Height=156
$chart.Visible=$false
$content.Controls.Add($chart)
$info.BringToFront()
$script:series=@()
$chart.add_Paint({
    param($sender,$eventArgs)
    $n=$script:series.Count
    if($n -lt 2){return}
    $g=$eventArgs.Graphics
    $peak=($script:series | Measure-Object -Maximum).Maximum
    $pen=[Drawing.Pen]::new([Drawing.Color]::FromArgb(175,213,201),1.6)
    try{
        $g.DrawString("Последние $n кадров     /     пик $([Math]::Round($peak,2)) мс",$win.Font,[Drawing.Brushes]::Gainsboro,4,3)
        $dx=($sender.Width-10)/($n-1)
        $dy=($sender.Height-40)/$peak
        for($i=1;$i -lt $n;$i++){
            $g.DrawLine($pen,[single](4+($i-1)*$dx),[single]($sender.Height-5-$script:series[$i-1]*$dy),
                             [single](4+$i*$dx),[single]($sender.Height-5-$script:series[$i]*$dy))
        }
    }finally{$pen.Dispose()}
})
$script:capture=$null
$timer=[Windows.Forms.Timer]::new()
$timer.Interval=1000
function Display-CxFrames([string]$File){
    $frames=Read-CxFrames -Path $File -Bench $bench
    $script:series=$frames.Values
    $chart.Visible=$script:series.Count -gt 1
    $chart.Invalidate()
    Write-CxPanel ($frames.Summary | Format-List)
}
$timer.add_Tick({
    if(!$script:capture -or !$script:capture.Process.HasExited){return}
    $timer.Stop()
    $last=$script:capture
    $script:capture=$null
    try {
        if($last.Process.ExitCode -ne 0 -or !(Test-Path -LiteralPath $last.Log)){throw 'Запись не удалась. Проверьте права ETW и версию PresentMon.'}
        if($nav.SelectedIndex -eq 3){Display-CxFrames $last.Log}
        else {$win.Text='Core X   /   Журнал готов. Откройте раздел «Игры».'}
    }catch{Write-CxPanel $_.Exception.Message}
    finally{$last.Process.Dispose()}
})

function Write-CxPanel($Text) {
    $plain=$Text -is [string] -or ($Text -is [array] -and $Text.Count -and $Text[0] -is [string])
    $info.Font=if($plain){$script:bodyFont}else{$script:tableFont}
    $info.WordWrap=$plain
    $info.Text=($Text | Out-String -Width 165)
}
$script:bodyFont=[Drawing.Font]::new('Segoe UI',11)
$script:tableFont=[Drawing.Font]::new('Consolas',10)
function Add-CxAction([string]$Caption,[scriptblock]$Run) {
    $b=[Windows.Forms.Button]::new()
    $b.AutoSize=$true
    $b.Height=38
    $b.Padding=[Windows.Forms.Padding]::new(9,4,9,4)
    $b.Margin=[Windows.Forms.Padding]::new(2,2,7,7)
    $b.FlatStyle='Flat'
    $b.FlatAppearance.MouseOverBackColor=[Drawing.Color]::FromArgb(58,70,94)
    $b.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(57,66,85)
    $b.BackColor=[Drawing.Color]::FromArgb(37,43,57)
    $b.Text=$Caption
    $b.Tag=$Run
    $b.add_Click({
        param($sender,$eventArgs)
        $win.UseWaitCursor=$true
        try { & $sender.Tag }
        catch {Write-CxPanel $_.Exception.Message}
        finally {$win.UseWaitCursor=$false}
    })
    $actions.Controls.Add($b)
}
function Open-CxPage([string]$Name){
    $open=[Diagnostics.ProcessStartInfo]::new("ms-settings:$Name")
    $open.UseShellExecute=$true
    [void][Diagnostics.Process]::Start($open)
}
function Choose-CxFile([string]$Filter) {
    $dialog=[Windows.Forms.OpenFileDialog]::new()
    try {
        $dialog.Filter=$Filter
        if($dialog.ShowDialog($win) -eq 'OK'){return $dialog.FileName}
    } finally {$dialog.Dispose()}
}
function Add-CxChoice([string[]]$Names,[int]$Selected) {
    $box=[Windows.Forms.ComboBox]::new()
    $box.DropDownStyle='DropDownList';$box.Width=222
    foreach($name in $Names){[void]$box.Items.Add($name)}
    if($Selected -ge 0 -and $Selected -lt $Names.Count){$box.SelectedIndex=$Selected}
    $actions.Controls.Add($box)
    return $box
}
function Read-CxValue($Name,$Default) {
    $saved=[Microsoft.Win32.Registry]::GetValue("HKEY_CURRENT_USER\$pref",$Name,$Default)
    if($null -eq $saved){return $Default}
    $saved
}
function Save-CxValue($Name,[int]$Value){
    [Microsoft.Win32.Registry]::SetValue("HKEY_CURRENT_USER\$pref",$Name,$Value,[Microsoft.Win32.RegistryValueKind]::DWord)
}
function Show-CxTelemetry([string]$Command) {
    $data=& $bench $Command
    if($LASTEXITCODE){throw "cx-bench $Command failed"}
    $m=$data|ConvertFrom-Json
    if($Command -eq 'inventory'){
        $memory=if($m.memory.available){'{0:N1} из {1:N1} ГиБ' -f (($m.memory.total_bytes-$m.memory.available_bytes)/1GB),($m.memory.total_bytes/1GB)}else{'Нет данных'}
        Write-CxPanel @("Core X   /   NT x64",'',"Использовано памяти    $memory",
            "Процессы    $($m.processes.visible)","Работающие службы    $($m.services.running)",
            "Подключённые устройства    $($m.devices.present)","Сетевые интерфейсы онлайн    $($m.network.up)")
    }elseif($Command -eq 'snapshot'){
        Write-CxPanel @('Текущая нагрузка','',"Занято памяти    $($m.memory.used_percent) %",$(if($m.gpu.available){"Видеокарта    $($m.gpu.utilization_percent) %"}else{'Нет данных видеокарты'}),
            $(if($m.storage.available){"Чтение    $([math]::Round($m.storage.read_bytes_per_sec/1MB,2)) МиБ/с";"Запись    $([math]::Round($m.storage.write_bytes_per_sec/1MB,2)) МиБ/с"}else{'Нет данных накопителя'}),
            "Процессы    $($m.processes.count)")
    }else{
        Write-CxPanel @('Общее потребление системы','',('ОЗУ     {0:N1} МиБ     /     цель {1:N0} МиБ' -f ($m.ram.used_bytes/1MB),($m.ram.target_bytes/1MB)),
           ('Диск    {0:N1} ГиБ      /     цель {1:N0} ГиБ' -f ($m.system_volume.used_bytes/1GB),($m.system_volume.target_bytes/1GB)),
           '','При запуске в окне эти показатели относятся ко всему компьютеру.')
    }
}
function Save-CxReport {
    $dir=Join-Path $env:LOCALAPPDATA 'CoreX\Reports'
    [void][IO.Directory]::CreateDirectory($dir)
    $file=Join-Path $dir ("inventory-"+[guid]::NewGuid()+'.json')
    & $bench inventory --json $file | Out-Null
    if($LASTEXITCODE){throw 'Не удалось сохранить отчёт'}
    Write-CxPanel $file
}
function Update-CxPackages {
    $script:items=@(Get-CxPackage)
    $script:package.Items.Clear()
    foreach($p in $script:items){[void]$script:package.Items.Add($p.Id)}
    if($script:items.Count){$script:package.SelectedIndex=0}
    Write-CxPanel ($script:items | Format-Table -AutoSize)
}
function Change-CxPackage([string]$Action) {
    if($script:package.SelectedIndex -lt 0){throw 'Сначала выберите пакет'}
    $id=[string]$script:package.SelectedItem
    if($Action -eq 'Remove' -and [Windows.Forms.MessageBox]::Show("Убрать $id из активных пакетов? Копия останется для отката.",'Core X','YesNo') -ne 'Yes'){return}
    if($Action -eq 'Start'){
        if([Windows.Forms.MessageBox]::Show("Запустить доверенный пакет $id?",'Core X','YesNo') -eq 'Yes'){
            Start-CxPackage $id -Confirm:$false | Out-Null
        }
    } else {Set-CxPackage -Action $Action -Id $id}
    Update-CxPackages
}
function Install-CxLocal([string]$Action){
    $manifest=Choose-CxFile 'Манифест Core X|*.json'
    if(!$manifest){return}
    if([Windows.Forms.MessageBox]::Show("Использовать локальный пакет из $manifest? Хеш не подтверждает издателя.",'Core X','YesNo') -ne 'Yes'){return}
    Set-CxPackage -Action $Action -Manifest $manifest
    if($nav.SelectedIndex -eq 5){ Update-CxPackages }
    else {Write-CxPanel (Get-CxPackage | Format-Table)}
}

function Show-CxSection {
    $index=$nav.SelectedIndex
    $title.Text=$sections[$index]
    while($actions.Controls.Count){$actions.Controls[0].Dispose()}
    $info.Clear()
    $chart.Visible=$false
    switch($index){
        0 {
            Add-CxAction 'Снимок системы' {Show-CxTelemetry inventory}
            Add-CxAction 'Сохранить отчёт' {Save-CxReport}
            Add-CxAction 'Об этой системе' {Open-CxPage 'about'}
            Write-CxPanel "Core X OS  $edition   /   NT x64$([Environment]::NewLine)Снимок собирает данные по запросу. Службы и драйверы не изменяются."
        }
        1 {
            if($windowsShell){
                Add-CxAction 'Цвета и прозрачность' {Open-CxPage 'personalization-colors'}
                Add-CxAction 'Панель задач' {Open-CxPage 'taskbar'}
                Add-CxAction 'Темы' {Open-CxPage 'themes'}
                Add-CxAction 'Фон' {Open-CxPage 'personalization-background'}
                Write-CxPanel 'Windows 11 управляет прозрачностью панели и меню «Пуск». В разделе «Цвета» можно отключить эффекты прозрачности. Чтобы вернуть обычную тему, откройте «Темы» и выберите Windows.'
                return
            }
            $script:glass=Add-CxChoice @('Матовое стекло','Плотный фон') ([int](Read-CxValue 'Opaque' 0))
            $script:motion=Add-CxChoice @('Без анимаций','Плавное движение · 280 мс') ([int](Read-CxValue 'Motion' 1))
            $script:widgets=Add-CxChoice @('Скрыть виджеты','Показать виджеты') ([int](Read-CxValue 'Widgets' $defaultWidgets))
            Add-CxAction 'Применить' {
                Save-CxValue Opaque $script:glass.SelectedIndex
                Save-CxValue Motion $script:motion.SelectedIndex
                Save-CxValue Widgets $script:widgets.SelectedIndex
                Write-CxPanel 'Сохранено. Вернитесь на рабочий стол для применения.'
            }
            Add-CxAction 'По умолчанию' {Save-CxValue Opaque 0; Save-CxValue Motion 1; Save-CxValue Widgets $defaultWidgets; Show-CxSection}
            Write-CxPanel 'Плотный фон отключает размытие. Скрытие виджетов останавливает их опрос.'
        }
        2 {
            if($windowsShell){
                Add-CxAction 'Снимок системы' {Show-CxTelemetry snapshot}
                Add-CxAction 'Оценить цели' {Show-CxTelemetry budget}
                Add-CxAction 'Электропитание' {Open-CxPage 'powersleep'}
                Add-CxAction 'Автозагрузка' {Open-CxPage 'startupapps'}
                Write-CxPanel 'Показатели собираются только по запросу. Режим питания и автозагрузка управляются через Windows.'
                return
            }
            $script:mode=Add-CxChoice $modes ([int](Read-CxValue 'Profile' 0))
            $script:period=[Windows.Forms.NumericUpDown]::new()
            $script:period.Minimum=1;$script:period.Maximum=60
            $script:period.Value=[Math]::Max(1,[Math]::Min(60,[int]((Read-CxValue 'CustomMs' 3000)/1000)))
            $actions.Controls.Add($script:period)
            Add-CxAction 'Сохранить профиль' {Save-CxValue Profile $script:mode.SelectedIndex;Save-CxValue CustomMs ($script:period.Value*1000);Show-CxSection}
            Add-CxAction 'Сбросить' {Save-CxValue Profile 0;Save-CxValue CustomMs 3000;Show-CxSection}
            Add-CxAction 'CPU · RAM · GPU · I/O' {Show-CxTelemetry snapshot}
            Add-CxAction 'Оценить цели' {Show-CxTelemetry budget}
            Write-CxPanel @('Интервал виджетов Core X в секундах. Числовое поле относится к Custom.',
                'Balanced — 3 с, Maximum — 10 с, Low Latency — пауза, Battery — 30 с.',
                'При полном перекрытии рабочего стола опрос приостановлен. Настройки ОС не меняются.')
        }
        3 {
            Add-CxAction 'Найти Steam и Epic' {Write-CxPanel (Find-CxGame | Format-Table -AutoSize)}
            if(!$windowsShell){
            $script:gameMode=Add-CxChoice $modes 0
            Add-CxAction 'Назначить EXE' {
                $exe=Choose-CxFile 'Программа|*.exe'
                if($exe){Set-CxGameMode $exe $script:gameMode.SelectedIndex;Write-CxPanel (Get-CxGameMode | Format-List)}
            }
            Add-CxAction 'Снять профиль' {
                $exe=Choose-CxFile 'Программа|*.exe'
                if($exe){Set-CxGameMode $exe -1;Write-CxPanel (Get-CxGameMode | Format-List)}
            }
            }
            Add-CxAction 'Разобрать журнал кадров' {
                $log=Choose-CxFile 'PresentMon или интервалы в мс|*.csv;*.txt'
                if($log){
                    Display-CxFrames $log
                }
            }
            Add-CxAction 'Записать 30 секунд' {
                if($script:capture){throw 'Запись уже идёт.'}
                $tool=Choose-CxFile 'PresentMon Console|PresentMon*.exe'
                if(!$tool){return}
                $select=[Windows.Forms.Form]::new()
                $select.Text='Окно игры';$select.Size=[Drawing.Size]::new(520,158)
                $select.StartPosition='CenterParent'
                $picker=[Windows.Forms.ComboBox]::new()
                $picker.DropDownStyle='DropDownList';$picker.Dock='Top'
                $list=@(Get-Process | Where-Object {$_.MainWindowHandle -ne 0 -and $_.Id -ne $PID} | Sort-Object ProcessName)
                foreach($p in $list){[void]$picker.Items.Add("$($p.ProcessName)   [$($p.Id)]")}
                $ok=[Windows.Forms.Button]::new()
                $ok.Text='Запустить выбранный PresentMon для записи';$ok.Dock='Bottom';$ok.Height=45;$ok.DialogResult='OK'
                $select.Controls.AddRange(@($picker,$ok))
                try {
                    if($select.ShowDialog($win) -eq 'OK' -and $picker.SelectedIndex -ge 0){
                        $script:capture=Start-CxFrameCapture -PresentMon $tool -ProcessId $list[$picker.SelectedIndex].Id
                        $timer.Start()
                        Write-CxPanel "Запись $($script:capture.Name)   /   $($script:capture.Log)"
                    }
                }finally{$select.Dispose()}
            }
            Add-CxAction 'Последняя запись' {
                $latest=Get-ChildItem (Join-Path $env:LOCALAPPDATA 'CoreX\Frames') -File -Filter '*.csv' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if($latest){Display-CxFrames $latest.FullName}
            }
            Add-CxAction 'Игровой режим Windows' { Open-CxPage 'gaming-gamemode' }
            if($windowsShell){
                Write-CxPanel 'Доступны поиск игр и анализ времени кадров. Игровой режим контролирует Windows. Фоновый агент Core X не запускается.'
                return
            }
            Write-CxPanel @('Профиль действует, пока окно выбранной игры активно. После переключения возвращается общий режим.',
                (Get-CxGameMode | Format-List | Out-String))
        }
        4 {
            Add-CxAction 'Каталог и зависимости' {Write-CxPanel (Get-CxModule | Select-Object id,version,protected,dependsOn,services | Format-Table -AutoSize)}
            Add-CxAction 'Службы и память' {
                $rows=Get-CxServiceHost -Modules @(Get-CxModule) | Sort-Object HostMiB -Descending
                Write-CxPanel @('HostMiB — рабочий набор всего процесса. Пустое значение означает отсутствие данных.',
                    ($rows | Format-Table -AutoSize -Wrap | Out-String -Width 165))
            }
            Add-CxAction 'Ресурсы Core X' {Write-CxPanel (Get-CxResourceUse | Format-Table -AutoSize)}
            Add-CxAction 'Компоненты Windows' {Open-CxPage 'optionalfeatures'}
            Write-CxPanel 'Компоненты Windows выбираются при сборке образа. Управление локальными пакетами доступно в приложениях.'
        }
        5 {
            $script:package=Add-CxChoice @() -1
            Add-CxAction 'Установить' {Install-CxLocal Install}
            Add-CxAction 'Восстановить' {Install-CxLocal Repair}
            Add-CxAction 'Запустить' {Change-CxPackage Start}
            Add-CxAction 'Включить' {Change-CxPackage Enable}
            Add-CxAction 'Отключить' {Change-CxPackage Disable}
            Add-CxAction 'Удалить' {Change-CxPackage Remove}
            Add-CxAction 'Программы Windows' {Open-CxPage 'appsfeatures'}
            Update-CxPackages
        }
        6 {
            Add-CxAction 'Список автозагрузки' {Write-CxPanel (Get-CimInstance Win32_StartupCommand | Format-Table Name,Location)}
            Add-CxAction 'Управление Windows' {Open-CxPage 'startupapps'}
        }
        7 {
            Add-CxAction 'Адаптеры' {Write-CxPanel (Get-NetAdapter | Format-Table Name,Status,LinkSpeed)}
            Add-CxAction 'Сетевые параметры' {Open-CxPage 'network-status'}
        }
        8 {
            Add-CxAction 'Состояние защиты' {Write-CxPanel (Get-CxProtection | Format-Table -Wrap)}
            Add-CxAction 'Безопасность Windows' {Open-CxPage 'windowsdefender'}
            Write-CxPanel 'Unknown означает отсутствие данных или прав. Заданные политики и состояние служб показаны раздельно.'
        }
        9 {
            Add-CxAction 'Свободное место' {Write-CxPanel (Get-Volume | Format-Table DriveLetter,FileSystem,HealthStatus,SizeRemaining,Size)}
            Add-CxAction 'Память устройства' {Open-CxPage 'storagesense'}
        }
        10 {
            Add-CxAction 'Подключённые устройства' {Write-CxPanel (Get-PnpDevice -PresentOnly | Format-Table Status,Class,FriendlyName)}
            Add-CxAction 'Bluetooth' {Open-CxPage 'bluetooth'}
        }
        11 {
            Add-CxAction 'Установленные обновления' {Write-CxPanel (Get-HotFix | Format-Table HotFixID,Description,InstalledOn)}
            Add-CxAction 'Windows Update' {Open-CxPage 'windowsupdate'}
            Add-CxAction 'Обновить пакет Core X' {Install-CxLocal Install}
            Write-CxPanel 'Новая версия локального пакета создаёт ревизию для отката. Обновления Windows обслуживаются штатно.'
            
        }
        12 {
            Add-CxAction 'Откатить пакеты' {
                if([Windows.Forms.MessageBox]::Show('Вернуть предыдущий набор пакетов Core X?','Core X','YesNo') -eq 'Yes'){
                    Set-CxPackage Rollback
                    Write-CxPanel (Get-CxPackage | Format-Table)
                }
            }
            Add-CxAction 'Точка восстановления' {New-CxRestorePoint -Confirm:$false | Out-Null;Write-CxPanel 'Новая точка подтверждена Windows.'}
            Add-CxAction 'Среда восстановления Windows' {Open-CxPage 'recovery'}
            Write-CxPanel 'Для точки восстановления нужны права администратора и включённая защита системы. Инструкция по возврату оболочки приведена в BUILD.md.'
        }
        13 {
            Add-CxAction 'Экспорт диагностики' {Save-CxReport}
            Add-CxAction 'Журнал пакетов' {
                $file=Join-Path $env:LOCALAPPDATA 'CoreX\Packages\events.jsonl'
                if(Test-Path -LiteralPath $file){Write-CxPanel (Get-Content -LiteralPath $file -Tail 30)}
                else {Write-CxPanel 'Записей пока нет.'}
            }
            Add-CxAction 'Параметры разработчика' {Open-CxPage 'developers'}
        }
    }
}
if($SelfTest) {
    try {
        for($i=0;$i -lt $sections.Count;$i++){
            $nav.SelectedIndex=$i
            Show-CxSection
            if(!$actions.Controls.Count -or $title.Text -ne $sections[$i]){throw "Section $i failed"}
        }
        foreach($command in 'inventory','snapshot','budget'){
            Show-CxTelemetry $command
            if(!$info.Text.Trim()){throw "No telemetry: $command"}
        }
        Write-Output "PASS: $($sections.Count) settings sections and 3 reports"
    }finally{$timer.Dispose();$win.Dispose();$script:glyphFont.Dispose()}
    return
}
$nav.add_SelectedIndexChanged({try {Show-CxSection} catch {Write-CxPanel $_.Exception.Message}})
$nav.SelectedIndex=$Section
try {[void]$win.ShowDialog()} finally {$timer.Stop();$timer.Dispose();$win.Dispose();$script:glyphFont.Dispose()}

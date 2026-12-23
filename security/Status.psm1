# Read-only adapters. A failed query is never interpreted as an inactive protection.
function Get-CxProtection {
    $checks=[ordered]@{
        Defender={ (Get-MpComputerStatus -ErrorAction Stop).RealTimeProtectionEnabled }
        Firewall={ (Get-NetFirewallProfile -ErrorAction Stop | ForEach-Object {"$($_.Name)=$($_.Enabled)"}) -join ', ' }
        UAC={ (Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -ErrorAction Stop) -eq 1 }
        SecureBoot={ Confirm-SecureBootUEFI -ErrorAction Stop }
        BitLocker={ (Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop).ProtectionStatus }
        TPM={ (Get-Tpm -ErrorAction Stop).TpmReady }
        SmartScreenPolicy={ Get-ItemPropertyValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name EnableSmartScreen -ErrorAction Stop }
        UpdateService={ (Get-Service wuauserv -ErrorAction Stop).Status }
        AppControlPolicy={ (Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop).CodeIntegrityPolicyEnforcementStatus }
    }
    foreach($entry in $checks.GetEnumerator()){
        try {
            $v=& $entry.Value
            if($null -eq $v){throw 'No data'}
            [pscustomobject]@{Control=$entry.Key;Value=[string]$v;Detail=''}
        } catch {[pscustomobject]@{Control=$entry.Key;Value='Unknown';Detail=$_.Exception.Message}}
    }
}
Export-ModuleMember -Function Get-CxProtection

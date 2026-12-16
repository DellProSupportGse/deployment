# Configure Node & Azure Arc Settings
# v1.22 - Jim Gandy
### Fill out before running ###
$N = "AZLNode1"
$M1 = "Embedded NIC 1"
$MI = "192.168.1.101"
$GW = "192.168.1.1"
$D = "192.168.1.1,192.168.1.2"
$P = 24
$V = ""
$NT = ""
$S = "YourSubscriptionID"
$R = "YourResourceGroupName"
$Z = "eastus"
$T = "YourTenantID"
$AGW = "" # Arc Gateway name
$X = "" # Proxy; do not use with Arc Gateway
$TV = "" # Target solution version
$F = "C:\Dell"
New-Item $F -ItemType Directory -Force | Out-Null
Start-Transcript "$F\Setup-$(Get-Date -Format yyyyMMdd-HHmmss).txt" -Append

try {
    if($X -and $AGW){throw "Specify either Proxy or Arc Gateway, not both."}
    # Network Config
    Get-NetAdapter | ? InterfaceDescription -notmatch NDIS | Set-NetIPInterface -Dhcp Disabled
    Get-NetAdapter | Where-Object {$_.status -eq "disconnected"} | Disable-NetAdapter
    Get-NetAdapter | ? Status -ne Up | Disable-NetAdapter -Confirm:$false
    if((Get-NetIPAddress -InterfaceAlias $M1 -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress -notcontains $MI){
        New-NetIPAddress -InterfaceAlias $M1 -IPAddress $MI -PrefixLength $P -DefaultGateway $GW -ErrorAction Stop -Confirm:$false
    }
    Set-DnsClientServerAddress -InterfaceAlias $M1 -ServerAddresses ($D -split ',') -Confirm:$false -ErrorAction Stop
    if($V){Set-NetAdapter -InterfaceAlias ((($M1 -split ' ')[0..1] -join ' ')+'*') -VlanId $V -Confirm:$false}
    Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 0
    Enable-NetFirewallRule -DisplayGroup 'Remote Desktop'
    if($env:COMPUTERNAME -ne $N){Rename-Computer -NewName $N -Confirm:$false -ErrorAction Stop}
    Set-TimeZone -Id UTC
    if($NT){w32tm /config /manualpeerlist:$NT /syncfromflags:MANUAL /reliable:yes /update; Restart-Service w32time; w32tm /resync /nowait; w32tm /query /source}

    # Eject CDROM
    Get-CimInstance Win32_CDROMDrive | ? Drive | % {(New-Object -ComObject Shell.Application).NameSpace(17).ParseName($_.Drive).InvokeVerb('Eject')}

    # Generate post-reboot registration script
    $A = "$F\Arc-Register.ps1"
    $C = @'
$ErrorActionPreference='Stop'
Start-Transcript "C:\Dell\Arc-Register-$(Get-Date -Format yyyyMMdd-HHmmss).txt" -Append
try{
$p="C:\Dell\Scripts\PreDeploy\Invoke-MonitorClusterlessCau.ps1"
if(Test-Path $p -PathType Leaf){
$o=& $p *>&1
$o|Out-Host
if(($o|Out-String)-notmatch '\bSucceeded\b' -or ($o|? {$_ -is [System.Management.Automation.ErrorRecord]})){throw "CAU not Succeeded"}
}else{Write-Host "CAU script missing; skipping check"}
'@
    $C += "`nInvoke-AzStackHciArcInitialization -SubscriptionID `"$S`" -ResourceGroup `"$R`" -TenantID `"$T`" -Region `"$Z`" -Cloud AzureCloud"
    if($AGW){$C += " -ArcGatewayID `"/subscriptions/$S/resourceGroups/$R/providers/Microsoft.HybridCompute/gateways/$AGW`""}
    if($X){$C += " -Proxy `"$X`""}
    if($TV){$C += " -TargetSolutionVersion `"$TV`""}
    $C += @'

Unregister-ScheduledTask -TaskName DellAzureArcRegister -Confirm:$false
}catch{Write-Host $_ -ForegroundColor Red;exit 1}
finally{Stop-Transcript;pause}
'@
    $C | Set-Content $A -ErrorAction Stop
    # Register at logon
    Register-ScheduledTask -TaskName DellAzureArcRegister -Trigger (New-ScheduledTaskTrigger -AtLogon) `
        -Action (New-ScheduledTaskAction -Execute Powershell.exe -Argument "-ExecutionPolicy Bypass -File `"$A`"") `
        -RunLevel Highest -Force -ErrorAction Stop
    $Reboot = (Read-Host 'Ready to reboot? (Y/N)').Trim() -in 'Y','YES'
}finally{Stop-Transcript}
if($Reboot){Restart-Computer -Force}

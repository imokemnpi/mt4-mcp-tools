param([string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$null = Get-FxInstall $DataDir
$fxName = 'FXAnalyzer-AtLogon'
if (Get-ScheduledTask -TaskName $fxName -ErrorAction SilentlyContinue) { throw 'Task already exists; inspect before changing.' }
$fxUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$fxStart = Join-Path $PSScriptRoot 'Start.ps1'
$fxAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $fxStart + '" -DataDir "' + $DataDir + '"')
$fxTrigger = New-ScheduledTaskTrigger -AtLogOn -User $fxUser
$fxPrincipal = New-ScheduledTaskPrincipal -UserId $fxUser -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $fxName -Action $fxAction -Trigger $fxTrigger -Principal $fxPrincipal | Out-Null
Write-Output 'Collector and LAN MCP will start at this user logon. MT4 startup remains separate.'

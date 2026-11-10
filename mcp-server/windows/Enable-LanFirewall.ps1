param(
    [Parameter(Mandatory = $true)][string]$ClientAddress,
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$fxInstall = Get-FxInstall $DataDir
$fxClient = [Net.IPAddress]::Parse($ClientAddress)
if ($fxClient.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { throw 'Use the AI PC IPv4 address.' }
if ($fxInstall.host -eq '127.0.0.1') { throw 'Run setup with the server LAN IPv4 address first.' }
$fxRule = 'FXAnalyzer-' + $fxInstall.port
if (Get-NetFirewallRule -Name $fxRule -ErrorAction SilentlyContinue) { throw 'Firewall rule already exists; inspect it before changing.' }
New-NetFirewallRule -Name $fxRule -DisplayName $fxRule -Direction Inbound -Action Allow -Protocol TCP `
    -LocalAddress $fxInstall.host -LocalPort $fxInstall.port -RemoteAddress $ClientAddress -Profile Private -Program $fxInstall.python | Out-Null
Write-Output 'Private-profile rule created for the specified AI PC only.'

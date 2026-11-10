param(
    [Parameter(Mandatory = $true)][string]$BackupFile,
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$fxInstall = Get-FxInstall $DataDir
& $fxInstall.python -m fx_analyzer_mcp.deployment restore --database $BackupFile --config $fxInstall.config
if ($LASTEXITCODE -ne 0) { throw 'Restore failed. Stop processes first; existing databases are never overwritten.' }

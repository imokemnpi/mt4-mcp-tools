param(
    [Parameter(Mandatory = $true)][string]$Archive,
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$fxInstall = Get-FxInstall $DataDir
& $fxInstall.python -m fx_analyzer_mcp.deployment import-state --config $fxInstall.config --archive $Archive
if ($LASTEXITCODE -ne 0) { throw 'Migration import failed. Stop processes and use empty data/bridge destinations.' }

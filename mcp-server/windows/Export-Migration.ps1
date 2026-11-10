param(
    [Parameter(Mandatory = $true)][string]$Output,
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer')
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$fxInstall = Get-FxInstall $DataDir
& $fxInstall.python -m fx_analyzer_mcp.deployment export-state --config $fxInstall.config --output $Output
if ($LASTEXITCODE -ne 0) { throw 'Migration export failed. Stop the collector and EA first.' }

param([string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer'))
$ErrorActionPreference = 'Stop'
$defaultDataDir = Join-Path $env:LOCALAPPDATA 'FXAnalyzer'
$dockerActive = Join-Path $env:LOCALAPPDATA 'FXAnalyzerDocker\active'
if ([IO.Path]::GetFullPath($DataDir) -eq $defaultDataDir -and (Test-Path -LiteralPath $dockerActive)) {
    throw 'FX Analyzer is managed by Docker Compose. Start it from Docker Desktop.'
}
. (Join-Path $PSScriptRoot 'Common.ps1')
Start-FxProcess $DataDir 'collector' 'fx_analyzer_mcp.service'
Start-FxProcess $DataDir 'mcp-lan' 'fx_analyzer_mcp.lan'
. (Join-Path $PSScriptRoot 'Tunnel.ps1')
Start-FxTunnel $DataDir

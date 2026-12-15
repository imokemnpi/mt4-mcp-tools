param([string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
. (Join-Path $PSScriptRoot 'Tunnel.ps1')
Stop-FxTunnel $DataDir
Stop-FxProcess $DataDir 'mcp-lan' 'fx_analyzer_mcp.lan'
Stop-FxProcess $DataDir 'collector' 'fx_analyzer_mcp.service'

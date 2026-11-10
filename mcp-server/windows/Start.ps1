param([string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Start-FxProcess $DataDir 'collector' 'fx_analyzer_mcp.service'
Start-FxProcess $DataDir 'mcp-lan' 'fx_analyzer_mcp.lan'

param([string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
Stop-FxProcess $DataDir 'mcp-lan' 'fx_analyzer_mcp.lan'
Stop-FxProcess $DataDir 'collector' 'fx_analyzer_mcp.service'

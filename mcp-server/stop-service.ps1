$ErrorActionPreference = 'Stop'
$fxPidFile = Join-Path $env:LOCALAPPDATA 'FXAnalyzer\service.pid'
if (-not (Test-Path -LiteralPath $fxPidFile)) { Write-Output 'No service PID file.'; return }
$fxServiceId = [int](Get-Content -LiteralPath $fxPidFile -Raw)
$fxProcess = Get-CimInstance Win32_Process -Filter "ProcessId = $fxServiceId" -ErrorAction SilentlyContinue
if ($fxProcess -and $fxProcess.CommandLine -match 'fx_analyzer_mcp\.service') {
    Stop-Process -Id $fxServiceId -ErrorAction Stop
    Write-Output "Service stopped: PID $fxServiceId"
} elseif ($fxProcess) {
    throw 'PID belongs to another program; no process was stopped.'
} else {
    Write-Output 'Service is already stopped.'
}

param(
    [string]$PythonPath = "$env:USERPROFILE\.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe"
)

$ErrorActionPreference = 'Stop'
$fxPython = (Resolve-Path -LiteralPath $PythonPath).Path
$fxRuntime = Join-Path $env:LOCALAPPDATA 'FXAnalyzer'
New-Item -ItemType Directory -Path (Join-Path $fxRuntime 'data') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $fxRuntime 'logs') -Force | Out-Null
$fxPidFile = Join-Path $fxRuntime 'service.pid'
if (Test-Path -LiteralPath $fxPidFile) {
    $fxExistingId = [int](Get-Content -LiteralPath $fxPidFile -Raw)
    $fxExisting = Get-CimInstance Win32_Process -Filter "ProcessId = $fxExistingId" -ErrorAction SilentlyContinue
    if ($fxExisting -and $fxExisting.CommandLine -match 'fx_analyzer_mcp\.service') {
        Write-Output "Service already running: PID $fxExistingId"
        return
    }
}
$env:PYTHONPATH = Join-Path $PSScriptRoot 'src'
$env:PYTHONIOENCODING = 'utf-8'
$env:FX_ANALYZER_CONFIG = Join-Path $PSScriptRoot 'config.local.toml'
$fxProcess = Start-Process -FilePath $fxPython -ArgumentList '-m fx_analyzer_mcp.service' `
    -WorkingDirectory $PSScriptRoot -WindowStyle Hidden -PassThru `
    -RedirectStandardOutput (Join-Path $fxRuntime 'logs\service.out.log') `
    -RedirectStandardError (Join-Path $fxRuntime 'logs\service.err.log')
Set-Content -LiteralPath $fxPidFile -Value $fxProcess.Id -Encoding ascii
Start-Sleep -Seconds 2
if ($fxProcess.HasExited) {
    Get-Content -LiteralPath (Join-Path $fxRuntime 'logs\service.err.log') -ErrorAction SilentlyContinue
    throw 'Service exited during startup.'
}
Write-Output "Service started: PID $($fxProcess.Id)"
Write-Output "Runtime directory: $fxRuntime"

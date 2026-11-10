function Get-FxInstall([string]$DataDir) {
    $fxState = Join-Path $DataDir 'install.json'
    if (-not (Test-Path -LiteralPath $fxState)) { throw 'Run Setup.ps1 first.' }
    return (Get-Content -LiteralPath $fxState -Raw | ConvertFrom-Json)
}

function Start-FxProcess([string]$DataDir, [string]$Kind, [string]$Module) {
    $fxInstall = Get-FxInstall $DataDir
    $fxPidPath = Join-Path $DataDir ($Kind + '.pid')
    if (Test-Path -LiteralPath $fxPidPath) {
        $fxId = [int](Get-Content -LiteralPath $fxPidPath -Raw)
        $fxExisting = Get-CimInstance Win32_Process -Filter "ProcessId = $fxId" -ErrorAction SilentlyContinue
        if ($fxExisting -and $fxExisting.CommandLine.Contains($Module) -and $fxExisting.CommandLine.Contains($fxInstall.config)) {
            Write-Output "$Kind already running (PID $fxId)"
            return
        }
    }
    New-Item -ItemType Directory -Path (Join-Path $DataDir 'logs') -Force | Out-Null
    $env:PYTHONIOENCODING = 'utf-8'
    $fxArgs = '-m ' + $Module + ' --config "' + $fxInstall.config + '"'
    $fxProcess = Start-Process -FilePath $fxInstall.python -ArgumentList $fxArgs -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput (Join-Path $DataDir ('logs\' + $Kind + '.out.log')) `
        -RedirectStandardError (Join-Path $DataDir ('logs\' + $Kind + '.err.log'))
    Set-Content -LiteralPath $fxPidPath -Value $fxProcess.Id -Encoding ascii
    Start-Sleep -Seconds 2
    if ($fxProcess.HasExited) { throw "$Kind failed to start. See $DataDir\logs\$Kind.err.log" }
    Write-Output "$Kind started (PID $($fxProcess.Id))"
}

function Stop-FxProcess([string]$DataDir, [string]$Kind, [string]$Module) {
    $fxInstall = Get-FxInstall $DataDir
    $fxPidPath = Join-Path $DataDir ($Kind + '.pid')
    if (-not (Test-Path -LiteralPath $fxPidPath)) { return }
    $fxId = [int](Get-Content -LiteralPath $fxPidPath -Raw)
    $fxProcess = Get-CimInstance Win32_Process -Filter "ProcessId = $fxId" -ErrorAction SilentlyContinue
    if (-not $fxProcess) { return }
    if (-not $fxProcess.CommandLine.Contains($Module) -or -not $fxProcess.CommandLine.Contains($fxInstall.config) -or $fxProcess.ExecutablePath -ne $fxInstall.python) {
        throw 'PID identity mismatch; no process was stopped.'
    }
    Stop-Process -Id $fxId -ErrorAction Stop
    Write-Output "$Kind stopped"
}

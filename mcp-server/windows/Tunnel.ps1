function Get-FxTunnelExecutable([string]$DataDir) {
    $path = Join-Path $DataDir 'tunnel-client.path'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        return [IO.File]::ReadAllText($path).Trim()
    }
}

function Get-FxTunnelProcess([string]$Executable) {
    if ($Executable) {
        Get-CimInstance Win32_Process -Filter "Name = 'tunnel-client.exe'" |
            Where-Object {
                $_.ExecutablePath -eq $Executable -and
                $_.CommandLine -match '^\s*(?:"[^"]+"|\S+)\s+run\s+--profile\s+(?:"fx-analyzer"|fx-analyzer)\s*$'
            }
    }
}

function Start-FxTunnel([string]$DataDir) {
    $executable = Get-FxTunnelExecutable $DataDir
    if (-not $executable) { return }
    if (-not [IO.Path]::IsPathRooted($executable) -or
        [IO.Path]::GetFileName($executable) -ne 'tunnel-client.exe' -or
        -not (Test-Path -LiteralPath $executable -PathType Leaf)) {
        throw 'Configured FX Analyzer tunnel-client.exe was not found.'
    }
    if (Get-FxTunnelProcess $executable) { return }
    $logs = Join-Path $DataDir 'logs'
    $null = New-Item -ItemType Directory -Path $logs -Force
    $previousKey = [Environment]::GetEnvironmentVariable('CONTROL_PLANE_API_KEY', 'Process')
    try {
        if (-not $previousKey) {
            $keyPath = Join-Path $DataDir 'tunnel-api-key.txt'
            if (-not (Test-Path -LiteralPath $keyPath -PathType Leaf)) {
                throw 'FX Analyzer tunnel API key file was not found.'
            }
            $encryptedKey = [IO.File]::ReadAllText($keyPath).Trim()
            if (-not $encryptedKey) { throw 'FX Analyzer tunnel API key file is empty.' }
            try { $secureKey = ConvertTo-SecureString $encryptedKey -ErrorAction Stop }
            catch { throw 'FX Analyzer tunnel API key could not be decrypted for this Windows user.' }
            try {
                $credential = New-Object Management.Automation.PSCredential('tunnel', $secureKey)
                [Environment]::SetEnvironmentVariable('CONTROL_PLANE_API_KEY', $credential.GetNetworkCredential().Password, 'Process')
            } finally {
                $secureKey.Dispose()
            }
        }
        $process = Start-Process -FilePath $executable -ArgumentList 'run', '--profile', 'fx-analyzer' `
            -WorkingDirectory (Split-Path -LiteralPath $executable) -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput (Join-Path $logs 'tunnel.out.log') `
            -RedirectStandardError (Join-Path $logs 'tunnel.err.log')
    } finally {
        [Environment]::SetEnvironmentVariable('CONTROL_PLANE_API_KEY', $previousKey, 'Process')
    }
    if ($process.WaitForExit(1000)) { throw 'FX Analyzer tunnel failed to start. See tunnel.err.log.' }
}

function Stop-FxTunnel([string]$DataDir) {
    $executable = Get-FxTunnelExecutable $DataDir
    foreach ($process in @(Get-FxTunnelProcess $executable)) {
        $running = Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue
        if (-not $running) { continue }
        Stop-Process -InputObject $running -ErrorAction Stop
        if (-not $running.WaitForExit(5000)) { throw 'FX Analyzer tunnel is still running.' }
    }
}
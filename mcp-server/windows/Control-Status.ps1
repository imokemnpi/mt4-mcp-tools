. (Join-Path $PSScriptRoot 'Tunnel.ps1')

function Get-FxManagedState([string]$DataDir, [string]$Kind, [string]$Module, $Install) {
    $pidFile = Join-Path $DataDir ($Kind + '.pid')
    if (-not (Test-Path -LiteralPath $pidFile)) { return 'stopped' }
    $processId = 0
    if (-not [int]::TryParse((Get-Content -LiteralPath $pidFile -Raw).Trim(), [ref]$processId) -or $processId -le 0) {
        return 'unknown'
    }
    $process = Get-CimInstance Win32_Process -Filter "ProcessId = $processId"
    if (-not $process) { return 'stopped' }
    if ($process.ExecutablePath -eq $Install.python -and $process.CommandLine -and
        $process.CommandLine.Contains($Module) -and $process.CommandLine.Contains($Install.config)) {
        return 'running'
    }
    return 'unknown'
}

function Test-FxListener([string]$Address, [int]$Port) {
    $tcp = New-Object Net.Sockets.TcpClient
    try {
        $pending = $tcp.BeginConnect([Net.IPAddress]::Parse($Address), $Port, $null, $null)
        if (-not $pending.AsyncWaitHandle.WaitOne(500)) { return $false }
        $tcp.EndConnect($pending)
        return $tcp.Connected
    } catch {
        return $false
    } finally {
        $tcp.Dispose()
    }
}

function Get-FxControlStatus([string]$DataDir) {
    if (-not (Test-Path -LiteralPath (Join-Path $DataDir 'install.json') -PathType Leaf)) {
        return [pscustomobject]@{ Installed = $false }
    }
    $install = Get-FxInstall $DataDir
    $collector = Get-FxManagedState $DataDir 'collector' 'fx_analyzer_mcp.service' $install
    $mcp = Get-FxManagedState $DataDir 'mcp-lan' 'fx_analyzer_mcp.lan' $install
    $executable = Get-FxTunnelExecutable $DataDir
    $tunnel = if (-not $executable) { 'disabled' }
        elseif (Get-FxTunnelProcess $executable) { 'running' }
        else { 'stopped' }
    $listening = $mcp -eq 'running' -and (Test-FxListener $install.host $install.port)
    $hourlyPath = Join-Path $install.bridge 'hourly-analysis.txt'
    $hourlyState = ''
    $statusPath = Join-Path $install.bridge 'service-status.json'
    $recentActivity = @()
    $recentActivity = @(foreach ($name in 'collector.out.log', 'service.out.log') {
        $log = Join-Path $DataDir ('logs\' + $name)
        if (Test-Path -LiteralPath $log -PathType Leaf) {
            Get-Content -LiteralPath $log -Encoding UTF8 -Tail 40 -ErrorAction SilentlyContinue |
                Where-Object { $_ -match '^\[FX\] \S+ (capture|mirror|arrow|forecast) .+$' }
        }
    })
    if (Test-Path -LiteralPath $statusPath -PathType Leaf) {
        try { $heartbeat = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json }
        catch { $heartbeat = $null }
        foreach ($entry in $heartbeat.recent_activity) {
            $at = [datetimeoffset]::MinValue
            $parsed = if ($entry.at -is [datetime] -or $entry.at -is [datetimeoffset]) {
                $at = [datetimeoffset]$entry.at
                $true
            } else { [datetimeoffset]::TryParse([string]$entry.at, [ref]$at) }
            if ($parsed -and $entry.count -gt 0) {
                $recentActivity += '[FX] {0} capture {1}' -f $at.UtcDateTime.ToString('o'), $entry.count
            }
        }

        if ($collector -eq 'running' -and $heartbeat.updated_at -and
            ([datetimeoffset]::UtcNow - [datetimeoffset]$heartbeat.updated_at).TotalSeconds -le 120) {
            $hourlyState = $heartbeat.hourly_analysis
        }
    }
    $recentActivity = @($recentActivity | Sort-Object -Property {
        $parts = $_ -split ' ', 3
        $at = [datetimeoffset]::MinValue
        [void][datetimeoffset]::TryParse($parts[1], [ref]$at)
        $at
    } -Descending | Select-Object -Unique | Select-Object -First 8)
    $override = if (Test-Path -LiteralPath $hourlyPath) { (Get-Content -LiteralPath $hourlyPath -Raw).Trim() }
    $hourlyEnabled = switch ($override) {
        'on' { $true }
        'off' { $false }
        default {
            if ($hourlyState) { $hourlyState -in 'ready', 'needs_configuration' }
            else {
                $configText = Get-Content -LiteralPath $install.config -Raw
                $section = [regex]::Match($configText, '(?ms)^\s*\[analysis\][ \t]*(?:#[^\r\n]*)?\r?\n(.*?)(?=^[ \t]*\[|\z)')
                $section.Groups[1].Value -cmatch '(?m)^[ \t]*enabled[ \t]*=[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$'
            }
        }
    }
    [pscustomobject]@{
        Installed = $true
        HourlyPath = $hourlyPath
        HourlyState = $hourlyState
        RecentActivity = $recentActivity
        HourlyEnabled = $hourlyEnabled
        Collector = $collector
        Mcp = $mcp
        Tunnel = $tunnel
        Listening = $listening
        Address = ('https://{0}:{1}/mcp' -f $install.host, $install.port)
    }
}

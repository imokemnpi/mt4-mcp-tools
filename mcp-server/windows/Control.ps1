param([string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer'))

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

function Color([string]$Hex) { [Drawing.ColorTranslator]::FromHtml($Hex) }

$form = New-Object Windows.Forms.Form
$form.Text = 'FX Analyzer'
$form.ClientSize = New-Object Drawing.Size(750, 394)
$form.FormBorderStyle = 'None'
$form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'
$form.AutoScaleMode = 'Dpi'
$form.BackColor = Color '#101827'
$form.Font = New-Object Drawing.Font('Yu Gothic UI', 10)

function Add-Label($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width, [int]$Height,
                   [string]$Foreground = '#F3F6FB', [int]$Size = 10, [switch]$Bold) {
    $label = New-Object Windows.Forms.Label
    $label.Text = $Text
    $label.Location = New-Object Drawing.Point($X, $Y)
    $label.Size = New-Object Drawing.Size($Width, $Height)
    $label.TextAlign = 'MiddleLeft'
    $label.ForeColor = Color $Foreground
    $weight = if ($Bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }
    $label.Font = New-Object Drawing.Font('Yu Gothic UI', $Size, $weight)
    $Parent.Controls.Add($label)
    return $label
}

function Add-Button([string]$Text, [int]$X, [string]$Background, [string]$Foreground) {
    $button = New-Object Windows.Forms.Button
    $button.Text = $Text
    $button.Location = New-Object Drawing.Point($X, 294)
    $button.Size = New-Object Drawing.Size(165, 44)
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 0
    $button.BackColor = Color $Background
    $button.ForeColor = Color $Foreground
    $button.Font = New-Object Drawing.Font('Yu Gothic UI', 11, [Drawing.FontStyle]::Bold)
    $button.Enabled = $false
    $form.Controls.Add($button)
    return $button
}

$null = Add-Label $form 'FX Analyzer' 24 18 232 39 '#F3F6FB' 23 -Bold
$null = Add-Label $form 'サブPCのサーバー操作' 25 60 230 25 '#9CB0CA'
function Add-Option([string]$Text, [int]$Y) {
    $option = New-Object Windows.Forms.CheckBox
    $option.Text = $Text
    $option.Location = New-Object Drawing.Point(270, $Y)
    $option.Size = New-Object Drawing.Size(184, 24)
    $option.ForeColor = Color '#F3F6FB'
    $form.Controls.Add($option)
    return $option
}
$alwaysOnTop = Add-Option '常に手前に表示' 24
$alwaysOnTop.Location = New-Object Drawing.Point(562, 14)
$hourly = Add-Option 'AI自動分析（6時間ごと）' 53
$hourly.Location = New-Object Drawing.Point(562, 43)
$hourly.Enabled = $false
$hourlyState = Add-Label $form '' 563 67 163 20 '#9CB0CA' 9
$alwaysOnTop.Add_CheckedChanged({ $form.TopMost = $alwaysOnTop.Checked })

$card = New-Object Windows.Forms.Panel
$card.Location = New-Object Drawing.Point(24, 103)
$card.Size = New-Object Drawing.Size(343, 172)
$card.BackColor = Color '#1B2638'
$form.Controls.Add($card)
$dot = Add-Label $card '●' 17 14 24 31 '#9CB0CA' 13
$headline = Add-Label $card '状態を確認中' 43 14 280 31 '#F3F6FB' 15 -Bold
$tunnelStatus = Add-Label $card '' 19 76 305 19 '#9CB0CA' 9
$address = Add-Label $card '—' 19 53 305 26 '#9CB0CA'
$null = Add-Label $card 'LAN MCP' 19 94 160 26 '#E4EAF4' 10 -Bold
$null = Add-Label $card 'MT4収集サービス' 181 94 144 26 '#E4EAF4' 10 -Bold
$mcp = Add-Label $card '確認中' 19 121 160 25 '#9CB0CA'
$collector = Add-Label $card '確認中' 181 121 144 25 '#9CB0CA'
$start = Add-Button '起動' 24 '#67E2CE' '#102329'
$stop = Add-Button '停止' 202 '#30415A' '#F3F6FB'
$null = Add-Label $form '最近の動作' 383 73 343 22 '#E4EAF4' 10 -Bold
$activityPanel = New-Object Windows.Forms.Panel
$activityPanel.Location = New-Object Drawing.Point(383, 103)
$activityPanel.Size = New-Object Drawing.Size(343, 235)
$activityPanel.BackColor = Color '#1B2638'
$form.Controls.Add($activityPanel)
$activityRows = @(for ($i = 0; $i -lt 8; $i++) {
    Add-Label $activityPanel '' 12 (6 + $i * 28) 319 27 '#B6C8DF' 9
})
$activityRows[0].Text = '記録待ち'
$footer = Add-Label $form '' 24 345 702 26 '#9CB0CA' 9
$footer.AutoEllipsis = $true
$tooltip = New-Object Windows.Forms.ToolTip

$minimize = Add-Button 'アイコン化' 449 '#30415A' '#F3F6FB'
$minimize.Location = New-Object Drawing.Point(449, 23)
$minimize.Size = New-Object Drawing.Size(100, 29)
$minimize.Enabled = $true
$tooltip.SetToolTip($minimize, '通知領域に最小化')

$trayIcon = New-Object Windows.Forms.NotifyIcon
$trayIcon.Icon = [Drawing.SystemIcons]::Application
$trayIcon.Text = 'FX Analyzer - クリックして表示'
$minimize.Add_Click({
    $trayIcon.Visible = $true
    $form.Hide()
})
$trayIcon.Add_MouseClick({
    param($sender, $eventArgs)
    if ($eventArgs.Button -ne 'Left') { return }
    $form.Show()
    $form.Activate()
    $trayIcon.Visible = $false
})

# Reserve the top strip for dragging the window.
foreach ($control in $form.Controls) { $control.Top += 14 }
$dragBar = New-Object Windows.Forms.Panel
$dragBar.Size = New-Object Drawing.Size(750, 14)
$dragBar.BackColor = Color '#20242D'
$form.Controls.Add($dragBar)

$script:dragOffset = $null
$dragBar.Add_MouseDown({
    param($sender, $eventArgs)
    if ($eventArgs.Button -eq 'Left') {
        $script:dragOffset = $eventArgs.Location
        $dragBar.Capture = $true
    }
})
$dragBar.Add_MouseMove({
    if ($null -ne $script:dragOffset -and $dragBar.Capture) {
        $cursor = [Windows.Forms.Cursor]::Position
        $form.Location = New-Object Drawing.Point(($cursor.X - $script:dragOffset.X), ($cursor.Y - $script:dragOffset.Y))
    }
})
$dragBar.Add_MouseUp({ $dragBar.Capture = $false })
$dragBar.Add_MouseCaptureChanged({ if (-not $dragBar.Capture) { $script:dragOffset = $null } })

$script:hourlyPath = ''
$script:updatingHourly = $false
$script:worker = $null
$script:operation = ''
[bool]$script:closePending = $false
[bool]$script:allowClose = $false
$script:queuedAction = ''
$script:nextCheck = [datetime]::MinValue
$script:lastErrorText = ''
$script:work = {
    param($Root, $DataDir, $Action)
    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'Common.ps1')
    . (Join-Path $Root 'Control-Status.ps1')
    $failure = ''
    try {
        if ($Action -eq 'Start') { & (Join-Path $Root 'Start.ps1') -DataDir $DataDir | Out-Null }
        if ($Action -eq 'Stop') { & (Join-Path $Root 'Stop.ps1') -DataDir $DataDir | Out-Null }
    } catch {
        $failure = $_.Exception.Message
    }
    [pscustomobject]@{ Status = (Get-FxControlStatus $DataDir); Failure = $failure }
}

function Begin-Work([string]$Action) {
    if ($script:worker) {
        if ($script:operation -eq 'Status' -and $Action -ne 'Status') {
            $script:queuedAction = $Action
        }
        return
    }
    $script:operation = $Action
    if ($Action -ne 'Status') {
        $start.Enabled = $false
        $stop.Enabled = $false
        $script:lastErrorText = ''
        $headline.Text = if ($Action -eq 'Start') { '起動中…' } else { '停止中…' }
        $dot.ForeColor = Color '#F6C477'
        $footer.Text = ''
    }
    $pipeline = [PowerShell]::Create()
    $null = $pipeline.AddScript($script:work.ToString()).AddArgument($PSScriptRoot).AddArgument($DataDir).AddArgument($Action)
    $script:worker = @{ Pipeline = $pipeline; Pending = $pipeline.BeginInvoke() }
}

function Set-ServiceLabel($Label, [string]$State) {
    switch ($State) {
        'running' { $Label.Text = '稼働中'; $Label.ForeColor = Color '#67E2CE' }
        'starting' { $Label.Text = '待受を確認できません'; $Label.ForeColor = Color '#F6C477' }
        'stopped' { $Label.Text = '停止中'; $Label.ForeColor = Color '#9CB0CA' }
        default { $Label.Text = '状態を確認できません'; $Label.ForeColor = Color '#F6C477' }
    }
}

function Show-Hourly($Status) {
    $script:hourlyPath = $Status.HourlyPath
    $script:updatingHourly = $true
    try {
        $hourly.Enabled = [bool]$script:hourlyPath
        $hourly.Checked = [bool]$Status.HourlyEnabled
        $hourlyState.Text = if (-not $hourly.Checked) { '' }
            elseif ($Status.Collector -ne 'running') { '収集サービスの起動待ち' }
            elseif ($Status.HourlyState -eq 'ready') { '有効' }
            elseif ($Status.HourlyState -eq 'needs_configuration') { 'AIモデル設定が必要' }
            else { '収集サービスの応答待ち' }
    } finally {
        $script:updatingHourly = $false
    }
}

$hourly.Add_CheckedChanged({
    if ($script:updatingHourly -or -not $script:hourlyPath) { return }
    $path = $script:hourlyPath
    $temp = $path + '.' + [guid]::NewGuid().ToString('N') + '.part'
    try {
        $value = if ($hourly.Checked) { 'on' } else { 'off' }
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($temp, $value, [Text.Encoding]::ASCII)
        if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp, $path, [System.Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($temp, $path) }
        $script:lastErrorText = ''
        $hourlyState.Text = if ($hourly.Checked) { '収集サービスの応答待ち' } else { '' }
    } catch {
        $script:lastErrorText = $_.Exception.Message
        $footer.Text = $script:lastErrorText
        $script:updatingHourly = $true
        $hourly.Checked = -not $hourly.Checked
        $script:updatingHourly = $false
    } finally {
        [IO.File]::Delete($temp)
        $script:nextCheck = [datetime]::MinValue
    }
})

function Test-FxMarketClosed([datetimeoffset]$Now = [datetimeoffset]::UtcNow) {
    $jst = $Now.ToOffset([timespan]::FromHours(9))
    return ($jst.DayOfWeek -eq [DayOfWeek]::Sunday -or
        ($jst.DayOfWeek -eq [DayOfWeek]::Saturday -and $jst.Hour -ge 6) -or
        ($jst.DayOfWeek -eq [DayOfWeek]::Monday -and $jst.Hour -lt 6))
}
function Show-Status($Status) {
    Show-Hourly $Status
    $lines = @(foreach ($entry in $Status.RecentActivity) {
        if ($entry -notmatch '^\[FX\] (\S+) (capture|mirror|arrow|forecast) (.+)$') { continue }
        $timestamp, $kind, $detail = $Matches[1], $Matches[2], $Matches[3]
        $savedAt = [datetimeoffset]::MinValue
        if (-not [datetimeoffset]::TryParse($timestamp, [ref]$savedAt)) { continue }
        $message = switch ($kind) {
            'capture' { "相場データを保存（$detail 件）" }
            'mirror' { "描画同期完了 · $detail" }
            'arrow' { "候補矢印を描画 · $detail" }
            'forecast' { "AI分析の方向を送信 · $detail" }
        }
        '{0:HH:mm:ss}  {1}' -f $savedAt.ToOffset([timespan]::FromHours(9)), $message
    })
    for ($i = 0; $i -lt $activityRows.Count; $i++) {
        $activityRows[$i].Text = if ($i -lt $lines.Count) { $lines[$i] }
            elseif ($i -eq 0) { '記録待ち' }
            else { '' }
    }
    $start.Enabled = $false
    $stop.Enabled = $false
    if (-not $Status.Installed) {
        $headline.Text = '未セットアップ'
        $dot.ForeColor = Color '#9CB0CA'
        $address.Text = '先にサブPCで Setup.ps1 を実行してください。'
        $mcp.Text = '—'
        $collector.Text = '—'
        $mcp.ForeColor = $collector.ForeColor = Color '#9CB0CA'
        $footer.Text = ''
        return
    }
    $tunnelStatus.Text = switch ($Status.Tunnel) {
        'running' { 'ChatGPTトンネル · 稼働中' }
        'stopped' { 'ChatGPTトンネル · 停止中' }
        default { '' }
    }
    $address.Text = $Status.Address
    $mcpState = if ($Status.Mcp -eq 'running' -and -not $Status.Listening) { 'starting' } else { $Status.Mcp }
    Set-ServiceLabel $mcp $mcpState
    Set-ServiceLabel $collector $Status.Collector
    if ($Status.Listening -and $Status.Collector -eq 'running') {
        if (Test-FxMarketClosed) {
            $headline.Text = '市場休場中'
            $dot.ForeColor = Color '#9CB0CA'
        } else {
            $headline.Text = '稼働中'
            $dot.ForeColor = Color '#67E2CE'
        }
    } elseif ($Status.Mcp -eq 'stopped' -and $Status.Collector -eq 'stopped') {
        $headline.Text = '停止中'
        $dot.ForeColor = Color '#9CB0CA'
    } else {
        $headline.Text = '状態を確認してください'
        $dot.ForeColor = Color '#F6C477'
    }
    $known = $Status.Mcp -ne 'unknown' -and $Status.Collector -ne 'unknown'
    $start.Enabled = $known -and ($Status.Mcp -eq 'stopped' -or $Status.Collector -eq 'stopped' -or $Status.Tunnel -eq 'stopped')
    $stop.Enabled = $known -and ($Status.Mcp -eq 'running' -or $Status.Collector -eq 'running' -or $Status.Tunnel -eq 'running')
    $footer.Text = $script:lastErrorText
    $tooltip.SetToolTip($footer, $footer.Text)
}

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 200
$timer.Add_Tick({
    if ($script:worker) {
        if (-not $script:worker.Pending.IsCompleted) { return }
        $pipeline = $script:worker.Pipeline
        $stopForClose = $script:closePending -and $script:operation -eq 'Stop'
        $safeToClose = $false
        try {
            $result = $pipeline.EndInvoke($script:worker.Pending) | Select-Object -Last 1
            if ($result.Failure) { $script:lastErrorText = $result.Failure }
            Show-Status $result.Status
            $safeToClose = -not $result.Failure -and
                (-not $result.Status.Installed -or ($result.Status.Mcp -eq 'stopped' -and $result.Status.Collector -eq 'stopped' -and $result.Status.Tunnel -ne 'running'))
        } catch {
            Show-Hourly $null
            $headline.Text = '状態を確認できません'
            $dot.ForeColor = Color '#F6C477'
            $address.Text = '設定ファイルとログを確認してください。'
            Set-ServiceLabel $mcp 'unknown'
            Set-ServiceLabel $collector 'unknown'
            $start.Enabled = $false
            $stop.Enabled = $false
            $footer.Text = $_.Exception.Message
            $tooltip.SetToolTip($footer, $footer.Text)
        } finally {
            $pipeline.Dispose()
            $script:worker = $null
            $script:nextCheck = [datetime]::UtcNow.AddSeconds(10)
        }
        if ($script:closePending) {
            if ($safeToClose) {
                $script:allowClose = $true
                $form.Close()
            } elseif ($stopForClose) {
                $script:closePending = $false
                $footer.Text = '停止を確認できません。サービスの状態を確認してください。 ' + $footer.Text
                $tooltip.SetToolTip($footer, $footer.Text)
            } else {
                Begin-Work 'Stop'
            }
            return
        }
        if ($script:queuedAction) {
            $action = $script:queuedAction
            $script:queuedAction = ''
            if (($action -eq 'Start' -and $start.Enabled) -or ($action -eq 'Stop' -and $stop.Enabled)) {
                Begin-Work $action
            }
        }
    } elseif ([datetime]::UtcNow -ge $script:nextCheck) {
        Begin-Work 'Status'
    }
})
$start.Add_Click({ Begin-Work 'Start' })
$stop.Add_Click({ Begin-Work 'Stop' })
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($script:allowClose -or $eventArgs.CloseReason -ne 'UserClosing') { return }
    $eventArgs.Cancel = $true
    if ($script:closePending) { return }
    $script:closePending = $true
    $script:queuedAction = ''
    if (-not $script:worker) { Begin-Work 'Status' }
})
$form.Add_Shown({
    if (Test-Path -LiteralPath (Join-Path $DataDir 'install.json') -PathType Leaf) { Begin-Work 'Start' }
    $timer.Start()
})
try {
    [Windows.Forms.Application]::Run($form)
} finally {
    $trayIcon.Dispose()
    $timer.Dispose()
    if ($script:worker) { $script:worker.Pipeline.Dispose() }
    $tooltip.Dispose()
    $form.Dispose()
}

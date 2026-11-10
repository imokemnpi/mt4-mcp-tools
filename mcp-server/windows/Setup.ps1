param(
    [string]$PythonPath = '',
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'FXAnalyzer'),
    [string]$BridgeRoot = (Join-Path $env:APPDATA 'MetaQuotes\Terminal\Common\Files\FxAnalyzer'),
    [string]$BindAddress = '127.0.0.1',
    [int]$Port = 8766,
    [string]$Symbol = 'GOLD#',
    [string]$SourceId = 'mt4-local',
    [string]$ChartKey = 'chart-1'
)
$ErrorActionPreference = 'Stop'
$fxProject = Split-Path -Parent $PSScriptRoot
$fxConfig = Join-Path $DataDir 'config.toml'
if (Test-Path -LiteralPath $fxConfig) { throw 'Configuration already exists. Use a new DataDir or preserve and edit the existing configuration.' }
if (-not $PythonPath) {
    if (Get-Command py -ErrorAction SilentlyContinue) { $PythonPath = (& py -3.12 -c 'import sys; print(sys.executable)') }
    elseif (Get-Command python -ErrorAction SilentlyContinue) { $PythonPath = (& python -c 'import sys; print(sys.executable)') }
}
if (-not $PythonPath -or -not (Test-Path -LiteralPath $PythonPath)) { throw 'Install Python 3.12 x64 and rerun, or pass -PythonPath.' }
$fxVersion = & $PythonPath -c 'import sys; print(sys.version_info.major); print(sys.version_info.minor); print(64 if sys.maxsize > 2**32 else 32)'
if ($LASTEXITCODE -ne 0 -or $fxVersion[0] -ne '3' -or $fxVersion[1] -ne '12' -or $fxVersion[2] -ne '64') { throw 'CPython 3.12 x64 is required for the lock file.' }
$DataDir = [IO.Path]::GetFullPath($DataDir)
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
$fxVenv = Join-Path $DataDir 'venv'
& $PythonPath -m venv $fxVenv
if ($LASTEXITCODE -ne 0) { throw 'Virtual environment creation failed.' }
$fxPython = Join-Path $fxVenv 'Scripts\python.exe'
& $fxPython -m pip install --disable-pip-version-check -r (Join-Path $fxProject 'requirements-windows.lock.txt')
if ($LASTEXITCODE -ne 0) { throw 'Dependency installation failed.' }
$fxStage = Join-Path ([IO.Path]::GetTempPath()) ('fx-install-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fxStage | Out-Null
Copy-Item -LiteralPath (Join-Path $fxProject 'pyproject.toml') -Destination $fxStage
Copy-Item -LiteralPath (Join-Path $fxProject 'src') -Destination $fxStage -Recurse
& $fxPython -m pip install --disable-pip-version-check --no-deps --no-build-isolation $fxStage
if ($LASTEXITCODE -ne 0) { throw 'Project installation failed.' }
& $fxPython -m fx_analyzer_mcp.deployment configure --runtime $DataDir --bridge $BridgeRoot --host $BindAddress --port $Port --symbol $Symbol --source $SourceId --chart $ChartKey
if ($LASTEXITCODE -ne 0) { throw 'Configuration generation failed.' }
@{ python = $fxPython; config = (Join-Path $DataDir 'config.toml'); bridge = $BridgeRoot; host = $BindAddress; port = $Port } |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $DataDir 'install.json') -Encoding utf8
Write-Output "Setup complete: $DataDir"
Write-Output "MCP URL: https://${BindAddress}:$Port/mcp"
Write-Output 'No process, firewall rule, or autostart task was enabled.'

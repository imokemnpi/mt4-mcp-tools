param(
    [Parameter(Mandatory = $true)][string]$ProfileFile,
    [Parameter(Mandatory = $true)][string]$TokenFile,
    [string]$ServerName = 'fx-analyzer-lan',
    [string]$CodexCommand = 'codex'
)
$ErrorActionPreference = 'Stop'
$fxProfilePath = (Resolve-Path -LiteralPath $ProfileFile).Path
$fxProfile = Get-Content -LiteralPath $fxProfilePath -Raw | ConvertFrom-Json
$fxCaPath = Join-Path (Split-Path -Parent $fxProfilePath) 'ca.pem'
$fxHash = (Get-FileHash -LiteralPath $fxCaPath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($fxHash -ne $fxProfile.ca_sha256) { throw 'CA certificate fingerprint does not match the profile.' }
$fxUrl = [Uri]$fxProfile.url
if ($fxUrl.Scheme -ne 'https' -or $fxUrl.AbsolutePath -ne '/mcp' -or $fxUrl.UserInfo) { throw 'Invalid HTTPS MCP profile.' }
$fxToken = (Get-Content -LiteralPath $TokenFile -Raw).Trim()
if ($fxToken.Length -lt 32 -or $fxToken -match '\s') { throw 'Invalid token.' }
$fxExistingCa = [Environment]::GetEnvironmentVariable('CODEX_CA_CERTIFICATE', 'User')
if ($fxExistingCa -and $fxExistingCa -ne $fxCaPath) { throw 'An existing Codex CA configuration must be merged manually; no setting was changed.' }
$fxExistingToken = [Environment]::GetEnvironmentVariable('FX_ANALYZER_LAN_TOKEN', 'User')
if ($fxExistingToken -and $fxExistingToken -ne $fxToken) { throw 'An existing FX Analyzer LAN token is set; no setting was changed.' }
$fxCodexConfig = Join-Path $env:USERPROFILE '.codex\config.toml'
if (Test-Path -LiteralPath $fxCodexConfig) {
    Copy-Item -LiteralPath $fxCodexConfig -Destination ($fxCodexConfig + '.before-lan-' + (Get-Date -Format 'yyyyMMdd-HHmmss')) -ErrorAction Stop
}
[Environment]::SetEnvironmentVariable('FX_ANALYZER_LAN_TOKEN', $fxToken, 'User')
[Environment]::SetEnvironmentVariable('CODEX_CA_CERTIFICATE', $fxCaPath, 'User')
$env:FX_ANALYZER_LAN_TOKEN = $fxToken
$env:CODEX_CA_CERTIFICATE = $fxCaPath
& $CodexCommand mcp add $ServerName --url $fxProfile.url --bearer-token-env-var FX_ANALYZER_LAN_TOKEN
if ($LASTEXITCODE -ne 0) { throw 'Codex MCP registration failed.' }
Write-Output 'LAN MCP registered. Fully restart Codex to load the user environment.'

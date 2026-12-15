param(
    [string]$CodexDirectory = (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex'),
    [string]$CommonFiles = (Join-Path $env:APPDATA 'MetaQuotes\Terminal\Common\Files')
)

$ErrorActionPreference = 'Stop'
$codex = (Resolve-Path -LiteralPath $CodexDirectory).Path
$common = (Resolve-Path -LiteralPath $CommonFiles).Path
$target = Join-Path $common 'MT4-tmp'
$link = Join-Path $codex 'MT4-tmp'

$existing = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
if ($existing) {
    if ($existing.LinkType -eq 'Junction' -and
        [IO.Path]::GetFullPath([string]$existing.Target) -eq [IO.Path]::GetFullPath($target)) {
        Write-Output "$link -> $target"
        return
    }
    throw "MT4-tmp already exists at $link. Keep its contents and review the path before linking."
}

New-Item -Path $target -ItemType Directory -Force | Out-Null
New-Item -Path $link -ItemType Junction -Target $target | Out-Null
Write-Output "$link -> $target"

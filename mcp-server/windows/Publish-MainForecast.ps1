param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]{1,40}$')][string]$ChartKey,
    [Parameter(Mandatory)][ValidatePattern('^[^\p{C}]+$')][string]$Symbol,
    [Parameter(Mandatory)][string]$FinishedAt,
    [Parameter(Mandatory)][ValidateSet('up','down','neutral')][string]$D1,
    [Parameter(Mandatory)][ValidateSet('up','down','neutral')][string]$H1,
    [Parameter(Mandatory)][ValidateSet('up','down','neutral')][string]$H4,
    [Parameter(Mandatory)][ValidateSet('up','down','neutral')][string]$W1,
    [string]$DrawingFolder = (Join-Path $env:APPDATA 'MetaQuotes\Terminal\Common\Files\MT4-tmp')
)
$ErrorActionPreference = 'Stop'
$folder = (Resolve-Path -LiteralPath $DrawingFolder).Path
$snapshot = Get-Content -LiteralPath (Join-Path $folder "$ChartKey.json") -Raw -Encoding UTF8 | ConvertFrom-Json
if ($snapshot.chart_id -cne $ChartKey -or $snapshot.symbol -cne $Symbol) { throw 'Chart or symbol mismatch.' }
if ($FinishedAt -notmatch '(Z|[+-]\d{2}:\d{2})$') { throw 'FinishedAt must include a UTC offset.' }
$completed = [DateTimeOffset]::Parse($FinishedAt, [Globalization.CultureInfo]::InvariantCulture)
$expires = $completed.AddHours(24)
$now = [DateTimeOffset]::UtcNow
if ($expires -le $now -or $completed -gt $now.AddSeconds(5)) { throw 'Forecast expired or timestamp is in the future.' }
$path = Join-Path $folder "$ChartKey.forecast.tsv"
$temp = Join-Path $folder ([guid]::NewGuid().ToString('N') + '.part')
$row = @('2',$Symbol,$expires.ToUnixTimeSeconds(),$D1.ToLowerInvariant(),$H1.ToLowerInvariant(),$H4.ToLowerInvariant(),$W1.ToLowerInvariant()) -join [char]9
try {
    [IO.File]::WriteAllText($temp, $row + [char]10, [Text.UTF8Encoding]::new($false))
    if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp,$path,[NullString]::Value) }
    else { [IO.File]::Move($temp,$path) }
} finally {
    [IO.File]::Delete($temp)
}
[pscustomobject]@{ status = 'published'; symbol = $Symbol; expires_at = $expires.ToString('o') }

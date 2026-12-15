param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_-]{1,40}$')][string]$ChartKey,
    [Parameter(Mandatory)][string]$Symbol,
    [Parameter(Mandatory)][ValidateSet('up','down')][string]$Direction,
    [Parameter(Mandatory)][string]$At,
    [Parameter(Mandatory)][ValidatePattern('^\d{1,18}(\.\d{1,12})?$')][string]$Price,
    [ValidatePattern('^#[0-9a-fA-F]{6}$')][string]$Color,
    [ValidateRange(1,5)][int]$Size = 2,
    [ValidateRange(0,30)][int]$WaitSeconds = 16,
    [string]$DrawingFolder = (Join-Path ([Environment]::GetFolderPath('UserProfile')) '.codex\MT4-tmp')
)

$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
if ($At -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$') {
    throw 'At must include seconds and a UTC offset, e.g. 2026-11-11T15:00:00+09:00.'
}
$utc = [DateTimeOffset]::Parse($At, $culture).ToUnixTimeSeconds()
if ($utc -lt 946684800 -or $utc -gt 32503680000 -or [decimal]::Parse($Price, $culture) -le 0) {
    throw 'The time or price is outside the supported range.'
}
if ([string]::IsNullOrWhiteSpace($Symbol) -or $Symbol -match '\p{C}') { throw 'Invalid symbol.' }
$folder = (Resolve-Path -LiteralPath $DrawingFolder).Path
$snapshot = Get-Content -LiteralPath (Join-Path $folder ($ChartKey + '.json')) -Raw -Encoding UTF8 | ConvertFrom-Json
if ($snapshot.chart_id -cne $ChartKey -or $snapshot.symbol -cne $Symbol) {
    throw 'The local drawing snapshot does not match the requested chart and symbol.'
}
$Direction = $Direction.ToLowerInvariant()
if (!$Color) { $Color = if ($Direction -eq 'up') { '#34A853' } else { '#E53935' } }
$r = [Convert]::ToInt32($Color.Substring(1,2),16)
$g = [Convert]::ToInt32($Color.Substring(3,2),16)
$b = [Convert]::ToInt32($Color.Substring(5,2),16)
$shade = $r + 256*$g + 65536*$b
$id = [guid]::NewGuid().ToString('N')
$base = Join-Path $folder $ChartKey
$request = $base + '.candidate.req'
$temp = $base + '.' + $id + '.part'
$raw = @('1',$id,$Symbol,$Direction,$utc,$Price,$shade,$Size) -join [char]9
$utf8 = [Text.UTF8Encoding]::new($false)
if ($utf8.GetByteCount($raw) -gt 512) { throw 'Request is too large.' }
try {
    [IO.File]::WriteAllText($temp, $raw, $utf8)
    [IO.File]::Move($temp, $request)
} finally {
    if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
}

$status = 'pending'
$deadline = [DateTime]::UtcNow.AddSeconds($WaitSeconds)
do {
    if (Test-Path -LiteralPath ($base + '.' + $id + '.drawn')) { $status = 'drawn'; break }
    if (Test-Path -LiteralPath ($base + '.' + $id + '.rejected')) { $status = 'rejected'; break }
    $remaining = ($deadline - [DateTime]::UtcNow).TotalMilliseconds
    if ($remaining -le 0) { break }
    Start-Sleep -Milliseconds ([int][Math]::Min(1000, [Math]::Ceiling($remaining)))
} while ($true)
[pscustomobject]@{ status=$status; request_id=$id; chart_key=$ChartKey; symbol=$Symbol; object_name=('__FX_AI_CANDIDATE_' + $id) }

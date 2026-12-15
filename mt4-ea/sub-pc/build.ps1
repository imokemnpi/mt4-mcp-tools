param(
    [Parameter(Mandatory = $true)]
    [string]$MetaEditor
)

$ErrorActionPreference = 'Stop'
$fxEditorPath = (Resolve-Path -LiteralPath $MetaEditor).Path
$fxSourcePath = Join-Path $PSScriptRoot 'src\FxAnalyzerCollector.mq4'
# Compile outside Documents: some Windows environments block compiler output there.
$fxTempBuild = Join-Path ([IO.Path]::GetTempPath()) ('fx-analyzer-build-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fxTempBuild | Out-Null
$fxBuildSource = Join-Path $fxTempBuild 'FxAnalyzerCollector.mq4'
Copy-Item -LiteralPath $fxSourcePath -Destination $fxBuildSource
Copy-Item -Path (Join-Path $PSScriptRoot 'src\*.mqh') -Destination $fxTempBuild
$fxArguments = '/compile:"' + $fxBuildSource + '" /log'
$fxProcess = Start-Process -FilePath $fxEditorPath -ArgumentList $fxArguments -WindowStyle Hidden -PassThru
if (-not $fxProcess.WaitForExit(30000)) {
    throw "Compiler still running. Check $fxTempBuild"
}
$fxLogPath = Join-Path $fxTempBuild 'FxAnalyzerCollector.log'
if (-not (Test-Path -LiteralPath $fxLogPath)) { throw "No compiler log. Check $fxTempBuild" }
$fxLog = Get-Content -LiteralPath $fxLogPath -Raw -Encoding Unicode
Write-Output $fxLog
if ($fxLog -notmatch 'Result: 0 errors, 0 warnings') { throw 'Compilation did not pass cleanly.' }
$fxOutput = Join-Path $PSScriptRoot 'build'
try {
    New-Item -ItemType Directory -Path $fxOutput -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $fxTempBuild 'FxAnalyzerCollector.ex4') -Destination (Join-Path $fxOutput 'FxAnalyzerCollector.ex4') -Force
    Copy-Item -LiteralPath $fxLogPath -Destination (Join-Path $fxOutput 'compile.log') -Force
    Write-Output ('EA: ' + (Join-Path $fxOutput 'FxAnalyzerCollector.ex4'))
} catch {
    Write-Warning 'Windows blocked copying build output to this project. The compiled EA remains at the path below.'
    Write-Output ('EA: ' + (Join-Path $fxTempBuild 'FxAnalyzerCollector.ex4'))
    Write-Output ('Log: ' + $fxLogPath)
}

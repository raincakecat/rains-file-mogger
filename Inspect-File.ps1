[CmdletBinding()]
param(
    [string]$Path,
    [ValidateSet('M','F')][string]$Mode,
    [string]$DownloadsDirectory
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'SecurityIndicators.ps1')
$engine = Join-Path $PSScriptRoot 'RainCheck.ps1'
if (-not (Test-Path -LiteralPath $engine)) { throw 'RainCheck.ps1 must be beside this script.' }

if (-not $Mode) { $Mode = (Read-Host 'Mod or file? [M/F, default M]').Trim(); if (-not $Mode) { $Mode = 'M' } }
if ($Mode -notin @('M','F')) { throw 'Choose M or F.' }
if (-not $Path) { $Path = (Read-Host 'File or folder path').Trim().Trim('"') }
$item = Get-Item -LiteralPath $Path -Force
$extensions = if ($Mode -eq 'M') { '.jar' } else { '.jar', '.exe', '.dll' }
$files = if ($item.PSIsContainer) { Get-ChildItem -LiteralPath $item.FullName -File | Where-Object { $_.Extension -in $extensions } | Sort-Object Name }
elseif ($item.Extension -in $extensions) { $item }
$files = @($files | Where-Object { $_ })
if (-not $files.Count) { Write-Host 'No supported files found at that path.'; return }

if (-not $DownloadsDirectory) {
    $folders = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue
    $configured = $folders.'{374DE290-123F-4565-9164-39C4925E467B}'
    $DownloadsDirectory = if ($configured) { [Environment]::ExpandEnvironmentVariables($configured) }
    else { Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads' }
}

$report = [Collections.Generic.List[string]]::new()
$report.Add('Rains File Mogger')
$report.Add("Scan date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
$report.Add("Path: $($item.FullName)")
$report.Add("Files checked: $($files.Count)")
$report.Add('Static findings describe what the scanner could read. They do not establish execution or use.')
$fileSections = [Collections.Generic.List[int]]::new()

for ($i = 0; $i -lt $files.Count; $i++) {
    $file = $files[$i]
    $heading = "[$($i + 1)/$($files.Count)] $($file.Name)"
    Write-Host "Checking $heading"
    $report.Add('')
    $fileSections.Add($report.Count)
    $report.Add($heading)
    $report.Add("Path: $($file.FullName)")
    $report.Add('Security indicators')
    try {
        $report.Add("File SHA-256: $((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)")
        $indicatorLines = @(Find-SecurityIndicators $file.FullName 6>&1 3>&1 | ForEach-Object { $_.ToString() })
        if ($indicatorLines.Count) { $report.AddRange([string[]]$indicatorLines) }
        else { $report.Add('No matching indicators found.') }
    } catch { $report.Add("Security inspection incomplete: $($_.Exception.Message)") }

    $report.Add('')
    $report.Add('File inspection')
    $options = @{ InspectionReportLines = $true; Offline = $true; NoBamPrompt = $true; NoPrefetchPrompt = $true }
    if ($file.Extension -ieq '.jar') { $options.InspectJar = $file.FullName }
    else { $options.InspectNativeFile = $file.FullName }
    try {
        $details = @(& $engine @options 3>&1 6>$null | ForEach-Object { $_.ToString() })
        if ($details.Count) { $report.AddRange([string[]]$details) }
        else { $report.Add('The inspection returned no details.') }
    } catch { $report.Add("File inspection incomplete: $($_.Exception.Message)") }
}

$newline = [Environment]::NewLine
$encoding = [Text.UTF8Encoding]::new($false)
$bytes = $encoding.GetBytes(($report -join $newline) + $newline)
$sha = [Security.Cryptography.SHA256]::Create()
try { $hash = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '') }
finally { $sha.Dispose() }

$html = [Collections.Generic.List[string]]::new()
$html.Add(@'
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Rains File Mogger</title>
<style>
:root { color-scheme: light dark; }
body { font: 1rem/1.5 system-ui, sans-serif; max-width: 66rem; margin: 2rem auto; padding: 0 1rem; }
pre, code { overflow-wrap: anywhere; }
pre { white-space: pre-wrap; }
details { border-top: 1px solid GrayText; padding: .75rem 0; }
summary { cursor: pointer; overflow-wrap: anywhere; }
</style>
<main>
<h1>Rains File Mogger</h1>
'@)
$overview = $report.GetRange(1, $fileSections[0] - 2) -join $newline
$html.Add('<pre>' + [Net.WebUtility]::HtmlEncode($overview) + '</pre>')
for ($i = 0; $i -lt $fileSections.Count; $i++) {
    $start = $fileSections[$i]
    $end = if ($i + 1 -lt $fileSections.Count) { $fileSections[$i + 1] - 1 } else { $report.Count }
    $heading = [Net.WebUtility]::HtmlEncode($report[$start])
    $details = [Net.WebUtility]::HtmlEncode(($report.GetRange($start + 1, $end - $start - 1) -join $newline))
    $html.Add("<details><summary>$heading</summary><pre>$details</pre></details>")
}
$html.Add("<footer><p>Log SHA-256 <code>$hash</code></p></footer></main></html>")
$htmlBytes = $encoding.GetBytes(($html -join $newline) + $newline)

[void][IO.Directory]::CreateDirectory($DownloadsDirectory)
$stem = 'Rains File Mogger - ' + $hash.Substring(59, 5)
for ($copy = 1; ; $copy++) {
    $name = if ($copy -eq 1) { "$stem.log" } else { "$stem ($copy).log" }
    $reportPath = Join-Path $DownloadsDirectory $name
    $htmlPath = [IO.Path]::ChangeExtension($reportPath, '.html')
    if ([IO.File]::Exists($htmlPath)) { continue }
    try {
        $stream = [IO.File]::Open($reportPath, 'CreateNew', 'Write', 'None')
    } catch [IO.IOException] {
        if (-not [IO.File]::Exists($reportPath)) { throw }
        continue
    }
    try {
        $htmlStream = [IO.File]::Open($htmlPath, 'CreateNew', 'Write', 'None')
        break
    } catch {
        $stream.Dispose()
        [IO.File]::Delete($reportPath)
        if ($_.Exception -is [IO.IOException] -and [IO.File]::Exists($htmlPath)) { continue }
        throw
    }
}
try {
    $stream.Write($bytes, 0, $bytes.Length)
    $htmlStream.Write($htmlBytes, 0, $htmlBytes.Length)
} finally {
    $stream.Dispose()
    $htmlStream.Dispose()
}

Write-Host "Saved log to $reportPath"
Write-Host "Saved HTML to $htmlPath"
Write-Host "SHA-256: $hash"

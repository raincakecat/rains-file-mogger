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
$groups = [ordered]@{
    'Flagged' = [Collections.Generic.List[object]]::new()
    'Inspection incomplete' = [Collections.Generic.List[object]]::new()
    'No flags found' = [Collections.Generic.List[object]]::new()
}

for ($i = 0; $i -lt $files.Count; $i++) {
    $file = $files[$i]
    Write-Host "Checking [$($i + 1)/$($files.Count)] $($file.Name)"
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add("Path: $($file.FullName)")
    $lines.Add('Security indicators')
    $flagged = $false
    $incomplete = $false
    $securityReasons = @()
    $inspectionReasons = @()
    try {
        $lines.Add("File SHA-256: $((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)")
        $indicators = @(Find-SecurityIndicators $file.FullName 6>&1 3>&1)
        foreach ($indicator in $indicators) {
            $lines.Add($indicator.ToString())
            if ($indicator -is [System.Management.Automation.WarningRecord]) { $incomplete = $true }
            else {
                $flagged = $true
                if ($indicator.ToString() -match '^\s*Review: (?<reason>[^|]+) \| ') {
                    $securityReasons += $Matches.reason.Trim()
                }
            }
        }
        if (-not $indicators.Count) { $lines.Add('No matching indicators found.') }
    } catch {
        $incomplete = $true
        $lines.Add("Security inspection incomplete: $($_.Exception.Message)")
    }

    $lines.Add('')
    $lines.Add('File inspection')
    $options = @{ InspectionReportLines = $true; Offline = $true; NoBamPrompt = $true; NoPrefetchPrompt = $true }
    if ($file.Extension -ieq '.jar') { $options.InspectJar = $file.FullName }
    else { $options.InspectNativeFile = $file.FullName }
    try {
        $result = & $engine @options 3>&1 6>$null
        $inspection = $null
        foreach ($entry in $result) {
            if ($entry -is [System.Management.Automation.WarningRecord]) {
                $incomplete = $true
                $lines.Add($entry.ToString())
            } elseif ($entry.PSObject.Properties['Flagged']) {
                $inspection = $entry
            }
        }
        if (-not $inspection) { throw 'The inspection returned no details.' }
        $lines.AddRange([string[]]$inspection.Lines)
        $flagged = $flagged -or $inspection.Flagged
        $incomplete = $incomplete -or $inspection.Incomplete
        $inspectionReasons = $inspection.Reasons
    } catch {
        $incomplete = $true
        $lines.Add("File inspection incomplete: $($_.Exception.Message)")
    }
    $group = if ($flagged) { 'Flagged' } elseif ($incomplete) { 'Inspection incomplete' } else { 'No flags found' }
    $heading = $file.Name
    if ($flagged) {
        $reasons = @($inspectionReasons + $securityReasons | Where-Object { $_ } | Select-Object -Unique)
        $shortReason = if ($reasons.Count) { ($reasons | Select-Object -First 2) -join '; ' } else { 'Indicator found' }
        if ($reasons.Count -gt 2) { $shortReason += " (+$($reasons.Count - 2) more)" }
        $heading += " - $shortReason"
        if ($incomplete) { $heading += ' (inspection incomplete)' }
    }
    $groups[$group].Add([pscustomobject]@{ Heading = $heading; Lines = $lines })
}

$overview = $report.GetRange(1, $report.Count - 1) -join [Environment]::NewLine
foreach ($group in $groups.GetEnumerator()) {
    $report.Add('')
    $report.Add("$($group.Key) ($($group.Value.Count))")
    foreach ($file in $group.Value) {
        $report.Add('')
        $report.Add($file.Heading)
        $report.AddRange($file.Lines)
    }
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
$html.Add('<pre>' + [Net.WebUtility]::HtmlEncode($overview) + '</pre>')
foreach ($group in $groups.GetEnumerator()) {
    $html.Add("<section><h2>$($group.Key) ($($group.Value.Count))</h2>")
    foreach ($file in $group.Value) {
        $heading = [Net.WebUtility]::HtmlEncode($file.Heading)
        $details = [Net.WebUtility]::HtmlEncode(($file.Lines -join $newline))
        $open = if ($group.Key -eq 'Flagged') { ' open' } else { '' }
        $html.Add("<details$open><summary>$heading</summary><pre>$details</pre></details>")
    }
    $html.Add('</section>')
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

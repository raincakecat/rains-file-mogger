[CmdletBinding()]
param([string]$Path,[ValidateSet('M','F')][string]$Mode)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'SecurityIndicators.ps1')
$engine = Join-Path $PSScriptRoot 'RainCheck.ps1'
if (-not (Test-Path -LiteralPath $engine)) { throw 'RainCheck.ps1 must be beside this script.' }
if (-not $Mode) { $Mode = (Read-Host 'Mod or file? [M/F, default M]').Trim(); if (-not $Mode) { $Mode = 'M' } }
if ($Mode -notin @('M','F')) { throw 'Choose M or F.' }
if (-not $Path) { $Path = (Read-Host 'File or folder path').Trim().Trim('"') }
$item = Get-Item -LiteralPath $Path -Force
if ($item.PSIsContainer) {
    if ($Mode -eq 'M') { $files = @(Get-ChildItem -LiteralPath $item.FullName -File -Filter '*.jar') }
    else { $files = @(Get-ChildItem -LiteralPath $item.FullName -File | Where-Object { $_.Extension -in '.exe','.dll','.jar' }) }
} else { $files = @($item) }
if (-not $files.Count) { Write-Host 'No supported files found in that folder.'; return }
$downloads = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
$reportRoot = Join-Path $downloads ('File Mogger ' + (Get-Date -Format 'yyyy-MM-dd HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $reportRoot | Out-Null
Write-Host "Reports: $reportRoot"
Write-Host 'Static review only. Findings are indicators, not proof a file is malicious or was used.'
$index = 0
foreach ($file in $files) {
    $index++
    $reportDir = Join-Path $reportRoot ('{0:D4}' -f $index)
    New-Item -ItemType Directory -Path $reportDir | Out-Null
    Write-Host "`nChecking $($file.FullName)"
    $indicatorLines = @(Find-SecurityIndicators $file.FullName 6>&1 3>&1 | ForEach-Object { $_.ToString() })
    $lines = @('Security indicators',('File: ' + $file.FullName),('SHA-256: ' + (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash),'These indicators require review; they do not establish malware or execution.','') + $indicatorLines
    if (-not $indicatorLines.Count) { $lines += 'No matching indicators found; this does not establish that the file is safe.' }
    $lines | Set-Content -LiteralPath (Join-Path $reportDir 'Security indicators.log') -Encoding UTF8
    $indicatorLines | ForEach-Object { Write-Host $_ }
    try {
        if ($file.Extension -ieq '.jar') { & $engine -InspectJar $file.FullName -Offline -NoBamPrompt -NoPrefetchPrompt -DownloadsDirectory $reportDir }
        elseif ($Mode -eq 'F' -and $file.Extension -in '.exe','.dll') { & $engine -InspectNativeFile $file.FullName -Offline -NoBamPrompt -NoPrefetchPrompt -DownloadsDirectory $reportDir }
        else { Write-Warning "Unsupported file: $($file.FullName)" }
    } catch { Write-Warning "Could not inspect $($file.FullName): $_" }
}


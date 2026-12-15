[CmdletBinding()]
param([string]$Path,[ValidateSet('M','F')][string]$Mode)
. (Join-Path $PSScriptRoot 'SecurityIndicators.ps1')
$engine = Join-Path $PSScriptRoot 'RainCheck.ps1'
if (-not (Test-Path -LiteralPath $engine)) { throw 'RainCheck.ps1 must be beside this script.' }
if (-not $Mode) { $Mode = (Read-Host 'Mod or file? [M/F, default M]').Trim(); if (-not $Mode) { $Mode = 'M' } }
if ($Mode -notin @('M','F')) { throw 'Choose M or F.' }
if (-not $Path) { $Path = (Read-Host 'File or folder path').Trim().Trim('"') }
$item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
if ($item.PSIsContainer) {
    if ($Mode -eq 'M') { $files = @(Get-ChildItem -LiteralPath $item.FullName -File -Filter '*.jar' -ErrorAction Stop) }
    else { $files = @(Get-ChildItem -LiteralPath $item.FullName -File -ErrorAction Stop | Where-Object { $_.Extension -in '.exe','.dll','.jar' }) }
} else { $files = @($item) }
if (-not $files.Count) { Write-Host 'No supported files found in that folder.'; return }
Write-Host 'Static review only. Findings are indicators, not proof a file is malicious or was used.'
foreach ($file in $files) {
    Write-Host "`nChecking $($file.FullName)"
    Find-SecurityIndicators $file.FullName
    try {
        if ($file.Extension -ieq '.jar') { & $engine -InspectJar $file.FullName -Offline -NoBamPrompt -NoPrefetchPrompt }
        elseif ($Mode -eq 'F' -and $file.Extension -in '.exe','.dll') { & $engine -InspectNativeFile $file.FullName -Offline -NoBamPrompt -NoPrefetchPrompt }
        else { Write-Warning "Unsupported file: $($file.FullName)" }
    } catch { Write-Warning "Could not inspect $($file.FullName): $_" }
}





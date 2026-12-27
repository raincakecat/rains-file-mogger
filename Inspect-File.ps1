[CmdletBinding()]
param(
    [string]$Path,
    [ValidateSet('M','F')][string]$Mode,
    [string]$DownloadsDirectory,
    [switch]$NoDecompile,
    [ValidateRange(1,500)][int]$FileLimit = 200
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'SecurityIndicators.ps1')
$engine = Join-Path $PSScriptRoot 'RainCheck.ps1'
if (-not (Test-Path -LiteralPath $engine)) { throw 'RainCheck.ps1 must be beside this script.' }

if (-not $Path) { $Path = (Read-Host 'File or folder path').Trim().Trim('"') }
$item = Get-Item -LiteralPath $Path -Force
if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Select a file or folder outside linked paths.' }

function Test-SupportedScanFile($File) {
    if ($File.PSIsContainer -or ($File.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    $name = $File.Name
    $extension = $File.Extension
    if ($name -match '\.(?:jar|zip)(?:\.disabled)?$' -or $extension -in '.jar', '.zip', '.exe', '.dll', '.disabled') { return $true }
    return Test-ZipArchiveFile $File.FullName
}

function Get-ScanFiles($Root, [int]$Limit) {
    $files = [Collections.Generic.List[object]]::new()
    if (-not $Root.PSIsContainer) {
        if (Test-SupportedScanFile $Root) { $files.Add($Root) }
        return @($files)
    }
    $pending = [Collections.Generic.Queue[string]]::new()
    $pending.Enqueue($Root.FullName)
    while ($pending.Count -and $files.Count -lt $Limit) {
        $directory = $pending.Dequeue()
        $children = @(Get-ChildItem -LiteralPath $directory -Force -ErrorAction SilentlyContinue)
        foreach ($child in $children) {
            if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($child.PSIsContainer) { $pending.Enqueue($child.FullName); continue }
            if ((Test-SupportedScanFile $child) -and $files.Count -lt $Limit) { $files.Add($child) }
        }
    }
    return @($files | Sort-Object FullName)
}

function Find-JavaExecutable {
    $command = Get-Command java.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    $candidates = [Collections.Generic.List[string]]::new()
    if ($env:JAVA_HOME) { $candidates.Add((Join-Path $env:JAVA_HOME 'bin\java.exe')) }
    foreach ($root in @(${env:ProgramFiles}, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
        if (-not $root) { continue }
        foreach ($folder in @('Eclipse Adoptium', 'Java', 'Microsoft', 'Amazon Corretto', 'Zulu')) {
            $base = Join-Path $root $folder
            if (-not (Test-Path -LiteralPath $base)) { continue }
            Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $candidates.Add((Join-Path $_.FullName 'bin\java.exe'))
            }
        }
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { return $candidate }
    }
    return $null
}

function Get-DecompiledSource([string]$ArchivePath, [string[]]$ClassNames, $RecoveredClasses) {
    $notes = [Collections.Generic.List[string]]::new()
    $javaPath = Find-JavaExecutable
    if (-not $javaPath) {
        $notes.Add('Source review unavailable. Java 17 or later is required.')
        return @($notes)
    }
    $wanted = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($name in @($ClassNames | Where-Object { $_ })) { [void]$wanted.Add($name) }
    foreach ($recovered in @($RecoveredClasses | Where-Object { $_ -and $_.Path })) { [void]$wanted.Add([string]$recovered.Path) }
    if (-not $wanted.Count) { return @() }

    $scratch = Join-Path ([IO.Path]::GetTempPath()) ('FileMoggerSource-' + [guid]::NewGuid().ToString('N'))
    $tool = Join-Path $scratch 'vineflower.jar'
    $inputZip = Join-Path $scratch 'classes.jar'
    $outputZip = Join-Path $scratch 'source.zip'
    try {
        [void][IO.Directory]::CreateDirectory($scratch)
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 20 -Uri 'https://github.com/Vineflower/vineflower/releases/download/1.12.0/vineflower-1.12.0.jar' -OutFile $tool
        $hasher = [Security.Cryptography.SHA256]::Create()
        $toolBytes = [IO.File]::OpenRead($tool)
        try { $toolHash = [BitConverter]::ToString($hasher.ComputeHash($toolBytes)).Replace('-', '') }
        finally { $toolBytes.Dispose(); $hasher.Dispose() }
        if ($toolHash -ine '1dfcfe974395734fa467ce620661c7623d05ba83670de0529b1fbd63ff548b9d') { throw 'Vineflower digest mismatch.' }

        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $targetStream = [IO.File]::Create($inputZip)
        $classZip = [IO.Compression.ZipArchive]::new($targetStream, 'Create')
        $packed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        try {
            if ($ArchivePath -and (Test-ZipArchiveFile $ArchivePath)) {
                $source = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
                try {
                    foreach ($entry in $source.Entries) {
                        if ($packed.Count -ge 24) { break }
                        if (-not $wanted.Contains($entry.FullName) -or $entry.Length -gt 512KB -or -not $packed.Add($entry.FullName)) { continue }
                        $from = $entry.Open()
                        $to = $classZip.CreateEntry($entry.FullName).Open()
                        try { $from.CopyTo($to) } finally { $to.Dispose(); $from.Dispose() }
                    }
                } finally { $source.Dispose() }
            }
            foreach ($recovered in @($RecoveredClasses | Where-Object { $_ -and $_.Path -and $_.Bytes })) {
                if ($packed.Count -ge 24) { break }
                if (-not $packed.Add([string]$recovered.Path)) { continue }
                $to = $classZip.CreateEntry([string]$recovered.Path).Open()
                try { $to.Write([byte[]]$recovered.Bytes, 0, $recovered.Bytes.Length) } finally { $to.Dispose() }
            }
        } finally { $classZip.Dispose() }
        if (-not $packed.Count) {
            $notes.Add('No flagged classes were available for source review.')
            return @($notes)
        }

        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $javaPath
        $start.Arguments = '-Xmx384m -jar "{0}" --file --log-level=ERROR "{1}" "{2}"' -f $tool, $inputZip, $outputZip
        $start.WorkingDirectory = $scratch
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        foreach ($variable in 'JAVA_TOOL_OPTIONS', '_JAVA_OPTIONS', 'JDK_JAVA_OPTIONS', 'CLASSPATH') { $start.EnvironmentVariables.Remove($variable) }
        $process = [Diagnostics.Process]::Start($start)
        try {
            if (-not $process.WaitForExit(45000)) { $process.Kill(); $process.WaitForExit(); throw 'Decompiler timed out.' }
            if ($process.ExitCode -ne 0 -or -not [IO.File]::Exists($outputZip)) { throw 'Decompiler could not create source output.' }
        } finally { $process.Dispose() }

        $sourceFile = [IO.File]::OpenRead($outputZip)
        try {
            $sources = [IO.Compression.ZipArchive]::new($sourceFile, 'Read', $true)
            try {
                $javaFiles = @($sources.Entries | Where-Object { $_.FullName -like '*.java' })
                if (-not $javaFiles.Count) { throw 'Decompiler returned no Java files.' }
                foreach ($entry in ($javaFiles | Select-Object -First 24)) {
                    if ($entry.Length -gt 256KB) { continue }
                    $reader = [IO.StreamReader]::new($entry.Open())
                    try {
                        $text = $reader.ReadToEnd()
                        if ($text.Length -gt 12000) { $text = $text.Substring(0, 12000) + [Environment]::NewLine + '... source truncated ...' }
                        $notes.Add($entry.FullName)
                        $notes.Add($text.TrimEnd())
                        $notes.Add('')
                    } finally { $reader.Dispose() }
                }
            } finally { $sources.Dispose() }
        } finally { $sourceFile.Dispose() }
    } catch {
        $notes.Add("Java source review could not complete. Bytecode evidence is still in the report. $($_.Exception.Message)")
    } finally {
        foreach ($temporary in $tool, $inputZip, $outputZip) {
            if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
        }
        if ([IO.Directory]::Exists($scratch)) {
            Get-ChildItem -LiteralPath $scratch -Force -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            if (-not @(Get-ChildItem -LiteralPath $scratch -Force -ErrorAction SilentlyContinue).Count) {
                [IO.Directory]::Delete($scratch)
            }
        }
    }
    return @($notes)
}

function Get-FindingSections([string[]]$InspectionLines, [string[]]$SecurityLines, [string[]]$SourceLines, [string]$FileName) {
    $cheat = [Collections.Generic.List[string]]::new()
    $malware = [Collections.Generic.List[string]]::new()
    $bypass = [Collections.Generic.List[string]]::new()
    $other = [Collections.Generic.List[string]]::new()
    foreach ($line in @($SecurityLines | Where-Object { $_ })) { $malware.Add($line) }
    foreach ($line in @($InspectionLines | Where-Object { $_ })) {
        if ($line -match 'encrypted class loader|recovered encrypted classes|Class file is not readable Java bytecode|Encrypted class recovery incomplete|unexpected extension|Duplicate archive entries|\.disabled') {
            $bypass.Add($line)
        } elseif ($line -match '^(?:Rain Check|Scanner SHA-256|File SHA-256|Path:|Modrinth:|Megabase:|Archive checked|Archive inspection|No matching indicators|Read issues|Static file|Native file|Status:)') {
            $other.Add($line)
        } elseif ($line -match 'Webhook|Credential|Persistence|Process execution|Possible Minecraft input|CreateRemoteThread|VirtualAlloc') {
            $malware.Add($line)
        } else {
            $cheat.Add($line)
        }
    }
    if ($FileName -match '\.disabled$') { $bypass.Add("Disabled copy | $FileName") }
    if ($FileName -notmatch '\.(?:jar|zip|exe|dll)(?:\.disabled)?$' -and $FileName -notmatch '\.disabled$') {
        $bypass.Add("Unexpected archive extension | $FileName")
    }
    return [pscustomobject]@{
        Cheat = @($cheat)
        Malware = @($malware)
        Bypass = @($bypass)
        Other = @($other)
        Source = @($SourceLines | Where-Object { $_ -ne $null })
    }
}

$files = @(Get-ScanFiles $item $FileLimit)
if (-not $files.Count) { Write-Host 'No supported files found at that path.'; return }
if ($item.PSIsContainer -and $files.Count -ge $FileLimit) {
    Write-Warning "Folder scan stopped at the $FileLimit file limit."
}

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
$report.Add('This report describes what the scanner could read from the selected files.')
$report.Add('A match identifies contents. It does not by itself prove when the file ran.')
$groups = [ordered]@{
    'Flagged' = [Collections.Generic.List[object]]::new()
    'Inspection incomplete' = [Collections.Generic.List[object]]::new()
    'No flags found' = [Collections.Generic.List[object]]::new()
}

for ($i = 0; $i -lt $files.Count; $i++) {
    $file = $files[$i]
    Write-Host "Checking [$($i + 1)/$($files.Count)] $($file.Name)"
    $lines = [Collections.Generic.List[string]]::new()
    $flagged = $false
    $incomplete = $false
    $securityReasons = @()
    $inspectionReasons = @()
    $securityLines = [Collections.Generic.List[string]]::new()
    $inspectionLines = @()
    $sourceLines = @()
    $recovered = @()
    $decompileClasses = @()
    try {
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        $lines.Add("Path: $($file.FullName)")
        $lines.Add("File SHA-256: $hash")
        $indicators = @(Find-SecurityIndicators $file.FullName 6>&1 3>&1)
        foreach ($indicator in $indicators) {
            if ($indicator -is [System.Management.Automation.WarningRecord]) {
                $incomplete = $true
                $securityLines.Add($indicator.ToString())
            } else {
                $flagged = $true
                $securityLines.Add($indicator.ToString())
                if ($indicator.ToString() -match '^\s*Review: (?<reason>[^|]+) \| ') {
                    $securityReasons += $Matches.reason.Trim()
                }
            }
        }
    } catch {
        $incomplete = $true
        $securityLines.Add("Security inspection incomplete: $($_.Exception.Message)")
    }

    $archiveLike = $file.Name -match '\.(?:jar|zip)(?:\.disabled)?$' -or $file.Extension -in '.jar', '.zip', '.disabled' -or (Test-ZipArchiveFile $file.FullName)
    $options = @{
        InspectionReportLines = $true
        Offline = $true
        NoDecompile = $true
        NoBamPrompt = $true
        NoPrefetchPrompt = $true
        NoAdminPrompt = $true
        NoModrinth = $true
    }
    if ($archiveLike -and $file.Extension -notin '.exe', '.dll') { $options.InspectJar = $file.FullName }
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
        $inspectionLines = @($inspection.Lines)
        $flagged = $flagged -or $inspection.Flagged
        $incomplete = $incomplete -or $inspection.Incomplete
        $inspectionReasons = @($inspection.Reasons)
        $recovered = @($inspection.RecoveredClasses)
        $decompileClasses = @($inspection.DecompileClasses)
        if ($recovered.Count) {
            $recoveredIndicators = @(Find-RecoveredSecurityIndicators $recovered 6>&1 3>&1)
            foreach ($indicator in $recoveredIndicators) {
                if ($indicator -is [System.Management.Automation.WarningRecord]) {
                    $incomplete = $true
                    $securityLines.Add($indicator.ToString())
                } else {
                    $flagged = $true
                    $securityLines.Add($indicator.ToString())
                    if ($indicator.ToString() -match '^\s*Review: (?<reason>[^|]+) \| ') {
                        $securityReasons += $Matches.reason.Trim()
                    }
                }
            }
        }
        if (-not $NoDecompile -and $archiveLike -and ($flagged -or $recovered.Count -or $decompileClasses.Count)) {
            $sourceLines = @(Get-DecompiledSource $file.FullName $decompileClasses $recovered)
            if ($sourceLines -match 'could not complete|unavailable|No flagged classes') { $incomplete = $true }
        }
    } catch {
        $incomplete = $true
        $inspectionLines = @("File inspection incomplete: $($_.Exception.Message)")
    }

    $sections = Get-FindingSections $inspectionLines @($securityLines) $sourceLines $file.Name
    $lines.Add('')
    $lines.Add('Cheat evidence')
    if ($sections.Cheat.Count) { $lines.AddRange([string[]]$sections.Cheat) } else { $lines.Add('No cheat indicators in the checks that completed.') }
    $lines.Add('')
    $lines.Add('Malware or stealer leads')
    if ($sections.Malware.Count) { $lines.AddRange([string[]]$sections.Malware) } else { $lines.Add('No malware or stealer leads in the checks that completed.') }
    $lines.Add('')
    $lines.Add('Bypass leads')
    if ($sections.Bypass.Count) { $lines.AddRange([string[]]$sections.Bypass) } else { $lines.Add('No bypass leads in the checks that completed.') }
    $lines.Add('')
    $lines.Add('Decompiled source')
    if ($sections.Source.Count) { $lines.AddRange([string[]]$sections.Source) }
    elseif ($NoDecompile) { $lines.Add('Source review skipped.') }
    else { $lines.Add('No decompiled source for this file.') }
    $lines.Add('')
    $lines.Add('Inspection notes')
    if ($sections.Other.Count) { $lines.AddRange([string[]]$sections.Other) }

    if ($sections.Bypass.Count -and $sections.Bypass -notmatch '^No bypass') { $flagged = $true }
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
h3 { margin: 1rem 0 .35rem; font-size: 1rem; }
</style>
<main>
<h1>Rains File Mogger</h1>
'@)
$html.Add('<pre>' + [Net.WebUtility]::HtmlEncode($overview) + '</pre>')
foreach ($group in $groups.GetEnumerator()) {
    $html.Add("<section><h2>$($group.Key) ($($group.Value.Count))</h2>")
    foreach ($file in $group.Value) {
        $heading = [Net.WebUtility]::HtmlEncode($file.Heading)
        $open = if ($group.Key -eq 'Flagged') { ' open' } else { '' }
        $html.Add("<details$open><summary>$heading</summary>")
        $current = $null
        $bucket = [Collections.Generic.List[string]]::new()
        foreach ($line in $file.Lines) {
            if ($line -in 'Cheat evidence', 'Malware or stealer leads', 'Bypass leads', 'Decompiled source', 'Inspection notes') {
                if ($bucket.Count) {
                    if ($current) {
                        $html.Add("<h3>$([Net.WebUtility]::HtmlEncode($current))</h3><pre>$([Net.WebUtility]::HtmlEncode(($bucket -join $newline)))</pre>")
                    } else {
                        $html.Add('<pre>' + [Net.WebUtility]::HtmlEncode(($bucket -join $newline)) + '</pre>')
                    }
                    $bucket.Clear()
                }
                $current = $line
            } else {
                $bucket.Add($line)
            }
        }
        if ($current) {
            $html.Add("<h3>$([Net.WebUtility]::HtmlEncode($current))</h3><pre>$([Net.WebUtility]::HtmlEncode(($bucket -join $newline)))</pre>")
        } elseif ($bucket.Count) {
            $html.Add('<pre>' + [Net.WebUtility]::HtmlEncode(($bucket -join $newline)) + '</pre>')
        }
        $html.Add('</details>')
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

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

$interactive = $false
try { $interactive = -not [Console]::IsOutputRedirected } catch { $interactive = $false }

function Get-FileMoggerConsoleWidth {
    if ($interactive) {
        try { return [Math]::Max(40, [Console]::WindowWidth - 1) } catch { return 79 }
    }
    return 79
}
function Write-FileMoggerHost([string]$Text, [string]$Color = 'Gray') {
    if ($interactive) { Write-Host $Text -ForegroundColor $Color }
    else { Write-Host $Text }
}
function Write-FileMoggerRule([string]$Style = 'single') {
    $width = [Math]::Min(60, (Get-FileMoggerConsoleWidth))
    $char = if ($Style -eq 'double') { '=' } else { '-' }
    Write-FileMoggerHost ($char * [Math]::Max(24, $width)) 'DarkCyan'
}
function Show-FileMoggerBanner {
    Write-Host ''
    Write-FileMoggerRule double
    Write-FileMoggerHost 'RAINS FILE MOGGER' 'Cyan'
    Write-FileMoggerHost 'File inspection' 'White'
    Write-FileMoggerRule double
    Write-Host ''
}
function Write-FileMoggerProgress([int]$Index, [int]$Count, [string]$Name) {
    $percent = if ($Count -gt 0) { [int][Math]::Floor(100 * $Index / $Count) } else { 0 }
    $barLength = 16
    $filled = [int][Math]::Floor($percent * $barLength / 100)
    $bar = '[' + ('#' * $filled) + ('-' * ($barLength - $filled)) + ']'
    Write-FileMoggerHost ("  $bar Checking [$Index/$Count] $Name") 'Gray'
}

Show-FileMoggerBanner
if (-not $Path) { $Path = (Read-Host 'File or folder path').Trim().Trim('"') }
$item = Get-Item -LiteralPath $Path -Force
if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Select a file or folder outside linked paths.' }

function Get-PackedArchiveKind([string]$Path) {
    try {
        $probe = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite, Delete')
        try {
            $header = New-Object byte[] 6
            $read = $probe.Read($header, 0, 6)
            if ($read -ge 4 -and $header[0] -eq 0x50 -and $header[1] -eq 0x4B) { return 'zip' }
            if ($read -ge 4 -and $header[0] -eq 0x52 -and $header[1] -eq 0x61 -and $header[2] -eq 0x72 -and $header[3] -eq 0x21) { return 'rar' }
            if ($read -ge 6 -and $header[0] -eq 0x37 -and $header[1] -eq 0x7A -and $header[2] -eq 0xBC -and $header[3] -eq 0xAF -and $header[4] -eq 0x27 -and $header[5] -eq 0x1C) { return '7z' }
        } finally { $probe.Dispose() }
    } catch {}
    return $null
}

function Find-SevenZipTool {
    foreach ($candidate in @((Join-Path ${env:ProgramFiles} '7-Zip\7z.exe'), (Join-Path ${env:ProgramFiles(x86)} '7-Zip\7z.exe'))) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $candidate }
    }
    $command = Get-Command 7z.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    return $null
}

function Test-ConfigOrScriptFile($File) {
    if ($File.PSIsContainer -or ($File.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    return $File.Extension -in '.json', '.toml', '.cfg', '.conf', '.properties', '.yml', '.yaml', '.txt', '.ini', '.js', '.lua', '.ahk', '.py'
}

function Test-SupportedScanFile($File) {
    if ($File.PSIsContainer -or ($File.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    $name = $File.Name
    $extension = $File.Extension
    if ($name -match '\.(?:jar|zip|rar|7z)(?:\.disabled)?$' -or $extension -in '.jar', '.zip', '.rar', '.7z', '.exe', '.dll', '.disabled') { return $true }
    if (Test-ConfigOrScriptFile $File) { return $true }
    $kind = Get-PackedArchiveKind $File.FullName
    return $kind -in 'zip', 'rar', '7z'
}

function Get-ScanFiles($Root, [int]$Limit) {
    $files = [Collections.Generic.List[object]]::new()
    $skipped = 0
    if (-not $Root.PSIsContainer) {
        if (Test-SupportedScanFile $Root) { $files.Add($Root) }
        if (Test-Path -LiteralPath $Root.DirectoryName) {
            foreach ($sibling in @(Get-ChildItem -LiteralPath $Root.DirectoryName -File -Force -ErrorAction SilentlyContinue)) {
                if ($sibling.FullName -eq $Root.FullName) { continue }
                if ($sibling.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if (-not (Test-ConfigOrScriptFile $sibling)) { continue }
                if ($files.Count -lt $Limit) { $files.Add($sibling) } else { $skipped++ }
            }
        }
        return [pscustomobject]@{ Files = @($files | Sort-Object FullName); Skipped = $skipped }
    }
    $pending = [Collections.Generic.Queue[string]]::new()
    $pending.Enqueue($Root.FullName)
    while ($pending.Count) {
        $directory = $pending.Dequeue()
        $children = @(Get-ChildItem -LiteralPath $directory -Force -ErrorAction SilentlyContinue)
        foreach ($child in $children) {
            if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($child.PSIsContainer) { $pending.Enqueue($child.FullName); continue }
            if (-not (Test-SupportedScanFile $child)) { continue }
            if ($files.Count -lt $Limit) { $files.Add($child) } else { $skipped++ }
        }
    }
    return [pscustomobject]@{ Files = @($files | Sort-Object FullName); Skipped = $skipped }
}

$packedArchiveRoots = [Collections.Generic.List[string]]::new()
function Expand-PackedClientArchive([string]$Path, [string]$Kind) {
    $tool = Find-SevenZipTool
    if (-not $tool) { return $null }
    $scratch = Join-Path ([IO.Path]::GetTempPath()) ('FileMogger-Pack-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($scratch)
    try {
        $output = & $tool x -y "-o$scratch" -- $Path 2>&1
        if ($LASTEXITCODE) { throw ($output | Out-String) }
        $extracted = @(Get-ChildItem -LiteralPath $scratch -Recurse -File -Force -ErrorAction SilentlyContinue)
        if ($extracted.Count -gt 4000 -or (@($extracted | Measure-Object Length -Sum).Sum -gt 512MB)) {
            throw 'Packed archive extraction exceeded the size or file limit.'
        }
        $packedArchiveRoots.Add($scratch)
        return $scratch
    } catch {
        if (Test-Path -LiteralPath $scratch) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
        return $null
    }
}

function Get-ConfigReviewLines([IO.FileInfo]$File) {
    $lines = [Collections.Generic.List[string]]::new()
    $flagged = $false
    $incomplete = $false
    if ($File.Length -gt 1MB) {
        $lines.Add('Config or script inspection skipped above 1 MiB.')
        return [pscustomobject]@{ Lines = @($lines); Flagged = $false; Incomplete = $true; Reasons = @() }
    }
    try {
        $text = [IO.File]::ReadAllText($File.FullName)
    } catch {
        $lines.Add("Config or script could not be read: $($_.Exception.Message)")
        return [pscustomobject]@{ Lines = @($lines); Flagged = $false; Incomplete = $true; Reasons = @() }
    }
    $labels = [regex]::Matches($text, '(?i)\b(KillAura|TriggerBot|AimAssist|AimBot|SilentAim|AutoTotem|CrystalAura|AutoCrystal|AnchorAura|AutoMace|MaceAura|BreachSwap|StunSlam|AutoClicker|Scaffold|Reach|Hitboxes|Velocity|Criticals|ShieldBreaker|WTap|AutoGapple|NoFall|NoSlow|Flight|Freecam|Blink|Xray|PlayerESP|StorageESP|Nametags|FastBreak|PacketMine|Nuker|ChestStealer|AutoArmor|Surround|Burrow|Jesus|Spider|PacketFly|BedAura|SelfDestruct|FakeLag|Backtrack|FastPlace|AutoWeapon|ElytraSwap|AutoFish|FastUse|Wallhack|ItemESP)\b') |
        ForEach-Object { $_.Value } | Select-Object -Unique
    foreach ($label in $labels) {
        $flagged = $true
        $lines.Add("Nearby config or script label | $label | $($File.FullName)")
    }
    if (-not $lines.Count) { $lines.Add('No cheat labels in this config or script.') }
    return [pscustomobject]@{ Lines = @($lines); Flagged = $flagged; Incomplete = $incomplete; Reasons = @($labels) }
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
    if ($FileName -notmatch '\.(?:jar|zip|rar|7z|exe|dll|json|toml|cfg|conf|properties|yml|yaml|txt|ini|js|lua|ahk|py)(?:\.disabled)?$' -and $FileName -notmatch '\.disabled$') {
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

function Get-CheatName([string]$Reason) {
    switch -Regex ($Reason) {
        'StunSlam' { return 'StunSlam' }
        'BreachSwap' { return 'BreachSwap' }
        'ShieldBreaker' { return 'ShieldBreaker' }
        'AutoMace' { return 'AutoMace' }
        'AutoSpear' { return 'AutoSpear' }
        'Keyboard input cancel' { return 'Keybind cancel' }
        'Attack cancel hook' { return 'Attack cancel' }
        'Use cancel hook' { return 'Use cancel' }
        'Click cancel hook' { return 'AutoClicker' }
        'Packet send cancel' { return 'Packet interception' }
        'Reach mixin hook|reach attribute' { return 'Reach' }
        'Velocity mixin hook|velocity update' { return 'Velocity' }
        'Hitbox mixin hook|hitbox' { return 'Hitboxes' }
        'NoFall mixin hook|fall-distance|ground-only movement packet' { return 'NoFall' }
        'Freecam mixin hook|camera to a new client player' { return 'Freecam' }
        'Flight mixin hook' { return 'Flight' }
        'Speed mixin hook' { return 'Speed' }
        'Movement mixin hook' { return 'Movement input hook' }
        'Combat or movement mixin cancel' { return 'Combat mixin' }
        'hunger or food check' { return 'AutoEat' }
        'bow check and item use' { return 'AutoBow' }
        'sprint reset around an attack' { return 'WTap' }
        'obsidian check and block placement' { return 'Surround' }
        'golden apple check' { return 'AutoGapple' }
        'water check and movement' { return 'Jesus' }
        'climb check and movement' { return 'Spider' }
        'repeated block breaking' { return 'Nuker' }
        'Deleted run evidence' { return 'Deleted cheat runner' }
        'Live mapped client marker' { return 'Injected client' }
        'encrypted class loader|recovered encrypted classes|not readable Java bytecode' { return 'Encrypted or unreadable cheat loader' }
        'entity from a hit result|attack or use key changes with targeting' { return 'TriggerBot' }
        'target access before an attack|movement changes with targeting|Target access and attack references' { return 'KillAura' }
        'aim changes with target access' { return 'AimAssist' }
        'target-linked rotation packet send' { return 'SilentAim' }
        'crystal' { return 'CrystalAura' }
        'anchor and glowstone' { return 'AnchorAura' }
        'totem' { return 'AutoTotem' }
        'below-position and block-state' { return 'Scaffold' }
        'container slot read' { return 'ChestStealer' }
        'armor and item checks' { return 'AutoArmor' }
        'block-breaking cooldown|block-breaking progress' { return 'FastBreak' }
        'mining completion action' { return 'PacketMine' }
        'item-use speed multiplier|item-use sprint restriction' { return 'NoSlow' }
        'entity overlay|HUD code reads world entity' { return 'PlayerESP' }
        'scans and filters world blocks|cache populated' { return 'BlockESP' }
        'packet cancellation with a shared queue' { return 'Blink' }
        'gameplay packet type check|gameplay packet creation and send|write to a gameplay packet field' { return 'Packet interception' }
        'slot switching with combat' { return 'AutoWeapon' }
        'combat key release and direct attack' { return 'AutoClicker' }
        'elytra and chest-slot' { return 'ElytraSwap' }
        'item-use cooldown cleared' { return 'FastUse' }
        'fishing rod check' { return 'AutoFish' }
        'Related module labels \| (?<labels>[^|]+)' { return $Matches.labels.Trim() }
        'Cleartext combat module labels \(review\) \| (?<labels>[^|]+)' { return $Matches.labels.Trim() }
        'Related module labels' { return 'Module labels' }
        'Nearby config or script label \| (?<label>[^|]+)' { return $Matches.label.Trim() }
        default { return $null }
    }
}

function Get-FileVerdict([string[]]$Reasons, [string[]]$MalwareLines, [string[]]$CheatLines, [bool]$Incomplete) {
    $names = [Collections.Generic.List[string]]::new()
    $why = [Collections.Generic.List[string]]::new()
    foreach ($reason in @($Reasons | Where-Object { $_ })) {
        $name = Get-CheatName $reason
        if ($name -and $name -notin $names) { $names.Add($name) }
        if ($reason -notin $why) { $why.Add($reason) }
    }
    foreach ($line in @($CheatLines | Where-Object { $_ -and $_ -notmatch '^No cheat' -and $_ -notmatch 'inspection incomplete|inspection failed' })) {
        $name = Get-CheatName $line
        if ($name -and $name -notin $names) { $names.Add($name) }
    }
    $malwareHits = @($MalwareLines | Where-Object { $_ -and $_ -notmatch '^No malware or stealer leads' })
    $malwareFailures = @($malwareHits | Where-Object { $_ -match 'inspection failed|inspection incomplete' })
    $malwareLeads = @($malwareHits | Where-Object { $_ -notmatch 'inspection failed|inspection incomplete' })
    $cheatHits = @($CheatLines | Where-Object { $_ -and $_ -notmatch '^No cheat' -and $_ -notmatch 'inspection incomplete|inspection failed' })
    $malware = if ($malwareLeads.Count) { 'Yes' } elseif ($malwareFailures.Count -or $Incomplete) { 'Incomplete' } else { 'No' }
    $cheat = if ($names.Count -or $cheatHits.Count) { 'Yes' } elseif ($Incomplete) { 'Incomplete' } else { 'No' }
    $cheatName = if ($names.Count) { $names -join ', ' } elseif ($cheat -eq 'Yes') { 'Type undetermined' } else { 'None' }
    $whyText = if ($why.Count) { ($why | Select-Object -First 4) -join '; ' } elseif ($malwareLeads.Count) { $malwareLeads[0] } elseif ($malwareFailures.Count) { $malwareFailures[0] } else { 'The completed checks found no cheat or malware indicators.' }
    return @(
        'Verdict'
        "Malware: $malware"
        "Cheat: $cheat"
        "Cheat name: $cheatName"
        "Why: $whyText"
    )
}

$scan = Get-ScanFiles $item $FileLimit
$files = [Collections.Generic.List[object]]::new()
foreach ($file in @($scan.Files)) { $files.Add($file) }
$skippedFiles = [int]$scan.Skipped
foreach ($packed in @($files)) {
    $kind = Get-PackedArchiveKind $packed.FullName
    if ($kind -notin 'rar', '7z') { continue }
    $expanded = Expand-PackedClientArchive $packed.FullName $kind
    if (-not $expanded) { continue }
    foreach ($inner in @(Get-ChildItem -LiteralPath $expanded -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        if ($inner.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $innerArchive = $inner.Name -match '\.(?:jar|zip)(?:\.disabled)?$' -or (Get-PackedArchiveKind $inner.FullName) -eq 'zip'
        $innerNative = $inner.Extension -in '.exe', '.dll'
        if (-not $innerArchive -and -not $innerNative) { continue }
        if ($files.Count -ge $FileLimit) { $skippedFiles++; continue }
        $files.Add($inner)
    }
}
if (-not $files.Count) {
    foreach ($root in $packedArchiveRoots) {
        if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Write-FileMoggerHost 'No supported files found at that path.' 'Gray'
    return
}
if ($skippedFiles -gt 0) {
    Write-Warning "Folder scan stopped at the $FileLimit file limit. $skippedFiles additional supported files were not checked."
}
Write-FileMoggerHost ("  Path: $($item.FullName)") 'DarkGray'
Write-FileMoggerHost ("  Files: $($files.Count)") 'DarkGray'
Write-Host ''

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
if ($skippedFiles -gt 0) {
    $report.Add("Folder scan stopped at the $FileLimit file limit. $skippedFiles additional supported files were not checked.")
}
$report.Add('This report describes what the scanner could read from the selected files.')
$report.Add('A match identifies contents. It does not by itself prove when the file ran.')
$groups = [ordered]@{
    'Flagged' = [Collections.Generic.List[object]]::new()
    'Inspection incomplete' = [Collections.Generic.List[object]]::new()
    'No flags found' = [Collections.Generic.List[object]]::new()
}

for ($i = 0; $i -lt $files.Count; $i++) {
    $file = $files[$i]
    Write-FileMoggerProgress ($i + 1) $files.Count $file.Name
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

    $packedKind = Get-PackedArchiveKind $file.FullName
    $configLike = Test-ConfigOrScriptFile $file
    $archiveLike = $file.Name -match '\.(?:jar|zip|rar|7z)(?:\.disabled)?$' -or $file.Extension -in '.jar', '.zip', '.rar', '.7z', '.disabled' -or $packedKind -in 'zip', 'rar', '7z'
    $options = @{
        InspectionReportLines = $true
        NoDecompile = $true
        NoBamPrompt = $true
        NoPrefetchPrompt = $true
        NoAdminPrompt = $true
    }
    if ($configLike) {
        $configReview = Get-ConfigReviewLines $file
        $inspectionLines = @($configReview.Lines)
        $flagged = $flagged -or $configReview.Flagged
        $incomplete = $incomplete -or $configReview.Incomplete
        $inspectionReasons = @($configReview.Reasons)
    } elseif ($packedKind -in 'rar', '7z') {
        if (-not (Find-SevenZipTool)) {
            $incomplete = $true
            $inspectionLines = @("RAR or 7z inspection needs 7-Zip: $($file.FullName)")
        } else {
            $inspectionLines = @("Packed archive contents extracted for inner file checks | $packedKind | $($file.FullName)")
        }
    } else {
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
    }

    $sections = Get-FindingSections $inspectionLines @($securityLines) $sourceLines $file.Name
    $verdict = Get-FileVerdict @($inspectionReasons + $securityReasons) $sections.Malware $sections.Cheat $incomplete
    $lines.Add('')
    $lines.AddRange([string[]]$verdict)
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
        $named = @($reasons | ForEach-Object { Get-CheatName $_ } | Where-Object { $_ } | Select-Object -Unique)
        $shortReason = if ($named.Count) { ($named | Select-Object -First 3) -join ', ' } elseif ($reasons.Count) { ($reasons | Select-Object -First 2) -join '; ' } else { 'Indicator found' }
        if ($named.Count -gt 3) { $shortReason += " (+$($named.Count - 3) more)" }
        elseif (-not $named.Count -and $reasons.Count -gt 2) { $shortReason += " (+$($reasons.Count - 2) more)" }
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
<meta name="color-scheme" content="dark">
<title>Rains File Mogger</title>
<style>
:root { color-scheme: dark; --page:#121416; --panel:#1a1d20; --hover:#23282c; --edge:#2f373c; --strong-edge:#3d8ea3; --text:#ededed; --muted:#9aabaf; --accent:#3ec6d8; --mono: ui-monospace, Consolas, "Liberation Mono", monospace; }
* { box-sizing: border-box; }
body { margin: 0; background: var(--page); color: var(--text); font: 15px/1.55 system-ui, sans-serif; }
main { max-width: 72rem; margin: 0 auto; padding: 1.25rem clamp(1rem, 4vw, 2.5rem) 2rem; }
header { padding-bottom: .85rem; margin-bottom: 1rem; border-bottom: 1px solid var(--strong-edge); }
h1, h2, h3, p { margin: 0; }
h1 { font-size: 1.5rem; font-weight: 650; }
h2 { font-size: 1.0625rem; margin: 1.4rem 0 .55rem; }
h3 { margin: .9rem 0 .3rem; font-size: .95rem; }
.brand-sub { color: var(--accent); font-size: .8rem; margin-top: .15rem; }
.meta, .note, dt { color: var(--muted); }
.meta { font: .75rem/1.65 var(--mono); margin-top: .35rem; }
.stat-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(10.5rem, 1fr)); gap: .65rem; margin: 1rem 0; }
.stat-card { padding: .75rem .85rem; background: var(--panel); border: 1px solid var(--edge); border-top: 2px solid var(--strong-edge); }
.stat-card .stat-label { display: block; color: var(--muted); font-size: .75rem; }
.stat-card .stat-value { display: block; margin-top: .2rem; font-size: 1.05rem; font-weight: 650; }
dl { margin: .4rem 0 1rem; display: grid; grid-template-columns: 8.5rem minmax(0, 1fr); gap: .3rem .8rem; }
dd { margin: 0; overflow-wrap: anywhere; }
details { border-bottom: 1px solid var(--edge); }
summary { cursor: pointer; overflow-wrap: anywhere; padding: .65rem 0; font-weight: 600; }
summary:hover, details[open] > summary { background: var(--hover); }
.file-body { padding: 0 0 .9rem; }
.evidence-list { margin: .25rem 0 .6rem; padding-left: 1.15rem; }
.evidence-list li { margin: .18rem 0; overflow-wrap: anywhere; }
pre, code { font-family: var(--mono); overflow-wrap: anywhere; }
pre { white-space: pre-wrap; margin: .4rem 0 0; font-size: .8rem; }
.collapsed-log { margin-top: .55rem; border: 1px solid var(--edge); }
.collapsed-log > summary { padding: .45rem .65rem; font-weight: 500; }
.collapsed-log > pre { margin: 0; padding: .65rem; border-top: 1px solid var(--edge); }
footer { margin-top: 1.4rem; padding-top: .75rem; border-top: 1px solid var(--edge); color: var(--muted); font-size: .8125rem; }
@media (max-width: 640px) { dl { grid-template-columns: minmax(0, 1fr); } }
</style>
<main>
<header>
<h1>Rains File Mogger</h1>
<p class="brand-sub">File inspection</p>
'@)
$scanDateLine = @($report | Where-Object { $_ -like 'Scan date: *' } | Select-Object -First 1)
$pathLine = @($report | Where-Object { $_ -like 'Path: *' } | Select-Object -First 1)
$filesLine = @($report | Where-Object { $_ -like 'Files checked: *' } | Select-Object -First 1)
$html.Add('<p class="meta">' + [Net.WebUtility]::HtmlEncode(($scanDateLine -replace '^Scan date: ', '')) + '</p>')
$html.Add('</header>')
$html.Add('<div class="stat-grid">')
foreach ($group in $groups.GetEnumerator()) {
    $html.Add('<div class="stat-card"><span class="stat-label">' + [Net.WebUtility]::HtmlEncode($group.Key) + '</span><span class="stat-value">' + $group.Value.Count + '</span></div>')
}
$html.Add('</div><dl>')
if ($pathLine) { $html.Add('<dt>Path</dt><dd>' + [Net.WebUtility]::HtmlEncode(($pathLine -replace '^Path: ', '')) + '</dd>') }
if ($filesLine) { $html.Add('<dt>Files checked</dt><dd>' + [Net.WebUtility]::HtmlEncode(($filesLine -replace '^Files checked: ', '')) + '</dd>') }
$html.Add('<dt>Scope</dt><dd>This report describes what the scanner could read from the selected files. A match identifies contents. It does not by itself prove when the file ran.</dd>')
if ($skippedFiles -gt 0) {
    $html.Add('<dt>Limit</dt><dd>' + [Net.WebUtility]::HtmlEncode("Folder scan stopped at the $FileLimit file limit. $skippedFiles additional supported files were not checked.") + '</dd>')
}
$html.Add('</dl>')
foreach ($group in $groups.GetEnumerator()) {
    $html.Add("<section><h2>$([Net.WebUtility]::HtmlEncode($group.Key)) ($($group.Value.Count))</h2>")
    if (-not $group.Value.Count) { $html.Add('<p class="note">None.</p></section>'); continue }
    foreach ($file in $group.Value) {
        $heading = [Net.WebUtility]::HtmlEncode($file.Heading)
        $open = if ($group.Key -eq 'Flagged' -and $group.Value.Count -eq 1) { ' open' } else { '' }
        $html.Add("<details$open><summary>$heading</summary><div class=`"file-body`">")
        $current = $null
        $bucket = [Collections.Generic.List[string]]::new()
        $flush = {
            param($Title, $Rows)
            $kept = @($Rows | Where-Object { $_.Trim() })
            if (-not $Title) {
                $facts = [ordered]@{}
                foreach ($row in $kept) {
                    if ($row -like 'Path: *') { $facts['Path'] = $row.Substring(6) }
                    elseif ($row -like 'File SHA-256: *') { $facts['SHA-256'] = $row.Substring(14) }
                }
                if ($facts.Count) {
                    $html.Add('<dl>')
                    foreach ($label in $facts.Keys) { $html.Add('<dt>' + [Net.WebUtility]::HtmlEncode($label) + '</dt><dd>' + [Net.WebUtility]::HtmlEncode($facts[$label]) + '</dd>') }
                    $html.Add('</dl>')
                }
                return
            }
            $html.Add('<h3>' + [Net.WebUtility]::HtmlEncode($Title) + '</h3>')
            if ($Title -eq 'Decompiled source') {
                $html.Add('<details class="collapsed-log"><summary>Show decompiled source</summary><pre>' + [Net.WebUtility]::HtmlEncode(($kept -join $newline)) + '</pre></details>')
            } elseif ($Title -eq 'Inspection notes') {
                $html.Add('<details class="collapsed-log"><summary>Show inspection notes</summary><ul class="evidence-list">')
                foreach ($row in $kept) { $html.Add('<li>' + [Net.WebUtility]::HtmlEncode($row) + '</li>') }
                $html.Add('</ul></details>')
            } elseif ($kept.Count -eq 1 -and $kept[0] -like 'No *') {
                $html.Add('<p class="note">' + [Net.WebUtility]::HtmlEncode($kept[0]) + '</p>')
            } else {
                $html.Add('<ul class="evidence-list">')
                foreach ($row in $kept) { $html.Add('<li>' + [Net.WebUtility]::HtmlEncode($row) + '</li>') }
                $html.Add('</ul>')
            }
        }
        foreach ($line in $file.Lines) {
            if ($line -in 'Verdict', 'Cheat evidence', 'Malware or stealer leads', 'Bypass leads', 'Decompiled source', 'Inspection notes') {
                & $flush $current $bucket
                $bucket.Clear()
                $current = $line
            } else {
                $bucket.Add($line)
            }
        }
        & $flush $current $bucket
        $html.Add('</div></details>')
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

Write-Host ''
Write-FileMoggerRule double
Write-FileMoggerHost 'INSPECTION COMPLETE' 'Green'
Write-FileMoggerRule
Write-FileMoggerHost ("  Flagged                 $($groups['Flagged'].Count)") 'White'
Write-FileMoggerHost ("  Inspection incomplete   $($groups['Inspection incomplete'].Count)") 'Gray'
Write-FileMoggerHost ("  No flags found          $($groups['No flags found'].Count)") 'Gray'
Write-FileMoggerRule
Write-FileMoggerHost "Saved log to $reportPath" 'White'
Write-FileMoggerHost "Saved HTML to $htmlPath" 'White'
Write-FileMoggerHost "SHA-256: $hash" 'DarkGray'
Write-FileMoggerRule double
Write-Host ''
foreach ($root in $packedArchiveRoots) {
    $resolved = Get-Item -LiteralPath $root -ErrorAction SilentlyContinue
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    if ($resolved -and $resolved.Parent.FullName -eq $tempRoot -and $resolved.Name -match '^FileMogger-Pack-[0-9a-f]{32}$' -and
        -not ($resolved.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $resolved.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Static security indicators: these are leads, not proof of malware.
function Test-ZipArchiveFile([string]$FilePath) {
    $stream = $null
    try {
        $stream = [IO.File]::OpenRead($FilePath)
        $header = New-Object byte[] 4
        return $stream.Read($header, 0, 4) -eq 4 -and $header[0] -eq 0x50 -and $header[1] -eq 0x4B
    } catch {
        return $false
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

function Get-SecurityIndicatorPatterns {
    [ordered]@{
        'Webhook endpoint' = 'discord(?:app)?\.com/api/webhooks/\d{5,}/[A-Za-z0-9_-]+'
        'Credential store reference' = '(?i)(Login Data|Local State|Cookies|key4\.db|logins\.json)'
        'Process execution API' = '(?i)(java/lang/Runtime|java/lang/ProcessBuilder|CreateRemoteThread|VirtualAllocEx)'
        'Persistence reference' = '(?i)(CurrentVersion\\Run|schtasks\.exe|Startup\\)'
    }
}

function Find-SecurityIndicatorMatches([byte[]]$Bytes, [string]$Location) {
    $value = [Text.Encoding]::GetEncoding(28591).GetString($Bytes)
    $matches = [Collections.Generic.List[object]]::new()
    foreach ($entry in (Get-SecurityIndicatorPatterns).GetEnumerator()) {
        if ([regex]::IsMatch($value, $entry.Value)) {
            $matches.Add([pscustomobject]@{ Kind = $entry.Key; Location = $Location })
        }
    }
    return $matches
}

function Select-SecurityIndicatorLeads($Matches) {
    $items = @($Matches | Where-Object { $_ })
    $strong = @($items | Where-Object { $_.Kind -ne 'Process execution API' })
    $process = @($items | Where-Object { $_.Kind -eq 'Process execution API' })
    if ($strong.Count) {
        return @($strong + $process)
    }
    return @()
}

function Test-ZipBytes([byte[]]$Bytes) {
    return $Bytes -and $Bytes.Length -ge 4 -and $Bytes[0] -eq 0x50 -and $Bytes[1] -eq 0x4B
}

function Read-ZipEntryBytes($Entry) {
    $stream = $Entry.Open()
    $memory = [IO.MemoryStream]::new()
    try {
        $buffer = New-Object byte[] 65536
        while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            if ($memory.Length + $read -gt 8MB) { throw 'Expanded entry exceeds 8 MiB' }
            $memory.Write($buffer, 0, $read)
        }
        return $memory.ToArray()
    } finally {
        $stream.Dispose()
        $memory.Dispose()
    }
}

function Find-SecurityIndicatorsInArchive($Archive, [string]$Prefix, [int]$Depth, $Budget, $Found) {
    foreach ($entry in $Archive.Entries) {
        if ($entry.Length -gt 8MB -or $Budget.Total + $entry.Length -gt 128MB -or $Budget.Count -ge 20000) {
            Write-Warning 'Security indicator inspection limit reached; coverage incomplete.'
            continue
        }
        if ($entry.Name -eq '') { continue }
        $bytes = Read-ZipEntryBytes $entry
        $location = if ($Prefix) { "$Prefix > $($entry.FullName)" } else { $entry.FullName }
        foreach ($match in @(Find-SecurityIndicatorMatches $bytes $location)) {
            $Found.Add($match)
        }
        $Budget.Total += $entry.Length
        $Budget.Count++
        $nestedName = $entry.FullName -match '\.(?:jar|zip)(?:\.disabled)?$'
        if ($Depth -lt 3 -and $nestedName -and (Test-ZipBytes $bytes)) {
            $nestedStream = [IO.MemoryStream]::new($bytes, $false)
            $nested = $null
            try {
                $nested = [IO.Compression.ZipArchive]::new($nestedStream, 'Read', $true)
                Find-SecurityIndicatorsInArchive $nested $location ($Depth + 1) $Budget $Found
            } catch {
                Write-Warning "Nested archive security inspection failed: $location"
            } finally {
                if ($nested) { $nested.Dispose() }
                $nestedStream.Dispose()
            }
        }
    }
}

function Find-SecurityIndicators([string]$FilePath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $found = [Collections.Generic.List[object]]::new()
    try {
        $extension = [IO.Path]::GetExtension($FilePath)
        $name = [IO.Path]::GetFileName($FilePath)
        $archiveLike = $extension -in '.jar', '.zip', '.disabled' -or $name -match '\.(?:jar|zip)\.disabled$' -or (Test-ZipArchiveFile $FilePath)
        if ($archiveLike) {
            $archive = [IO.Compression.ZipFile]::OpenRead($FilePath)
            try {
                $budget = @{ Count = 0; Total = 0L }
                Find-SecurityIndicatorsInArchive $archive '' 0 $budget $found
            } finally {
                $archive.Dispose()
            }
        } else {
            $info = Get-Item -LiteralPath $FilePath
            if ($info.Length -gt 128MB) {
                Write-Warning 'File exceeds security indicator inspection limit; coverage incomplete.'
                return
            }
            foreach ($match in @(Find-SecurityIndicatorMatches ([IO.File]::ReadAllBytes($FilePath)) $FilePath)) {
                $found.Add($match)
            }
        }
    } catch {
        Write-Warning "Security indicator inspection failed: $_"
        return
    }
    foreach ($lead in @(Select-SecurityIndicatorLeads $found)) {
        Write-Host ("  Review: {0} | {1}" -f $lead.Kind, $lead.Location)
    }
}

function Find-RecoveredSecurityIndicators($RecoveredClasses) {
    $found = [Collections.Generic.List[object]]::new()
    foreach ($recovered in @($RecoveredClasses | Where-Object { $_ -and $_.Bytes })) {
        $location = if ($recovered.Path) { "Recovered $($recovered.Resource) > $($recovered.Path)" } else { "Recovered $($recovered.Resource)" }
        foreach ($match in @(Find-SecurityIndicatorMatches ([byte[]]$recovered.Bytes) $location)) {
            $found.Add($match)
        }
    }
    foreach ($lead in @(Select-SecurityIndicatorLeads $found)) {
        Write-Host ("  Review: {0} | {1}" -f $lead.Kind, $lead.Location)
    }
}

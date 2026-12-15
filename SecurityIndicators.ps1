# Static security indicators: these are leads, not proof of malware.
function Find-SecurityIndicators([string]$FilePath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $patterns = [ordered]@{
        'Webhook endpoint' = 'discord(?:app)?\.com/api/webhooks/\d{5,}/[A-Za-z0-9_-]+'
        'Credential store reference' = '(?i)(Login Data|Local State|Cookies|key4\.db|logins\.json)'
        'Process execution API' = '(?i)(java/lang/Runtime|java/lang/ProcessBuilder|CreateRemoteThread|VirtualAllocEx)'
        'Network API' = '(?i)(java/net/URL|java/net/HttpURLConnection|java/net/http/HttpClient|okhttp3/)'
        'Persistence reference' = '(?i)(CurrentVersion\\Run|schtasks\.exe|Startup\\)'
    }
    function Check-Bytes([byte[]]$bytes,[string]$location) {
        $value = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
        foreach ($entry in $patterns.GetEnumerator()) {
            if ([regex]::IsMatch($value,$entry.Value)) { Write-Host ("  Review: {0} | {1}" -f $entry.Key,$location) }
        }
    }
    try {
        if ([IO.Path]::GetExtension($FilePath) -ieq '.jar') {
            $archive = [IO.Compression.ZipFile]::OpenRead($FilePath)
            try {
                $count=0; $total=0L
                foreach($entry in $archive.Entries) {
                    if ($entry.Length -gt 8MB -or $total + $entry.Length -gt 128MB -or $count -ge 20000) { Write-Warning 'Security indicator inspection limit reached; coverage incomplete.'; continue }
                    if ($entry.Name -eq '') { continue }
                    $stream=$entry.Open(); $memory=[IO.MemoryStream]::new()
                    try { $buffer = New-Object byte[] 65536; while (($read = $stream.Read($buffer,0,$buffer.Length)) -gt 0) { if ($memory.Length + $read -gt 8MB) { throw "Expanded entry exceeds 8 MiB" }; $memory.Write($buffer,0,$read) }; Check-Bytes $memory.ToArray() $entry.FullName } finally { $stream.Dispose(); $memory.Dispose() }
                    $total += $entry.Length; $count++
                }
            } finally { $archive.Dispose() }
        } else {
            $info=Get-Item -LiteralPath $FilePath
            if ($info.Length -gt 128MB) { Write-Warning 'File exceeds security indicator inspection limit; coverage incomplete.'; return }
            Check-Bytes ([IO.File]::ReadAllBytes($FilePath)) $FilePath
        }
    } catch { Write-Warning "Security indicator inspection failed: $_" }
}


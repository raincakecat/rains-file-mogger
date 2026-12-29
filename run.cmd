@echo off
setlocal
if exist "%~dp0Inspect-File.ps1" if exist "%~dp0RainCheck.ps1" if exist "%~dp0SecurityIndicators.ps1" goto local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $base = 'https://raw.githubusercontent.com/raincakecat/rains-file-mogger/fa9495fd3a9ae08ae8e732859ec1f0b5263b4168/'; $hashes = @{'Inspect-File.ps1'='6557459EBFB8A9B1D6487094459B3BE24BC2526AD1100586FDACB0E42F69AD27'; 'RainCheck.ps1'='46886440B0AC027617D5AD0072D1D042C72E7289B8134ADCF0DB18AB14AE31C4'; 'SecurityIndicators.ps1'='711EF91984E75B2E2B1D2F11F52D2DDE7D761CB5268D1110936EA96511B0E392'}; $scratch = Join-Path ([IO.Path]::GetTempPath()) ('FileMogger-' + [guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($scratch); try { foreach ($name in $hashes.Keys) { $file = Join-Path $scratch $name; Invoke-WebRequest -UseBasicParsing -TimeoutSec 30 -Uri ($base + $name) -OutFile $file; $sha = [Security.Cryptography.SHA256]::Create(); $stream = [IO.File]::OpenRead($file); try { $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $stream.Dispose(); $sha.Dispose() }; if ($actual -cne $hashes[$name]) { throw ('Download failed SHA-256 verification: ' + $name) }; Unblock-File -LiteralPath $file }; & (Join-Path $scratch 'Inspect-File.ps1') } finally { foreach ($name in $hashes.Keys) { [IO.File]::Delete((Join-Path $scratch $name)) }; [IO.Directory]::Delete($scratch) }"
exit /b %ERRORLEVEL%

:local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Inspect-File.ps1"
exit /b %ERRORLEVEL%

@echo off
setlocal
if exist "%~dp0Inspect-File.ps1" if exist "%~dp0RainCheck.ps1" if exist "%~dp0SecurityIndicators.ps1" goto local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $base = 'https://raw.githubusercontent.com/raincakecat/rains-file-mogger/fd0a654f2b1202a3be2fc12ea01c5378717770a8/'; $hashes = @{'Inspect-File.ps1'='ED2853629B3D9AB4BADB695F1CE2CAADF5597590E3F9E2A6461F12495662723A'; 'RainCheck.ps1'='97B5B136CF4ED7DEC64B3373822C3A094D3F5B937FA93843D6B6708C05513217'; 'SecurityIndicators.ps1'='711EF91984E75B2E2B1D2F11F52D2DDE7D761CB5268D1110936EA96511B0E392'}; $scratch = Join-Path ([IO.Path]::GetTempPath()) ('FileMogger-' + [guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($scratch); try { foreach ($name in $hashes.Keys) { $file = Join-Path $scratch $name; Invoke-WebRequest -UseBasicParsing -TimeoutSec 30 -Uri ($base + $name) -OutFile $file; $sha = [Security.Cryptography.SHA256]::Create(); $stream = [IO.File]::OpenRead($file); try { $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $stream.Dispose(); $sha.Dispose() }; if ($actual -cne $hashes[$name]) { throw ('Download failed SHA-256 verification: ' + $name) }; Unblock-File -LiteralPath $file }; & (Join-Path $scratch 'Inspect-File.ps1') } finally { foreach ($name in $hashes.Keys) { [IO.File]::Delete((Join-Path $scratch $name)) }; [IO.Directory]::Delete($scratch) }"
exit /b %ERRORLEVEL%

:local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Inspect-File.ps1"
exit /b %ERRORLEVEL%

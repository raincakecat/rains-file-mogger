@echo off
setlocal
if exist "%~dp0Inspect-File.ps1" if exist "%~dp0RainCheck.ps1" if exist "%~dp0SecurityIndicators.ps1" goto local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $base = 'https://raw.githubusercontent.com/raincakecat/rains-file-mogger/87877200d575eed7eea9e49d9232096bb159d276/'; $hashes = @{'Inspect-File.ps1'='27F26C1B09C35A530B602440A48ADD686B0E5BAC84F3B594F83047BF2ABB0F62'; 'RainCheck.ps1'='DAEF11FFF42E1B333B4B91F7F5FFF5954DAA2A51FB39482C9DD4AFD2E6823DE5'; 'SecurityIndicators.ps1'='D25373BA20A7E106CE909E5BA6270C4995CDD84C498103C1C18E4E95A982B8C2'}; $scratch = Join-Path ([IO.Path]::GetTempPath()) ('FileMogger-' + [guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($scratch); try { foreach ($name in $hashes.Keys) { $file = Join-Path $scratch $name; Invoke-WebRequest -UseBasicParsing -TimeoutSec 30 -Uri ($base + $name) -OutFile $file; $sha = [Security.Cryptography.SHA256]::Create(); $stream = [IO.File]::OpenRead($file); try { $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $stream.Dispose(); $sha.Dispose() }; if ($actual -cne $hashes[$name]) { throw ('Download failed SHA-256 verification: ' + $name) }; Unblock-File -LiteralPath $file }; & (Join-Path $scratch 'Inspect-File.ps1') } finally { foreach ($name in $hashes.Keys) { [IO.File]::Delete((Join-Path $scratch $name)) }; [IO.Directory]::Delete($scratch) }"
exit /b %ERRORLEVEL%

:local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Inspect-File.ps1"
exit /b %ERRORLEVEL%

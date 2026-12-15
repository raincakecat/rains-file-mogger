@echo off
setlocal
if exist "%~dp0Inspect-File.ps1" if exist "%~dp0RainCheck.ps1" if exist "%~dp0SecurityIndicators.ps1" goto local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $base = 'https://raw.githubusercontent.com/raincakecat/rains-file-mogger/fd21824915231fd99e04706f362d1e8c89859905/'; $hashes = @{'Inspect-File.ps1'='0E78A998FE3EB3DB854B324C54F39172DA38C714C4BF82ACB7576F96C474F06C'; 'RainCheck.ps1'='9E83F55CCE864C08E8E4D93ECAA85BFE1D8CFE98122E45BFDD433F33A549BA18'; 'SecurityIndicators.ps1'='D25373BA20A7E106CE909E5BA6270C4995CDD84C498103C1C18E4E95A982B8C2'}; $scratch = Join-Path ([IO.Path]::GetTempPath()) ('FileMogger-' + [guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($scratch); try { foreach ($name in $hashes.Keys) { $file = Join-Path $scratch $name; Invoke-WebRequest -UseBasicParsing -TimeoutSec 30 -Uri ($base + $name) -OutFile $file; $sha = [Security.Cryptography.SHA256]::Create(); $stream = [IO.File]::OpenRead($file); try { $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $stream.Dispose(); $sha.Dispose() }; if ($actual -cne $hashes[$name]) { throw ('Download failed SHA-256 verification: ' + $name) }; Unblock-File -LiteralPath $file }; & (Join-Path $scratch 'Inspect-File.ps1') } finally { foreach ($name in $hashes.Keys) { [IO.File]::Delete((Join-Path $scratch $name)) }; [IO.Directory]::Delete($scratch) }"
exit /b %ERRORLEVEL%

:local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Inspect-File.ps1"
exit /b %ERRORLEVEL%

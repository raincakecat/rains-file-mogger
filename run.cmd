@echo off
setlocal
if exist "%~dp0Inspect-File.ps1" if exist "%~dp0RainCheck.ps1" if exist "%~dp0SecurityIndicators.ps1" goto local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -Command "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; $base = 'https://raw.githubusercontent.com/raincakecat/rains-file-mogger/2e80ac67ed094aec02c6d460f1f5f8168c30784e/'; $hashes = @{'Inspect-File.ps1'='FEAA82943D9941004F159989C76A764268E19585840F0AE09F1FEFA4F31A8917'; 'RainCheck.ps1'='D9C3033E44F78B9111A24515BDCA1D38EB4B20D586FA4E8670295468C56F3F8D'; 'SecurityIndicators.ps1'='D25373BA20A7E106CE909E5BA6270C4995CDD84C498103C1C18E4E95A982B8C2'}; $scratch = Join-Path ([IO.Path]::GetTempPath()) ('FileMogger-' + [guid]::NewGuid().ToString('N')); [void][IO.Directory]::CreateDirectory($scratch); try { foreach ($name in $hashes.Keys) { $file = Join-Path $scratch $name; Invoke-WebRequest -UseBasicParsing -TimeoutSec 30 -Uri ($base + $name) -OutFile $file; $sha = [Security.Cryptography.SHA256]::Create(); $stream = [IO.File]::OpenRead($file); try { $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') } finally { $stream.Dispose(); $sha.Dispose() }; if ($actual -cne $hashes[$name]) { throw ('Download failed SHA-256 verification: ' + $name) }; Unblock-File -LiteralPath $file }; & (Join-Path $scratch 'Inspect-File.ps1') } finally { foreach ($name in $hashes.Keys) { [IO.File]::Delete((Join-Path $scratch $name)) }; [IO.Directory]::Delete($scratch) }"
exit /b %ERRORLEVEL%

:local
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Inspect-File.ps1"
exit /b %ERRORLEVEL%

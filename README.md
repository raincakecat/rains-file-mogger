# rains file mogger

On Windows, use rains file mogger to inspect a Minecraft Java mod, a Windows binary, or the supported files in a folder. It reads the files without running them.

## Run

Download the repository and open PowerShell in the extracted folder. Run this command.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Inspect-File.ps1
```

Press Enter for mod mode, or type F for file mode. Then enter a file or folder path. Mod mode checks JARs. File mode also checks EXEs and DLLs. Folder scans check the top level.

## What it checks

File mogger uses Rain Check to look for known cheat identifiers and code patterns. It also checks for webhook addresses, references to credential stores, networking, process launches, and persistence. Use those findings to decide what to inspect more closely. A match alone cannot establish that a file is malware or that it ran. Some malicious files, encrypted strings, and injections can escape these checks. The report shows when the scanner reaches an archive or file limit.

Keep the engine and indicator script next to the launcher.


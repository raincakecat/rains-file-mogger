# rains file mogger

On Windows, use rains file mogger to inspect a Minecraft Java mod, a Windows binary, or the supported files in a folder. It reads the files without running them.

## Run

Paste this line into Windows Command Prompt.

```cmd
curl.exe -fsSLo "%TEMP%\rains-file-mogger.cmd" https://raw.githubusercontent.com/raincakecat/rains-file-mogger/main/run.cmd && call "%TEMP%\rains-file-mogger.cmd"
```

Press Enter for mod mode, or type F for file mode. Then enter a file or folder path. Mod mode checks JARs. File mode also checks EXEs and DLLs. Folder scans check the top level.

Each run saves one log and one HTML report in Downloads. Both cover the full scan, with flagged files first, followed by incomplete inspections and files with no flags. Their filenames share the last five characters of the log's SHA-256.

## What it checks

File mogger uses Rain Check to look for known cheat identifiers and code patterns. It also checks for webhook addresses, references to credential stores, networking, process launches, and persistence. Use those findings to decide what to inspect more closely. A match alone cannot establish that a file is malware or that it ran. Some malicious files, encrypted strings, and injections can escape these checks. The report shows when the scanner reaches an archive or file limit.

If you downloaded the full repository, you can also run its local `run.cmd`.


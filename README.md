# rains file mogger

Inspect a Minecraft Java mod, a supported file, or the files in one folder on Windows. The scanner reads files without running them.

## Run

Download the repository, open PowerShell in its folder, and run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Inspect-File.ps1
```

Choose M for mods (the default) or F for files, then enter a path. A folder is checked at its top level. Mod mode checks JARs; file mode checks JARs, EXEs and DLLs. Each scan creates a uniquely named folder in Downloads with numbered folders for each file. Each contains the Rain Check reports and a separate Security indicators.log. Security indicators also appear in the console.

## What it checks

The bundled Rain Check engine reviews known cheat identifiers and supported code patterns. A separate static pass looks for webhook addresses and references to credential stores, network APIs, process execution and persistence. These are leads for review, not proof of malware or execution. The checks do not detect every malicious file, encrypted string, or injection. Archive and file limits are reported when reached.

No inspected program is executed. Keep the engine and indicator script next to the launcher.


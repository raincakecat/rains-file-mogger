# rains file mogger

On Windows, use rains file mogger to inspect an unknown file or folder after you already know it ran. It reads the bytes without running them and reports what is inside: cheat code, malware or stealer leads, encrypted payloads it can recover, and bypass attempts such as renamed archives or unreadable classes.

## Run

Paste this line into Windows Command Prompt.

```cmd
curl.exe -fsSLo "%TEMP%\rains-file-mogger.cmd" https://raw.githubusercontent.com/raincakecat/rains-file-mogger/main/run.cmd && call "%TEMP%\rains-file-mogger.cmd"
```

The Command Prompt shows a RAINS FILE MOGGER banner, then asks for a file or folder path. Folder scans recurse into subfolders. The scan checks JAR, ZIP, RAR, and 7z archives, disabled copies, packed files with unexpected extensions, EXE or DLL files, and nearby configs or scripts. Folder scans stop at 200 files by default and say how many additional supported files were left unchecked.

Each run saves one log and one HTML report in Downloads. Both cover the full scan, with flagged files first, followed by incomplete inspections and files with no flags. The HTML overview starts with those counts. Expand a file for cheat evidence, malware or stealer leads, and bypass leads. Decompiled source and inspection notes stay collapsed until you open them. Their filenames share the last five characters of the log's SHA-256.

## What it checks

File mogger uses the current Rain Check scanner for catalog hashes, mod IDs, bytecode behavior, bundled archives, renamed files, unreadable classes, and encrypted class recovery. Recovery works when the ciphertext and the key or transform are both in the archive. Supported transforms are repeating-key XOR, single-byte XOR, AES with a constant key and IV, Base64, and gzip or zlib after a successful decode. If the key exists only at runtime, a resource is missing, or a class cannot be read, the report marks the inspection incomplete. It does not treat that file as clean.

It also checks for Discord webhook addresses, credential-store paths, persistence strings, and process-launch APIs when those appear with another malware lead. Nested JAR and ZIP entries are searched with the same size caps. RAR and 7z archives are extracted with 7-Zip when it is installed, including renamed files such as a RAR published as a `.jar`. Nearby `.json`, `.toml`, `.cfg`, and script files are checked for webhook strings and combat module labels. A network API by itself is not treated as malware. Native EXE and DLL files use Rain Check's static PE review.

Use those findings to decide what the file contains. A match cannot establish that a file is malware, and this tool does not collect launch or injection proof. Some malicious files, runtime-only keys, password-protected archives, and unknown packers can escape these checks. The report shows when the scanner reaches an archive or file limit.

Decompiled source needs Java 17 or later and a network download of the pinned Vineflower build. If Java or the decompiler is unavailable, bytecode findings stay in the report and source review is marked incomplete.

If you downloaded the full repository, you can also run its local `run.cmd`.

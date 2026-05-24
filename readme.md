# RustDesk-ID-Changer

Changes the local RustDesk ID on a Windows machine — by hostname, random number, or a value you choose.

## Why

When you deploy RustDesk through a cloned VM or a disk image, every machine ends up with the same ID. That breaks remote access because multiple hosts answer to the same identifier. This script edits the TOML config directly and restarts the service, so you can fix it in seconds without touching the RustDesk UI or rebooting.

## Requirements

- Windows 10 or 11
- PowerShell 5.1 or later
- Administrator rights
- RustDesk installed and launched at least once (to generate the config file)

## Usage

Run as administrator from a PowerShell prompt. If your execution policy blocks unsigned scripts, add `-ExecutionPolicy Bypass` — this does not permanently change your policy.

```powershell
# Set the ID to the computer's hostname
.\RustDesk-ID-Changer.ps1 -Mode hostname

# Generate a random 9-digit ID
.\RustDesk-ID-Changer.ps1 -Mode random

# Set a specific ID — will prompt if you leave out -CustomId
.\RustDesk-ID-Changer.ps1 -Mode custom -CustomId MyLabPC01

# With execution policy bypass
powershell -ExecutionPolicy Bypass -File .\RustDesk-ID-Changer.ps1 -Mode hostname
```

## How it works

1. Looks up the RustDesk install path from the registry (checks HKLM, HKCU, and WOW6432Node).
2. Finds `RustDesk.toml` — checks the service account profile path (`C:\Windows\ServiceProfiles\LocalService\...`) first, then `%APPDATA%`.
3. Stops the `RustDesk` Windows service and kills any running `rustdesk.exe` process.
4. Replaces only the `id = '...'` line in the TOML using a targeted regex — nothing else in the file is touched.
5. Restarts the service and relaunches the tray application.

No temp files, no external dependencies.

## Notes

- **Windows only.** No plans for Linux or macOS support — the service paths and registry layout are platform-specific.
- **Does not modify `enc_id`.** Newer RustDesk builds store a hardware-fingerprint-based encrypted ID alongside the plain one. If your server is configured to enforce hardware binding, the server may reassign the ID on next connection. Changing `id` alone works reliably with self-hosted servers that have hardware binding disabled.
- **No automatic backup.** The script does not copy the TOML before editing. If you want a safety net, back it up manually beforehand.
- Tested against RustDesk 1.2.x and 1.3.x on Windows 10 and 11.

## License

MIT

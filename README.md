# ⚡ App Launcher

A lightweight Windows tool that automates your daily app startup routine. No more opening the same 5-10 apps one by one every morning — configure once, launch all with a single click.

## 🎬 Demo

[![Watch the demo](https://img.shields.io/badge/Watch_Demo-Loom-blueviolet?style=for-the-badge&logo=loom)](https://www.loom.com/share/79fbfa49c68740c4bbe71f61b42abe12)

## The Problem

Every day when you log in to your laptop, you open the same set of apps — VPN, browser, IDE, communication tools, etc. It's repetitive, takes a few minutes, and you have to remember each one. Multiply that across a team and it's a lot of wasted clicks.

## The Solution

A single PowerShell script with a GUI that:

1. **Auto-detects** every app installed on your machine (Start Menu, Registry, PATH, Microsoft Store)
2. **Shows a visual picker** — search, tick the apps you want, done
3. **Saves your selection** — next time just hit "Launch All"
4. **Opens everything** with a configurable delay between apps so they don't fight for resources

No hardcoded paths. No manual config editing. Works on any Windows machine.

## How It Works

```
First run:
  Scan PC → Pick apps in GUI → Save config → Launch

Every run after:
  Show saved apps → Confirm → Launch all
```

The tool scans four sources to find your apps:
- **Start Menu** shortcuts (`.lnk` files)
- **Windows Registry** uninstall entries
- **PATH** accessible commands (VS Code, Git, Python, etc.)
- **Microsoft Store / UWP** apps (Teams, Outlook, etc.)

Known apps like Teams and Outlook use reliable protocol URIs (`msteams:`, `ms-outlook:`) instead of fragile shell paths.

## Setup

### 1. Download

Download these two files into the same folder (e.g., `C:\AppLauncher\`):

- [`Launch-Apps.ps1`](./Launch-Apps.ps1) — the main script
- [`Run-AppLauncher.bat`](./Run-AppLauncher.bat) — double-click launcher

### 2. Run

Double-click **`Run-AppLauncher.bat`**. That's it.

- First run: the app selector GUI opens — search and tick your daily apps
- Every run after: shows your saved apps, click **Launch All**

### 3. Reconfigure anytime

Click the **Reconfigure** button in the launch window to re-scan and change your app selection.

## Files

| File | Purpose |
|------|---------|
| `Launch-Apps.ps1` | Main script — scanning, GUI, launching |
| `Run-AppLauncher.bat` | Wrapper to run the script (handles execution policy) |
| `launch-config.json` | Auto-generated config with your selected apps (created on first run) |

## Configuration

The `launch-config.json` is auto-generated but fully editable:

```json
{
    "delayBetweenApps": 2,
    "apps": [
        {
            "name": "Microsoft Teams",
            "path": "msteams:"
        },
        {
            "name": "Visual Studio Code",
            "path": "C:\\Users\\you\\AppData\\Local\\Programs\\Microsoft VS Code\\Code.exe"
        },
        {
            "name": "Google Chrome",
            "path": "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe"
        }
    ]
}
```

You can manually add apps, change paths, or adjust the delay.

## Pro Tips

**Create a desktop shortcut:**
1. Right-click Desktop → New → Shortcut
2. Paste: `powershell.exe -ExecutionPolicy Bypass -File "C:\AppLauncher\Launch-Apps.ps1"`
3. Name it "App Launcher"

**Add to Windows startup** (if you want it to run on login):
1. Press `Win + R`, type `shell:startup`
2. Place a shortcut to `Run-AppLauncher.bat` in that folder

## Requirements

- Windows 10 / 11
- PowerShell 5.1+ (pre-installed on all modern Windows)
- No admin rights needed (unless apps require it)

## Troubleshooting

| Issue | Fix |
|-------|-----|
| Script won't run | Right-click `.bat` file, not the `.ps1` |
| Execution policy error | The `.bat` file handles this automatically |
| An app doesn't launch | Check the path in `launch-config.json`, see configuration section |
| Teams crashes on launch | Delete `launch-config.json`, re-run — the scanner now uses `msteams:` protocol |
| Window appears blank | Make sure both files are in the same folder |

## Contributing

Found a bug or want to add a feature? Open an issue or submit a PR.

Ideas for improvement:
- [ ] App categories / groups
- [ ] Per-app delay settings
- [ ] Launch profiles (e.g., "Work" vs "Personal")
- [ ] Auto-launch on Windows startup with confirmation prompt
- [ ] App icon display in the selector

## License

MIT — use it however you want.

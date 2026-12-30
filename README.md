# Scenario Tweaker

A standalone Windows app for making edited copies of KovaaK's scenarios and uploading them to Steam Workshop.

## Download

Download the latest `Scenario Tweaker.exe` from [GitHub Releases](https://github.com/Saliba02/scenario-tweaker/releases/latest) and run it directly — nothing to install.

Online downloads and Workshop uploads require Steam running with KovaaK's on your account.

## Features

- **Size, speed, health (HP) & regen** — Scale target size and full movement speed (sideways movement, bounces, flight, dashes, and matching gravity), or pick several HP and regen values to generate one copy of every combination.
- **Per-bot editing** — On multi-bot scenarios, edit all checked bots together or tweak each bot independently. Shared character profiles and movement abilities (blink/dash) are split automatically so sibling bots stay untouched.
- **Static clicking modes** — One-click **Never Miss**, **VBR**, **Pressure**, **Adaptive**, **Shrink**, **Pokeball**, and **Bardpill** toggles for static clicking scenarios, stackable with Never Miss and size/HP/regen edits while keeping original scoring untouched.
- **Live 1:1 target preview** — Side-by-side **Original** vs. **Your copy** preview in **Dithered** or **Solid** mode with motion trails and illuminated width rulers.
- **Library, Online search & My tweaks** — Browse **On this PC**, search KovaaK's **Online** scenarios, review your tweaked copies newest-first in **My tweaks**, and safely send Tweaker copies to the Windows Recycle Bin.
- **Steam Workshop upload** — Upload saved copies as Private, Friends-only, or Public with generated 512×512 covers, KovaaK's 12 leaderboard metadata fields, and an optional **Recycle local copy** button.
- **Built-in walkthrough** — Six-step interactive **Spotlight Tour** on first launch, reopenable anytime via **? Guide**.
- **Safe by default** — Round timers and timescale are never changed, and originals are never overwritten.

## Build from source

You need Windows. The C# compiler comes with Windows (.NET Framework), so nothing extra needs to be installed.

In PowerShell, from this folder:

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

Then open `Scenario Tweaker.exe`. Online downloads and Workshop uploads require Steam running with KovaaK's on your account.

## What's in here

| Path | What it does |
| --- | --- |
| `Core.cs` | Reads `.sce` scenarios, applies target, per-bot and static-mode edits, and saves copies |
| `Online.cs` | Online search, Steam Workshop downloads/uploads, metadata verification and worker isolation |
| `App.cs`, `Window.xaml`, `Look.cs` | The WPF window, live preview, Spotlight Tour, motion and 512×512 cover generator |
| `build.ps1` | Builds standalone `Scenario Tweaker.exe` with embedded fonts and artwork |
| `Fonts/`, `RelicDagger.png`, `assets/` | Bundled `Grenze Gotisch` fonts (`OFL.txt`) and monochrome artwork |
| `test*.ps1` | Verification suites (`test.ps1` checks local scenarios without writing into KovaaK's) |

## Good to know

- Uploads include KovaaK's 12 leaderboard fields, including the MD5 checksum of the exact scenario file. The app checks that Steam returns the same fields before showing **Uploaded to Steam**. This confirms what Steam saved; KovaaK's registers a leaderboard once a score is played on the Workshop item.
- For online scores, select the Workshop version in KovaaK's. A matching local copy can interfere with the leaderboard. **Recycle local copy** moves that copy to the Windows Recycle Bin only when you click it. If the app finds an earlier upload by name, use **Open in Steam** to check it first.
- If an upload stops after Steam returns an item number, **Open in Steam** lets you check that item before trying again.
- Speed changes sideways movement, bounces, flying and dashes. Gravity is scaled to match so bounces keep their height. Scenarios where hidden launchers throw targets around may not change speed properly.
- Steam lookups, downloads and uploads run in a hidden short-lived worker (`--steam-worker`) that exits after each request, leaving KovaaK's free to launch while Scenario Tweaker stays open.
- This project is not made by or affiliated with KovaaK's.

## License

- Source code is licensed under the [MIT License](LICENSE).
- The bundled `Grenze Gotisch` font files in `Fonts/` are licensed under the [SIL Open Font License 1.1](Fonts/OFL.txt) (Copyright 2020 The Grenze Gotisch Project Authors).

# Scenario Tweaker

A small Windows app that makes edited copies of KovaaK's scenarios.

- Change target size, target speed, health (HP) and regen
- Tick several HP and regen values to make one copy of each combination
- Search your own scenarios, or all of KovaaK's online ones
- Upload a saved Tweaker copy to Steam Workshop as Private, Friends-only or Public
- The round timer and timescale are never changed
- Originals are never changed: every edit is saved as a new, renamed scenario

## Build it

You need Windows. The compiler it uses comes with Windows, so there is nothing to install.
In PowerShell, from this folder:

    powershell -ExecutionPolicy Bypass -File build.ps1

Then open `Scenario Tweaker.exe`. Online downloads need Steam running and KovaaK's on your account.

## What's in here

| File | What it does |
| --- | --- |
| `Core.cs` | Reads scenarios, changes the numbers, saves copies |
| `Online.cs` | Online search, Steam downloads and Workshop uploads |
| `App.cs`, `Window.xaml`, `Look.cs` | The window and how it looks |
| `test*.ps1` | Checks. `test.ps1` tries every scenario on your PC without saving to KovaaK's |

## Good to know

- Uploads include KovaaK's 12 leaderboard fields, including the MD5 checksum of the exact scenario file. The app checks that Steam returns the same fields before showing **Uploaded to Steam**. This confirms what Steam saved. It doesn't confirm that KovaaK's has registered a score.
- For online scores, select the Workshop version in KovaaK's. A matching local copy can interfere with the leaderboard. **Recycle local copy** moves that copy to the Windows Recycle Bin only when you click it. If the app finds an earlier upload by name, use **Open in Steam** to check it first.
- If an upload stops after Steam returns an item number, **Open in Steam** lets you check that item before trying again.
- Speed changes sideways movement, bounces, flying and dashes. Gravity is changed to match, so bounces keep their height.
- Scenarios where hidden launchers throw the target around may not change speed properly.
- Steam lookups, downloads and uploads run in a hidden copy of the app that exits after each request. Keeping the main window open leaves KovaaK's free to launch.
- This is an early version. It is not made by or connected to KovaaK's.

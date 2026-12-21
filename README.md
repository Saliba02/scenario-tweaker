# Scenario Tweaker

A small Windows app that makes edited copies of KovaaK's scenarios.

- Change target size, target speed, health (HP) and regen
- Tick several HP and regen values to make one copy of each combination
- Search your own scenarios, or all of KovaaK's online ones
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
| `Online.cs` | Online search and downloading through Steam |
| `App.cs`, `Window.xaml`, `Look.cs` | The window and how it looks |
| `test*.ps1` | Checks. `test.ps1` tries every scenario on your PC without saving to KovaaK's |

## Good to know

- Speed changes sideways movement, bounces, flying and dashes. Gravity is changed to match, so bounces keep their height.
- Scenarios where hidden launchers throw the target around may not change speed properly.
- Online fetches and uploads run in a hidden, short-lived copy of the app. Steam counts KovaaK's as running only for those few seconds, never while the window is open.
- This is an early version. It is not made by or connected to KovaaK's.

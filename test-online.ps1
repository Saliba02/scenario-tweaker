# Checks the online list and the Steam lookup. Needs internet and Steam open.
# Only asks for scenarios that are already on this PC, so it downloads nothing new. Uploads nothing.
$ErrorActionPreference = 'Stop'
$null = [Reflection.Assembly]::LoadFrom("$PSScriptRoot\Scenario Tweaker.exe")
$lib = [ScenarioTweaker.Library]::Find()
# Steam's own record of the processes it counts as a running game.
$steamLog = Join-Path (Get-ItemProperty HKCU:\Software\Valve\Steam).SteamPath 'logs\gameprocess_log.txt'
$logStart = (Get-Item -LiteralPath $steamLog).Length
$have = @{}; foreach ($s in $lib.List()) { if (-not $s.IsMine) { $have[$s.Name] = $s.Path } }
$names = @('Smoothsphere', 'Smoothsphere Viscose Easier', 'Controlsphere 90%', 'VT PatStrafe Intermediate') + ($have.Keys | Sort-Object { $_.GetHashCode() } | Select-Object -First 12)
$fails = 0
foreach ($n in $names) {
    $c = [Diagnostics.Stopwatch]::StartNew()
    try {
        $hit = [ScenarioTweaker.OnlineList]::Search($n, 0).Items | Where-Object Name -eq $n | Select-Object -First 1
        if (-not $hit) { Write-Output "not in online list: $n"; continue }
        $path = [ScenarioTweaker.SteamFetcher]::Fetch($lib.GameFolder, $n, [ScenarioTweaker.OnlineList]::Uploader($hit.OnlineId))
        if ($path -eq $have[$n]) { Write-Output "ok: $n ($($c.ElapsedMilliseconds) ms)" } else { Write-Output "other file: $n -> $path, had $($have[$n])" }
    }
    catch { $fails++; Write-Output "FAIL: $n - $($_.Exception.InnerException.Message)" }
}

# Read-only: find one item, then check one name the way an upload starts. Nothing is created.
$id = [ScenarioTweaker.SteamFetcher]::Locate($lib.GameFolder, 'Smoothsphere', 0)
if ($id) { Write-Output "ok: Smoothsphere is Workshop item $id" } else { $fails++; Write-Output 'FAIL: Smoothsphere not found on Steam Workshop' }
$check = [Collections.Generic.Dictionary[string,object]]::new()
$check['Command'] = 'check'; $check['Game'] = $lib.GameFolder; $check['Name'] = 'Smoothsphere'
$answer = [ScenarioTweaker.SteamWorker]::new().Run($check, $null)
if ($answer['Problem'] -like '*already*') { Write-Output "ok: name check: $($answer['Problem'])" } else { $fails++; Write-Output "FAIL: name check: $($answer['Problem'])" }
$finished = Get-Date

# Steam must only ever count the short-lived workers as KovaaK's, never this process.
$loaded = @([Diagnostics.Process]::GetCurrentProcess().Modules | Where-Object ModuleName -eq 'steam_api64.dll').Count
if ($loaded -or $env:SteamAppId -or $env:SteamGameId) { $fails++; Write-Output 'FAIL: this process loaded Steam or set its app ID' }
else { Write-Output "ok: this process ($PID) has no steam_api64.dll and no SteamAppId or SteamGameId" }
function Read-SteamLog {
    $file = [IO.File]::Open($steamLog, 'Open', 'Read', 'ReadWrite')
    try { if ($file.Length -ge $logStart) { $file.Position = $logStart }; (New-Object IO.StreamReader $file).ReadToEnd() -split "`r?`n" }
    finally { $file.Dispose() }
}
$deadline = $finished.AddSeconds(15)
do {
    Start-Sleep -Milliseconds 500
    $lines = @(Read-SteamLog | Where-Object { $_ -match 'AppID 824270 |Remove 824270 ' })
    $added = @{}; $gone = @{}
    foreach ($line in $lines) {
        $time = [DateTime]::ParseExact($line.Substring(1, 19), 'yyyy-MM-dd HH:mm:ss', $null)
        if ($line -match 'adding PID (\d+) as a tracked process .*Scenario Tweaker\.exe" --steam-worker') { $added[[int]$matches[1]] = $time }
        elseif ($line -match 'no longer tracking PID (\d+),') { $gone[[int]$matches[1]] = $time }
    }
    $open = @($added.Keys | Where-Object { -not $gone.ContainsKey($_) })
} while ($open.Count -and (Get-Date) -lt $deadline)
$lines | ForEach-Object { Write-Output ("steam: " + ($_ -replace '\d{17}', '<STEAMID>')) }
$longest = ($added.Keys | ForEach-Object { ($gone[$_] - $added[$_]).TotalSeconds } | Measure-Object -Maximum).Maximum
$last = ($gone.Values | Measure-Object -Maximum).Maximum
if (@(Read-SteamLog | Where-Object { $_ -match "PID $PID\b" }).Count -or -not $added.Count -or $open.Count -or $last -gt $finished.AddSeconds(2)) { $fails++; Write-Output 'FAIL: Steam tracked this process, or a worker stayed tracked' }
else { Write-Output "ok: Steam tracked $($added.Count) workers, never this process ($PID). Each stopped being KovaaK's within $longest s, the last as the run finished" }
if ($fails) { Write-Output "$fails failed"; exit 1 } else { Write-Output 'Finished with no failures' }

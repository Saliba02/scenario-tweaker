# Checks the online list and the Steam lookup. Needs internet and Steam open.
# -LocateOnly asks for a Workshop ID without any downloads or writes.
param([switch]$LocateOnly)
$ErrorActionPreference = 'Stop'
$app = [Reflection.Assembly]::LoadFrom("$PSScriptRoot\Scenario Tweaker.exe")
$lib = [ScenarioTweaker.Library]::Find()
# Steam's own record of the processes it counts as a running game.
$steamLog = Join-Path (Get-ItemProperty HKCU:\Software\Valve\Steam).SteamPath 'logs\gameprocess_log.txt'
$logStart = (Get-Item -LiteralPath $steamLog).Length
$fails = 0
function Test-HostIsolation {
    $current = [Diagnostics.Process]::GetCurrentProcess()
    try { $loaded = @($current.Modules | Where-Object ModuleName -eq 'steam_api64.dll').Count }
    finally { $current.Dispose() }
    if ($loaded -or $env:SteamAppId -or $env:SteamGameId) { throw 'FAIL: this process loaded Steam or set its app ID' }
}
Test-HostIsolation
$names = @()
if (!$LocateOnly) {
    $have = @{}; foreach ($s in $lib.List()) { if (-not $s.IsMine) { $have[$s.Name] = $s.Path } }
    $names = @('Smoothsphere', 'Smoothsphere Viscose Easier', 'Controlsphere 90%', 'VT PatStrafe Intermediate') + ($have.Keys | Sort-Object { $_.GetHashCode() } | Select-Object -First 12)
}
foreach ($n in $names) {
    $c = [Diagnostics.Stopwatch]::StartNew()
    try {
        $hit = [ScenarioTweaker.OnlineList]::Search($n, 0).Items | Where-Object Name -eq $n | Select-Object -First 1
        if (-not $hit) { Write-Output "not in online list: $n"; continue }
        $path = [ScenarioTweaker.SteamFetcher]::Fetch($lib.GameFolder, $n, [ScenarioTweaker.OnlineList]::Uploader($hit.OnlineId))
        if ($path -eq $have[$n]) { Write-Output "ok: $n ($($c.ElapsedMilliseconds) ms)" } else { Write-Output "other file: $n" }
    }
    catch { $fails++; Write-Output "FAIL: $n - $($_.Exception.InnerException.Message)" }
}

# Hold a separate Windows process handle so we can verify exit independently of Steam's log.
$active = [ScenarioTweaker.SteamWorker].GetField('active', 'NonPublic,Static')
$locate = [Delegate]::CreateDelegate([Func[string,string,uint64,uint64]], [ScenarioTweaker.SteamFetcher].GetMethod('Locate'))
$pending = $locate.BeginInvoke($lib.GameFolder, 'Smoothsphere', 0, $null, $null)
$worker = $null
while (!$pending.IsCompleted) {
    $child = $active.GetValue($null)
    if ($child -and !$worker) {
        $worker = [Diagnostics.Process]::GetProcessById($child.Id)
        $null = $worker.Handle
        if ($worker.MainModule.FileName -ne $app.Location) { throw 'FAIL: wrong worker executable' }
    }
    Test-HostIsolation
    Start-Sleep -Milliseconds 20
}
$id = $locate.EndInvoke($pending)
if (!$worker -or !$worker.HasExited -or $worker.ExitCode -ne 0) { throw 'FAIL: Locate did not finish in a separate worker' }
$workerId = $worker.Id
$worker.Dispose()
Write-Output "ok: Scenario Tweaker.exe worker PID $workerId exited with code 0 before Locate returned"
if ($id) { Write-Output "ok: Smoothsphere is Workshop item $id" } else { $fails++; Write-Output 'FAIL: Smoothsphere not found on Steam Workshop' }
if (!$LocateOnly) {
    $check = [Collections.Generic.Dictionary[string,object]]::new()
    $check['Command'] = 'check'; $check['Game'] = $lib.GameFolder; $check['Name'] = 'Smoothsphere'
    $answer = [ScenarioTweaker.SteamWorker]::new().Run($check, $null)
    if ($answer['Problem'] -like '*already*') { Write-Output "ok: name check: $($answer['Problem'])" } else { $fails++; Write-Output "FAIL: name check: $($answer['Problem'])" }
}
$finished = Get-Date

# Steam must only ever count the short-lived workers as KovaaK's, never this process.
Test-HostIsolation
Write-Output "ok: host PID $PID has no steam_api64.dll, SteamAppId or SteamGameId before, during or after Locate"
function Read-SteamLog {
    $file = [IO.File]::Open($steamLog, 'Open', 'Read', 'ReadWrite')
    try { if ($file.Length -ge $logStart) { $file.Position = $logStart }; (New-Object IO.StreamReader $file).ReadToEnd() -split "`r?`n" }
    finally { $file.Dispose() }
}
$deadline = $finished.AddSeconds(15)
$workerPattern = 'adding PID (\d+) as a tracked process .*' + [regex]::Escape($app.Location) + '" --steam-worker'
do {
    Start-Sleep -Milliseconds 500
    $lines = @(Read-SteamLog | Where-Object { $_ -match 'AppID 824270 |Remove 824270 ' })
    $added = @{}; $gone = @{}; $removed = $false
    foreach ($line in $lines) {
        $time = [DateTime]::ParseExact($line.Substring(1, 19), 'yyyy-MM-dd HH:mm:ss', $null)
        if ($line -match $workerPattern) { $added[[int]$matches[1]] = $time; $removed = $false }
        elseif ($line -match 'no longer tracking PID (\d+),' -and $added.ContainsKey([int]$matches[1])) { $gone[[int]$matches[1]] = $time }
        elseif ($line -match 'Remove 824270 from running list' -and $gone.ContainsKey($workerId)) { $removed = $true }
    }
    $open = @($added.Keys | Where-Object { -not $gone.ContainsKey($_) })
} while ((!$added.ContainsKey($workerId) -or $open.Count -or !$removed) -and (Get-Date) -lt $deadline)
$lines | Where-Object { $_ -match $workerPattern -or $_ -match 'no longer tracking PID|Remove 824270 from running list' } |
    ForEach-Object { Write-Output ('steam: ' + ($_ -replace '""[^"]+Scenario Tweaker.exe"', '""[path]\Scenario Tweaker.exe"' -replace '\d{17}', '<STEAMID>')) }
if ($lines -match "adding PID $PID\b") { throw "FAIL: Steam tracked host PID $PID" }
Write-Output "ok: Steam never added host PID $PID to AppID 824270"
if (!$added.ContainsKey($workerId)) { throw "FAIL: Steam did not log worker PID $workerId" }
if ($open.Count -or !$removed) {
    if (Get-Process -Name 'FPSAimTrainer*' -ErrorAction SilentlyContinue) { throw "BLOCKED: KovaaK's is running. Steam defers removal until the game exits." }
    throw 'FAIL: Steam did not log worker exit and removal of AppID 824270'
}
$longest = ($added.Keys | ForEach-Object { ($gone[$_] - $added[$_]).TotalSeconds } | Measure-Object -Maximum).Maximum
$last = ($gone.Values | Measure-Object -Maximum).Maximum
if ($last -gt $finished.AddSeconds(2)) { $fails++; Write-Output 'FAIL: Steam kept tracking a worker' }
else { Write-Output "ok: Steam workers tracked = $($added.Count), longest tracking time = $longest s. Steam removed KovaaK's as the run finished." }
if ($fails) { Write-Output "$fails failed"; exit 1 } else { Write-Output 'Finished with no failures' }

# Checks the online list and the Steam lookup. Needs internet and Steam open.
# Only asks for scenarios that are already on this PC, so it downloads nothing new.
$ErrorActionPreference = 'Stop'
$null = [Reflection.Assembly]::LoadFrom("$PSScriptRoot\Scenario Tweaker.exe")
$lib = [ScenarioTweaker.Library]::Find()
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
if ($fails) { Write-Output "$fails failed"; exit 1 } else { Write-Output 'Finished with no failures' }

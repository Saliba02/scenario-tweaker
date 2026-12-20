# Checks the editing code against every scenario on this PC.
# Only reads the KovaaK's folders; test copies go to a temporary folder.
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition ([IO.File]::ReadAllText("$PSScriptRoot\Core.cs")) -ReferencedAssemblies System.Core

$fails = 0
function Assert-That($ok, $what) { if (-not $ok) { $script:fails++; Write-Output "FAIL: $what" } }

$lib = [ScenarioTweaker.Library]::Find()
Assert-That $lib 'finds KovaaK''s'
$clock = [Diagnostics.Stopwatch]::StartNew()
$list = $lib.List()
$files = @(Get-ChildItem $lib.ScenarioFolder, $lib.WorkshopFolder -Recurse -File -Filter *.sce)
Write-Output "listed $($list.Count) of $($files.Count) files in $($clock.ElapsedMilliseconds) ms"
Assert-That ($list.Count -eq $files.Count) 'lists every file'

$latin = [Text.Encoding]::GetEncoding(28591)
$inv = [Globalization.CultureInfo]::InvariantCulture
$change = New-Object ScenarioTweaker.Change
$change.Size = 1.5; $change.Speed = 0.8
$allowed = '^(Name|Description|(Main|Proj)BB(Height|Radius|HeadRadius|HeadOffset)|MaxSpeed|MaxCrouchSpeed|Acceleration|AirAcceleration|Gravity|JumpVelocity|AirJumpVelocity|JetpackThrust|JetpackMaxZVelocity)='
$none = 0; $wrapped = 0; $compared = 0; $split = 0
foreach ($item in $list) {
    $s = [ScenarioTweaker.Scenario]::Load($item.Path)
    $picked = [ScenarioTweaker.Target[]]@($s.Targets | Where-Object Selected)
    if ($picked.Count -eq 0) { $none++; Write-Output "no target ticked by default: $($s.Name)" }

    $same = $latin.GetString($s.Build('X', (New-Object ScenarioTweaker.Change), $picked)) -split "`n"
    $new = $latin.GetString($s.Build('X', $change, $picked)) -split "`n"
    $shared = @($picked | Where-Object SharedWithPlayer)
    if (-not $shared) { Assert-That ($same.Count -eq $new.Count) "$($s.Name): same number of lines" }

    if ($s.WasWrapped) { $wrapped++ }
    else {
        # An unchanged copy must equal the original except for name and credit.
        $orig = $latin.GetString([IO.File]::ReadAllBytes($item.Path)) -split "`n"
        $d = @(Compare-Object $orig $same -CaseSensitive | Where-Object { $_.InputObject -notmatch '^(\xEF\xBB\xBF)?(Name|Description)=' })
        Assert-That ($d.Count -eq 0) "$($s.Name): unrelated lines changed"
    }
    if (-not $shared) { for ($i = 0; $i -lt $same.Count; $i++) {
        if ($same[$i] -cne $new[$i]) {
            $compared++
            Assert-That ($new[$i] -match $allowed) "$($s.Name): unexpected change on line $($i + 1)"
        }
    } }
    # Read the copy back and compare the numbers.
    $back = New-Object ScenarioTweaker.Scenario -ArgumentList (, $s.Build('X', $change, $picked))
    Assert-That ($back.Name -eq 'X') "$($s.Name): renamed"
    Assert-That (-not (@(Compare-Object $same $new) | Where-Object { $_.InputObject -match "^(Timelimit|Timescale)=" })) "$($s.Name): timer untouched"
    if ($shared) {
        # The player keeps the old character; only the bots' new one changes.
        $split++
        foreach ($a in $shared) {
            $b = @($back.Targets | Where-Object { $_.Name -like "$($a.Name) Target*" })
            Assert-That ($b.Count -eq 1 -and -not $b[0].SharedWithPlayer -and $b[0].Selected) "$($s.Name): bots moved to their own character"
            Assert-That ([Math]::Abs($b[0].Radius - $a.Radius * 1.5) -lt 0.001 -and [Math]::Abs($b[0].Speed - $a.Speed * 0.8) -lt 0.001) "$($s.Name): bots' numbers"
            Assert-That (-not @($back.Targets | Where-Object Name -eq $a.Name)) "$($s.Name): no bot still uses the player's character"
        }
        $gone = @(Compare-Object $same $new | Where-Object { $_.SideIndicator -eq '<=' -and $_.InputObject -notmatch '^CharacterProfile=' })
        if ($shared.Count -eq $picked.Count) { Assert-That ($gone.Count -eq 0) "$($s.Name): player's own numbers unchanged" }
        continue
    }
    Assert-That ($back.Targets.Count -eq $s.Targets.Count) "$($s.Name): same characters"
    # HP and regen, on their own copy.
    $c = New-Object ScenarioTweaker.Change; $c.Health = 1.3; $c.Regen = 0.5;
    $hb = New-Object ScenarioTweaker.Scenario -ArgumentList (, $s.Build('X', $c, $picked))
    Assert-That ($hb.Damage -eq $s.Damage) "$($s.Name): weapon unchanged"
    for ($i = 0; $i -lt $s.Targets.Count; $i++) {
        $a = $s.Targets[$i]; $b = $hb.Targets[$i]
        $hp = $a.Health; $rg = $a.Regen
        if ($a.Selected) { $hp = $a.Health * 1.3; if ($a.Regen -ge 0) { $rg = $hp * 0.5 } }
        Assert-That ([Math]::Abs($b.Health - $hp) -lt 0.001 -and [Math]::Abs($b.Regen - $rg) -lt 0.001) "$($s.Name) / $($a.Name): health $($b.Health) regen $($b.Regen)"
    }
    for ($i = 0; $i -lt $s.Targets.Count; $i++) {
        $a = $s.Targets[$i]; $b = $back.Targets[$i]
        $k = 1; $v = 1; if ($a.Selected) { $k = 1.5; $v = 0.8 }
        Assert-That ([Math]::Abs($b.Radius - $a.Radius * $k) -lt 0.001 -and [Math]::Abs($b.Height - $a.Height * $k) -lt 0.001) "$($s.Name) / $($a.Name): size"
        Assert-That ([Math]::Abs($b.Speed - $a.Speed * $v) -lt 0.001) "$($s.Name) / $($a.Name): speed"
    }
}
Write-Output "wrapped files: $wrapped, changed lines checked: $compared, scenarios with nothing ticked: $none, player and bots separated: $split"

# Saving: never overwrites, and bad names are refused.
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("st-" + [guid]::NewGuid())
$t = New-Object ScenarioTweaker.Library $tmp
$null = $t.Save('One', [byte[]](1, 2, 3))
$refused = $false; try { $null = $t.Save('One', [byte[]](9)) } catch { $refused = $true }
Assert-That $refused 'refuses to overwrite'
$none2 = New-Object 'System.Collections.Generic.List[ScenarioTweaker.ScenarioInfo]'
foreach ($bad in '', ' ', 'a/b', '..\x', 'One', ("caf" + [char]0xE9), 'CON', 'x.') { Assert-That ($t.NameProblem($bad, $none2)) "refuses the name '$bad'" }
Assert-That ($null -eq $t.NameProblem('Smoothsphere 50% Bigger', $none2)) 'accepts a normal name'

if ($fails) { Write-Output "$fails checks failed"; exit 1 } else { Write-Output 'All checks passed' }

# Checks the editing code against every scenario on this PC.
# Only reads the KovaaK's folders; test copies go to a temporary folder.
param([switch]$DeleteOnly)
$ErrorActionPreference = 'Stop'
$core = [IO.File]::ReadAllText("$PSScriptRoot\Core.cs")

$fails = 0
function Assert-That($ok, $what) { if (-not $ok) { $script:fails++; Write-Output "FAIL: $what" } }

if ($DeleteOnly) {
    # Compile cleanup into this test only. The app has no permanent delete operation.
    Add-Type -ReferencedAssemblies System.Core -TypeDefinition ($core + @'
namespace ScenarioTweaker
{
    public static class BinTest
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.U1)]
        public static extern bool CreateSymbolicLink(string link, string target, int flags);

        public static bool VetoesPermanentDelete()
        {
            var sink = new RecycleBin(() => true);
            return sink.PreDeleteItem(0, IntPtr.Zero) < 0 && sink.PreDeleteItem(0x80, IntPtr.Zero) == 0 &&
                new RecycleBin(() => false).PreDeleteItem(0x80, IntPtr.Zero) < 0;
        }

        public static bool ShellHonorsVeto(ScenarioInfo copy, byte[] expected)
        {
            bool called = false;
            var item = RecycleBin.Move(copy.Path, () => { called = true; return false; });
            if (item != null) CheckAndRemove(new DeleteResult { Item = copy, BinItem = item }, expected);
            return called && item == null && File.ReadAllBytes(copy.Path).SequenceEqual(expected);
        }

        public static void CheckAndRemove(DeleteResult result, byte[] expected)
        {
            IShellItem item = result.BinItem;
            if (item == null) throw new Exception(result.Problem ?? "No Recycle Bin item returned.");
            string path;
            item.GetDisplayName(0x80058000, out path); // SIGDN_FILESYSPATH
            if (!Regex.IsMatch(path, @"(?i)^[A-Z]:\\\$Recycle\.Bin\\[^\\]+\\\$R[^\\]+\.sce$") ||
                !File.ReadAllBytes(path).SequenceEqual(expected))
                throw new Exception("Returned item isn't the unique test file. Refusing cleanup.");
            string metadata = Path.Combine(Path.GetDirectoryName(path), "$I" + Path.GetFileName(path).Substring(2));
            byte[] record = File.ReadAllBytes(metadata);
            int offset = BitConverter.ToInt64(record, 0) == 1 ? 24 : 28;
            string original = Encoding.Unicode.GetString(record, offset, record.Length - offset).TrimEnd('\0');
            if (!string.Equals(original, result.Item.Path, StringComparison.OrdinalIgnoreCase))
                throw new Exception("Recovery record doesn't belong to the test file.");
            bool arrived = !File.Exists(result.Item.Path);
            var operation = (IFileOperation)new FileOperation();
            try
            {
                operation.SetOperationFlags(RecycleBin.FOF_NO_UI);
                operation.DeleteItem(item, null); // only the exact item from PostDeleteItem
                int hr = operation.PerformOperations();
                bool aborted;
                operation.GetAnyOperationsAborted(out aborted);
                // Some Shell versions remove only the payload. Remove its matching recovery
                // record only if the payload is gone and the verified record is unchanged.
                if (!File.Exists(path) && File.Exists(metadata) && File.ReadAllBytes(metadata).SequenceEqual(record))
                    File.Delete(metadata);
                if (hr < 0 || aborted || File.Exists(path) || File.Exists(metadata))
                    throw new Exception("The test item was not completely removed from the Recycle Bin.");
            }
            finally { Marshal.ReleaseComObject(operation); }
            if (!arrived || !result.Recycled) throw new Exception("Recycle Bin move was not confirmed.");
        }
    }
}
'@)
    function Check-Delete($ok, $what) {
        if (-not $ok) { throw "FAIL: $what" }
        Write-Output "ok: $what"
    }
    $id = 'st-delete-' + [guid]::NewGuid()
    $tmp = [IO.Path]::Combine([IO.Path]::GetTempPath(), $id)
    $lib = [ScenarioTweaker.Library]::new($tmp)
    $folder = $lib.ScenarioFolder
    $bin = Join-Path $tmp 'mock-bin'
    $junction = Join-Path $folder 'redirect'
    $link = Join-Path $folder 'linked.sce'
    $ascii = [Text.Encoding]::ASCII
    $original = "Name=Original`r`nDescription=Practice`r`nTimelimit=45`r`nTimescale=1.0`r`n"
    $credit = '(Edited copy of "Original" by Player, made with Scenario Tweaker)'
    $old = $ascii.GetBytes("Name=Historical`nDescription=Practice $credit`n")
    $change = [ScenarioTweaker.Change]::new()
    $targets = [ScenarioTweaker.Target[]]@()
    try {
        $null = New-Item -ItemType Directory -Force $folder, $lib.WorkshopFolder, $bin, "$folder-backup"
        $source = $lib.Save('Original', $ascii.GetBytes($original))
        $scenario = [ScenarioTweaker.Scenario]::Load($source)
        $history = $lib.Save('Historical', $old)
        $wrapped = $ascii.GetBytes("Name=Wrapped`r`nDescription=$credit`r`n")
        $null = $lib.Save('Wrapped', ([byte[]](0xE6,0xAC,0x5B,0xF5,1,0,0,0) + [BitConverter]::GetBytes($wrapped.Length) + $wrapped + 0))
        $bare = [ScenarioTweaker.Scenario]::new($ascii.GetBytes("Name=Bare`nTimelimit=45`nTimescale=1.0`n[Bot Profile]`nDescription=Other`n"))
        $added = $lib.SaveCopy($bare, 'Added', $change, $targets)
        $new = $lib.SaveCopy($scenario, 'New', $change, $targets)
        $other = $lib.Save('Unrelated', $ascii.GetBytes("Name=Unrelated`nDescription=Someone else, made with Scenario Tweaker)`n[Bot Profile]`nDescription=$credit`n"))
        $workshop = Join-Path $lib.WorkshopFolder 'Workshop.sce'
        [IO.File]::WriteAllBytes($workshop, $old)
        $list = $lib.List()
        $copies = @($list | Where-Object MadeByTweaker)
        Check-Delete ($new.MadeByTweaker -and $added.MadeByTweaker -and ($copies.Name -join ',') -eq 'Added,Historical,New,Wrapped') 'historical, wrapped, new and description-less sources produce recognized copies'
        Check-Delete ([IO.File]::ReadAllText($added.Path).Contains("Timelimit=45`nTimescale=1.0`nDescription=")) 'missing description added to header without changing the clock'
        $calls = [Collections.Generic.List[string]]::new()
        $unexpected = [Func[string,bool]]{ param($path) $calls.Add($path); return $false }
        $denied = $lib.Delete([ScenarioTweaker.ScenarioInfo[]]@($list | Where-Object { !$_.MadeByTweaker }), $unexpected)
        Check-Delete ($denied.Count -eq 3 -and !($denied | Where-Object Recycled) -and $calls.Count -eq 0 -and (Test-Path -LiteralPath $other)) 'original, unrelated credit and stamped Workshop entry refused'

        # Give every unsafe path the very same bytes and trusted list entry as an eligible copy.
        $candidate = $copies | Where-Object Name -eq Historical
        $sibling = "$folder-backup\Historical.sce"
        $wrong = "$folder\Historical.txt"
        [IO.File]::WriteAllBytes($sibling, $old)
        [IO.File]::WriteAllBytes($wrong, $old)
        $null = New-Item -ItemType Junction -Path $junction -Target $lib.WorkshopFolder
        if (![ScenarioTweaker.BinTest]::CreateSymbolicLink($link, $workshop, 2)) { throw 'Could not create the temporary symbolic link.' }
        $paths = $workshop, $sibling, $wrong, "$folder\..\Scenarios\Historical.sce", "$junction\Workshop.sce", $link
        foreach ($path in $paths) {
            $candidate.Path = $path
            $result = $lib.Delete([ScenarioTweaker.ScenarioInfo[]]@($candidate), $unexpected)
            if ($result[0].Recycled -or $calls.Count -or ![IO.File]::Exists($path)) { throw 'Unsafe path reached the recycler.' }
        }
        $candidate.Path = $history
        Check-Delete ($lib.List().Count -eq $list.Count) 'Workshop, sibling folder, wrong extension, traversal, junction and symlink refused, files intact'
        Check-Delete ([ScenarioTweaker.BinTest]::VetoesPermanentDelete()) 'Shell vetoes a missing recycle flag or changed file'

        $batch = [ScenarioTweaker.ScenarioInfo[]]@(1..60 | ForEach-Object { $lib.SaveCopy($scenario, "Copy $_", $change, $targets) })
        $move = [Func[string,bool]]{ param($path)
            if ([IO.Path]::GetDirectoryName($path) -ne $folder) { throw 'Not a temporary copy.' }
            [IO.File]::Move($path, (Join-Path $bin ([IO.Path]::GetFileName($path))))
            return $true
        }
        $results = $lib.Delete($batch, $move)
        Check-Delete (@($results | Where-Object Recycled).Count -eq 60 -and @(Get-ChildItem -LiteralPath $bin -File).Count -eq 60 -and [IO.File]::ReadAllText($source) -ceq $original) '60 of 60 moved to the test bin, original unchanged'

        $mixed = [ScenarioTweaker.ScenarioInfo[]]@('Locked','Missing','Replaced','Edited','Unavailable','Denied','Good' | ForEach-Object { $lib.SaveCopy($scenario, $_, $change, $targets) })
        [IO.File]::Move($mixed[1].Path, "$tmp\missing.sce")
        [IO.File]::WriteAllText($mixed[2].Path, $original)
        [IO.File]::AppendAllText($mixed[3].Path, 'Edited=1')
        $partial = [Func[string,bool]]{ param($path)
            $calls.Add([IO.Path]::GetFileNameWithoutExtension($path))
            if ($path -like '*Unavailable.sce') { return $false }
            if ($path -like '*Denied.sce') { throw [UnauthorizedAccessException]::new() }
            return $move.Invoke($path)
        }
        $lock = [IO.File]::Open($mixed[0].Path, 'Open', 'Read', 'None')
        try { $results = $lib.Delete($mixed, $partial) } finally { $lock.Dispose() }
        Check-Delete (($calls -join ',') -eq 'Unavailable,Denied,Good' -and ($results.Recycled -join ',') -eq 'False,False,False,False,False,False,True' -and
            $results[0].Problem -like '*in use*' -and $results[1].Problem -like '*missing*' -and $results[2].Problem -like '*changed*' -and
            [IO.File]::ReadAllText($mixed[2].Path) -ceq $original -and [IO.File]::Exists($mixed[4].Path) -and [IO.File]::Exists($mixed[5].Path) -and
            [IO.File]::Exists("$bin\Good.sce")) 'locked, missing, replaced, edited, unavailable and denied skipped, last copy moved'

        $one = $lib.SaveCopy($scenario, $id, $change, $targets)
        $expected = [IO.File]::ReadAllBytes($one.Path)
        Check-Delete ([ScenarioTweaker.BinTest]::ShellHonorsVeto($one, $expected)) 'real Windows Shell honors the veto before moving the file'
        $result = $lib.Delete([ScenarioTweaker.ScenarioInfo[]]@($one))
        function Count-TestItems {
            $shellBin = (New-Object -ComObject Shell.Application).NameSpace(10)
            return @($shellBin.Items() | Where-Object { $_.Name -eq $id -or $_.Name -eq "$id.sce" }).Count
        }
        try { $arrived = Count-TestItems }
        finally { [ScenarioTweaker.BinTest]::CheckAndRemove($result[0], $expected) }
        Check-Delete ($arrived -eq 1 -and ![IO.File]::Exists($one.Path) -and (Count-TestItems) -eq 0) '1 real Windows Recycle Bin item verified and removed, zero test items left'
    }
    finally {
        if ([IO.Directory]::Exists($junction)) { [IO.Directory]::Delete($junction) }
        if ([IO.File]::Exists($link)) { [IO.File]::Delete($link) }
        if ([IO.Directory]::Exists($tmp)) { [IO.Directory]::Delete($tmp, $true) }
    }
    Write-Output 'All checks passed'
    exit 0
}

Add-Type -TypeDefinition $core -ReferencedAssemblies System.Core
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
$allowed = '^(Name|Description|(Main|Proj)BB(Height|Radius|HeadRadius|HeadOffset)|MaxSpeed|MaxCrouchSpeed|MaxAirSpeed|StopSpeed|StopSpeedThreshold|(Crouching|Air)?Acceleration|BrakingDeceleration|Gravity|JumpVelocity(Min|Max)?|AirJumpVelocity|TerminalVelocity|Flight(Velocity|Accel)(Up|Down)|JetpackThrust|JetpackMaxZVelocity|MainVelocity|UpVelocity)='
$none = 0; $wrapped = 0; $compared = 0; $split = 0; $bounces = 0; $dash = 0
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
            $compared++; if ($new[$i] -match "^(MainVelocity|UpVelocity)=") { $dash++ }
            Assert-That ($new[$i] -match $allowed) "$($s.Name): unexpected change on line $($i + 1)"
        }
    } }
    # Bounces: jump speed changes by 0.8 and gravity by 0.8 squared, so the height stays the same.
    if (-not $shared) {
        $text0 = $same -join "`n"; $text1 = $new -join "`n"
        $c0 = [regex]::Matches($text0, '(?ms)^\[Character Profile\].*?(?=^\[|\z)'); $c1 = [regex]::Matches($text1, '(?ms)^\[Character Profile\].*?(?=^\[|\z)')
        for ($i = 0; $i -lt $c0.Count; $i++) {
            $get = { param($b, $k) $m = [regex]::Match($b, "(?m)^$k=(-?[\d.]+)"); if ($m.Success) { [double]::Parse($m.Groups[1].Value, $inv) } else { 0 } }
            $name = [regex]::Match($c0[$i].Value, '(?m)^Name=([^\r\n]*)').Groups[1].Value.Trim()
            $on = [bool]@($picked | Where-Object { $latin.GetString([Text.Encoding]::UTF8.GetBytes($_.Name)) -eq $name -or $_.Name -eq $name })
            foreach ($k in 'JumpVelocity', 'JumpVelocityMin', 'JumpVelocityMax', 'FlightVelocityUp', 'Gravity') {
                $f = 1; if ($on) { $f = 0.8; if ($k -eq 'Gravity') { $f = 0.64 } }
                $bounces++
                Assert-That ([Math]::Abs((& $get $c1[$i].Value $k) - (& $get $c0[$i].Value $k) * $f) -lt 0.001) "$($s.Name) / ${name}: $k"
            }
        }
    }
    # Read the copy back and compare the numbers.
    $back = New-Object ScenarioTweaker.Scenario -ArgumentList (, $s.Build('X', $change, $picked))
    Assert-That ($back.Name -eq 'X') "$($s.Name): renamed"
    Assert-That $back.MadeByTweaker "$($s.Name): copy carries Tweaker credit"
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
Write-Output "wrapped files: $wrapped, changed lines checked: $compared, scenarios with nothing ticked: $none, player and bots separated: $split, bounce and flight numbers checked: $bounces, dash speeds changed: $dash"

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

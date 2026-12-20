# Drives the real window off-screen against a practice folder, and saves pictures of it.
param([string]$Shots = [IO.Path]::GetTempPath())
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$null = [Reflection.Assembly]::LoadFrom("$PSScriptRoot\Scenario Tweaker.exe")
$script:fails = 0
function Assert-That($ok, $what) { if ($ok) { Write-Output "ok: $what" } else { $script:fails++; Write-Output "FAIL: $what" } }
function Wait-Ui($ms) {
    $f = New-Object Windows.Threading.DispatcherFrame
    $t = New-Object Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ $f.Continue = $false; $t.Stop() }.GetNewClosure()); $t.Start()
    [Windows.Threading.Dispatcher]::PushFrame($f)
}
function Save-Shot($name) {
    $c = $w.Content; $b = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$w.ActualWidth), ([int]$w.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $v = New-Object Windows.Media.DrawingVisual; $d = $v.RenderOpen()
    $d.DrawRectangle($w.Background, $null, (New-Object Windows.Rect 0, 0, $w.ActualWidth, $w.ActualHeight)); $d.Close()
    $b.Render($v); $b.Render($c)
    $p = New-Object Windows.Media.Imaging.PngBitmapEncoder; $p.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($b))
    $s = [IO.File]::Create("$Shots\$name.png"); $p.Save($s); $s.Close()
}
function Press($b) { $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }

# Real clicks happen on the window's own thread; make this script's clicks do the same.
[Threading.SynchronizationContext]::SetSynchronizationContext((New-Object Windows.Threading.DispatcherSynchronizationContext ([Windows.Threading.Dispatcher]::CurrentDispatcher)))
$real = [ScenarioTweaker.Library]::Find()
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('stw-' + [guid]::NewGuid())
$lib = New-Object ScenarioTweaker.Library $tmp
$null = New-Item -ItemType Directory -Force $lib.ScenarioFolder, $lib.WorkshopFolder
Get-ChildItem $real.WorkshopFolder -Recurse -File -Filter *.sce | Where-Object Name -ne "Smoothsphere Viscose Easier.sce" | ForEach-Object { Copy-Item -LiteralPath $_.FullName "$($lib.WorkshopFolder)\$($_.Directory.Name)-$($_.Name)" }

$view = New-Object ScenarioTweaker.MainView $lib
$w = $view.Window; $w.WindowStartupLocation = 'Manual'; $w.Left = -6000; $w.Top = 0; $w.ShowActivated = $false; $w.ShowInTaskbar = $false
$w.Show(); Wait-Ui 2500
Save-Shot '1-start'
$list = $w.FindName('Scenarios'); $create = $w.FindName('Create'); $name = $w.FindName('CopyName'); $status = $w.FindName('Status')
Assert-That ($list.Items.Count -gt 300) "list is filled ($($list.Items.Count))"
$w.FindName('Search').Text = 'smoothsphere'; Wait-Ui 200
$list.SelectedItem = @($list.Items | Where-Object Name -eq 'Smoothsphere')[0]; Wait-Ui 300
Assert-That (-not $create.IsEnabled) 'nothing to create at 100%'
$w.FindName('SizeSlider').Value = 151; $w.FindName('SpeedBox').Text = '80'; Wait-Ui 400
Assert-That ($name.Text -eq 'Smoothsphere 50% Bigger 20% Slower') "suggested name: $($name.Text)"
Save-Shot '2-edit'
Press $create; Wait-Ui 300
Save-Shot '3-done'
$made = Join-Path $lib.ScenarioFolder 'Smoothsphere 50% Bigger 20% Slower.sce'
Assert-That (Test-Path -LiteralPath $made) 'copy was saved'
$t = [IO.File]::ReadAllText($made)
Assert-That ($t -match 'MainBBRadius=34\.5' -and $t -match '(?m)^MaxSpeed=1200\.0' -and $t -match '(?m)^Timelimit=60\.0' -and $t -match '(?m)^Timescale=1\.0') 'size up, speed down, timer the same'
Write-Output "status: $($status.Text)"
$w.FindName('SizeBox').Text = '150,5'; Wait-Ui 100; Assert-That ($name.Text -like '*50.5% Bigger*') 'accepts a comma in numbers'
$w.FindName('SizeBox').Text = 'abc'; Wait-Ui 100; Assert-That (-not $create.IsEnabled) "bad number: $($status.Text)"
$w.FindName('SizeBox').Text = '150'; Wait-Ui 100; Assert-That (-not $create.IsEnabled) "same name again: $($status.Text)"
$name.Text = 'My own name'; $w.FindName('SizeBox').Text = '70'; Wait-Ui 100; Assert-That ($name.Text -eq 'My own name' -and $create.IsEnabled) 'keeps a name I typed'
$w.FindName('Search').Text = 'WhisphereRawControl 80'; Wait-Ui 200; $list.SelectedIndex = 0; Wait-Ui 300
Save-Shot '4-many'
$w.Width = 860; $w.Height = 640; Wait-Ui 300; Save-Shot '5-small'
$w.FindName('Search').Text = '1wall6targets TE'; Wait-Ui 200; $list.SelectedIndex = 0; Wait-Ui 300
Save-Shot '6-static'
# HP and regen: tick values, get one copy per combination.
Press ($w.FindName("Reset")); $w.Width = 1120; $w.Height = 860
function Open-Local($n) { $w.FindName("Search").Text = $n; Wait-Ui 200; $list.SelectedItem = @($list.Items | Where-Object Name -eq $n)[0]; Wait-Ui 300 }
function Tick($row, $text) { $c = @($w.FindName($row).Children | Where-Object Content -eq $text)[0]; $c.IsChecked = -not $c.IsChecked; Press $c; Wait-Ui 100 }
$name.Text = ""; Open-Local "tamTargetSwitch Smooth Easy"
Tick "HealthChips" "200%"; Assert-That ($name.Text -eq "tamTargetSwitch Smooth Easy 200% HP") "one tick: $($name.Text)"
Write-Output ("from: " + $w.FindName("BeforeInfo").Text.Replace("`n", " | ")); Write-Output ("to:   " + $w.FindName("AfterInfo").Text.Replace("`n", " | "))
Tick "HealthChips" "50%"; Tick "RegenChips" "50%"; Tick "RegenChips" "80%"; Tick "RegenChips" "100%"; Save-Shot "11-variants"
Assert-That ($create.Content -eq "Create 6 copies" -and $name.Text -eq "tamTargetSwitch Smooth Easy") "2 x 3 ticks: $($create.Content)"
Press $create; Wait-Ui 300; Write-Output "status: $($status.Text)"
$made = @(Get-ChildItem $lib.ScenarioFolder -Filter "tamTargetSwitch Smooth Easy*" | ForEach-Object BaseName); Assert-That ($made.Count -eq 6) ($made -join "; ")
$t = [IO.File]::ReadAllText((Join-Path $lib.ScenarioFolder "tamTargetSwitch Smooth Easy 200% HP 50% Regen.sce"))
Assert-That ($t -match "(?m)^MaxHealth=100\.0" -and $t -match "(?m)^HealthRegenPerSec=50\.0" -and $t -match "(?m)^Timelimit=45\.599998") "HP and regen were saved, timer unchanged"
$w.FindName("RegenOther").Text = "25"; Wait-Ui 100; Assert-That ($create.Content -eq "Create 2 copies") "typed value adds only new copies: $($status.Text)"
$w.FindName("RegenOther").Text = "abc"; Wait-Ui 100; Assert-That (-not $create.IsEnabled) "bad regen: $($status.Text)"
Press ($w.FindName("Reset")); Wait-Ui 100; Assert-That ($create.Content -eq "Create copy" -and -not $create.IsEnabled) "reset clears the ticks"
foreach ($v in "20%","50%","80%","90%","110%","130%","150%") { Tick "HealthChips" $v }; foreach ($v in "10%","20%","30%","40%","50%","60%","70%","80%","90%") { Tick "RegenChips" $v }
Assert-That (-not $create.IsEnabled) "too many: $($status.Text)"; Press ($w.FindName("Reset"))
Open-Local "Whisphere"; Assert-That (-not $w.FindName("HealthChips").IsEnabled) "invincible: $($w.FindName("Note").Text)"; Save-Shot "13-immortal"
$w.Width = 1100; $w.Height = 760; Open-Local "1w3ts reload"; Tick "HealthChips" "200%"; Save-Shot "12-small"; Tick "HealthChips" "200%"
# Online: the practice folder has no Smoothsphere Viscose Easier, so the app must ask Steam for it.
# (It is already on this PC, so Steam downloads nothing new.)
function Wait-For($test, $s) { $c = [Diagnostics.Stopwatch]::StartNew(); while (-not (& $test) -and $c.Elapsed.TotalSeconds -lt $s) { Wait-Ui 100 } }
$w.Width = 1040; $w.Height = 720
$w.FindName("Search").Text = ""; $w.FindName("Online").IsChecked = $true
Wait-For { $list.Items.Count -gt 0 } 20
Assert-That ($list.Items.Count -eq 50) "online list shows the most played ($($w.FindName("Count").Text))"
Press ($w.FindName("Refresh")); Wait-For { $list.Items.Count -gt 50 } 20
Assert-That ($list.Items.Count -eq 100) "Show more works"
Wait-Ui 200; Save-Shot "8-online"
$w.FindName("Search").Text = "smoothsphere viscose"; Wait-Ui 600; Wait-For { $list.Items.Count -gt 0 } 20
Assert-That (@($list.Items | Where-Object { $_.Name -notmatch "smoothsphere" -or $_.Name -notmatch "viscose" }).Count -eq 0) "every result has both words"
$w.FindName("Search").Text = "goated smoothbot"; Wait-Ui 600; Wait-For { $list.Items.Count -gt 0 } 20
Assert-That (@($list.Items | Where-Object Name -eq "SmoothBot Invincible Goated").Count -ge 1) "finds words that are apart ($($list.Items.Count) results)"
$w.FindName("Search").Text = "smoothsphere viscose"; Wait-Ui 600; Wait-For { $list.Items.Count -gt 0 } 20
$pick = @($list.Items | Where-Object Name -eq "Smoothsphere Viscose Easier")[0]
$list.SelectedItem = $pick; Wait-Ui 100; Wait-For { $w.FindName("EmptyTitle").Text -notlike "Getting*" } 20
Assert-That ($w.FindName("EmptyTitle").Text -like "Couldn*") "explains when Steam's part is missing: $($w.FindName("EmptyText").Text)"
$lib.GetType().GetProperty("GameFolder").GetSetMethod($true).Invoke($lib, @($real.GameFolder)) | Out-Null
$list.SelectedItem = $null; Wait-Ui 100; $list.SelectedItem = $pick; Wait-Ui 100; Save-Shot "9-getting"
Wait-For { $w.FindName("Editor").Visibility -eq "Visible" } 60; Wait-Ui 300
Assert-That ($w.FindName("Title").Text -eq "Smoothsphere Viscose Easier") "online scenario opens by itself"
$w.FindName("SizeBox").Text = "130"; $w.FindName("SpeedBox").Text = "90"; Wait-Ui 200; Press $create; Wait-Ui 300; Save-Shot "10-online-done"
Assert-That (Test-Path -LiteralPath "$($lib.ScenarioFolder)\Smoothsphere Viscose Easier 30% Bigger 10% Slower.sce") "copy of an online scenario is saved"
$w.FindName("Search").Text = "zzqqxxzzqq"; Wait-Ui 600; Wait-For { $w.FindName("Count").Text -ne "Searching..." } 20
Assert-That ($w.FindName("Count").Text -eq "Nothing found") "says when nothing is found"
$w.FindName("Search").Text = ""; $w.FindName("Local").IsChecked = $true; Wait-Ui 600
Assert-That ($list.Items.Count -gt 300 -and $w.FindName("Refresh").Content -eq "Refresh") "back to this PC"
$w.Close()
$w2 = [ScenarioTweaker.MainView]::new($null).Window; $w = $w2; $w.WindowStartupLocation = 'Manual'; $w.Left = -6000; $w.ShowActivated = $false; $w.Show(); Wait-Ui 400; Save-Shot '7-notfound'; $w.Close()
if ($fails) { Write-Output "$fails checks failed"; exit 1 } else { Write-Output 'All checks passed' }

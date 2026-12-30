# Drives the real window off-screen against a practice folder, and saves pictures of it.
param([string]$Shots = [IO.Path]::GetTempPath(), [switch]$EntryPoint)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
function Test-DisplayFont($window, $context) {
    foreach ($weight in 'Normal','Medium','SemiBold') {
        $face = [Windows.Media.Typeface]::new($window.FontFamily, 'Normal', $weight, 'Normal')
        $glyph = $null
        if (!$face.TryGetGlyphTypeface([ref]$glyph) -or $glyph.FamilyNames.Values -notcontains 'Grenze Gotisch' -or
            $glyph.Weight.ToString() -ne $weight -or $glyph.FontUri.Scheme -ne 'pack') { throw "Missing embedded Grenze Gotisch $weight" }
        "ok: $context resolves Grenze Gotisch $weight ($($glyph.FontUri))"
    }
}
# ExecuteAssembly makes the real EXE the entry assembly. Use a fresh process so WPF's resource
# assembly and font caches cannot mask a failure in the LoadFrom host below.
if ($EntryPoint) {
    $null = [Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Send, [Action]{
        $application = [Windows.Application]::Current
        try {
            $window = $application.MainWindow
            $window.WindowStartupLocation = 'Manual'; $window.Left = -6000; $window.ShowActivated = $false; $window.ShowInTaskbar = $false
            $entry = [Reflection.Assembly]::GetEntryAssembly()
            if ($entry.GetName().Name -ne 'Scenario Tweaker' -or $entry -ne [Windows.Application]::ResourceAssembly) { throw 'Wrong resource assembly' }
            $script:results = Test-DisplayFont $window 'Scenario Tweaker.exe'
        }
        catch { $script:failure = $_ }
        finally { $application.Shutdown() }
    })
    $exitCode = [AppDomain]::CurrentDomain.ExecuteAssembly("$PSScriptRoot\Scenario Tweaker.exe")
    if ($failure) { throw $failure }
    if ($exitCode -or !$results) { throw 'Standalone font check did not run' }
    $results
    exit 0
}
powershell -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -EntryPoint
if ($LASTEXITCODE) { throw 'Standalone font check failed' }
. "$PSScriptRoot\test.ps1" -UploadFixture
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
    $c = $w.Content; $b = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$c.ActualWidth), ([int]$c.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $v = New-Object Windows.Media.DrawingVisual; $d = $v.RenderOpen()
    $d.DrawRectangle($w.Background, $null, (New-Object Windows.Rect 0, 0, $c.ActualWidth, $c.ActualHeight)); $d.Close()
    $b.Render($v); $b.Render($c)
    $p = New-Object Windows.Media.Imaging.PngBitmapEncoder; $p.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($b))
    $s = [IO.File]::Create("$Shots\$name.png"); $p.Save($s); $s.Close()
}
function Press($b) { $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Wait-For($test, $s) { $c = [Diagnostics.Stopwatch]::StartNew(); while (-not (& $test) -and $c.Elapsed.TotalSeconds -lt $s) { Wait-Ui 100 } }

# Real clicks happen on the window's own thread; make this script's clicks do the same.
[Threading.SynchronizationContext]::SetSynchronizationContext((New-Object Windows.Threading.DispatcherSynchronizationContext ([Windows.Threading.Dispatcher]::CurrentDispatcher)))
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('stw-' + [guid]::NewGuid())
$lib = New-Object ScenarioTweaker.Library $tmp
$bin = Join-Path $tmp 'mock-bin'
try {
$null = New-Item -ItemType Directory -Force $lib.ScenarioFolder, $lib.WorkshopFolder, $bin
# Real scenario sections in an isolated library, independent of anyone's subscriptions.
function Add-PracticeScenario($title, $folder = $lib.WorkshopFolder, $speed = '1500.0', $time = '60.0', $invincible = 'false', $targets = 1, $shape = 'Spheroid', $height = '46.0', $radius = '23.0', $category = 'FullyAuto') {
    $scenario = @"
Name=$title
AuthorsTag=Player
Description=Track the target and keep your aim steady.
Timelimit=$time
Timescale=1.0
PlayerCharacters=Player
InvincibleBots=$invincible
[Character Profile]
Name=Player
WeaponProfileNames=Rifle
[Weapon Profile]
Name=Rifle
DamagePerShot=10
TimeBetweenShots=0.1
Category=$category
"@
    for ($i = 1; $i -le $targets; $i++) {
        $scenario += @"

[Bot Profile]
Name=Bot $i
CharacterProfile=Target $i
[Character Profile]
Name=Target $i
MainBBType=$shape
MainBBHeight=$height
MainBBRadius=$radius
MaxSpeed=$speed
MaxHealth=50.0
HealthRegenPerSec=0.0
"@
    }
    [IO.File]::WriteAllText((Join-Path $folder "$title.sce"), $scenario)
}
Add-PracticeScenario 'Smoothsphere'
Add-PracticeScenario 'WhisphereRawControl 80' -targets 4
Add-PracticeScenario 'Tall capsule' -shape 'Capsule' -height '92.0'
Add-PracticeScenario 'Centering I 180' -shape 'Capsule' -height '320.0' -radius '10.0'
Add-PracticeScenario 'DeceptiveStrafes' -targets 4 -shape 'Capsule' -height '190.0' -radius '22.0'
Add-PracticeScenario '1wall6targets TE' -speed '0.0'
Add-PracticeScenario 'tamTargetSwitch Smooth Easy' -time '45.599998'
Add-PracticeScenario 'Whisphere' -invincible 'true'
Add-PracticeScenario '1w3ts reload' -speed '0.0' -targets 3 -category SemiAuto
$staticName = 'VT 1w3ts Intermediate S5'
Add-PracticeScenario $staticName -speed '0.0' -category SemiAuto
Add-PracticeScenario 'Local original' -folder $lib.ScenarioFolder
$longName = 'Wide strafes and smooth tracking advanced practice 30% Bigger 10% Slower 200% HP 100% Regen'
Add-PracticeScenario $longName
foreach ($i in 1..300) { Add-PracticeScenario ('Practice {0:000}' -f $i) }
Add-PracticeScenario 'Smoothsphere Viscose Easier' -folder $tmp

# Supply rows at the HTTP boundary so the app still does the paging and multi-word filtering.
Add-TestCode @'
using System;
using System.Linq;
using ScenarioTweaker;

public class PracticeOnline
{
    public string Download;
    public bool Ready;
    public int Fetches;
    public Func<string, int, OnlinePage> Search { get { return (words, page) => OnlineList.Search(words, page, Ask); } }
    public Func<string, ScenarioInfo, string> Fetch { get { return Get; } }

    static OnlinePage Ask(string words, int page, int size)
    {
        var matches = new[] { "Smoothsphere Viscose Easier", "Smoothsphere", "Viscose", "SmoothBot Invincible Goated", "Goated", "SmoothBot" }
            .Concat(Enumerable.Range(1, 120).Select(i => "Practice " + i.ToString("000")))
            .Select((title, i) => new ScenarioInfo { OnlineId = i+1, Name = title, Author = "Player", Plays = 1000-i })
            .Where(s => s.Name.IndexOf(words, StringComparison.OrdinalIgnoreCase) >= 0).ToList();
        return new OnlinePage { Total = matches.Count, Items = matches.Skip(page * size).Take(size).ToList() };
    }

    string Get(string game, ScenarioInfo item)
    {
        Fetches++;
        if (!Ready) throw new OnlineException("The Steam part of KovaaK's is missing.");
        if (item.Name != "Smoothsphere Viscose Easier" || item.OnlineId != 1) throw new OnlineException("Wrong item.");
        return Download;
    }
}
'@
$online = [PracticeOnline]::new()
$online.Download = Join-Path $tmp 'Smoothsphere Viscose Easier.sce'
$steam = [TestWorkshop]::new()

$script:unavailable = $null
$view = [ScenarioTweaker.MainView]::new($lib, [Func[string,bool]]{
    param($path)
    if ([IO.Path]::GetDirectoryName($path) -ne $lib.ScenarioFolder) { throw 'Expected a practice copy.' }
    if ($path -eq $script:unavailable) { return $false }
    [IO.File]::Move($path, (Join-Path $bin ([IO.Path]::GetFileName($path))))
    return $true
}, $steam.Uploader(), $steam.Opener(), $online.Search, $online.Fetch)
$w = $view.Window; $w.WindowStartupLocation = 'Manual'; $w.Left = -6000; $w.Top = 0; $w.ShowActivated = $false; $w.ShowInTaskbar = $false
$w.Show(); Wait-Ui 2500
Save-Shot '1-start'
Save-Shot '21-hybrid-empty'
Save-Shot '26-gothic-empty'
Test-DisplayFont $w 'PowerShell LoadFrom'
foreach ($key in 'Local','Online','MyTweaks','Search','Scenarios','MadeByTweaker','EmptyTitle','Title','Dithered','Solid',
                 'CopyName','Create','Upload','Delete','UploadHeading','DeleteQuestion','RecycleLocal','OpenSteam') {
    Assert-That ($w.FindName($key).FontFamily -eq $w.FontFamily) "$key inherits the display family"
}
$list = $w.FindName('Scenarios'); $create = $w.FindName('Create'); $name = $w.FindName('CopyName'); $status = $w.FindName('Status')
$upload = $w.FindName('Upload'); $panel = $w.FindName('UploadDialog')
$submit = $w.FindName('ConfirmUpload'); $back = $w.FindName('CancelUpload'); $openSteam = $w.FindName('OpenSteam')
$recycleLocal = $w.FindName('RecycleLocal')
$agreement = $w.FindName('OpenAgreement'); $message = $w.FindName('UploadStatus')
function Press-Key([Windows.Input.Key]$code, $source = $w) {
    $key = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($w), 0, $code)
    $key.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent
    $source.RaiseEvent($key)
}
function Press-Escape { Press-Key Escape }
function Bounds-Of($element) {
    $element.TransformToAncestor($w.Content).TransformBounds([Windows.Rect]::new($element.RenderSize))
}
Assert-That (!$w.FindName('GuideOverlay').IsVisible -and $w.FindName('GuideButton').IsVisible) 'existing constructors keep the Guide manual'
Assert-That ($list.Items.Count -gt 300) "list is filled ($($list.Items.Count))"
$local = $w.FindName('Local'); $tweaks = $w.FindName('MyTweaks'); $search = $w.FindName('Search')
$hint = $w.FindName('SearchHint'); $count = $w.FindName('Count'); $refresh = $w.FindName('Refresh')

# Shimmer: a picked row gets a bright rim, a halo, a light inside its outline and a 3 px nudge.
# The light only moves while the window is in front. Windows animations are switched on here, and off for one check.
$motion = $view.GetType().GetField('motion', 'Instance,NonPublic').GetValue($view)
$motionType = $motion.GetType()
$animations = $motionType.GetField('Animations', 'Static,NonPublic'); $windowsAnimations = $animations.GetValue($null)
$animations.SetValue($null, [Func[bool]]{ $true })
function Ticking { $motionType.GetProperty('Ticking', [Reflection.BindingFlags]'Instance,NonPublic').GetValue($motion) }
function In-Front($on) { $w.GetType().GetMethod($(if ($on) { 'OnActivated' } else { 'OnDeactivated' }), [Reflection.BindingFlags]'Instance,NonPublic').Invoke($w, @([EventArgs]::Empty)) }
function Part($c, $n) { $c.Template.FindName($n, $c) }
function Row-Of($item) { $list.ItemContainerGenerator.ContainerFromItem($item) }
function Look-Of($c) {
    $moves = (Part $c 'root').RenderTransform.Children
    [pscustomobject]@{ Wash = (Part $c 'wash').Opacity; Band = (Part $c 'band').Opacity; Halo = (Part $c 'halo').Opacity
        Rim = (Part $c 'rim').BorderBrush.Color; Scale = $moves[0].ScaleX; X = $moves[1].X
        Light = (Part $c 'wash').Background; Drift = (Part $c 'band').Background.RelativeTransform.Children[1] }
}
function Is-Quiet($c) { $l = Look-Of $c
    $l.Wash -eq 0 -and $l.Band -eq 0 -and $l.Halo -eq 0 -and $l.Rim.A -eq 0 -and $l.X -eq 0 -and $l.Scale -eq 1 -and !$l.Light.HasAnimatedProperties -and !$l.Drift.HasAnimatedProperties }
function Realized { if ($list.Items.Count) { @(0..($list.Items.Count - 1) | ForEach-Object { $list.ItemContainerGenerator.ContainerFromIndex($_) } | Where-Object { $_ }) } else { @() } }
$lock = [Windows.Media.Color]::FromRgb(0xD4, 0xD4, 0xD8)
$pick = @($list.Items | Where-Object Name -eq 'Practice 004')[0]
$editor = $w.FindName('Editor')
$dagger = $w.FindName('RelicDagger')
$art = $w.FindName('StageArt')
Assert-That ($dagger.Opacity -eq 1 -and !$art.IsVisible) 'only the full-brightness dagger appears on the empty screen'
Assert-That ($w.FindName('Empty').IsVisible -and $dagger.IsVisible -and $dagger.Source.IsFrozen -and $dagger.Source.PixelWidth -eq 512 -and
    $dagger.Source.PixelHeight -eq 512 -and !$editor.IsVisible -and !$name.IsVisible -and $w.FindName('EmptyTitle').IsVisible -and
    $w.FindName('EmptyText').IsVisible -and $upload.IsVisible -and !$upload.IsEnabled -and $create.IsVisible -and !$create.IsEnabled -and
    !$w.FindName('PickFolder').IsVisible) 'empty state centers the embedded dagger with disabled dock actions'
$list.SelectedItem = $pick
$settling = $editor.HasAnimatedProperties -and $editor.RenderTransform.HasAnimatedProperties -and $w.FindName('Title').Text -eq 'Practice 004' -and $editor.IsVisible
Wait-Ui 400
Assert-That ($settling -and $editor.Opacity -eq 1 -and $editor.RenderTransform.Y -eq 0 -and !$editor.HasAnimatedProperties -and !$editor.RenderTransform.HasAnimatedProperties) 'opening a scenario shows its data at once while the editor fades up and settles, then rests exactly in place'
Assert-That (!$w.FindName('Empty').IsVisible -and !$dagger.IsVisible -and !$w.FindName('Art') -and !$w.FindName('EmptyText').IsVisible -and
    $name.IsVisible -and $status.IsVisible -and $editor.IsVisible) 'opening a scenario hides the empty artwork and shows the editor'
function Assert-StageArt {
    $origin = $art.TranslatePoint([Windows.Point]::new(0, 0), $editor)
    $stage = $editor.RowDefinitions[1]
    Assert-That ($art.IsVisible -and $art.Opacity -eq 0.16 -and !$art.IsHitTestVisible -and !$art.HasAnimatedProperties -and
        [object]::ReferenceEquals($art.Source, $dagger.Source) -and $art.Stretch -eq 'Uniform' -and $art.Parent -eq $editor -and
        [Windows.Controls.Grid]::GetRow($art) -eq 1 -and [Windows.Controls.Grid]::GetColumnSpan($art) -eq 2 -and
        [Math]::Abs($origin.X + $art.ActualWidth / 2 - $editor.ColumnDefinitions[1].Offset) -le 1 -and $art.ActualHeight -gt 0 -and
        $art.ClipToBounds -and $origin.Y -ge $stage.Offset -and $origin.Y + $art.ActualHeight -le $editor.RowDefinitions[2].Offset) 'shared 16% dagger is centered on the divider, clipped above sliders and ignores input'
}
Assert-StageArt
foreach ($key in 'Before','After','BeforeInfo','AfterInfo','Dithered','Solid') {
    $layer = $w.FindName($key)
    while ($layer -and $layer.Parent -ne $editor) { $layer = $layer.Parent }
    Assert-That ($layer -and [Windows.Controls.Panel]::GetZIndex($layer) -gt [Windows.Controls.Panel]::GetZIndex($art)) "$key sits above the stage art"
}
$mono = 'Cascadia Mono, Consolas'
foreach ($key in 'SizeBox','SpeedBox','HealthOther','RegenOther') {
    Assert-That ($w.FindName($key).FontFamily.Source -eq $mono) "$key keeps tabular numbers"
}
foreach ($key in 'BeforeInfo','AfterInfo') {
    $presenter = [Windows.Media.VisualTreeHelper]::GetChild($w.FindName($key), 0)
    $facts = [Windows.Media.VisualTreeHelper]::GetChild($presenter, 0)
    $families = $facts.Children | ForEach-Object { $_.FontFamily.Source }
    Assert-That (($families -join '|') -eq (@($w.FontFamily.Source, $mono) * 5 -join '|')) "$key uses Grenze Gotisch labels and monospace values"
    Assert-That ($facts.FindName('missLabel').Visibility -eq 'Collapsed' -and $facts.FindName('missValue').Visibility -eq 'Collapsed') "$key hides the miss label and value without Never Miss"
}
foreach ($key in 'HealthChips','RegenChips') {
    $chips = $w.FindName($key)
    $labels = if ($key -eq 'HealthChips') { '20|50|80|90|110|130|150|200|300' } else { '10|20|30|40|50|60|70|80|90|100' }
    Assert-That ($chips -is [Windows.Controls.Primitives.UniformGrid] -and $chips.Columns -eq 5 -and
        ($chips.Children.Content -join '|') -ceq $labels) "$key shows the numeric presets in five columns"
    Assert-That (!($chips.Children | Where-Object { $_.FontFamily.Source -ne $mono })) "$key keeps monospace presets"
}
$row = Row-Of $pick; $root = Part $row 'root'
$order = @('halo', 'b', 'wash', 'band', 'rim') | ForEach-Object { $root.Children.IndexOf((Part $row $_)) }
Assert-That (($order -join ',') -eq '0,1,2,3,4' -and !(Part $row 'wash').IsHitTestVisible -and !(Part $row 'band').IsHitTestVisible -and
    (Part $row 'rim').Child -is [Windows.Controls.ContentPresenter] -and $root.LayoutTransform -eq [Windows.Media.Transform]::Identity -and
    $row.LayoutTransform -eq [Windows.Media.Transform]::Identity) 'row light layers sit under the text, ignore the mouse, and rows move only with RenderTransform'
$l = Look-Of $row
Assert-That ($l.Wash -eq 1 -and $l.Band -eq 1 -and $l.Halo -eq 1 -and $l.Rim -eq $lock -and $l.X -eq 3 -and $l.Scale -eq 1 -and $l.Light.Opacity -eq 0.3 -and
    !$l.Light.HasAnimatedProperties -and !$l.Drift.HasAnimatedProperties -and (Ticking) -eq 0) 'a selected row lights its rim, halo and fill and rests 3 px right at 100%, still while the window is behind others'
$scroller = $root; while ($scroller -isnot [Windows.Controls.ScrollContentPresenter]) { $scroller = [Windows.Media.VisualTreeHelper]::GetParent($scroller) }
$box = $root.TransformToAncestor($scroller).TransformBounds([Windows.Rect]::new(-2, -2, $root.ActualWidth + 4, $root.ActualHeight + 4))
$popped = $root.ActualWidth * 0.009
Assert-That ($box.Left - $popped -ge 0 -and $box.Right + $popped -le $scroller.ActualWidth) "the nudged, popped row and its halo fit inside the list ($([Math]::Round($box.Left - $popped, 1)) to $([Math]::Round($box.Right + $popped, 1)) of $($scroller.ActualWidth) px)"
In-Front $true; Wait-Ui 300
$x = $l.Drift.X; Wait-Ui 400
Assert-That ((Ticking) -eq 1 -and $l.Light.HasAnimatedProperties -and $l.Drift.HasAnimatedProperties -and $l.Drift.X -ne $x -and
    $l.Light.Opacity -ge 0.23 -and $l.Light.Opacity -le 0.375) "in front, only the selected row shimmers (band drifted $([Math]::Round($x, 3)) to $([Math]::Round($l.Drift.X, 3)))"
In-Front $false
$x = $l.Drift.X; $tone = $l.Light.Opacity; Wait-Ui 400
Assert-That ((Ticking) -eq 0 -and !$l.Light.HasAnimatedProperties -and !$l.Drift.HasAnimatedProperties -and $l.Drift.X -eq $x -and
    $l.Light.Opacity -eq $tone -and (Look-Of $row).Wash -eq 1) 'behind other windows the shimmer pauses where it is'
In-Front $true; Wait-Ui 300
Assert-That ((Ticking) -eq 1 -and $l.Light.HasAnimatedProperties -and $l.Drift.HasAnimatedProperties -and $l.Drift.X -ne $x) 'back in front it resumes'
$hp = @($w.FindName('HealthChips').Children | Where-Object Content -eq '200')[0]
$rg = @($w.FindName('RegenChips').Children | Where-Object Content -eq '50')[0]
$hp.IsChecked = $true; Press $hp; $rg.IsChecked = $true; Press $rg; Wait-Ui 500
$chip = Look-Of $hp
Assert-That ((Ticking) -eq 3 -and $chip.Wash -eq 0.8 -and $chip.Halo -eq 1 -and $chip.Rim -eq [Windows.Media.Colors]::White -and $chip.Light.GradientStops[1].Color -eq [Windows.Media.Color]::FromArgb(0x11, 9, 9, 11) -and
    $chip.Light.HasAnimatedProperties -and $create.IsEnabled) 'ticked chips shimmer with a faint dark tint on white, beside the selected row'
Save-Shot '19-shimmer-selected'
Press ($w.FindName('Reset')); Wait-Ui 400
Assert-That ((Ticking) -eq 1 -and (Is-Quiet $hp) -and (Is-Quiet $rg)) 'unticked chips go quiet and stop'
$list.UnselectAll(); Wait-Ui 400
Assert-That ((Is-Quiet $row) -and (Ticking) -eq 0) 'deselecting fades the row back and stops its shimmer'
$list.SelectedItem = $pick; Wait-Ui 400
$old = Look-Of (Row-Of $pick)
Assert-That ($old.Light.HasAnimatedProperties -and $old.Drift.HasAnimatedProperties -and (Ticking) -eq 1) 'the selected row shimmers before scrolling'
$list.ScrollIntoView($list.Items[$list.Items.Count - 1]); Wait-Ui 500
$shown = Realized
Assert-That ($null -eq (Row-Of $pick) -and $shown.Count -gt 5 -and !($shown | Where-Object { !$_.IsSelected -and !(Is-Quiet $_) }) -and
    !$old.Light.HasAnimatedProperties -and !$old.Drift.HasAnimatedProperties -and (Ticking) -eq 0) "scrolling the selected row away stops its light, leaves no reused row glowing and nothing ticking ($($shown.Count) rows on screen)"
$list.ScrollIntoView($pick); Wait-Ui 500
$row = Row-Of $pick; $l = Look-Of $row
Assert-That ($l.Wash -eq 1 -and $l.Halo -eq 1 -and $l.X -eq 3 -and $l.Rim -eq $lock -and $l.Light.HasAnimatedProperties -and (Ticking) -eq 1 -and
    @(Realized | Where-Object { !$_.IsSelected -and !(Is-Quiet $_) }).Count -eq 0) 'scrolling back lights and shimmers only the selected row again'
$tweaks.IsChecked = $true; Wait-Ui 400
Assert-That (!$l.Light.HasAnimatedProperties -and !$l.Drift.HasAnimatedProperties -and (Ticking) -eq 0 -and (Realized).Count -eq 0) 'switching tabs stops the lit row and leaves nothing ticking'
$local.IsChecked = $true; Wait-Ui 400
$animations.SetValue($null, [Func[bool]]{ $false })
$list.SelectedItem = $pick
$row = Row-Of $pick; $l = Look-Of $row
Assert-That ($l.Wash -eq 1 -and $l.Band -eq 0 -and $l.Light.Opacity -eq 0.3 -and $l.Halo -eq 1 -and $l.Rim -eq $lock -and $l.X -eq 3 -and $l.Scale -eq 1 -and
    !$l.Light.HasAnimatedProperties -and (Ticking) -eq 0) 'with Windows animations off a selected row shows a still light, rim and nudge at once'
$list.UnselectAll()
Assert-That ((Is-Quiet $row) -and (Ticking) -eq 0) 'with Windows animations off deselecting is instant too'
$animations.SetValue($null, [Func[bool]]{ $true })
In-Front $false
$tweaks.IsChecked = $true
Assert-That ($list.Items.Count -eq 0 -and $count.Text -eq '0 tweaks') 'My tweaks starts empty with only originals and Workshop downloads on disk'
$local.IsChecked = $true
$list.SelectedItem = @($list.Items | Where-Object Name -eq 'Local original')[0]
Assert-That ($list.SelectedItem.IsMine -and $upload.IsVisible -and !$upload.IsEnabled) 'a local original has no upload action'
$w.FindName('Search').Text = 'smoothsphere'; Wait-Ui 200
$list.SelectedItem = @($list.Items | Where-Object Name -eq 'Smoothsphere')[0]; Wait-Ui 300
Assert-That (!$list.SelectedItem.IsMine -and $upload.IsVisible -and !$upload.IsEnabled) 'a Workshop download has no upload action'
Assert-That (-not $create.IsEnabled) 'nothing to create at 100%'
$w.FindName('SizeSlider').Value = 151; $w.FindName('SpeedBox').Text = '80'; Wait-Ui 400
Assert-That ($name.Text -eq 'Smoothsphere 50% Bigger 20% Slower') "suggested name: $($name.Text)"
function Tick-Bars($node) {
    if ($node -is [Windows.Controls.Primitives.TickBar]) { $node }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($node); $i++) {
        Tick-Bars ([Windows.Media.VisualTreeHelper]::GetChild($node, $i))
    }
}
foreach ($key in 'SizeSlider', 'SpeedSlider') {
    $slider = $w.FindName($key)
    $thumb = (Part $slider 'PART_Track').Thumb
    Assert-That ($slider.IsVisible -and $slider.TickPlacement -eq 'None' -and @(Tick-Bars $slider).Count -eq 0 -and
        $thumb.ActualWidth -eq 16) "$key has a dual-bar thumb and no tick bars"
}
Assert-That ($name.ToolTip -ceq 'Name of your copy' -and $status.TextTrimming -eq 'CharacterEllipsis' -and
    $status.ToolTip -ceq $status.Text -and !$w.FindName('TargetsPanel').IsVisible) 'single target keeps the compact footer and full status tooltip'
$dither = $w.FindName('Dithered'); $solid = $w.FindName('Solid')
function Layers($side) { $w.FindName($side).Children | Where-Object { $_ -is [Windows.Shapes.Rectangle] } }
function Lit-Ticks($side) { $w.FindName($side).Children | Where-Object { $_.Clip -is [Windows.Media.RectangleGeometry] } }
function Tracks-Ball($side) {
    $ball = $w.FindName("Ball$side")
    $lit = Lit-Ticks $side
    $lit.IsVisible -and $lit.Data.IsFrozen -and $lit.Clip.Rect.X -eq $ball.RenderTransform.X -and $lit.Clip.Rect.Width -eq $ball.Width
}
Assert-That ($dither.IsChecked -and !$solid.IsChecked) 'Dithered is the default target style'
$initial = @{}
foreach ($side in 'Before','After') {
    $layers = @(Layers $side)
    $initial[$side] = $layers[-1].RenderTransform.X
    Assert-That ($layers.Count -eq 5 -and $layers[-1] -eq $w.FindName("Ball$side") -and
        !($layers | Where-Object { !$_.IsVisible -or $_.RenderTransform -isnot [Windows.Media.TranslateTransform] -or
            $_.Fill -isnot [Windows.Media.ImageBrush] -or !$_.Fill.ImageSource.IsFrozen -or
            [Windows.Media.RenderOptions]::GetBitmapScalingMode($_) -ne 'NearestNeighbor' }) -and (Tracks-Ball $side)) "$side has four dithered trails, a frozen target above them and a lit width ruler"
}
$beforeInk = $w.FindName('BallBefore').Fill
$afterInk = $w.FindName('BallAfter').Fill
foreach ($ink in $beforeInk,$afterInk) {
    $image = $ink.ImageSource
    $dots = [int[]]::new($image.PixelWidth * $image.PixelHeight)
    $image.CopyPixels($dots, 4 * $image.PixelWidth, 0)
    Assert-That ($dots -contains 0xFF09090B -and $dots -contains 0) 'unlit dither pixels mask the dagger while the outside stays transparent'
}
In-Front $true; Wait-Ui 260
# Capture both styles on the same frame near mid-travel, where all four steps are distinct.
Wait-For { [Math]::Abs($w.FindName('BallBefore').RenderTransform.X + 28 - $w.FindName('Before').ActualWidth / 2) -lt 35 } 3
In-Front $false
foreach ($side in 'Before','After') {
    $xNow = $w.FindName("Ball$side").RenderTransform.X
    Assert-That ($xNow -ne $initial[$side] -and $xNow -ne [Math]::Round($xNow) -and (Tracks-Ball $side) -and
        @((Layers $side) | ForEach-Object { $_.RenderTransform.X } | Sort-Object -Unique).Count -eq 5) "$side ruler and stepped trail follow fractional target motion"
}
Assert-That ($beforeInk -eq $w.FindName('BallBefore').Fill -and $afterInk -eq $w.FindName('BallAfter').Fill) 'motion reuses both bitmap brushes'
Save-Shot '22-hybrid-editor-dithered'
Save-Shot '27-gothic-editor-dithered'
$solid.IsChecked = $true; Wait-Ui 100
foreach ($side in 'Before','After') {
    $layers = @(Layers $side)
    $expectedInk = if ($side -eq 'Before') { '#FF8E8E96' } else { '#FFFFFFFF' }
    Assert-That ($solid.IsChecked -and !$dither.IsChecked -and $layers.Count -eq 5 -and
        !($layers | Where-Object { !$_.IsVisible -or $_.Fill.Color.ToString() -ne $expectedInk -or $_.RadiusX -ne $_.Width / 2 }) -and
        $layers[0].Opacity -eq 0.06 -and $layers[1].Opacity -eq 0.11 -and $layers[2].Opacity -eq 0.20 -and
        $layers[3].Opacity -eq 0.34 -and $layers[4].Opacity -eq 1 -and (Tracks-Ball $side)) "$side switches to solid with four fading steps"
}
Save-Shot '23-hybrid-editor-solid'
Assert-StageArt
Save-Shot '28-gothic-editor-solid'
$dither.IsChecked = $true; Wait-Ui 100
Assert-That ($w.FindName('BallAfter').Fill.ImageSource.IsFrozen -and $w.FindName('BallBefore').Fill.ImageSource.IsFrozen) 'switching back restores dithered targets'
Save-Shot '2-edit'
Press $create; Wait-Ui 300
Save-Shot '3-done'
$made = Join-Path $lib.ScenarioFolder 'Smoothsphere 50% Bigger 20% Slower.sce'
Assert-That (Test-Path -LiteralPath $made) 'copy was saved'
$t = [IO.File]::ReadAllText($made)
Assert-That ($t -match 'MainBBRadius=34\.5' -and $t -match '(?m)^MaxSpeed=1200\.0' -and $t -match '(?m)^Timelimit=60\.0' -and $t -match '(?m)^Timescale=1\.0') 'size up, speed down, timer the same'
Write-Output "status: $($status.Text)"
Assert-That ($upload.IsVisible -and $upload.IsEnabled -and $upload.ToolTip -ceq $name.Text -and $list.SelectedItem.Name -eq 'Smoothsphere') 'one new copy has a shortcut beside the success message'
Press ($w.FindName('GuideButton')); Press ($w.FindName('GuideTicks').Children[5])
Assert-That ($w.FindName('GuideOverlay').IsVisible -and $upload.IsEnabled) 'the upload shortcut stays available in the tour'
Press $upload; Wait-Ui 150
Press ($w.FindName('GuideButton'))
Assert-That (!$w.FindName('GuideOverlay').IsVisible) 'upload closes the tour and prevents reopening it'
Assert-That ($panel.IsVisible -and !$w.FindName('Main').IsEnabled -and $w.FindName('UploadName').Text -ceq 'Smoothsphere 50% Bigger 20% Slower' -and
    $w.FindName('UploadDescription') -is [Windows.Controls.TextBlock] -and $w.FindName('UploadDescription').Text -ceq 'Track the target and keep your aim steady. (Edited copy of "Smoothsphere" by Player, made with Scenario Tweaker)' -and
    $w.FindName('UploadPrivate').IsChecked -and $submit.Content -eq 'Upload privately' -and $back.IsDefault -and !$submit.IsDefault) 'shortcut previews the saved scenario and credit, defaults to private and Cancel'
Save-Shot '16-upload'
Assert-That ($recycleLocal.Visibility -eq 'Collapsed') 'no recycle action before submitting'
$w.FindName('UploadFriends').IsChecked = $true
Assert-That ($submit.Content -eq 'Upload for friends') 'friends-only label'
$w.FindName('UploadPublic').IsChecked = $true
Assert-That ($submit.Content -eq 'Upload publicly') 'public label'
Press-Escape
Assert-That (!$panel.IsVisible -and $steam.Inits -eq 0 -and $steam.Creates -eq 0) 'Escape cancels without contacting Steam'
Press $upload
Assert-That ($w.FindName('UploadPrivate').IsChecked -and $submit.Content -eq 'Upload privately') 'reopening restores Private'
$steam.Pause = $true
Press $submit; Press $submit
Wait-For { $message.Text -like '*25%' } 5
Press-Escape; Press $back
Assert-That ($panel.IsVisible -and !$upload.IsEnabled -and !$back.IsEnabled -and !$submit.IsVisible -and !$recycleLocal.IsVisible -and $message.Text -like '*25%' -and $steam.Creates -eq 1) 'progress is visible, Escape and repeated clicks cannot interrupt or duplicate the upload'
$steam.Pause = $false
Wait-For { $back.IsEnabled } 5
Assert-That ($openSteam.IsVisible -and !$agreement.IsVisible -and !$submit.IsVisible -and $message.Text -like '*online scores*Workshop version*local copy*' -and
    $steam.Title -ceq 'Smoothsphere 50% Bigger 20% Slower' -and $steam.Visibility -eq 'Private' -and $steam.Reads -eq 1 -and $steam.Shutdowns -eq 1 -and
    [IO.File]::ReadAllText($made) -ceq $t) 'verified upload keeps the saved copy and explains online scoring'
Save-Shot '17-upload-done'
Wait-Ui 350
$card = $panel.Children[0]
$right = 0
$fits = $card.ActualWidth -le $panel.ActualWidth -and $card.ActualHeight -le $panel.ActualHeight
foreach ($button in @($back, $recycleLocal, $openSteam)) {
    $pos = $button.TranslatePoint([Windows.Point]::new(0, 0), $card)
    if ($button -eq $back) { $top = $pos.Y; $left = $pos.X }
    $fits = $fits -and $button.IsVisible -and $button.IsEnabled -and $pos.X -ge $right -and $pos.Y -eq $top -and
        $pos.Y -ge 0 -and $pos.Y + $button.ActualHeight -le $card.ActualHeight -and $button.ActualWidth -gt 0 -and
        $button.ActualWidth -ge $button.DesiredSize.Width - $button.Margin.Left - $button.Margin.Right
    $right = $pos.X + $button.ActualWidth
}
Assert-That ($fits -and $right -le $card.ActualWidth -and $recycleLocal.Content -ceq 'Recycle local copy' -and
    $recycleLocal.Style -eq $back.Style -and (Part $recycleLocal 'band') -and (Part $recycleLocal 'rim')) "Close, Recycle local copy and Open in Steam fit one row ($left to $right of $($card.ActualWidth) px) with the shimmer style"
Assert-That ($w.FindName('UploadHeading').Text -ceq 'Uploaded to Steam' -and $message.Text -like '*leaderboard*') 'the success dialog explains the optional cleanup'
Save-Shot '20-upload-done-recycle'
Save-Shot '25-hybrid-upload-done'
Save-Shot '30-gothic-upload-done'
Press $openSteam; Press $submit
Assert-That ($steam.Opened -eq 1 -and $steam.Link -eq ('steam://url/CommunityFilePage/' + [TestWorkshop]::Item) -and $steam.Creates -eq 1) 'opens the exact item through the injected link handler, no resubmit'
Press $back
Press $upload; Press $submit
Assert-That ($panel.IsVisible -and $openSteam.IsVisible -and $recycleLocal.IsVisible -and !$submit.IsVisible -and $steam.Creates -eq 1) 'reopening a private upload keeps its link and recycle action without creating a duplicate'
Press $back
$w.FindName('SizeBox').Text = '150,5'; Wait-Ui 100; Assert-That ($name.Text -like '*50.5% Bigger*') 'accepts a comma in numbers'
Assert-That ($upload.IsVisible -and !$upload.IsEnabled) 'editing clears the previous success shortcut'
$w.FindName('SizeBox').Text = 'abc'; Wait-Ui 100; Assert-That (-not $create.IsEnabled) "bad number: $($status.Text)"
$w.FindName('SizeBox').Text = '150'; Wait-Ui 100; Assert-That (-not $create.IsEnabled) "same name again: $($status.Text)"
$name.Text = 'My own name'; $w.FindName('SizeBox').Text = '70'; Wait-Ui 100; Assert-That ($name.Text -eq 'My own name' -and $create.IsEnabled) 'keeps a name I typed'
$w.FindName('Search').Text = 'WhisphereRawControl 80'; Wait-Ui 200; $list.SelectedIndex = 0; Wait-Ui 300
Assert-That ($w.FindName('TargetsList').Items.Count -eq 4 -and $w.FindName('TargetsPanel').IsVisible) 'multiple targets open together'
Save-Shot '4-many'
$w.Width = 860; $w.Height = 640; Wait-Ui 300; Save-Shot '5-small'
Assert-StageArt
$search.Text = 'Wide strafes'; $list.SelectedIndex = 0; Wait-Ui 300
$title = $w.FindName('Title')
$rowText = [Windows.Media.VisualTreeHelper]::GetChild((Part (Row-Of $list.SelectedItem) 'rim').Child, 0).Children[0]
Assert-That ($rowText.Text -ceq $longName -and $rowText.TextWrapping -eq 'Wrap' -and $rowText.ActualHeight -gt 40 -and
    $rowText.FontFamily -eq $w.FontFamily -and $title.Text -ceq $longName -and $title.ToolTip -ceq $longName -and
    $title.ActualHeight -gt 40 -and $title.ActualHeight -lt $editor.RowDefinitions[0].ActualHeight) 'long names wrap in the scenario list and fit the two-line editor heading'
function Assert-CopyName($what) {
    $box = $name.Parent
    $top = $box.TranslatePoint([Windows.Point]::new(0, 0), $w.Content).Y
    $above = $top - ($w.Content.ActualHeight - 72)
    $below = $w.Content.ActualHeight - $top - $box.ActualHeight
    $viewer = Part $name 'PART_ContentHost'
    $gap = $status.TranslatePoint([Windows.Point]::new(0, 0), $name).Y - $name.ActualHeight
    Assert-That ($name.LineCount -eq 2 -and $viewer.ExtentHeight -le $viewer.ViewportHeight -and $gap -ge 1 -and
        $above -ge 4 -and $below -ge 4 -and [Math]::Abs($above - $below) -le 2) "$what shows both lines above the status, centered in the dock ($above px above, $below px below)"
}
Assert-That ($w.ActualWidth -eq 1100 -and $w.ActualHeight -eq 760) 'the footer is checked at the smallest window size'
$trigger = Bounds-Of ($w.FindName('GuideButton'))
foreach ($key in 'Title','Subtitle') {
    $heading = Bounds-Of ($w.FindName($key))
    Assert-That ($heading.Width -gt 0 -and $heading.Right -lt $trigger.Left) "long scenario $key clears Guide at minimum size"
}
Assert-CopyName 'a long copy name'
Save-Shot '31-gothic-long-name'
$draft = $name.Text
$name.Text = 'W' * $name.MaxLength; Wait-Ui 100
Assert-CopyName 'the widest 100-letter copy name'
$rest = $status.TranslatePoint([Windows.Point]::new(0, 0), $w.Content).Y
$null = [Windows.Input.Keyboard]::Focus($name); Wait-Ui 100
Assert-That ($name.IsKeyboardFocused -and $status.TranslatePoint([Windows.Point]::new(0, 0), $w.Content).Y -eq $rest) 'editing the copy name does not move the status'
[Windows.Input.Keyboard]::ClearFocus()
$name.Text = $draft
$w.FindName('Search').Text = '1wall6targets TE'; Wait-Ui 200; $list.SelectedIndex = 0; Wait-Ui 300
Assert-That (!$w.FindName('SpeedBox').IsEnabled) 'static targets disable speed changes'
foreach ($side in 'Before','After') {
    $layers = @(Layers $side)
    Assert-That ($layers.Count -eq 5 -and @($layers | Where-Object IsVisible).Count -eq 1 -and $layers[-1].IsVisible -and
        (Tracks-Ball $side)) "$side hides all four trails for 1wall6targets TE"
}
Save-Shot '6-static'
$search.Text = 'Tall capsule'; $list.SelectedIndex = 0; Wait-Ui 250
$capsule = $w.FindName('BallBefore')
$bitmap = $capsule.Fill.ImageSource
$pixels = [byte[]]::new(4 * $bitmap.PixelWidth * $bitmap.PixelHeight)
$bitmap.CopyPixels($pixels, 4 * $bitmap.PixelWidth, 0)
$middle = 4 * $bitmap.PixelWidth * [Math]::Floor($bitmap.PixelHeight / 2)
Assert-That ($capsule.Width -eq 56 -and $capsule.Height -eq 112 -and $bitmap.PixelHeight -eq 2 * $bitmap.PixelWidth -and
    $pixels[3] -eq 0 -and $pixels[$middle + 3] -eq 255 -and $pixels[$middle - 1] -eq 255 -and
    $pixels[$middle - 4] -eq 146 -and $pixels[$middle - 3] -eq 146 -and $pixels[$middle - 2] -eq 146) 'dithered capsule has rounded corners, a full-width middle and an opaque gray rim'
$w.FindName('SizeBox').Text = '1000'; Wait-Ui 100
$big = $w.FindName('BallAfter')
Assert-That ($big.Height -eq 2 * $big.Width -and $big.RenderTransform.Y -gt 0 -and
    $big.RenderTransform.Y + $big.Height -lt $w.FindName('After').ActualHeight - 8 -and (Tracks-Ball 'After')) 'oversized capsule stays above its ruler at minimum window height'

function Open-Local($n) { $w.FindName("Search").Text = $n; Wait-Ui 200; $list.SelectedItem = @($list.Items | Where-Object Name -eq $n)[0]; Wait-Ui 300 }

# Pause both targets at the far end of their travel to check the shapes and ruler clips at the edge.
In-Front $false
foreach ($side in 'Before','After') {
    $view.GetType().GetField("phase$side", 'Instance,NonPublic').SetValue($view, [Math]::PI / 2)
}
function Assert-PreviewScale($percent, $aspect, $minWidth = 3) {
    $w.UpdateLayout()
    $label = "$($w.FindName('Title').Text) at $percent% and $($w.ActualHeight) px"
    $travel = @{}
    foreach ($side in 'Before','After') {
        $stage = $w.FindName($side)
        $ball = $w.FindName("Ball$side")
        $pos = $ball.RenderTransform
        $travel[$side] = $pos.X + $ball.ActualWidth / 2 - $stage.ActualWidth / 2
        Assert-That ($ball.IsVisible -and $ball.ActualWidth -ge $minWidth -and $pos.X -ge 0 -and $pos.X + $ball.ActualWidth -le $stage.ActualWidth -and
            $pos.Y -ge 0 -and $pos.Y + $ball.ActualHeight -le $stage.ActualHeight - 8 -and
            [Math]::Abs($ball.ActualHeight / $ball.ActualWidth - $aspect) -lt 0.001 -and (Tracks-Ball $side)) "$label fits $side above its ruler"
    }
    $before = $w.FindName('BallBefore')
    $after = $w.FindName('BallAfter')
    $width = $after.ActualWidth / $before.ActualWidth
    $height = $after.ActualHeight / $before.ActualHeight
    $ruler = (Lit-Ticks 'After').Clip.Rect.Width / (Lit-Ticks 'Before').Clip.Rect.Width
    $ratio = $percent / 100
    Assert-That ([Math]::Abs($travel.Before - $travel.After) -lt 0.001 -and ($travel.Before -gt 0 -or ($percent -eq 1000 -and $aspect -eq 1))) "$label shares travel ($($travel.Before), $($travel.After))"
    Assert-That ([Math]::Abs($width - $ratio) -lt 1e-9 -and [Math]::Abs($height - $ratio) -lt 1e-9 -and
        [Math]::Abs($ruler - $ratio) -lt 1e-9) "$label scales width ($width), height ($height) and ruler ($ruler)"
}
Open-Local 'Centering I 180'
Assert-That ($w.ActualHeight -eq 760 -and $w.FindName('Title').Text -eq 'Centering I 180') '16:1 capsule at minimum window height'
foreach ($percent in 1,10,150,1000) {
    $w.FindName('SizeBox').Text = "$percent"
    Assert-PreviewScale $percent 16 -minWidth 0.01
}
foreach ($scenario in 'DeceptiveStrafes','WhisphereRawControl 80') {
    Open-Local $scenario
    Assert-That ($w.ActualHeight -eq 760 -and $w.FindName('TargetsPanel').IsVisible -and $w.FindName('Title').Text -eq $scenario) "$scenario at minimum height with targets open"
    $aspect = if ($scenario -eq 'DeceptiveStrafes') { 190 / 44 } else { 1 }
    foreach ($percent in 50,150,200,300) {
        $w.FindName('SizeBox').Text = "$percent"
        Assert-PreviewScale $percent $aspect
    }
}
$w.Height = 1200; Wait-Ui 200
Assert-PreviewScale 300 1
Assert-That ($w.FindName('BallBefore').ActualWidth -eq 56) 'resizing restores the 56 px base diameter when both spheres fit'
$w.FindName('SizeBox').Text = '1000'
Assert-PreviewScale 1000 1
$w.Height = 760; Wait-Ui 200
Assert-PreviewScale 1000 1
$animations.SetValue($null, $windowsAnimations)
# HP and regen: tick values, get one copy per combination.
Press ($w.FindName("Reset")); $w.Width = 1120; $w.Height = 860
function Tick($row, $text) { $c = @($w.FindName($row).Children | Where-Object Content -eq $text)[0]; $c.IsChecked = -not $c.IsChecked; Press $c; Wait-Ui 100 }
$name.Text = ""; Open-Local "tamTargetSwitch Smooth Easy"
Tick "HealthChips" "200"; Assert-That ($name.Text -eq "tamTargetSwitch Smooth Easy 200% HP") "one tick: $($name.Text)"
Assert-That ($w.FindName('BeforeInfo').Content.Kill -eq '0.40 s' -and $w.FindName('AfterInfo').Content.Kill -eq '0.90 s') 'the facts reflect the selected HP'
Tick "HealthChips" "50"; Tick "RegenChips" "50"; Tick "RegenChips" "80"; Tick "RegenChips" "100"; Save-Shot "11-variants"
Assert-That ($create.Content -eq "Create 6 copies" -and $name.Text -eq "tamTargetSwitch Smooth Easy" -and $name.ToolTip -ceq "Start of each name") "2 x 3 ticks: $($create.Content)"
Press $create; Wait-Ui 300; Write-Output "status: $($status.Text)"
Assert-That ($upload.IsVisible -and !$upload.IsEnabled) 'batch creation has no single-copy shortcut'
$made = @(Get-ChildItem $lib.ScenarioFolder -Filter "tamTargetSwitch Smooth Easy*" | ForEach-Object BaseName); Assert-That ($made.Count -eq 6) ($made -join "; ")
$t = [IO.File]::ReadAllText((Join-Path $lib.ScenarioFolder "tamTargetSwitch Smooth Easy 200% HP 50% Regen.sce"))
Assert-That ($t -match "(?m)^MaxHealth=100\.0" -and $t -match "(?m)^HealthRegenPerSec=50\.0" -and $t -match "(?m)^Timelimit=45\.599998") "HP and regen were saved, timer unchanged"
$w.FindName("RegenOther").Text = "25"; Wait-Ui 100; Assert-That ($create.Content -eq "Create 2 copies") "typed value adds only new copies: $($status.Text)"
$w.FindName("RegenOther").Text = "abc"; Wait-Ui 100; Assert-That (-not $create.IsEnabled) "bad regen: $($status.Text)"
Press ($w.FindName("Reset")); Wait-Ui 100; Assert-That ($create.Content -eq "Create copy" -and -not $create.IsEnabled) "reset clears the ticks"
foreach ($v in "20","50","80","90","110","130","150") { Tick "HealthChips" $v }; foreach ($v in "10","20","30","40","50","60","70","80","90") { Tick "RegenChips" $v }
Assert-That (-not $create.IsEnabled) "too many: $($status.Text)"; Press ($w.FindName("Reset"))

# Exercise the real list, confirmation and refresh. Only the bin is simulated.
$filter = $w.FindName('MadeByTweaker'); $delete = $w.FindName('Delete'); $report = $w.FindName('DeleteStatus')
$editor = $w.FindName('Editor'); $dialog = $w.FindName('DeleteDialog'); $question = $w.FindName('DeleteQuestion')
$names = $w.FindName('DeleteNames'); $cancel = $w.FindName('CancelDelete'); $confirm = $w.FindName('ConfirmDelete')
function Confirm-Selection {
    Press $confirm
    Wait-For { $w.FindName('Main').IsEnabled } 10
    Assert-That ($dialog.Visibility -eq 'Collapsed' -and $w.FindName('DeleteReport').IsVisible) $report.Text
}
$query = 'tamTargetSwitch Smooth Easy'
Open-Local $query
$open = $w.Tag
$copies = @($list.Items | Where-Object MadeByTweaker)
Assert-That ($list.SelectionMode -eq 'Extended' -and $copies.Count -eq 6 -and $list.SelectedItem.Path -eq $open -and !$delete.IsEnabled) 'local single selection opens original, new copies recognized immediately'
$null = $list.SelectedItems.Add($copies[0])
Assert-That ($list.SelectedItems.Count -eq 2 -and !$delete.IsEnabled -and $delete.ToolTip -like '*Only copies made with Scenario Tweaker*' -and [Windows.Controls.ToolTipService]::GetShowOnDisabled($delete)) 'mixed selection cannot delete and explains why'
$filter.IsChecked = $true
Assert-That ($list.Items.Count -eq 6 -and !($list.Items | Where-Object { !$_.MadeByTweaker }) -and !$delete.IsEnabled) 'Made by Tweaker combines with search and no selection disables Delete'
$list.SelectAll(); Wait-Ui 100
Assert-That ($list.SelectedItems.Count -eq 6 -and $delete.Content -eq 'Delete 6 selected' -and $delete.IsEnabled -and $w.Tag -eq $open) 'select all keeps the original editor open'
Save-Shot '14-selected'
Press ($w.FindName('GuideButton'))
Assert-That ($w.FindName('GuideOverlay').IsVisible -and $delete.IsEnabled) 'opening Guide preserves the batch selection'
Press $delete; $popping = $dialog.HasAnimatedProperties -and $dialog.Children[0].RenderTransform.HasAnimatedProperties; Wait-Ui 100; Save-Shot '15-confirm'
Press ($w.FindName('GuideButton'))
Assert-That (!$w.FindName('GuideOverlay').IsVisible) 'delete closes the tour and prevents reopening it'
Assert-That ($dialog.IsVisible -and !$w.FindName('Main').IsEnabled -and $question.Text -like '*6 copies*Windows Recycle Bin*' -and $names.Items.Contains($copies[0].Name) -and $names.Items[5] -eq 'and 1 more' -and $cancel.IsDefault -and !$confirm.IsDefault) 'one confirmation shows count, names, destination and defaults to Cancel'
Wait-Ui 200
Assert-That ($popping -eq [Windows.SystemParameters]::ClientAreaAnimation -and $dialog.Opacity -eq 1 -and $dialog.Children[0].RenderTransform.ScaleX -eq 1 -and
    !$dialog.HasAnimatedProperties -and [Windows.Input.FocusManager]::GetFocusedElement($w) -eq $cancel) 'the confirmation pops in from 96% when Windows animations are on, lands at exactly full size, with Cancel focused'
Press $cancel; Wait-Ui 100
Assert-That (!$dialog.IsVisible -and $list.SelectedItems.Count -eq 6 -and @(Get-ChildItem -LiteralPath $bin).Count -eq 0 -and @(Get-ChildItem -LiteralPath $lib.ScenarioFolder -Filter "$query*").Count -eq 6) 'cancel keeps selection and all files'
$null = $list.SelectedItems.Remove($copies[4]); $null = $list.SelectedItems.Remove($copies[5])
$name.Text = 'My draft'
Press $delete; Confirm-Selection
Assert-That ($list.Items.Count -eq 2 -and $filter.IsChecked -and $w.FindName('Search').Text -eq $query -and $report.Text -like 'Moved 4*' -and $editor.IsVisible -and $w.Tag -eq $open -and $name.Text -eq 'My draft') 'confirmed batch refreshes search and filter, preserves the unrelated editor and draft'
$list.SelectedIndex = 0
$script:unavailable = $list.SelectedItem.Path
Assert-That ($w.Tag -eq $script:unavailable -and $delete.Content -eq 'Delete' -and $delete.IsEnabled) 'one copy opens and enables Delete'
Assert-That ($upload.IsVisible -and $upload.IsEnabled) 'editor offers upload for one saved copy'
Press $upload
Assert-That ($panel.IsVisible -and $w.FindName('UploadName').Text -ceq $list.SelectedItem.Name) 'editor upload uses the selected saved name'
Press $back
$steam.Mode = 'steam'
Press $upload; Press $submit; Wait-For { $back.IsEnabled } 5
Assert-That ($message.Text -like '*already*' -and !$openSteam.IsVisible -and !$agreement.IsVisible -and !$submit.IsVisible -and !$recycleLocal.IsVisible -and $steam.Creates -eq 1) 'duplicate error has no item, agreement, recycle or second submission'
Press $back
$steam.Mode = 'submit-legal'
Press $upload; $w.FindName('UploadFriends').IsChecked = $true; Press $submit; Wait-For { $back.IsEnabled } 5
Assert-That ($message.Text -like '*agreement*created item*' -and $message.Text.Contains([string][TestWorkshop]::Item) -and $agreement.IsVisible -and
    $openSteam.IsVisible -and !$recycleLocal.IsVisible -and $steam.Visibility -eq 'FriendsOnly' -and $steam.Creates -eq 2) 'partial upload shows the returned item and agreement actions without recycle'
Press $agreement
Assert-That ($steam.Link -eq 'https://steamcommunity.com/sharedfiles/workshoplegalagreement') 'agreement link uses the injected opener'
Press $openSteam; Press $back
Assert-That ($steam.Link -eq ('steam://url/CommunityFilePage/' + [TestWorkshop]::Item)) 'partial item link uses the original returned ID'
Press $upload; Press $submit
Assert-That ($panel.IsVisible -and $openSteam.IsVisible -and $agreement.IsVisible -and !$submit.IsVisible -and $steam.Creates -eq 2) 'reopening a partial upload retains both links and cannot submit again'
Press $back
$list.SelectedIndex = 1
$steam.Mode = 'private'
Press $upload; Press $submit; Wait-For { $back.IsEnabled } 5
Assert-That ($w.FindName('UploadHeading').Text -eq 'Existing Workshop item' -and $message.Text -like '*already uploaded*' -and
    $message.Text -notlike '*created item*' -and $message.Text.Contains([string][TestWorkshop]::ExistingItem) -and
    $openSteam.IsVisible -and $recycleLocal.IsVisible -and !$agreement.IsVisible -and !$submit.IsVisible -and $steam.Creates -eq 2) 'an earlier private upload shows its existing ID and offers recycle without claiming a new upload'
Press $openSteam; Press $back
Assert-That ($steam.Link -eq ('steam://url/CommunityFilePage/' + [TestWorkshop]::ExistingItem)) 'Open in Steam targets the earlier private item'
$list.SelectedIndex = 0
$null = $list.SelectedItems.Add($list.Items[1])
Assert-That ($upload.IsVisible -and !$upload.IsEnabled) 'multiple copies disable Upload'
Press $delete; Confirm-Selection
Assert-That ($list.Items.Count -eq 1 -and $report.Text -like 'Moved 1*Skipped 1*' -and $report.Text.Contains($list.Items[0].Name) -and $w.Tag -eq $script:unavailable -and $editor.IsVisible) 'partial result names the skipped copy and keeps its editor open'
$script:unavailable = $null
$list.SelectedIndex = 0; Press $delete
Assert-That ($question.Text -like '*1 copy*Windows Recycle Bin*' -and $names.Items.Count -eq 1 -and $names.Items[0] -eq $list.Items[0].Name) 'single confirmation identifies the copy'
Confirm-Selection
$current = $view.GetType().GetField('current', 'Instance,NonPublic').GetValue($view)
Assert-That ($list.Items.Count -eq 0 -and $null -eq $current -and $null -eq $w.Tag -and !$editor.IsVisible -and $w.FindName('EmptyTitle').Text -eq 'Pick a scenario' -and $w.FindName('Empty').IsVisible -and @(Get-ChildItem -LiteralPath $bin).Count -eq 6) 'recycling the open copy clears the editor and shows Pick a scenario'
$filter.IsChecked = $false
Open-Local "Whisphere"; Assert-That (-not $w.FindName("HealthChips").IsEnabled) "invincible: $($w.FindName("Note").Text)"; Save-Shot "13-immortal"
$w.Width = 1100; $w.Height = 760; Open-Local "1w3ts reload"; Tick "HealthChips" "200"; Save-Shot "12-small"; Tick "HealthChips" "200"
# This scenario is only available from the simulated download.
$w.Width = 1040; $w.Height = 720
$w.FindName("Search").Text = ""; $list.SelectAll(); $w.FindName("Online").IsChecked = $true
Assert-That ($list.SelectionMode -eq 'Single' -and $list.SelectedItems.Count -eq 0 -and !$filter.IsVisible -and !$delete.IsVisible -and !$report.IsVisible) 'Online clears multi-selection, hides local controls and enforces single selection'
Assert-That ($upload.IsVisible -and !$upload.IsEnabled) 'Online disables Upload'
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
$online.Ready = $true
$list.SelectedItem = $null; Wait-Ui 100; $list.SelectedItem = $pick; Wait-Ui 100; Save-Shot "9-getting"
Wait-For { $w.FindName("Editor").Visibility -eq "Visible" } 60; Wait-Ui 300
Assert-That ($w.FindName("Title").Text -eq "Smoothsphere Viscose Easier" -and $online.Fetches -eq 2) "online scenario opens by itself"
$w.FindName("SizeBox").Text = "130"; $w.FindName("SpeedBox").Text = "90"; Wait-Ui 200; Press $create; Wait-Ui 300; Save-Shot "10-online-done"
Assert-That (Test-Path -LiteralPath "$($lib.ScenarioFolder)\Smoothsphere Viscose Easier 30% Bigger 10% Slower.sce") "copy of an online scenario is saved"
Assert-That ($upload.IsVisible -and !$upload.IsEnabled) 'no upload from an online result'
$w.FindName("Search").Text = "zzqqxxzzqq"; Wait-Ui 600; Wait-For { $w.FindName("Count").Text -ne "Searching..." } 20
Assert-That ($w.FindName("Count").Text -eq "Nothing found") "says when nothing is found"
$w.FindName("Search").Text = ""; $w.FindName("Local").IsChecked = $true; Wait-Ui 600
Assert-That ($list.Items.Count -gt 300 -and $w.FindName("Refresh").Content -eq "Refresh") "back to this PC"
Assert-That ($list.SelectionMode -eq 'Extended' -and $filter.IsVisible -and $delete.IsVisible -and !$delete.IsEnabled) 'Local restores multi-selection and delete controls'

# Date the two earlier saves and add a third copy on disk while the window is open.
$first = 'Smoothsphere 50% Bigger 20% Slower'
$second = 'Smoothsphere Viscose Easier 30% Bigger 10% Slower'
$firstPath = Join-Path $lib.ScenarioFolder "$first.sce"
$secondPath = Join-Path $lib.ScenarioFolder "$second.sce"
$source = [ScenarioTweaker.Scenario]::Load($firstPath)
$extra = $lib.SaveCopy($source, 'Precision warmup', [ScenarioTweaker.Change]::new(), $source.Targets)
$old = [DateTime]::UtcNow.Date.AddDays(-3)
[IO.File]::SetLastWriteTimeUtc($firstPath, $old)
[IO.File]::SetLastWriteTimeUtc($extra.Path, $old)
[IO.File]::SetLastWriteTimeUtc($secondPath, $old.AddDays(1))
$tweaks.IsChecked = $true; Wait-Ui 100
$tabs = $tweaks.Parent
$right = 0
$fits = $tabs.ActualWidth -eq 299
foreach ($tab in $tabs.Children) {
    $pos = $tab.TranslatePoint([Windows.Point]::new(0, 0), $tabs)
    $fits = $fits -and $tab.IsVisible -and $pos.X -ge $right -and $pos.Y -eq 0 -and $tab.ActualWidth -ge $tab.DesiredSize.Width
    $right = $pos.X + $tab.ActualWidth
}
Assert-That ((($tabs.Children | Where-Object { $_ -is [Windows.Controls.RadioButton] }).Content -join '|') -ceq 'On this PC|Online|My tweaks' -and $fits -and $right -le $tabs.ActualWidth) "three tabs fit on one row ($right of $($tabs.ActualWidth) px)"
Assert-That (!$filter.IsVisible -and $delete.IsVisible -and !$delete.IsEnabled -and $list.SelectionMode -eq 'Extended' -and
    $hint.IsVisible -and $hint.Text -eq 'Search your tweaks' -and $refresh.IsEnabled -and $refresh.Content -eq 'Refresh') 'My tweaks has its own search hint, Refresh and multi-select, without the checkbox'
Press ($w.FindName('Reset'))
$list.SelectedItem = @($list.Items | Where-Object Name -eq $second)[0]
$w.FindName('SizeBox').Text = '125'
$latest = 'Smoothsphere warmup'
$name.Text = $latest
Press $refresh; Wait-For { $list.Items.Count -eq 3 } 10
Assert-That (($list.Items.Name -join '|') -ceq "$second|Precision warmup|$first" -and $count.Text -eq '3 tweaks' -and
    !($list.Items | Where-Object { !$_.IsMine -or !$_.MadeByTweaker -or $_.OnlineId })) 'Refresh finds only local tweaks, newest first and alphabetical for equal times'
$search.Text = 'viscose'
Assert-That ($count.Text -eq '1 of 3 tweaks' -and $list.SelectedItem.Path -eq $secondPath -and $editor.IsVisible -and
    $w.Tag -eq $secondPath -and $name.Text -ceq $latest -and $w.FindName('SizeBox').Text -eq '125' -and $create.IsEnabled -and $upload.IsVisible -and $upload.IsEnabled -and $upload.ToolTip -ceq $second) 'Refresh and search preserve the selected tweak, draft and editor'
$search.Text = ''
Press $create
Assert-That (($list.Items.Name -join '|') -ceq "$latest|$second|Precision warmup|$first" -and $count.Text -eq '4 tweaks' -and
    $list.Items[0].ModifiedUtc -gt $list.Items[1].ModifiedUtc -and $upload.IsEnabled -and $upload.ToolTip -ceq $latest) 'a newly created copy goes first immediately, ahead of the older saves'
$list.SelectedIndex = 0; Wait-Ui 150
Assert-That ($editor.IsVisible -and $w.FindName('Title').Text -ceq $latest -and $upload.IsEnabled -and $upload.IsVisible -and
    $upload.ToolTip -ceq $latest -and $delete.IsEnabled -and $delete.Content -eq 'Delete') 'one selection in My tweaks opens the editor with Upload to Steam and Delete'
Save-Shot '18-my-tweaks'
$steam.Mode = ''; $creates = $steam.Creates
Press $upload
Assert-That ($panel.IsVisible -and $w.FindName('UploadName').Text -ceq $latest -and $w.FindName('UploadPrivate').IsChecked) 'My tweaks previews the selected copy privately'
Press $submit; Wait-For { $back.IsEnabled } 5
Assert-That ($openSteam.IsVisible -and $steam.Title -ceq $latest -and $steam.Creates -eq ($creates + 1) -and $steam.Visibility -eq 'Private') 'My tweaks sends the selected save once to the simulated Workshop'
Press $back
$search.Text = 'SLOWER'
Assert-That (($list.Items.Name -join '|') -ceq "$second|$first" -and $count.Text -eq '2 of 4 tweaks' -and
    $upload.IsVisible -and !$upload.IsEnabled -and !$delete.IsEnabled) 'search counts only matching tweaks and clears actions for a hidden selection'
$search.Text = ''
$local.IsChecked = $true
Assert-That ($filter.IsVisible -and !$filter.IsChecked -and $hint.Text -eq 'Search your scenarios' -and $list.Items.Count -gt 300) 'On this PC restores its checkbox and full library'
$filter.IsChecked = $true
Assert-That (($list.Items.Name -join '|') -ceq "Precision warmup|$first|$second|$latest") 'Made by Tweaker still filters alphabetically on this PC'
$tweaks.IsChecked = $true
$list.SelectedIndex = 0
$null = $list.SelectedItems.Add($list.Items[1])
Assert-That ($delete.IsEnabled -and $delete.Content -eq 'Delete 2 selected' -and $upload.IsVisible -and !$upload.IsEnabled) 'multi-select in My tweaks enables batch Delete and disables Upload'
$w.FindName('Online').IsChecked = $true
Assert-That ($list.SelectionMode -eq 'Single' -and !$list.SelectedItems.Count -and !$filter.IsVisible -and !$delete.IsVisible -and
    $upload.IsVisible -and !$upload.IsEnabled -and $hint.Text -eq 'Search all online scenarios') 'Online clears the tweak selection and hides all local controls'
$tweaks.IsChecked = $true; Wait-Ui 600
Assert-That ($list.SelectionMode -eq 'Extended' -and $list.Items[0].Name -ceq $latest -and $count.Text -eq '4 tweaks' -and
    $refresh.IsEnabled -and $refresh.Content -eq 'Refresh' -and !$filter.IsVisible) 'a pending online search cannot replace My tweaks'
$search.Text = 'smoothsphere'
# WPF registers a separate Ctrl+A command for ListBox.
$bindings = [Windows.Input.CommandManager].GetField('_classInputBindings', 'Static,NonPublic').GetValue($null)
$selectAll = $bindings[[Windows.Controls.ListBox]] | Where-Object { $_.Gesture.Key -eq 'A' -and $_.Gesture.Modifiers -eq 'Control' }
$selectAll.Command.Execute($null, $list)
Assert-That ($list.SelectedItems.Count -eq 3 -and $delete.Content -eq 'Delete 3 selected' -and $delete.IsEnabled) 'Ctrl+A in My tweaks selects only the filtered copies'
Press $delete; Confirm-Selection
Assert-That ($report.Text -eq 'Moved 3 to the Recycle Bin.' -and $count.Text -eq '0 of 1 tweak' -and
    (Test-Path -LiteralPath $extra.Path) -and @(Get-ChildItem -LiteralPath $bin -Filter 'Smoothsphere*').Count -eq 3) 'batch Delete moves the three selected tweaks to the test bin and preserves the other copy'
$search.Text = ''
Assert-That ($count.Text -eq '1 tweak' -and $list.Items[0].Path -eq $extra.Path) 'one remaining copy uses the singular count'
$w.FindName('Online').IsChecked = $true
$search.Text = 'goated'
Wait-For { $list.Items.Count -gt 0 } 5
$list.SelectedIndex = 0
Assert-That ($w.FindName('EmptyTitle').Text -like 'Getting*') 'opening an online-only scenario starts a download'
$tweaks.IsChecked = $true
$search.Text = ''; Wait-Ui 500
Assert-That ($w.FindName('EmptyTitle').Text -eq 'Pick a scenario' -and $list.Items.Count -eq 1 -and $online.Fetches -eq 2) 'My tweaks clears the pending online message and cancels the download before it starts'
$local.IsChecked = $true
Assert-That ($filter.IsVisible -and $filter.IsChecked -and $list.Items.Count -eq 1) 'On this PC remembers the checkbox setting across tabs'

# The previous batch and its simulated Workshop links stay intact. Use fresh copies for cleanup.
$bad = $lib.SaveCopy($source, 'Unverified upload', [ScenarioTweaker.Change]::new(), $source.Targets)
$good = $lib.SaveCopy($source, 'Verified upload', [ScenarioTweaker.Change]::new(), $source.Targets)
Press $refresh; Wait-For { $list.Items.Count -eq 3 } 10
$steam.Mode = 'bad-metadata'
$list.SelectedItem = @($list.Items | Where-Object Path -eq $bad.Path)[0]
Press $upload; Press $submit; Wait-For { $back.IsEnabled } 5
Press $recycleLocal
Assert-That ($w.FindName('UploadHeading').Text -ceq 'Upload incomplete' -and $message.Text -like '*leaderboard metadata*' -and
    !$recycleLocal.IsVisible -and $openSteam.IsVisible -and [IO.File]::Exists($bad.Path)) 'failed metadata verification keeps the item link and cannot recycle the local copy'
Press $back
$steam.Mode = ''
$list.SelectedItem = @($list.Items | Where-Object Path -eq $good.Path)[0]
$bytes = [IO.File]::ReadAllBytes($good.Path)
$binCount = @(Get-ChildItem -LiteralPath $bin).Count
Press $upload; Press $submit; Wait-For { $back.IsEnabled } 5
Assert-That ($recycleLocal.IsVisible -and $editor.IsVisible -and $w.Tag -eq $good.Path -and [IO.File]::Exists($good.Path)) 'the uploaded copy stays in the editor until recycle is clicked'
$locked = [IO.File]::Open($good.Path, 'Open', 'Read', 'None')
try {
    Press $recycleLocal; Wait-For { $back.IsEnabled } 5
    Assert-That ($message.Text -ceq "The file is in use or can't be read." -and $recycleLocal.IsEnabled -and $openSteam.IsEnabled -and
        $back.IsEnabled -and $editor.IsVisible -and $w.Tag -eq $good.Path) 'a locked copy reports the exact reason and leaves the editor and actions available'
}
finally { $locked.Dispose() }
$opened = $steam.Opened
Press $openSteam; Press $back
Assert-That (!$panel.IsVisible -and $steam.Opened -eq ($opened + 1) -and $steam.Link -eq ('steam://url/CommunityFilePage/' + [TestWorkshop]::Item)) 'Steam and Close work after a skipped recycle'
Press $upload
[IO.File]::AppendAllText($good.Path, "Modified=1")
Press $recycleLocal; Wait-For { $back.IsEnabled } 5
Assert-That ($message.Text -ceq 'The file has changed.' -and [IO.File]::Exists($good.Path) -and
    @(Get-ChildItem -LiteralPath $bin).Count -eq $binCount) 'a changed copy fails the original fingerprint check'
[IO.File]::WriteAllBytes($good.Path, $bytes)
Press $recycleLocal; Press $recycleLocal; Press-Escape; Press $back; $w.Close()
Assert-That ($w.IsVisible -and $panel.IsVisible -and !$recycleLocal.IsEnabled -and !$back.IsEnabled) 'recycling blocks double clicks, Escape, Close and window exit'
Wait-For { $back.IsEnabled } 10
$moved = Join-Path $bin ([IO.Path]::GetFileName($good.Path))
Assert-That ($message.Text -ceq "Local copy moved to the Recycle Bin. Select the Workshop version in KovaaK's for online scores." -and
    !$recycleLocal.IsVisible -and !$editor.IsVisible -and $null -eq $w.Tag -and $list.Items.Count -eq 2 -and
    $list.Items.Path -notcontains $good.Path -and ![IO.File]::Exists($good.Path) -and [IO.File]::Exists($bad.Path) -and [IO.File]::Exists($extra.Path) -and
    @(Get-ChildItem -LiteralPath $bin).Count -eq ($binCount + 1) -and [Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($moved), $bytes)) 'only the exact uploaded bytes moved, the list refreshed and its editor cleared'
$opened = $steam.Opened
Press $openSteam; Press $back
Assert-That (!$panel.IsVisible -and $steam.Opened -eq ($opened + 1) -and $steam.Link -eq ('steam://url/CommunityFilePage/' + [TestWorkshop]::Item)) 'Steam and Close still work after recycling'
$new = [ScenarioTweaker.Change]::new(); $new.Size = 1.5
$replacement = $lib.SaveCopy($source, $good.Name, $new, $source.Targets)
Press $refresh; Wait-For { $list.Items.Count -eq 3 } 10
$list.SelectedItem = @($list.Items | Where-Object Path -eq $replacement.Path)[0]
Press $upload
Assert-That ($panel.IsVisible -and $openSteam.IsVisible -and !$recycleLocal.IsVisible) 'a different copy reusing an uploaded name gets the old link but no recycle action'
Press $back

# The upload shortcut belongs to the new copy, while its source is still being edited.
$w.FindName('SizeBox').Text = '125'
$name.Text = 'Shortcut copy'
Press $create
$quick = Join-Path $lib.ScenarioFolder 'Shortcut copy.sce'
Press $upload; Press $submit; Wait-For { $back.IsEnabled } 5
Assert-That ($recycleLocal.IsVisible -and $w.Tag -eq $replacement.Path -and [IO.File]::Exists($quick)) 'the shortcut offers to recycle the newly saved copy'
Press $recycleLocal; Wait-For { $back.IsEnabled } 10
Assert-That (![IO.File]::Exists($quick) -and [IO.File]::Exists($replacement.Path) -and $w.Tag -eq $replacement.Path -and
    $editor.IsVisible -and $upload.ToolTip -ceq $replacement.Name -and $name.Text -ceq 'Shortcut copy' -and $list.Items.Count -eq 3) 'shortcut cleanup keeps the source and its draft and clears the obsolete shortcut'
Press $back
Assert-That ($create.IsEnabled) 'the editor can save that name again after cleanup'

# Exercise the same toggle, preview and save path as a real click, with only practice files.
$local.IsChecked = $true; $filter.IsChecked = $false
Press ($w.FindName('Reset'))
$w.Width = 1120; $w.Height = 820
$animations.SetValue($null, [Func[bool]]{ $true })
In-Front $true
Open-Local $staticName
$miss = $w.FindName('NeverMiss'); $tag = $w.FindName('NeverMissTag'); $hint = $w.FindName('NeverMissHint')
$afterInfo = $w.FindName('AfterInfo'); $beforeInfo = $w.FindName('BeforeInfo')
$vbr = $w.FindName('ModeVbr'); $pressure = $w.FindName('ModePressure')
$adaptive = $w.FindName('ModeAdaptive'); $shrink = $w.FindName('ModeShrink')
$poke = $w.FindName('ModePokeball'); $bard = $w.FindName('ModeBardpill')
$rules = @($miss, $vbr, $pressure, $adaptive, $shrink, $poke, $bard)
$joiner = " $([char]183) "
$ready = "1 miss ends the run $([char]183) Hitbox synced 1:1"
function Toggle-Rule($button) { $button.IsChecked = !$button.IsChecked; Press $button; Wait-Ui 450 }
function Toggle-NeverMiss { Toggle-Rule $miss }
function Assert-NeverMissLayout($width, $height, $summary = 'Ends run') {
    $w.UpdateLayout()
    $strip = $miss.Parent.Parent.Parent
    $fits = $w.ActualWidth -eq $width -and $w.ActualHeight -eq $height -and $strip.ActualHeight -eq 74
    $bottom = 0
    foreach ($line in $rules, @($hint, $tag)) {
        $right = 0
        $top = $bottom
        foreach ($control in $line) {
            $p = $control.TranslatePoint([Windows.Point]::new(0,0), $strip)
            $bottom = [Math]::Max($bottom, [double]($p.Y + $control.ActualHeight))
            $rightEdge = $p.X + $control.ActualWidth
            $fits = $fits -and $control.IsVisible -and $p.X -ge $right -and $p.Y -ge $top -and $bottom -le 73 -and
                $control.ActualHeight -ge $control.DesiredSize.Height -and $rightEdge -le $strip.ActualWidth - 20
            $right = $rightEdge
        }
    }
    $probe = [Windows.Controls.TextBlock]::new()
    $probe.Text = $hint.Text; $probe.FontFamily = $hint.FontFamily; $probe.FontSize = $hint.FontSize
    $probe.Measure([Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
    Assert-That ($fits -and $right -le $strip.ActualWidth - 20 -and $probe.DesiredSize.Width -le $hint.ActualWidth -and
        $editor.RowDefinitions[4].Offset + 74 -eq $editor.RowDefinitions[5].Offset -and
        $editor.RowDefinitions[6].Offset + 40 -eq $editor.ActualHeight) "$width x $height fits seven toggles, full hint, tag, targets and Reset"
    foreach ($side in 'Before','After') {
        $ball = $w.FindName("Ball$side")
        $stage = $w.FindName($side)
        Assert-That ($ball.IsVisible -and $ball.ActualWidth -gt 0 -and $ball.RenderTransform.Y -ge 0 -and
            $ball.RenderTransform.Y + $ball.ActualHeight -le $stage.ActualHeight - 8 -and (Tracks-Ball $side) -and
            $w.FindName($side + 'Info').ActualHeight -eq 63) "$width x $height fits $side target, ruler and three lines of facts"
    }
    $presenter = [Windows.Media.VisualTreeHelper]::GetChild($afterInfo, 0)
    $facts = [Windows.Media.VisualTreeHelper]::GetChild($presenter, 0)
    $label = $facts.FindName('missLabel'); $value = $facts.FindName('missValue')
    $expectedLabel = if ($summary -eq 'Ends run') { 'Miss' } else { 'Mode' }
    Assert-That ($label.IsVisible -and $value.IsVisible -and $label.Text -ceq $expectedLabel -and $value.Text -ceq $summary -and
        $value.ToolTip -ceq $summary -and $value.TextTrimming -eq 'CharacterEllipsis' -and
        $label.TranslatePoint([Windows.Point]::new(0,0), $facts).Y -eq 21 -and
        $value.TranslatePoint([Windows.Point]::new(0,0), $facts).X + $value.ActualWidth -le $afterInfo.ActualWidth) "$width x $height fits $expectedLabel on the second line"
    if ($w.FindName('TargetsPanel').IsVisible) {
        $scroll = $w.FindName('TargetsList').Parent
        Assert-That ($scroll.ExtentHeight -le $scroll.ViewportHeight -and $facts.FindName('healLabel').IsVisible -and
            $label.TranslatePoint([Windows.Point]::new(0,0), $facts.FindName('healLabel')).X -eq 0) 'all three targets fit and Miss aligns with Heals'
    }
}
$staticPrompt = 'Move a slider, tick a value, or pick a static mode.'
Assert-That ($miss.IsEnabled -and !$miss.IsChecked -and $tag.Text -ceq 'READY' -and $tag.Foreground.Color.ToString() -eq '#FF929299' -and
    $hint.Text -ceq $ready -and !$create.IsEnabled -and $status.Text -ceq $staticPrompt -and !$afterInfo.Content.Miss) 'static clicking starts ready with no pending edit'
Assert-That (!($rules | Where-Object { !$_.IsEnabled -or $_.IsChecked -or $_.FontFamily -ne $w.FontFamily -or
    $_.FontWeight -ne 'Medium' -or $_.FontSize -ne 14 -or (Part $_ 'rim').Padding -ne [Windows.Thickness]::new(12,3,12,3) }) -and
    [Windows.Automation.AutomationProperties]::GetName($miss) -ceq 'Never Miss' -and
    $hint.FontSize -eq 13.5 -and $tag.FontSize -eq 12 -and
    (Part $hp 'rim').Padding -eq [Windows.Thickness]::new(0,3,0,3) -and (Part $rg 'rim').Padding -eq (Part $hp 'rim').Padding -and
    $hp.FontFamily.Source -eq 'Cascadia Mono, Consolas' -and $rg.FontFamily -eq $hp.FontFamily -and $tag.FontFamily -eq $hp.FontFamily) 'display toggle and monospace chips keep separate padding and type'
Toggle-NeverMiss
$copyTitle = "$staticName Never Miss"
Assert-That ($miss.IsChecked -and $tag.Text -ceq 'ACTIVE' -and $tag.Foreground.Color.ToString() -eq '#FFF2F2F3' -and
    $hint.Text -ceq "$ready $([char]183) Original scoring kept" -and $name.Text -ceq $copyTitle -and $create.IsEnabled -and
    !$beforeInfo.Content.Miss -and $afterInfo.Content.Miss -ceq 'Ends run') 'Never Miss alone enables Create and changes only the copy facts'
$light = Look-Of $miss; $x = $light.Drift.X; Wait-Ui 250
Assert-That ($light.Wash -eq 0.8 -and $light.Halo -eq 1 -and $light.Rim -eq [Windows.Media.Colors]::White -and $light.Band -eq 0.8 -and
    $light.Light.HasAnimatedProperties -and $light.Drift.HasAnimatedProperties -and $light.Drift.X -ne $x) 'Never Miss has the active B+ Shimmer Fill'
Assert-NeverMissLayout 1120 820
Save-Shot '30-nevermiss-static-on'
Press $create
$created = [ScenarioTweaker.Scenario]::Load((Join-Path $lib.ScenarioFolder "$copyTitle.sce"))
Assert-That ($created.AlreadyNeverMiss -and $created.MadeByTweaker -and $created.Targets[0].Health -eq 50) 'Never Miss alone saves a recognized local copy'
Tick HealthChips 20; Tick HealthChips 150
Assert-That ($create.IsEnabled -and $create.Content -ceq 'Create 2 copies' -and $name.Text -ceq $copyTitle -and
    $afterInfo.Content.Miss -ceq 'Ends run') 'the batch base name keeps Never Miss ahead of HP'
Press $create
foreach ($percent in 20,150) {
    $variant = [ScenarioTweaker.Scenario]::Load((Join-Path $lib.ScenarioFolder "$copyTitle $percent% HP.sce"))
    Assert-That ($variant.AlreadyNeverMiss -and $variant.Targets[0].Health -eq 50 * $percent / 100) "$percent% HP copy has Never Miss"
}
Tick HealthChips 20; Tick HealthChips 150
Open-Local 'Smoothsphere'
Assert-That (!$miss.IsEnabled -and $miss.Opacity -eq 0.3 -and $tag.Text -ceq 'STATIC ONLY' -and $tag.Foreground.Color.ToString() -eq '#FF6A6A72' -and
    $hint.Text -ceq 'Static clicking scenarios only.' -and !$afterInfo.Content.Miss -and !$create.IsEnabled -and $name.Text -ceq 'Smoothsphere' -and
    !(Look-Of $miss).Light.HasAnimatedProperties) 'switching from active to moving disables and ignores Never Miss'
Save-Shot '31-nevermiss-moving-off'
$w.FindName('SizeBox').Text = '85'
Press $create
$moving = [ScenarioTweaker.Scenario]::Load((Join-Path $lib.ScenarioFolder 'Smoothsphere 15% Smaller.sce'))
Assert-That (!$moving.AlreadyNeverMiss -and $moving.HoldToFire) 'a moving copy retains its weapon and has no Never Miss edits'
Press ($w.FindName('Reset'))
Open-Local $copyTitle
Assert-That (!$miss.IsEnabled -and !$bard.IsEnabled -and $poke.IsEnabled -and $tag.Text -ceq 'READY' -and $tag.Foreground.Color.ToString() -eq '#FF929299' -and
    $hint.Text.Contains('Never Miss') -and $status.Text -ceq $staticPrompt -and !$afterInfo.Content.Miss -and !$create.IsEnabled) 'existing Never Miss cannot be applied twice'
$w.Width = 1100; $w.Height = 760
Open-Local '1w3ts reload'
Toggle-NeverMiss
Tick RegenChips 50
Assert-That ($w.FindName('TargetsPanel').IsVisible -and $afterInfo.Content.Miss -ceq 'Ends run' -and $afterInfo.Content.Heals -ceq '50% a second') 'Miss and Heals appear together with the target panel open'
Assert-NeverMissLayout 1100 760
Save-Shot '32-nevermiss-minsize'
$items = $w.FindName('TargetsList')
foreach ($i in 0..($items.Items.Count - 1)) {
    $presenter = $items.ItemContainerGenerator.ContainerFromIndex($i)
    $check = [Windows.Media.VisualTreeHelper]::GetChild($presenter, 0)
    $check.IsChecked = $false; Press $check
}
Assert-That (!$create.IsEnabled -and $status.Text -ceq 'Tick at least one target to change.') 'Never Miss cannot bypass empty target selection'
$check.IsChecked = $true; Press $check
Press ($w.FindName('Reset')); Wait-Ui 450
Assert-That (!$miss.IsChecked -and (Is-Quiet $miss) -and $tag.Text -ceq 'READY' -and !$afterInfo.Content.Miss -and !$create.IsEnabled) 'Reset all clears Never Miss, facts and shimmer'
function Assert-RulesReset {
    Press ($w.FindName('Reset')); Wait-Ui 450
    Assert-That (!($rules | Where-Object { $_.IsChecked -or !(Is-Quiet $_) }) -and !$afterInfo.Content.Miss -and
        $tag.Text -eq 'READY' -and !$create.IsEnabled) 'Reset all clears all rules, facts and shimmer clocks'
}
function Save-Variant($suffix) {
    $expected = "$staticName $suffix"
    if (!$create.IsEnabled -or $name.Text -cne $expected) { throw "Expected $expected, got $($name.Text) / $($status.Text)" }
    Press $create
    [ScenarioTweaker.Scenario]::Load((Join-Path $lib.ScenarioFolder "$expected.sce"))
}
Open-Local $staticName
Toggle-Rule $adaptive; Toggle-Rule $shrink
Assert-That (!$adaptive.IsChecked -and $shrink.IsChecked) 'Shrink replaces Adaptive'
Toggle-Rule $adaptive
Assert-That ($adaptive.IsChecked -and !$shrink.IsChecked) 'Adaptive replaces Shrink'
Toggle-Rule $poke; Toggle-Rule $miss; Toggle-Rule $bard
Assert-That (!$poke.IsChecked -and !$miss.IsChecked -and $bard.IsChecked) 'Bardpill clears Pokeball and Never Miss'
Toggle-Rule $miss
Assert-That (!$bard.IsChecked -and $miss.IsChecked) 'Never Miss clears Bardpill'
Toggle-Rule $bard; Toggle-Rule $poke
Assert-That (!$bard.IsChecked -and $poke.IsChecked) 'Pokeball clears Bardpill'
Assert-RulesReset
$w.Width = 1120; $w.Height = 820
Toggle-Rule $vbr; Toggle-Rule $miss
$w.FindName('SpeedBox').Text = '120'
$origX = $w.FindName('BallBefore').RenderTransform.X; $copyX = $w.FindName('BallAfter').RenderTransform.X
Wait-Ui 250
Assert-That ($w.FindName('SpeedBox').IsEnabled -and $w.FindName('SpeedSlider').IsEnabled -and $afterInfo.Content.Speed -eq '126' -and
    $beforeInfo.Content.Speed -eq '0' -and $origX -eq $w.FindName('BallBefore').RenderTransform.X -and
    $copyX -ne $w.FindName('BallAfter').RenderTransform.X -and $name.Text -ceq "$staticName 20% Faster VBR Never Miss") 'VBR speed affects the copy alone'
$w.FindName('SpeedBox').Text = '100'
Tick HealthChips 80; Tick HealthChips 130
Assert-That ($name.Text -ceq "$staticName VBR Never Miss" -and $create.Content -ceq 'Create 2 copies') 'batch prefix keeps every selected mode'
Tick HealthChips 80; Tick HealthChips 130
Assert-NeverMissLayout 1120 820 ('VBR' + $joiner + 'Never Miss')
Assert-That ($tag.Text -ceq '2 ACTIVE' -and $hint.Text.Contains('miss') -and $hint.Text.Contains('strafes')) 'live tag counts enabled modes and explains them'
$variant = Save-Variant 'VBR Never Miss'
Assert-That ($variant.AlreadyVbr -and $variant.AlreadyNeverMiss -and $variant.Targets[0].Speed -eq 105) 'VBR and Never Miss copy reloads'
Toggle-Rule $pressure
Assert-NeverMissLayout 1120 820 (@('VBR','Pressure','Never Miss') -join $joiner)
Save-Shot '34-static-modes-combo'
Toggle-Rule $shrink; Toggle-Rule $poke
Wait-Ui 200
$litRules = @($rules | Where-Object IsChecked)
Assert-That ($tag.Text -eq '5 ACTIVE' -and $litRules.Count -eq 5 -and !($litRules | Where-Object {
    $fx = Look-Of $_
    $fx.Wash -ne 0.8 -or $fx.Band -ne 0.8 -or $fx.Halo -ne 1 -or !$fx.Light.HasAnimatedProperties -or !$fx.Drift.HasAnimatedProperties
})) 'stacked rules use B+ Shimmer Fill'
In-Front $false; Wait-Ui 250
Assert-That (!(Ticking) -and !($litRules | Where-Object { (Look-Of $_).Drift.HasAnimatedProperties -or (Look-Of $_).Light.HasAnimatedProperties })) 'all rules pause when the window is inactive'
In-Front $true
Open-Local 'Smoothsphere'
Assert-That (!($rules | Where-Object { $fx = Look-Of $_
    $_.IsEnabled -or $_.Opacity -ne 0.3 -or (Part $_ 'b').Background.Color.ToString() -ne '#FF1C1C1F' -or
    $_.Foreground.Color.ToString() -ne '#FFC4C4C8' -or $fx.Light.HasAnimatedProperties -or $fx.Drift.HasAnimatedProperties -or
    $fx.Band -or $fx.Wash -or $fx.Halo }) -and $miss.IsChecked -and $tag.Text -eq 'STATIC ONLY' -and
    !$create.IsEnabled -and !$afterInfo.Content.Miss) 'moving scenarios dim all seven rules, including checked ones, without white fill or shimmer'
Save-Shot '35-static-modes-moving-off'
Open-Local $staticName
Assert-RulesReset
Toggle-Rule $pressure; Toggle-Rule $shrink; Toggle-Rule $miss
$variant = Save-Variant 'Pressure Shrink Never Miss'
Assert-That ($variant.AlreadyPressure -and $variant.AlreadyShrink -and $variant.AlreadyNeverMiss -and
    $variant.Targets.Count -eq 11) 'Pressure, Shrink and Never Miss copy reloads with ten new targets'
$w.Width = 1100; $w.Height = 760
Open-Local '1w3ts reload'
Tick RegenChips 50
Assert-NeverMissLayout 1100 760 (@('Pressure','Shrink','Never Miss') -join $joiner)
Save-Shot '36-static-modes-minsize'
Assert-RulesReset
Open-Local "$staticName Pressure Shrink Never Miss"
Assert-That (!$pressure.IsEnabled -and !$shrink.IsEnabled -and !$miss.IsEnabled -and !$vbr.IsEnabled -and
    !$bard.IsEnabled -and $hint.Text.Contains('Pressure')) 'existing Pressure blocks incompatible generators'
Open-Local "$staticName VBR Never Miss"
Assert-That (!$vbr.IsEnabled -and $pressure.IsEnabled -and $hint.Text.Contains('VBR')) 'existing VBR is explained'
Open-Local $staticName
Toggle-Rule $poke
Assert-That ($afterInfo.Content.Kill -ceq '0.04 s' -and $afterInfo.Content.HitCount -ceq '5 hits') 'Pokeball starts at five hits in 0.04 seconds'
Tick HealthChips 200
Assert-That ($afterInfo.Content.Kill -ceq '0.09 s' -and $afterInfo.Content.HitCount -ceq '10 hits') 'Pokeball duration scales with health'
Tick HealthChips 200
$variant = Save-Variant 'Pokeball'
Assert-That ($variant.AlreadyPokeball -and $variant.ShotGap -eq 0.01 -and $variant.Damage -eq 10) 'Pokeball copy reloads'
Assert-RulesReset
Open-Local "$staticName Pokeball"
Assert-That (!$poke.IsEnabled -and !$bard.IsEnabled -and $miss.IsEnabled -and $hint.Text.Contains('Pokeball')) 'existing Pokeball allows Never Miss'
Open-Local $staticName
Toggle-Rule $bard
$variant = Save-Variant 'Bardpill'
Assert-That ($variant.AlreadyBardpill -and $afterInfo.Content.Miss -eq 'Bardpill') 'Bardpill copy reloads'
Assert-RulesReset
In-Front $false
$animations.SetValue($null, $windowsAnimations)
$cover = Join-Path $tmp 'nevermiss.png'
$drawCover = [Delegate]::CreateDelegate([Action[string,string,string]], $app.GetType('ScenarioTweaker.Look').GetMethod('SavePreview', [type[]]@([string],[string],[string])))
$drawCover.Invoke($cover, $copyTitle, $null)
[IO.File]::Copy($cover, (Join-Path $Shots '33-nevermiss-cover.png'), $true)
$modeCover = Join-Path $tmp 'modes.png'
$drawCover.Invoke($modeCover, "$staticName 15% Smaller VBR Never Miss", $null)
[IO.File]::Copy($modeCover, (Join-Path $Shots '37-static-modes-cover.png'), $true)

# Use installed map bytes in the temporary library when available. All saves stay in that library.
$vgs = 'Aimerz+ VGS Easy S1'
$plaza = 'Ground Plaza Sparky v3 Easy'
$installed = [ScenarioTweaker.Library]::Find()
$real = if ($installed) { $installed.List() }
foreach ($scenario in $vgs,$plaza) {
    $file = $real | Where-Object Name -eq $scenario | Select-Object -First 1
    if ($file) { [IO.File]::Copy($file.Path, (Join-Path $lib.WorkshopFolder "$scenario.sce")) }
    elseif ($scenario -eq $vgs) { Add-PracticeScenario $scenario -targets 4 }
    else { Add-PracticeScenario $scenario -targets 6 }
}
$search.Text = $vgs
Press ($w.FindName('Refresh'))
Wait-For { $list.Items.Count -eq 1 -and $list.Items[0].Name -eq $vgs } 10
Open-Local $vgs
$items = $w.FindName('TargetsList')
$scope = $w.FindName('AllBotsButton')
$resetBot = $w.FindName('ResetBot')
$sizeBox = $w.FindName('SizeBox'); $speedBox = $w.FindName('SpeedBox')
function Bot-Check($i) {
    [Windows.Media.VisualTreeHelper]::GetChild($items.ItemContainerGenerator.ContainerFromIndex($i), 0)
}
function Pick-Bot($i) { Press (Bot-Check $i).Content; Wait-Ui 100 }
function Assert-BotLayout($width, $height, $n) {
    $w.UpdateLayout()
    $scroll = $items.Parent
    Assert-That ($w.ActualWidth -eq $width -and $w.ActualHeight -eq $height -and $items.Items.Count -eq $n -and
        $scroll -is [Windows.Controls.ScrollViewer] -and $scroll.ExtentHeight -le $scroll.ViewportHeight -and
        $editor.RowDefinitions[6].Offset + 40 -eq $editor.ActualHeight -and $w.FindName('After').ActualHeight -gt 16 -and
        $w.FindName('AfterLabel').TranslatePoint([Windows.Point]::new(0,0), $w.FindName('Dithered')).X +
        $w.FindName('AfterLabel').ActualWidth -le 0) "$width x $height fits all $n bots, preview headings, ruler and reset"
}
$w.Width = 1120; $w.Height = 820; Wait-Ui 350
$original = [ScenarioTweaker.Scenario]::Load($w.Tag)
Assert-That ($scope.IsChecked -and !$resetBot.IsVisible -and !$create.IsEnabled -and !$miss.IsEnabled) 'starts in All bots with no stale edits'
Pick-Bot 0
$sizeBox.Text = '150'; Wait-Ui 200
Assert-That (!$scope.IsChecked -and $items.Items[0].Editing -and $resetBot.IsVisible -and
    $w.FindName('BeforeLabel').Text.EndsWith($items.Items[0].Name) -and $w.FindName('AfterLabel').Text.EndsWith($items.Items[0].Name) -and
    $items.Items[0].Badge -ceq '+50% size' -and [double]$afterInfo.Content.Size -eq 1.5 * [double]$beforeInfo.Content.Size -and
    [Math]::Abs($w.FindName('BallAfter').Width / $w.FindName('BallBefore').Width - 1.5) -lt 0.001) 'first bot alone grows in the facts, badge and animated preview'
Pick-Bot 1
Assert-That ($create.IsEnabled -and !$resetBot.IsVisible -and $sizeBox.Text -eq '100' -and !$items.Items[0].Editing -and
    $afterInfo.Content.Size -eq $beforeInfo.Content.Size -and $w.FindName('AfterLabel').Text.EndsWith($items.Items[1].Name)) 'an unchanged second bot keeps Create available'
$w.FindName('SpeedSlider').Value = 120; Wait-Ui 450
Assert-That ($speedBox.Text -eq '120' -and $items.Items[1].Badge -ceq '+20% spd' -and
    [double]$afterInfo.Content.Speed -eq 1.2 * [double]$beforeInfo.Content.Speed -and $name.Text.Contains($items.Items[0].Name) -and
    $name.Text.Contains($items.Items[1].Name)) 'second bot alone moves faster and both names appear'
Assert-BotLayout 1120 820 4
Save-Shot '38-vgs-bots'
Press $scope; Wait-Ui 350
Assert-That ($scope.IsChecked -and !$resetBot.IsVisible -and $sizeBox.Tag -eq 'Mixed' -and !$sizeBox.Text -and
    $speedBox.Tag -eq 'Mixed' -and !$speedBox.Text -and $create.IsEnabled -and $w.FindName('AfterLabel').Text -eq 'Your copy') 'Mixed size and speed are valid in All bots'
Save-Shot '39-vgs-mixed'
Pick-Bot 0
Press $resetBot; Wait-Ui 100
Assert-That (!$items.Items[0].Badge -and $sizeBox.Text -eq '100' -and !$resetBot.IsVisible -and
    $items.Items[1].Badge -eq '+20% spd' -and $create.IsEnabled) 'Reset bot leaves the other bot and Create intact'
$sizeBox.Text = '150'; Press $scope
$path = Join-Path $lib.ScenarioFolder ($name.Text + '.sce')
Press $create
$both = [ScenarioTweaker.Scenario]::Load($path)
$drawCover.Invoke((Join-Path $tmp 'vgs.png'), $both.Name, $both.Description)
[IO.File]::Copy((Join-Path $tmp 'vgs.png'), (Join-Path $Shots '41-vgs-cover.png'), $true)
foreach ($i in 0..3) {
    $factor = if ($i -eq 0) { 1.5 } else { 1 }
    $rate = if ($i -eq 1) { 1.2 } else { 1 }
    Assert-That ($both.MadeByTweaker -and $both.Targets[$i].BotName -eq $original.Targets[$i].BotName -and
        [Math]::Abs($both.Targets[$i].Radius - $original.Targets[$i].Radius * $factor) -lt 0.001 -and
        $both.Targets[$i].Speed -eq $original.Targets[$i].Speed * $rate) "created copy reloads bot $i independently"
}
$sizeBox.Text = '125'
$w.FindName('SpeedSlider').Value = 110
Assert-That (!$sizeBox.Tag -and !$speedBox.Tag -and @($items.Items | Where-Object Badge -like '+25% size*+10% spd').Count -eq 4) 'typing and sliding overwrite each mixed field'
Press ($w.FindName('Reset'))
$w.Width = 1100; $w.Height = 760
Open-Local $plaza
Pick-Bot 0
$speedBox.Text = '120'
Tick HealthChips 150; Tick HealthChips 200
Assert-That ($hp.IsChecked -and @($w.FindName('HealthChips').Children | Where-Object IsChecked).Count -eq 1) 'one HP chip at a time for a single bot'
$w.FindName('HealthOther').Text = '175'
Assert-That (!$hp.IsChecked -and $items.Items[0].Badge.Contains('175% HP')) 'typing HP replaces the chip'
Tick HealthChips 150; Tick HealthChips 150
Tick RegenChips 50; Tick RegenChips 80
Assert-That (!$w.FindName('HealthOther').Text -and !$items.Items[0].Badge.Contains('HP') -and !$rg.IsChecked -and
    $afterInfo.Content.Heals -eq '80% a second') 'clicking again restores original HP and regen uses one chip'
Tick RegenChips 80
Pick-Bot 1; $sizeBox.Text = '85'
Pick-Bot 2; Tick HealthChips 150
Pick-Bot 3; Tick RegenChips 50
Pick-Bot 4; $sizeBox.Text = '150'
Pick-Bot 5; $speedBox.Text = '110'; Wait-Ui 350
Assert-BotLayout 1100 760 6
Assert-That (@($items.Items | Where-Object Badge).Count -eq 6) 'six bot badges visible at minimum size'
Save-Shot '40-plaza-bots'
Press $scope
$name.Text = 'Plaza custom'
Press $create
$one = [ScenarioTweaker.Scenario]::Load((Join-Path $lib.ScenarioFolder 'Plaza custom.sce'))
Assert-That ($one.Targets[2].Health -eq $items.Items[2].Target.Health * 1.5 -and $one.Targets[3].Regen -eq $items.Items[3].Target.Health * 0.5 -and
    $one.Targets[4].Radius -eq $items.Items[4].Target.Radius * 1.5 -and
    $one.Targets[5].Speed -eq [Math]::Round($items.Items[5].Target.Speed * 1.1, 5)) 'no batch chips keeps independent HP, regen, size and speed'
Tick HealthChips 50; Tick HealthChips 200; Tick RegenChips 30
Pick-Bot 2
Assert-That ($items.Items[2].Badge -eq '150% HP' -and !$hp.IsChecked) 'batch choices leave individual values intact'
Press $scope
Assert-That ($create.Content -eq 'Create 2 copies') 'All bots restores the batch'
Press $create
foreach ($percent in 50,200) {
    $batch = [ScenarioTweaker.Scenario]::Load((Join-Path $lib.ScenarioFolder "Plaza custom $percent% HP 30% Regen.sce"))
    foreach ($i in 0..5) {
        $t = $batch.Targets[$i]
        Assert-That ($t.Health -eq $items.Items[$i].Target.Health * $percent / 100 -and $t.Regen -eq $t.Health * 0.3 -and
            $t.Speed -eq $one.Targets[$i].Speed -and $t.Radius -eq $one.Targets[$i].Radius) "batch $percent% HP keeps bot $i size and speed"
    }
}
Pick-Bot 4; Press ($w.FindName('Reset'))
Assert-That ($scope.IsChecked -and !$create.IsEnabled -and !$hp.IsChecked -and !($items.Items | Where-Object Badge)) 'Reset all clears every bot and batch'
$check = Bot-Check 0; $check.IsChecked = $false; Press $check
$sizeBox.Text = '130'
Assert-That (!$items.Items[0].Badge -and @($items.Items | Where-Object Badge -eq '+30% size').Count -eq 5) 'All bots only changes checked rows'

# Closing the window ends a running Steam worker, so Steam never keeps counting KovaaK's as open.
$progress = [Collections.Concurrent.ConcurrentQueue[string]]::new()
$pending = [Background]::Upload([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'hang')), $lib, $extra, $progress)
Wait-For { $progress -contains 'Uploading... 25%' } 30
$queuedProgress = [Collections.Concurrent.ConcurrentQueue[string]]::new()
$queued = [Background]::Upload([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'ok')), $lib, $extra, $queuedProgress)
$running = Count-Workers
$w.Close()
$ended = $pending.Wait(5000)
Assert-That ($progress -contains 'Uploading... 25%' -and $running -eq 1 -and $ended -and $pending.Result.Problem -ceq 'Steam stopped before it finished.' -and
    $pending.Result.ItemId -eq [TestWorkshop]::Item -and !(Count-Workers)) 'closing the window ends the running Steam worker at once and keeps its item ID'
Assert-That ($queued.Wait(5000) -and $queued.Result.Problem -eq 'Scenario Tweaker is closing.' -and $queuedProgress.IsEmpty -and !(Count-Workers)) 'a queued request never starts after the window closes'
$missing = [ScenarioTweaker.MainView]::new($null, $null, $steam.Uploader(), $steam.Opener(), $online.Search, $online.Fetch)
$w = $missing.Window; $w.WindowStartupLocation = 'Manual'; $w.Left = -6000; $w.ShowActivated = $false; $w.Show(); Wait-Ui 400
Assert-That ($w.FindName('PickFolder').IsVisible -and !$w.FindName('Create').IsVisible -and $w.FindName('Upload').IsVisible -and
    !$w.FindName('Upload').IsEnabled -and $w.FindName('RelicDagger').IsVisible) 'missing library replaces Create with Choose folder'
Save-Shot '7-notfound'
Press ($w.FindName('GuideButton')); Wait-Ui 200
Assert-That ($w.FindName('GuideOverlay').IsVisible -and $w.FindName('GuideSpot').IsVisible) 'manual Guide opens without a library'
foreach ($step in 2..6) {
    Press ($w.FindName('GuideNext')); $w.UpdateLayout()
    $r = Bounds-Of ($w.FindName('GuideCard'))
    Assert-That (!$w.FindName('GuideSpot').IsVisible -and !$w.FindName('GuideNotch').IsVisible -and
        [Math]::Abs($r.Left * 2 + $r.Width - $w.Content.ActualWidth) -le 1 -and
        [Math]::Abs($r.Top * 2 + $r.Height - $w.Content.ActualHeight) -le 1) "no map centers step $step without a broken frame"
}
$null = [Windows.Input.Keyboard]::Focus($w.FindName('Search'))
Assert-That ($w.FindName('GuideCard').IsKeyboardFocusWithin) 'without a spotlight the library cannot take focus'
Press-Escape
$w.FindName('Online').IsChecked = $true
$list = $w.FindName('Scenarios')
Wait-For { $list.Items.Count -gt 0 } 5
$folder = $w.FindName('PickFolder'); $create = $w.FindName('Create')
Assert-That ($folder.IsVisible -and !$create.IsVisible -and $list.Items.Count -gt 0) 'Online still offers Choose folder when the library is missing'
# Supply the picked practice folder without showing the native folder dialog.
$missing.GetType().GetField('library', 'Instance,NonPublic').SetValue($missing, $lib)
$missing.GetType().GetMethod('LoadList', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($missing, $null)
Assert-That ($folder.Visibility -eq 'Collapsed' -and $create.Visibility -eq 'Visible') 'choosing a folder on Online restores Create immediately'
$all = $missing.GetType().GetField('all', 'Instance,NonPublic')
Wait-For { $all.GetValue($missing).Count -gt 0 } 5
Assert-That ($w.FindName('EmptyTitle').Text -eq 'Pick a scenario' -and
    $w.FindName('EmptyText').Text -eq 'Choose one on the left, then change its targets.') 'choosing a folder on Online clears the missing folder message'
Assert-That ($w.FindName('Count').Text -eq 'Showing 50 of 126') 'choosing a folder keeps the Online result count'
$list.SelectedItem = @($list.Items | Where-Object Name -eq 'Smoothsphere')[0]
$w.FindName('SizeBox').Text = '125'
foreach ($tab in 'Online','Local') {
    $w.FindName($tab).IsChecked = $true
    Assert-That ($w.FindName('Editor').IsVisible -and $w.FindName('Title').Text -eq 'Smoothsphere' -and
        $folder.Visibility -eq 'Collapsed' -and $create.Visibility -eq 'Visible' -and $create.IsEnabled) "the opened scenario keeps Create available on $tab"
}
$w.Close()

# The only guide marker these windows can write lives under the temporary practice folder.
$marker = Join-Path $tmp 'tour\guide.txt'
function Open-GuideWindow {
    $tour = [ScenarioTweaker.MainView]::new($lib, $null, $steam.Uploader(), $steam.Opener(), $online.Search, $online.Fetch, $marker)
    $script:w = $tour.Window
    $w.WindowStartupLocation = 'Manual'; $w.Left = -6000; $w.Top = 0; $w.ShowActivated = $false; $w.ShowInTaskbar = $false
    $script:list = $w.FindName('Scenarios')
    $w.Show()
    Wait-For { $list.Items.Count -gt 0 } 10
    Wait-Ui 250
}
function Assert-GuideStep($step, $zone) {
    Wait-Ui 230
    $w.UpdateLayout()
    $main = $w.FindName('Main')
    $spot = Bounds-Of ($w.FindName('GuideSpot'))
    $card = Bounds-Of ($w.FindName('GuideCard'))
    $area = Bounds-Of ($w.FindName($zone))
    $counter = $w.FindName('GuideCounter')
    $number = [Windows.Documents.TextRange]::new($counter.ContentStart, $counter.ContentEnd).Text
    $tick = $w.FindName('GuideTicks').Children[$step-1]
    $label = "$number at $($w.ActualWidth) x $($w.ActualHeight)"
    Assert-That ($main.IsEnabled -and $w.FindName('GuideOverlay').IsVisible -and $number -ceq ('{0:00} / 06' -f $step) -and
        $tick.Tag -eq 'active' -and $tick.Content -eq ('{0:00}' -f $step) -and $w.FindName('GuideTitle').Text -ceq $titles[$step-1] -and
        $w.FindName('GuideBack').IsEnabled -eq ($step -gt 1)) "$label shows the right step, tick and Back state"
    Assert-That ($w.FindName('GuideSpot').IsVisible -and $spot.Width -gt 0 -and $spot.Height -gt 0 -and
        [Math]::Abs($spot.Top - $area.Top) -le 1 -and [Math]::Abs($spot.Bottom - $area.Bottom) -le 1 -and
        [Math]::Abs($spot.Left - $area.Left) -le 1 -and [Math]::Abs($spot.Right - $area.Right) -le 1 -and
        $spot.Left -ge 0 -and $spot.Top -ge 0 -and $spot.Right -le $main.ActualWidth -and $spot.Bottom -le $main.ActualHeight) "$label frames $zone ($spot)"
    Assert-That (!$card.IntersectsWith($spot) -and $card.Left -ge 8 -and $card.Top -ge 8 -and
        $card.Right -le $main.ActualWidth - 8 -and $card.Bottom -le $main.ActualHeight - 8 -and
        $w.FindName('GuideNotch').IsVisible -and ($step -ne 1 -or $card.Left -gt $spot.Right)) "$label card clears frame and window edges ($card)"
    $overlay = $w.FindName('GuideOverlay')
    $popover = $w.FindName('GuideCard')
    Assert-That ($overlay.Opacity -eq 1 -and !$overlay.Effect -and $popover.Opacity -eq 1 -and
        $popover.Children[0].RenderTransform.Value.IsIdentity) "$label overlay settles at full opacity and scale"
    $lit = [Windows.Point]::new($spot.Left+30, $spot.Top+$spot.Height/2)
    $dark = if ($step -eq 1) { [Windows.Point]::new(700,20) } else { [Windows.Point]::new(100,120) }
    $scrim = $w.FindName('GuideScrim')
    Assert-That ($w.Content.InputHitTest($dark) -eq $scrim -and $w.Content.InputHitTest($lit) -ne $scrim -and
        !$scrim.Data.FillContains($lit) -and $scrim.Data.FillContains($dark)) "$label blocks clicks only in the dim area"
}
$titles = 'Library & My Tweaks','Live 1:1 Stage','Size, Speed, HP & Regen','Static Modes','Per-Bot Tweaks','Safe Copy & Steam Upload'
$zones = 'LibraryPane','StagePane','ControlsPane','StaticStrip','TargetsPanel','ActionFooter'
Open-GuideWindow
$guide = $w.FindName('GuideButton'); $next = $w.FindName('GuideNext'); $ticks = $w.FindName('GuideTicks').Children
$overlay = $w.FindName('GuideOverlay'); $action = $w.FindName('GuideAction'); $title = $w.FindName('Title')
$items = $w.FindName('TargetsList')
Assert-That ($overlay.IsVisible -and $w.FindName('Empty').IsVisible -and !$w.Tag -and !(Test-Path $marker) -and
    $ticks.Count -eq 6 -and (Part $guide 'band') -and [Windows.Automation.AutomationProperties]::GetName($guide) -eq 'Guide') 'first launch opens the tour before a map is selected'
$header = Bounds-Of $guide
Assert-GuideStep 1 LibraryPane
$hit = $w.Content.InputHitTest([Windows.Point]::new($header.Left+$header.Width/2, $header.Top+$header.Height/2))
Assert-That ($hit -eq $guide -or $guide.IsAncestorOf($hit)) 'Guide is clickable above the dimmed header'
Press-Key Right ($w.FindName('Search'))
Assert-That ($w.FindName('GuideTitle').Text -eq $titles[0]) 'arrow keys in search stay in the text box'
Press $next
Wait-For { $w.FindName('Editor').IsVisible } 10
Assert-That ($title.Text -eq $vgs -and $list.SelectedItem.Path -eq $w.Tag -and $items.Items.Count -gt 1 -and
    (Bounds-Of $guide) -eq $header) 'Next selects a local multi-bot map and keeps Guide in the exact same position'
Press ($w.FindName('GuideBack'))
Assert-That ($w.FindName('GuideTitle').Text -ceq $titles[0]) 'Back returns to the library'
Press $ticks[2]; Press-Key Left
Assert-That ($w.FindName('GuideTitle').Text -ceq $titles[1]) 'a tick jumps to step 3 and Left goes back to step 2'
Press-Key Right
Assert-That ($w.FindName('GuideTitle').Text -ceq $titles[2]) 'Right advances one step'
Press $guide
Assert-That (!$overlay.IsVisible -and !(Test-Path $marker)) 'toggling Guide off does not mark the tour seen'
Press $guide
foreach ($size in @(@(1120,820),@(1100,760))) {
    $w.Width = $size[0]; $w.Height = $size[1]
    foreach ($step in 1..6) {
        if ($step -eq 1) { Press $ticks[0] } else { Press $next }
        Assert-GuideStep $step $zones[$step-1]
        if ($w.Width -eq 1120 -and $step -eq 1) { Save-Shot '42-guide-step1' }
        if ($w.Width -eq 1120 -and $step -eq 4) {
            Assert-That ($action.IsVisible -and $action.Content -ceq 'Try it on a static map') 'moving scenario offers the static demo'
            Save-Shot '43-guide-step4'
            Press $action
            Assert-That ([ScenarioTweaker.Scenario]::Load($w.Tag).IsStaticClicking -and !$action.IsVisible) 'static link opens a real local static map'
            Assert-GuideStep 4 StaticStrip
        }
        if ($step -eq 5) {
            Assert-That ($title.Text -ceq $vgs -and !$action.IsVisible) 'step 5 shows the original VGS bot picker'
            if ($w.Width -eq 1100) { Save-Shot '44-guide-step5' }
        }
        if ($w.Width -eq 1100 -and $step -eq 6) { Save-Shot '45-guide-step6' }
    }
}
Assert-That ($next.Content -ceq 'Start tweaking' -and !(Test-Path $marker)) 'the marker is absent until the tour is dismissed'
Press $next
Assert-That (!$overlay.IsVisible -and [IO.File]::ReadAllText($marker) -ceq 'seen=1') 'Start tweaking finishes and writes the temporary marker'
$w.Close()
Open-GuideWindow
$guide = $w.FindName('GuideButton'); $overlay = $w.FindName('GuideOverlay'); $action = $w.FindName('GuideAction')
$ticks = $w.FindName('GuideTicks').Children
Assert-That (!$overlay.IsVisible -and $guide.IsVisible) 'the second launch reads the marker and stays closed'
[IO.File]::Delete($marker)
Press $guide
Assert-GuideStep 1 LibraryPane
Press $ticks[4]
Wait-For { $w.FindName('TargetsPanel').IsVisible } 10
Assert-GuideStep 5 TargetsPanel
Press ($w.FindName('GuideSkip'))
Assert-That (!$overlay.IsVisible -and [IO.File]::ReadAllText($marker) -ceq 'seen=1') 'Skip writes the temporary marker'
[IO.File]::Delete($marker)
Open-Local Smoothsphere
$single = $w.Tag
$w.FindName('SizeBox').Text = '125'
$w.FindName('CopyName').Text = 'My unsaved draft'
Tick HealthChips 50; Tick HealthChips 200
Press $guide; Press $ticks[4]
Wait-For { $action.IsVisible } 10
Assert-GuideStep 5 NotePane
Assert-That ($action.Content -ceq 'Show a map with several bots' -and $w.FindName('GuideBody').Text.EndsWith('Multi-bot maps show the bot picker here.')) 'one bot offers the multi-bot demo with an explanation'
Press $action
Assert-GuideStep 5 TargetsPanel
Assert-That ($w.Tag -ne $single -and $w.FindName('TargetsList').Items.Count -gt 1 -and !$action.IsVisible) 'multi-bot link opens the real picker'
Press ($w.FindName('GuideNext'))
Assert-That ($w.Tag -eq $single -and $list.SelectedItem.Path -eq $single -and $w.FindName('SizeBox').Text -eq '125' -and
    $w.FindName('CopyName').Text -eq 'My unsaved draft' -and $w.FindName('Create').Content -eq 'Create 2 copies') 'leaving the demo restores the original map, slider, custom name and batch'
Press $ticks[4]; Press $action; Press-Escape
Assert-That (!$overlay.IsVisible -and $w.Tag -eq $single -and [Windows.Input.FocusManager]::GetFocusedElement($w) -eq $guide -and
    [IO.File]::ReadAllText($marker) -ceq 'seen=1') 'Escape restores the map, focuses Guide and marks the tour seen'
Press $guide; Press $ticks[5]; Press-Key Right
Assert-That (!$overlay.IsVisible) 'Right on step 6 finishes the tour'
$w.Close()

Add-TestCode @'
using System.Runtime.InteropServices;

public static class TestModifiers
{
    [DllImport("user32.dll")] static extern bool GetKeyboardState(byte[] keys);
    [DllImport("user32.dll")] static extern bool SetKeyboardState(byte[] keys);

    // Changes this thread's own key table only, so a key held on the real keyboard cannot turn Tab into Shift+Tab.
    public static void Set(bool shift)
    {
        var keys = new byte[256];
        GetKeyboardState(keys);
        foreach (int key in new[] { 0x10, 0x11, 0x12, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5 }) keys[key] = 0;
        if (shift) keys[0x10] = keys[0xA0] = 0x80;
        SetKeyboardState(keys);
    }
}
'@
# Let WPF promote preview events to normal key events and run its command and navigation handlers.
function Send-GuideKey([Windows.Input.Key]$code, $source = [Windows.Input.Keyboard]::FocusedElement, [switch]$Shift) {
    [TestModifiers]::Set($Shift)
    try {
        foreach ($event in [Windows.Input.Keyboard]::PreviewKeyDownEvent, [Windows.Input.Keyboard]::PreviewKeyUpEvent) {
            $key = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, [Windows.PresentationSource]::FromVisual($w), [Environment]::TickCount, $code)
            $key.RoutedEvent = $event
            $key.Source = $source
            $null = [Windows.Input.InputManager]::Current.ProcessInput($key)
        }
    }
    finally { [TestModifiers]::Set($false) }
}
function Test-GuideFocus($zone) {
    if ($card.IsKeyboardFocusWithin) { return $true }
    if (!$zone) { return $false }
    $focus = [Windows.Input.Keyboard]::FocusedElement
    return $guide.IsKeyboardFocusWithin -or ($focus -and $focus.IsVisible -and $w.FindName('Main').IsKeyboardFocusWithin -and
        (Bounds-Of ($w.FindName($zone))).Contains((Bounds-Of $focus)))
}
function Assert-GuideTraversal($start, $zone) {
    foreach ($direction in 'Next','Previous','Up','Down','Left','Right','Tab','KeyUp','KeyDown','Home','End') {
        $null = [Windows.Input.Keyboard]::Focus($start)
        $safe = $start.IsKeyboardFocused
        foreach ($i in 1..12) {
            if (!$safe) { break }
            if ($direction -like 'Key*') { Send-GuideKey ($direction.Substring(3)) }
            elseif ($direction -in 'Tab','Home','End') { Send-GuideKey $direction }
            else {
                $request = [Windows.Input.TraversalRequest]::new($direction)
                $null = [Windows.Input.Keyboard]::FocusedElement.MoveFocus($request)
            }
            $safe = Test-GuideFocus $zone
        }
        Assert-That $safe "$direction from $($start.Name) stays in the card or the lit area"
    }
}
function Assert-BlockedCreate($step) {
    $null = [Windows.Input.Keyboard]::Focus($create)
    Assert-That ($create.IsEnabled -and !$create.IsKeyboardFocused) "step $step refuses focus on enabled, dimmed Create"
    foreach ($key in 'Enter','Space') {
        $null = [Windows.Input.Keyboard]::Focus($w.FindName('GuideSkip'))
        Send-GuideKey $key $create
        Assert-That $next.IsKeyboardFocused "step $step redirects a stray $key on Create back to Next"
    }
    $onClick.Invoke($create, $null)
    Assert-That ($create.IsEnabled -and [IO.Directory]::GetFiles($lib.ScenarioFolder, '*.sce').Count -eq $initial) "step $step blocks Enter, Space and direct Create without writing any copies"
}

# Make Delete as well as Create a real, enabled focus target in a small practice library.
$lib = [ScenarioTweaker.Library]::new((Join-Path $tmp 'tour-keys'))
$null = New-Item -ItemType Directory -Force $lib.WorkshopFolder
Add-PracticeScenario 'Moving'
Add-PracticeScenario '1w3ts reload' -speed '0.0' -targets 3 -category SemiAuto
$moving = [ScenarioTweaker.Scenario]::Load((Join-Path $lib.WorkshopFolder 'Moving.sce'))
$null = $lib.SaveCopy($moving, 'Editable', [ScenarioTweaker.Change]::new(), $moving.Targets)
$initial = [IO.Directory]::GetFiles($lib.ScenarioFolder, '*.sce').Count
Open-GuideWindow
$guide = $w.FindName('GuideButton'); $card = $w.FindName('GuideCard'); $next = $w.FindName('GuideNext')
$ticks = $w.FindName('GuideTicks').Children; $action = $w.FindName('GuideAction')
$create = $w.FindName('Create'); $upload = $w.FindName('Upload'); $slider = $w.FindName('SizeSlider')
$onClick = $create.GetType().GetMethod('OnClick', [Reflection.BindingFlags]'Instance,NonPublic')
Open-Local Editable
$w.FindName('SizeBox').Text = '132'
Assert-That ($create.IsEnabled -and $w.FindName('Delete').IsEnabled) 'keyboard test starts with both file actions enabled'
Press $guide; Wait-Ui 250
Assert-GuideTraversal ($w.FindName('Search')) LibraryPane
foreach ($control in $slider, $w.FindName('HealthChips').Children[0], $w.FindName('Delete')) {
    $null = [Windows.Input.Keyboard]::Focus($control)
    Assert-That ($control.IsEnabled -and !$control.IsKeyboardFocused -and (Test-GuideFocus LibraryPane)) "step 1 blocks $($control.Name) $($control.Content)"
}
Assert-BlockedCreate 1
Press $ticks[1]; $w.UpdateLayout()
Assert-BlockedCreate 2
Press $ticks[2]; Wait-Ui 250
Assert-GuideTraversal $next
foreach ($control in 'Dithered','Delete','Search') {
    $null = [Windows.Input.Keyboard]::Focus($w.FindName($control))
    Assert-That $card.IsKeyboardFocusWithin "step 3 blocks focus on $control"
}
Assert-BlockedCreate 3
$null = [Windows.Input.Keyboard]::Focus($slider)
Send-GuideKey Right
Assert-That ($slider.IsKeyboardFocused -and $slider.Value -eq 133 -and $ticks[2].Tag -eq 'active') 'Right increases a lit slider by 1% on step 3'
Send-GuideKey Left
Assert-That ($slider.Value -eq 132 -and $ticks[2].Tag -eq 'active') 'Left decreases a lit slider by 1% on step 3'
Press $next
Wait-For { $action.IsVisible } 5
Assert-That ($next.IsKeyboardFocused -and $action.Content -ceq 'Try it on a static map') 'step 4 takes focus back from the now dimmed slider'
Press $action; Wait-Ui 250
$miss = $w.FindName('NeverMiss')
$null = [Windows.Input.Keyboard]::Focus($miss)
$miss.GetType().GetMethod('OnClick', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($miss, $null)
Assert-That ($miss.IsKeyboardFocused -and $miss.IsChecked -and $create.IsEnabled) 'lit Never Miss enables Create in the static demo'
Assert-GuideTraversal $miss StaticStrip
$null = [Windows.Input.Keyboard]::Focus($miss)
Send-GuideKey Down
Assert-That ($card.IsKeyboardFocusWithin -and $ticks[3].Tag -eq 'active') 'Down at the edge of the static strip returns to the card'
Assert-BlockedCreate 4
Press $ticks[4]; $w.UpdateLayout()
Assert-BlockedCreate 5
Press $ticks[5]; $w.UpdateLayout()
$null = [Windows.Input.Keyboard]::Focus($create)
Assert-That $create.IsKeyboardFocused 'step 6 allows focus on lit Create'
Send-GuideKey Enter
Assert-That ([IO.Directory]::GetFiles($lib.ScenarioFolder, '*.sce').Count -eq ($initial + 1)) 'Enter on lit Create saves exactly one practice copy'
Press $guide

Open-Local Moving
$w.FindName('SizeBox').Text = '140'
Press $create
$savedName = $upload.ToolTip
Assert-That ($upload.IsEnabled -and $savedName) 'the original has a shortcut to its new copy'
Press $guide
foreach ($step in 4,5) {
    Press $ticks[$step-1]; Wait-For { $action.IsVisible } 5
    Press $action
    Assert-That (!$upload.IsEnabled -and $w.FindName('Title').Text -eq '1w3ts reload') "demo $step hides the shortcut"
    if ($step -eq 5) { [IO.File]::AppendAllText((Join-Path $lib.ScenarioFolder "$savedName.sce"), 'changed') }
    Press $ticks[5]
    if ($step -eq 4) { Assert-That ($upload.IsEnabled -and $upload.ToolTip -ceq $savedName) 'leaving the demo restores Upload for the unchanged copy' }
    else { Assert-That (!$upload.IsEnabled) 'the demo never restores Upload for a replaced copy' }
}
$w.Close()

# A list scrolls inside the lit area, so rows past its edges still belong to it.
function Send-GuideClick($row) {
    $view = Bounds-Of $scroller; $box = Bounds-Of $row
    $hit = $w.Content.InputHitTest([Windows.Point]::new($box.Left + 60, ([Math]::Max($box.Top, $view.Top) + [Math]::Min($box.Bottom, $view.Bottom)) / 2))
    Assert-That ($row.IsAncestorOf($hit)) 'the visible part of the row takes mouse clicks'
    [TestModifiers]::Set($false)
    foreach ($event in 'PreviewMouseDownEvent','MouseDownEvent','PreviewMouseUpEvent','MouseUpEvent') {
        $click = [Windows.Input.MouseButtonEventArgs]::new([Windows.Input.Mouse]::PrimaryDevice, [Environment]::TickCount, 'Left')
        $click.RoutedEvent = [Windows.Input.Mouse]::$event
        $hit.RaiseEvent($click)
    }
    $null = [Windows.Input.Mouse]::Capture($null)
    $w.UpdateLayout()
}
function Walk-Bots($key, $steps, [switch]$Shift) {
    $script:reached = @{}; $script:escaped = @(); $script:hidden = @()
    foreach ($i in 1..$steps) {
        Send-GuideKey $key -Shift:$Shift
        $w.UpdateLayout()
        $focus = [Windows.Input.Keyboard]::FocusedElement
        if (!$focus -or !$w.FindName('TargetsPanel').IsAncestorOf($focus)) { $script:escaped += "$focus"; break }
        if ($items.Items.Contains($focus.DataContext)) {
            $script:reached[$focus.DataContext.Name] = $true
            if (!(Bounds-Of $botScroller).Contains((Bounds-Of $focus))) { $script:hidden += $focus.DataContext.Name }
        }
    }
}
function Assert-WalkedBots($what) {
    Assert-That ($reached.Count -eq 12 -and !$escaped -and !$hidden) "$what reaches and shows all 12 bots without leaving the lit panel ($($reached.Count) reached, $($escaped.Count) escaped, $($hidden.Count) out of view)"
}
$lib = [ScenarioTweaker.Library]::new((Join-Path $tmp 'tour-scroll'))
$null = New-Item -ItemType Directory -Force $lib.ScenarioFolder, $lib.WorkshopFolder
Add-PracticeScenario '12 bots' -targets 12
foreach ($i in 1..45) { Add-PracticeScenario ('Scroll {0:00}' -f $i) }
Open-GuideWindow
$w.Width = 1100; $w.Height = 760
$guide = $w.FindName('GuideButton'); $card = $w.FindName('GuideCard'); $next = $w.FindName('GuideNext')
$ticks = $w.FindName('GuideTicks').Children; $all = $w.FindName('AllBotsButton')
$items = $w.FindName('TargetsList'); $botScroller = $items.Parent
Press $guide; Wait-Ui 250
$scroller = [Windows.Media.VisualTreeHelper]::GetChild($list, 0)
$null = [Windows.Input.Keyboard]::Focus((Row-Of $list.Items[0]))
$inside = $true
foreach ($i in 1..30) { Send-GuideKey Down; $w.UpdateLayout(); $inside = $inside -and $list.IsKeyboardFocusWithin }
Assert-That ($list.Items.Count -eq 46 -and $inside -and $list.SelectedIndex -eq 30 -and (Row-Of $list.Items[30]).IsKeyboardFocused -and
    $w.Tag -eq $list.Items[30].Path) "Down 30 times opens row 30 and keeps focus in the scenario list (row $($list.SelectedIndex))"
foreach ($i in 1..30) { Send-GuideKey Up; $w.UpdateLayout(); $inside = $inside -and $list.IsKeyboardFocusWithin }
Assert-That ($inside -and $list.SelectedIndex -eq 0 -and $scroller.VerticalOffset -eq 0) "Up 30 times returns to the first scenario (row $($list.SelectedIndex))"
$view = Bounds-Of $scroller
$partial = @(Realized | Where-Object { $box = Bounds-Of $_; $box.Top -lt $view.Bottom -and $box.Bottom -gt $view.Bottom + 1 })[0]
Assert-That ($partial -and !$partial.IsSelected) 'the scenario list has a partly visible bottom row at 1100 x 760'
if ($partial) {
    $item = $partial.DataContext
    Send-GuideClick $partial
    Assert-That ($list.SelectedItem -eq $item -and $w.Tag -eq $item.Path -and (Row-Of $item).IsKeyboardFocused) "clicking the partly visible row opens $($item.Name)"
}
$list.SelectedItem = @($list.Items | Where-Object Name -eq '12 bots')[0]; Wait-Ui 300
Press $ticks[4]; Wait-Ui 250
Assert-That ($items.Items.Count -eq 12 -and $botScroller.ScrollableHeight -gt 0 -and !$w.FindName('GuideAction').IsVisible) 'step 5 lists 12 bots with some below the fold'
# The list itself is one stop. Each bot is two: its checkbox and its name.
$null = [Windows.Input.Keyboard]::Focus($all)
Walk-Bots Tab 25; Assert-WalkedBots 'Tab'
Assert-That (Bot-Check 11).Content.IsKeyboardFocused 'Tab ends on the last bot'
Send-GuideKey Tab
Assert-That $next.IsKeyboardFocused 'Tab after the last bot goes to Next, never the dimmed Reset all'
$null = [Windows.Input.Keyboard]::Focus((Bot-Check 11).Content)
Walk-Bots Tab 25 -Shift; Assert-WalkedBots 'Shift+Tab'
Assert-That $all.IsKeyboardFocused 'Shift+Tab before the first bot goes to All bots'
foreach ($column in 0,1) {
    $null = [Windows.Input.Keyboard]::Focus((Bot-Check $column).Content); $w.UpdateLayout()
    Walk-Bots Down 5
    Assert-That ((Bot-Check (10+$column)).IsKeyboardFocusWithin -and !$escaped -and !$hidden) "Down reaches the last bot in column $($column+1)"
    Walk-Bots Up 5
    Assert-That ((Bot-Check $column).IsKeyboardFocusWithin -and !$escaped -and !$hidden) "Up returns to the first bot in column $($column+1)"
    $null = [Windows.Input.Keyboard]::Focus((Bot-Check (10+$column)).Content); $w.UpdateLayout()
    Send-GuideKey Down
    Assert-That $card.IsKeyboardFocusWithin "Down after the last bot in column $($column+1) goes to the card"
}
# Scrolling must not light either list on another step, even for rows that are out of view.
foreach ($step in 1..6) {
    Press $ticks[$step-1]; Wait-Ui 100
    foreach ($bot in 0,11) {
        $botScroller.ScrollToTop(); $w.UpdateLayout()
        $null = [Windows.Input.Keyboard]::Focus($next); $null = [Windows.Input.Keyboard]::Focus((Bot-Check $bot))
        Assert-That ((Bot-Check $bot).IsKeyboardFocused -eq ($step -eq 5)) "step $step $(if ($step -eq 5) { 'allows' } else { 'blocks' }) focus on bot $($bot+1)"
    }
    $row = @(Realized)[0]
    $null = [Windows.Input.Keyboard]::Focus($next); $null = [Windows.Input.Keyboard]::Focus($row)
    Assert-That ($row.IsKeyboardFocused -eq ($step -eq 1)) "step $step $(if ($step -eq 1) { 'allows' } else { 'blocks' }) focus on a scenario"
}
Assert-That (![IO.Directory]::GetFiles($lib.ScenarioFolder, '*.sce')) 'scrolling through the tour saves nothing'
$w.Close()

# No matching examples, and a file in place of the preferences directory.
$lib = [ScenarioTweaker.Library]::new((Join-Path $tmp 'single-map'))
$null = New-Item -ItemType Directory -Force $lib.WorkshopFolder
Add-PracticeScenario 'One moving target'
$marker = Join-Path $marker 'guide.txt'
Open-GuideWindow
Press ($w.FindName('GuideTicks').Children[3])
Wait-For { $w.FindName('Editor').IsVisible } 5
Assert-That ($w.FindName('Title').Text -eq 'One moving target' -and !$w.FindName('GuideAction').IsVisible) 'first local map opens when there is no multi-bot map, without a missing static demo link'
Press ($w.FindName('GuideNext'))
Assert-GuideStep 5 NotePane
Assert-That (!$w.FindName('GuideAction').IsVisible) 'no multi-bot link when the example is unavailable'
Press-Escape
Assert-That (!$w.FindName('GuideOverlay').IsVisible -and ![IO.File]::Exists($marker)) 'an unwritable preferences directory never blocks dismissal'
$w.Close()
}
finally {
    if ($w -and $w.IsVisible) { $w.Close() }
    if ([IO.Directory]::Exists($tmp)) { [IO.Directory]::Delete($tmp, $true) }
}
if ($fails) { Write-Output "$fails checks failed"; exit 1 } else { Write-Output 'All checks passed' }

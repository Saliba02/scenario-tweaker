# Measures how many times a second the preview really moves. Runs off-screen, so it never covers a game.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$null = [Reflection.Assembly]::LoadFrom("$PSScriptRoot\Scenario Tweaker.exe")
Add-Type -ReferencedAssemblies PresentationCore, WindowsBase -TypeDefinition @'
using System; using System.Collections.Generic; using System.Windows.Media;
public static class Meter { public static List<double> T = new List<double>(); static TimeSpan last;
  static System.Diagnostics.Stopwatch w = System.Diagnostics.Stopwatch.StartNew();
  public static void Start() { CompositionTarget.Rendering += (s, e) => { var t = ((RenderingEventArgs)e).RenderingTime; if (t != last) { last = t; T.Add(w.Elapsed.TotalMilliseconds); } }; } }
'@
function Wait-Ui($ms) {
    $f = New-Object Windows.Threading.DispatcherFrame; $t = New-Object Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms); $t.Add_Tick({ $f.Continue = $false; $t.Stop() }.GetNewClosure()); $t.Start()
    [Windows.Threading.Dispatcher]::PushFrame($f)
}
[Threading.SynchronizationContext]::SetSynchronizationContext((New-Object Windows.Threading.DispatcherSynchronizationContext ([Windows.Threading.Dispatcher]::CurrentDispatcher)))
Get-CimInstance Win32_VideoController | Where-Object CurrentRefreshRate | ForEach-Object { "screen: $($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) at $($_.CurrentRefreshRate) Hz, most $($_.MaxRefreshRate) Hz ($($_.Name))" }
"drawing level: $([Windows.Media.RenderCapability]::Tier -shr 16) (2 = graphics card)"
$v = New-Object ScenarioTweaker.MainView ([ScenarioTweaker.Library]::Find()); $w = $v.Window; $w.WindowStartupLocation = "Manual"; $w.Left = -6000; $w.ShowInTaskbar = $false; $w.ShowActivated = $false; $w.Show(); Wait-Ui 2000
$w.FindName('Search').Text = 'smoothsphere'; Wait-Ui 200; $l = $w.FindName('Scenarios'); $l.SelectedItem = @($l.Items | Where-Object Name -eq 'Smoothsphere')[0]; Wait-Ui 300
# The balls and the shimmer normally move only while the window is the active one; start them by hand.
$v.GetType().GetMethod("Run", [Reflection.BindingFlags]"NonPublic,Instance").Invoke($v, @($true)) | Out-Null; Wait-Ui 800
$m = $v.GetType().GetField("motion", [Reflection.BindingFlags]"NonPublic,Instance").GetValue($v)
"shimmering while measured: $($m.GetType().GetProperty('Ticking', [Reflection.BindingFlags]'NonPublic,Instance').GetValue($m)) (the selected row)"
[Meter]::Start(); Wait-Ui 4000
$t = [Meter]::T; $gaps = for ($i = 1; $i -lt $t.Count; $i++) { $t[$i] - $t[$i - 1] }; $s = @($gaps | Sort-Object)
"frames a second: $([Math]::Round(($t.Count - 1) * 1000 / ($t[$t.Count - 1] - $t[0]))), typical gap $([Math]::Round($s[[int]($s.Count / 2)], 2)) ms, slowest 1% $([Math]::Round($s[[int]($s.Count * 0.99)], 1)) ms"
$w.Close()

// The window: shows the list, the sliders and the preview, and calls Core.cs.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Shapes;

namespace ScenarioTweaker
{
    public static class Program
    {
        [STAThread]
        public static int Main(string[] args)
        {
            return Run(args, () => new WorkshopUpload(new SteamFetcher.NativeWorkshop(), OnlineList.Titles));
        }

        internal static int Run(string[] args, Func<WorkshopUpload> uploads)
        {
            // A hidden copy the window started to talk to Steam: no window, one job, then exit.
            if (args.Length == 1 && args[0] == SteamWorker.Flag) return SteamWorker.Serve(uploads);
            var app = new Application();
            app.DispatcherUnhandledException += (s, e) =>
            {
                MessageBox.Show("Something went wrong, and nothing was saved.\n\n" + e.Exception.Message, "Scenario Tweaker");
                e.Handled = true;
            };
            var guideFile = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "ScenarioTweaker", "guide.txt");
            try { app.Run(new MainView(Library.Find(), null, guideFile).Window); }
            finally { SteamWorker.StopAll(); }
            return 0;
        }
    }

    // A row of values to tick, plus a box for any other value.
    class ChipRow
    {
        readonly Panel panel;
        readonly TextBox other;
        readonly double min, max;
        bool single, loading;
        string batchOther = "";
        List<double> batch = new List<double>();
        IEnumerable<ToggleButton> Chips { get { return panel.Children.OfType<ToggleButton>(); } }

        public ChipRow(Panel panel, TextBox other, double min, double max, Action changed, params double[] values)
        {
            this.panel = panel; this.other = other; this.min = min; this.max = max;
            foreach (double v in values)
            {
                var chip = new ToggleButton { Content = v.ToString(CultureInfo.InvariantCulture), Tag = v };
                System.Windows.Automation.AutomationProperties.SetName(chip, chip.Content + "%");
                chip.Click += (s, e) => {
                    if (single)
                    {
                        loading = true;
                        foreach (var sibling in Chips) if (sibling != chip) sibling.IsChecked = false;
                        other.Text = "";
                        loading = false;
                    }
                    changed();
                };
                panel.Children.Add(chip);
            }
            other.TextChanged += (s, e) => {
                if (loading) return;
                if (single) foreach (var chip in Chips) chip.IsChecked = false;
                changed();
            };
        }

        public bool Enabled { set { panel.IsEnabled = other.IsEnabled = value; } get { return panel.IsEnabled; } }

        public bool Wrong { get { double v; return Enabled && other.Text.Trim().Length > 0 && !Typed(out v); } }

        bool Typed(out double v)
        {
            return double.TryParse(other.Text.Trim().TrimEnd('%').Replace(',', '.'), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out v) && v >= min && v <= max;
        }

        // Everything ticked or typed, lowest first.
        public List<double> Values()
        {
            if (!Enabled) return new List<double>();
            var all = Chips.Where(c => c.IsChecked == true).Select(c => (double)c.Tag).ToList();
            double v;
            if (Typed(out v)) all.Add(v);
            return all.Distinct().OrderBy(x => x).ToList();
        }

        // Keep batch ticks separate while the same controls edit one bot.
        public void Show(bool individual, double value, bool reset)
        {
            if (reset) { batch.Clear(); batchOther = ""; }
            else if (!single)
            {
                batch = Chips.Where(c => c.IsChecked == true).Select(c => (double)c.Tag).ToList();
                batchOther = other.Text;
            }
            loading = true;
            single = individual;
            double percent = Math.Round(value * 100, 10);
            foreach (var chip in Chips)
                chip.IsChecked = single ? (double)chip.Tag == percent : batch.Contains((double)chip.Tag);
            other.Text = !single ? batchOther : value < 0 || Chips.Any(c => c.IsChecked == true)
                ? "" : percent.ToString(CultureInfo.InvariantCulture);
            loading = false;
        }

        // A demo borrows these controls, including the hidden batch behind a single bot.
        public Action Remember()
        {
            var saved = batch.ToList();
            var savedOther = batchOther;
            var text = other.Text;
            var ticks = Chips.Where(c => c.IsChecked == true).ToList();
            return () => {
                batch = saved;
                batchOther = savedOther;
                loading = true;
                other.Text = text;
                foreach (var chip in Chips) chip.IsChecked = ticks.Contains(chip);
                loading = false;
            };
        }
    }

    class TargetRow : INotifyPropertyChanged
    {
        public Target Target { get; set; }
        public string Name { get { return Target.DisplayBot; } }
        public bool Compact { get; set; }
        public string Detail
        {
            get
            {
                if (!Compact) return Target.Detail;
                return string.Format(CultureInfo.InvariantCulture, "{0:0.##} × {1:0.##} · speed {2:0.##}",
                    Target.Height, Target.Radius * 2, Target.Speed);
            }
        }
        public bool Selected { get { return Target.Selected; } set { Target.Selected = value; } }
        public string Badge { get; private set; }
        public bool Editing { get; private set; }
        public event PropertyChangedEventHandler PropertyChanged;

        public void Show(bool editing, Change c)
        {
            var parts = new List<string>();
            if (c.Size != 1) parts.Add(Delta(c.Size) + " size");
            if (c.Speed != 1) parts.Add(Delta(c.Speed) + " spd");
            if (c.Health != 1) parts.Add(c.Health.ToString("0.#%", CultureInfo.InvariantCulture) + " HP");
            if (c.Regen >= 0) parts.Add(c.Regen.ToString("0.#%", CultureInfo.InvariantCulture) + " regen");
            string badge = string.Join(" · ", parts);
            if (Editing == editing && Badge == badge) return;
            Editing = editing;
            Badge = badge;
            if (PropertyChanged != null) PropertyChanged(this, new PropertyChangedEventArgs(null));
        }

        static string Delta(double by)
        {
            return (by - 1).ToString("+0.#%;-0.#%;0%", CultureInfo.InvariantCulture);
        }
    }

    class Plan
    {
        public string Name;
        public Change ScenarioChange, Batch;
        public List<TargetEdit> Edits;
    }

    public class MainView
    {
        public Window Window { get; private set; }
        Library library;
        List<ScenarioInfo> all = new List<ScenarioInfo>();
        Scenario current;
        Target activeTarget;
        Dictionary<Target, Change> settings = new Dictionary<Target, Change>();
        List<TargetRow> rows;
        readonly ToggleButton allBots;
        readonly Button resetBot;
        List<ScenarioInfo> found = new List<ScenarioInfo>();
        int foundTotal, searchNumber, openNumber, loadNumber;
        const int MostCopies = 60;
        ChipRow health, regen;
        readonly ToggleButton neverMiss, vbr, pressure, adaptive, shrink, pokeball, bardpill;
        readonly ToggleButton[] rules;
        bool nameIsMine, busy;
        double phaseBefore, phaseAfter, speedShown = 1;
        bool running, ballsMove, previewVbr;
        readonly Canvas areaBefore, areaAfter;
        readonly TargetStage before, after;
        double sizeShown = 1, aspect = 1;
        readonly System.Diagnostics.Stopwatch frameClock = new System.Diagnostics.Stopwatch();
        readonly Motion motion;

        TextBox search, sizeBox, speedBox, copyName;
        ListBox list;
        Slider sizeSlider, speedSlider;
        TextBlock status;
        Button create, delete, upload, recycleLocal;
        CheckBox madeByTweaker;
        List<ScenarioInfo> pendingDelete;
        readonly Func<string, bool> recycle;
        readonly WorkshopUpload uploader;
        readonly Action<string> openLink;
        readonly Func<string, int, OnlinePage> onlineSearch;
        readonly Func<string, ScenarioInfo, string> fetch;
        class WorkshopItem { public ScenarioInfo Copy; public UploadResult Result; }
        ScenarioInfo lastCopy, pendingUpload, uploadedCopy;
        UploadResult uploadResult;
        readonly Dictionary<string, WorkshopItem> workshopItems = new Dictionary<string, WorkshopItem>(StringComparer.OrdinalIgnoreCase);
        bool uploading;

        T Get<T>(string name) where T : class { return (T)Window.FindName(name); }

        public MainView(Library lib) : this(lib, null) { }

        public MainView(Library lib, Func<string, bool> recycle)
            : this(lib, recycle, null) { }

        internal MainView(Library lib, Func<string, bool> recycle, string guideFile)
            : this(lib, recycle, new WorkshopUpload(), url => System.Diagnostics.Process.Start(url),
                OnlineList.Search, (game, item) => SteamFetcher.Fetch(game, item.Name, OnlineList.Uploader(item.OnlineId)), guideFile) { }

        public MainView(Library lib, Func<string, bool> recycle, WorkshopUpload uploader, Action<string> openLink,
            Func<string, int, OnlinePage> onlineSearch, Func<string, ScenarioInfo, string> fetch)
            : this(lib, recycle, uploader, openLink, onlineSearch, fetch, null) { }

        public MainView(Library lib, Func<string, bool> recycle, WorkshopUpload uploader, Action<string> openLink,
            Func<string, int, OnlinePage> onlineSearch, Func<string, ScenarioInfo, string> fetch, string guideFile)
        {
            this.guideFile = guideFile;
            library = lib;
            this.recycle = recycle;
            this.uploader = uploader;
            this.openLink = openLink;
            this.onlineSearch = onlineSearch;
            this.fetch = fetch;
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("Window.xaml"))
                Window = (Window)XamlReader.Load(s);
            Window.FontFamily = Look.DisplayFont();
            motion = new Motion(Window);
            search = Get<TextBox>("Search"); sizeBox = Get<TextBox>("SizeBox"); speedBox = Get<TextBox>("SpeedBox");
            copyName = Get<TextBox>("CopyName"); list = Get<ListBox>("Scenarios"); status = Get<TextBlock>("Status");
            sizeSlider = Get<Slider>("SizeSlider"); speedSlider = Get<Slider>("SpeedSlider"); create = Get<Button>("Create");

            search.TextChanged += (s, e) => { if (IsOnline) SearchOnline(false); else Filter(); };
            madeByTweaker = Get<CheckBox>("MadeByTweaker");
            madeByTweaker.Checked += (s, e) => { if (!IsOnline) Filter(); };
            madeByTweaker.Unchecked += (s, e) => { if (!IsOnline) Filter(); };
            Get<RadioButton>("Local").Checked += (s, e) => SwitchTab();
            Get<RadioButton>("Online").Checked += (s, e) => SwitchTab();
            Get<RadioButton>("MyTweaks").Checked += (s, e) => SwitchTab();
            list.SelectionChanged += (s, e) => SelectionChanged();
            delete = Get<Button>("Delete");
            delete.Click += (s, e) => AskDelete();
            Get<Button>("CancelDelete").Click += (s, e) => CloseDelete();
            Get<Button>("ConfirmDelete").Click += (s, e) => ConfirmDelete();
            upload = Get<Button>("Upload");
            upload.Click += (s, e) => AskUpload(UploadCandidate());
            foreach (string name in new[] { "UploadPrivate", "UploadFriends", "UploadPublic" })
                Get<RadioButton>(name).Checked += (s, e) => UpdateUploadAction();
            Get<Button>("CancelUpload").Click += (s, e) => CloseUpload();
            Get<Button>("ConfirmUpload").Click += (s, e) => ConfirmUpload();
            recycleLocal = Get<Button>("RecycleLocal");
            recycleLocal.Click += (s, e) => RecycleUploadedCopy();
            Get<Button>("OpenSteam").Click += (s, e) => OpenLink(uploadResult.ItemLink);
            Get<Button>("OpenAgreement").Click += (s, e) => OpenLink("https://steamcommunity.com/sharedfiles/workshoplegalagreement");
            Window.Closing += (s, e) => { if (uploading) e.Cancel = true; };
            Window.PreviewKeyDown += (s, e) =>
            {
                if (e.Key == Key.Escape && pendingDelete != null) { e.Handled = true; CloseDelete(); }
                if (e.Key == Key.Escape && Get<Grid>("UploadDialog").IsVisible) { e.Handled = true; CloseUpload(); }
            };
            Connect(sizeSlider, sizeBox);
            Connect(speedSlider, speedBox);
            health = new ChipRow(Get<Panel>("HealthChips"), Get<TextBox>("HealthOther"), 1, 10000, HealthChanged, 20, 50, 80, 90, 110, 130, 150, 200, 300);
            regen = new ChipRow(Get<Panel>("RegenChips"), Get<TextBox>("RegenOther"), 0, 100000, HealthChanged, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100);
            neverMiss = Get<ToggleButton>("NeverMiss");
            vbr = Get<ToggleButton>("ModeVbr");
            pressure = Get<ToggleButton>("ModePressure");
            adaptive = Get<ToggleButton>("ModeAdaptive");
            shrink = Get<ToggleButton>("ModeShrink");
            pokeball = Get<ToggleButton>("ModePokeball");
            bardpill = Get<ToggleButton>("ModeBardpill");
            rules = new[] { neverMiss, vbr, pressure, adaptive, shrink, pokeball, bardpill };
            foreach (var toggle in rules) toggle.Click += (s, e) => Update();
            adaptive.Checked += (s, e) => shrink.IsChecked = false;
            shrink.Checked += (s, e) => adaptive.IsChecked = false;
            bardpill.Checked += (s, e) => neverMiss.IsChecked = pokeball.IsChecked = false;
            neverMiss.Checked += (s, e) => bardpill.IsChecked = false;
            pokeball.Checked += (s, e) => bardpill.IsChecked = false;
            copyName.TextChanged += (s, e) => { if (!busy) { nameIsMine = copyName.Text.Trim().Length > 0; Update(); } };
            allBots = Get<ToggleButton>("AllBotsButton");
            resetBot = Get<Button>("ResetBot");
            allBots.Click += (s, e) => ShowScope(null, false);
            resetBot.Click += (s, e) => {
                settings[activeTarget] = new Change();
                ShowScope(activeTarget, false);
            };
            Get<Button>("Reset").Click += (s, e) => {
                foreach (var toggle in rules) toggle.IsChecked = false;
                ResetTargets();
            };
            Get<Button>("Refresh").Click += (s, e) => { if (IsOnline) SearchOnline(found.Count > 0); else LoadList(); };
            Get<Button>("PickFolder").Click += (s, e) => PickFolder();
            Get<ItemsControl>("TargetsList").AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(TargetClick));
            create.Click += (s, e) => Create();
            Window.Loaded += (s, e) => LoadList();
            Window.SourceInitialized += (s, e) => Look.DarkTitleBar(Window);
            Get<Image>("RelicDagger").Source = Look.RelicDagger();
            Get<Image>("StageArt").Source = Look.RelicDagger();
            ConnectGuide();
            areaBefore = Get<Canvas>("Before"); areaAfter = Get<Canvas>("After");
            before = new TargetStage(areaBefore, Get<Rectangle>("BallBefore"), false);
            after = new TargetStage(areaAfter, Get<Rectangle>("BallAfter"), true);
            areaBefore.SizeChanged += (s, e) => ConfigureStages();
            areaAfter.SizeChanged += (s, e) => ConfigureStages();
            Window.DpiChanged += (s, e) => ConfigureStages();
            Get<RadioButton>("Dithered").Checked += (s, e) => ConfigureStages();
            Get<RadioButton>("Solid").Checked += (s, e) => ConfigureStages();
            Window.Activated += (s, e) => Run(true);
            Window.Deactivated += (s, e) => Run(false);
            // A fetch may still be running. Never leave Steam counting KovaaK's as open.
            Window.Closed += (s, e) => { Run(false); SteamWorker.StopAll(); };
        }

        // ---- Spotlight tour ----

        class GuidePage
        {
            public string Zone, Title, Body;
            public GuidePage(string zone, string title, string body) { Zone = zone; Title = title; Body = body; }
        }

        static readonly GuidePage[] guidePages = {
            new GuidePage("LibraryPane", "Library & My Tweaks",
                "Browse the scenarios on this PC or search all of KovaaK's Online. My tweaks keeps your copies together to sort, delete and upload."),
            new GuidePage("StagePane", "Live 1:1 Stage",
                "The original is on the left, your copy on the right, both at true scale. Switch between Dithered and Solid anytime."),
            new GuidePage("ControlsPane", "Size, Speed, HP & Regen",
                "Drag a slider or type any %. Tick several HP or Regen chips to create every combination at once."),
            new GuidePage("StaticStrip", "Static Modes",
                "One click adds Never Miss, VBR, Pressure, Adaptive, Shrink, Pokeball or Bardpill to a static map. Timer and scoring stay untouched."),
            new GuidePage("TargetsPanel", "Per-Bot Tweaks",
                "Click any bot, like VGS Close Long or VGS Far Fast, to tweak it on its own. Press All bots to edit them together."),
            new GuidePage("ActionFooter", "Safe Copy & Steam Upload",
                "Your original is never touched. Save a copy on this PC, then upload it to Steam Workshop with a working leaderboard.")
        };

        readonly string guideFile;
        int guideStep;
        volatile int guideSearch;
        bool guideStarted;
        ScenarioInfo guideStart, guideMulti, guideStatic;
        Action restoreDemo;
        Grid guideOverlay, guideCard, main;
        Border guideSpot, guideNotch;
        Button guideButton, guideNext, guideAction;
        readonly RectangleGeometry guideBounds = new RectangleGeometry(), guideHole = new RectangleGeometry();

        void ConnectGuide()
        {
            main = Get<Grid>("Main");
            guideOverlay = Get<Grid>("GuideOverlay");
            guideCard = Get<Grid>("GuideCard");
            guideSpot = Get<Border>("GuideSpot");
            guideNotch = Get<Border>("GuideNotch");
            guideButton = Get<Button>("GuideButton");
            guideNext = Get<Button>("GuideNext");
            guideAction = Get<Button>("GuideAction");
            Get<Image>("GuideDagger").Source = Look.RelicDagger();
            Get<System.Windows.Shapes.Path>("GuideScrim").Data = new CombinedGeometry(GeometryCombineMode.Exclude, guideBounds, guideHole);
            guideButton.Click += (s, e) => { if (guideStep == 0) OpenGuide(); else CloseGuide(false); };
            Get<Button>("GuideSkip").Click += (s, e) => CloseGuide(true);
            Get<Button>("GuideBack").Click += (s, e) => GoToStep(guideStep - 1);
            guideNext.Click += (s, e) => GoToStep(guideStep + 1);
            guideAction.Click += (s, e) => TryGuideMap();
            for (int i = 1; i <= guidePages.Length; i++)
            {
                int step = i;
                var button = new Button { Style = (Style)Window.FindResource("GuideTick"), Content = i.ToString("00") };
                System.Windows.Automation.AutomationProperties.SetName(button, "Step " + i + ": " + guidePages[i - 1].Title);
                button.Click += (s, e) => GoToStep(step);
                Get<Panel>("GuideTicks").Children.Add(button);
            }
            Window.PreviewGotKeyboardFocus += (s, e) => {
                if (guideStep == 0 || GuideAllows(e.NewFocus as DependencyObject)) return;
                e.Handled = true;
                if (!GuideAllows(e.OldFocus as DependencyObject)) guideNext.Focus();
            };
            Window.PreviewKeyDown += GuideKeyDown;
            Get<Border>("TargetsPanel").IsVisibleChanged += (s, e) => RefreshGuide();
            main.SizeChanged += (s, e) => PlaceGuide();
            Window.Closed += (s, e) => { guideSearch++; };
        }

        // Several spotlight frames are siblings of their controls. Use the same cutout as the scrim.
        bool GuideAllows(DependencyObject element)
        {
            var control = element as UIElement;
            if (control == null || !control.IsVisible) return false;
            if (control == guideCard || guideCard.IsAncestorOf(control) ||
                control == guideButton || guideButton.IsAncestorOf(control)) return true;
            if (guideHole.Rect.IsEmpty || !main.IsAncestorOf(control)) return false;
            // A row can sit past the edge of its scrolling list, so measure the outermost list instead.
            for (DependencyObject parent = control; parent != main; parent = VisualTreeHelper.GetParent(parent))
                if (parent is ScrollViewer) control = (ScrollViewer)parent;
            var bounds = control.TransformToAncestor(main).TransformBounds(new Rect(control.RenderSize));
            // The one-pixel outer frame also clips edge-to-edge controls like Search.
            bounds.Intersect(GuideInterior());
            return bounds.Width > 0 && bounds.Height > 0 && guideHole.Rect.Contains(bounds);
        }

        Rect GuideInterior()
        {
            return new Rect(1, 1, main.ActualWidth - 2, main.ActualHeight - 2);
        }

        void GuideKeyDown(object sender, KeyEventArgs e)
        {
            if (guideStep == 0) return;
            var focus = Keyboard.FocusedElement as UIElement;
            bool slider = sizeSlider.IsKeyboardFocusWithin || speedSlider.IsKeyboardFocusWithin;
            if (e.Key == Key.Escape) CloseGuide(true);
            else if (e.Key == Key.Enter || e.Key == Key.Space)
            {
                if (GuideAllows(focus) && GuideAllows(e.OriginalSource as DependencyObject)) return;
                guideNext.Focus();
            }
            else if (e.Key == Key.Right || e.Key == Key.Left)
            {
                if (slider || focus is TextBox || e.OriginalSource is TextBox) return;
                GoToStep(guideStep + (e.Key == Key.Right ? 1 : -1));
            }
            else if (!guideCard.IsKeyboardFocusWithin && (e.Key == Key.Tab || e.Key == Key.Up || e.Key == Key.Down))
            {
                // Keep native list selection, slider commands and multi-line caret movement.
                if (e.Key != Key.Tab && (slider || list.IsKeyboardFocusWithin || focus == copyName)) return;
                var direction = e.Key == Key.Up ? FocusNavigationDirection.Up :
                    e.Key == Key.Down ? FocusNavigationDirection.Down :
                    (Keyboard.Modifiers & ModifierKeys.Shift) != 0 ? FocusNavigationDirection.Previous : FocusNavigationDirection.Next;
                if (!GuideAllows(focus) || !focus.MoveFocus(new TraversalRequest(direction)) || focus.IsKeyboardFocused)
                    guideNext.Focus();
            }
            else return;
            e.Handled = true;
        }

        void OpenGuide()
        {
            if (uploading || !main.IsEnabled || Get<Grid>("UploadDialog").IsVisible || Get<Grid>("DeleteDialog").IsVisible) return;
            guideStarted = true;
            create.IsDefault = false;
            guideOverlay.Visibility = Visibility.Visible;
            Get<Grid>("Editor").LayoutUpdated += GuideLayoutUpdated;
            GoToStep(1);
            FindGuideMaps();
        }

        void CloseGuide(bool seen)
        {
            if (guideStep == 0) return;
            EndDemo();
            guideStep = 0;
            guideSearch++;
            Get<Grid>("Editor").LayoutUpdated -= GuideLayoutUpdated;
            guideOverlay.Visibility = Visibility.Collapsed;
            create.IsDefault = true;
            guideButton.Focus();
            if (!seen || guideFile == null) return;
            try
            {
                Directory.CreateDirectory(System.IO.Path.GetDirectoryName(guideFile));
                File.WriteAllText(guideFile, "seen=1");
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        // The list has only names and paths. Publish each match as soon as it's available:
        // a library without static maps shouldn't delay opening a multi-bot editor.
        async void FindGuideMaps()
        {
            int mine = ++guideSearch;
            guideStart = guideMulti = guideStatic = null;
            if (all.Count == 0) return;
            var items = all.ToArray();
            var dispatcher = Window.Dispatcher;
            await Task.Run(async () => {
                bool multi = false, stationary = false;
                foreach (var item in items.OrderByDescending(x => x.Name == "Aimerz+ VGS Easy S1"))
                {
                    if (mine != guideSearch) return;
                    Scenario map;
                    try { map = Scenario.Load(item.Path); }
                    catch (IOException) { continue; }
                    catch (InvalidDataException) { continue; }
                    catch (UnauthorizedAccessException) { continue; }
                    bool bots = !multi && map.Targets.Count > 1;
                    bool modes = !stationary && map.IsStaticClicking;
                    if (!bots && !modes) continue;
                    multi |= bots;
                    stationary |= modes;
                    await dispatcher.InvokeAsync(() => {
                        if (mine != guideSearch) return;
                        if (bots) guideStart = guideMulti = item;
                        if (modes) guideStatic = item;
                        EnsureGuideEditor();
                        RefreshGuide();
                    });
                    if (multi && stationary) break;
                }
            });
            if (mine != guideSearch) return;
            if (guideStart == null) guideStart = items[0];
            EnsureGuideEditor();
        }

        void EnsureGuideEditor()
        {
            if (guideStep <= 1 || current != null || guideStart == null) return;
            var item = guideStart;
            openNumber++;
            if (!IsOnline && list.Items.Contains(item))
            {
                list.SelectedItem = item;
                list.ScrollIntoView(item);
            }
            else Open(item);
        }

        void GoToStep(int step)
        {
            if (step < 1 || step == guideStep) return;
            if (step > guidePages.Length) { CloseGuide(true); return; }
            EndDemo();
            guideStep = step;
            guideHole.Rect = Rect.Empty;
            EnsureGuideEditor();
            Get<System.Windows.Documents.Run>("GuideNumber").Text = step.ToString("00");
            Get<TextBlock>("GuideTitle").Text = guidePages[step - 1].Title;
            Get<Button>("GuideBack").IsEnabled = step > 1;
            guideNext.Content = step == guidePages.Length ? "Start tweaking" : "Next";
            int i = 0;
            foreach (Button tick in Get<Panel>("GuideTicks").Children)
                tick.Tag = ++i == step ? "active" : i < step ? "done" : null;
            RefreshGuide();
            guideNext.Focus();
            motion.PopIn(guideCard);
        }

        bool MissingBots { get { return guideStep == 5 && Get<Border>("TargetsPanel").Visibility == Visibility.Collapsed; } }

        void RefreshGuide()
        {
            if (guideStep == 0) return;
            Get<TextBlock>("GuideBody").Text = guidePages[guideStep - 1].Body +
                (MissingBots && current != null ? " Multi-bot maps show the bot picker here." : "");
            guideAction.Content = current == null || restoreDemo != null ? null :
                guideStep == 4 && !current.IsStaticClicking && guideStatic != null ? "Try it on a static map" :
                MissingBots && guideMulti != null ? "Show a map with several bots" : null;
            guideAction.Visibility = guideAction.Content == null ? Visibility.Collapsed : Visibility.Visible;
        }

        void TryGuideMap()
        {
            var item = guideStep == 4 ? guideStatic : guideMulti;
            if (current == null || item == null || !guideAction.IsVisible) return;
            // Leave the library selection alone and restore the actual draft, not a fresh disk copy.
            var original = current;
            var saved = lastCopy;
            var message = status.Text;
            var path = (string)Window.Tag;
            var detail = Get<TextBlock>("Subtitle").Text;
            var edits = settings;
            var target = activeTarget;
            var checkedRules = rules.Where(t => t.IsChecked == true).ToArray();
            var hp = health.Remember();
            var rg = regen.Remember();
            string size = sizeBox.Text, speed = speedBox.Text, name = copyName.Text;
            bool custom = nameIsMine;
            restoreDemo = () => {
                ShowEditor(original, path, detail);
                settings = edits;
                foreach (var rule in rules) rule.IsChecked = checkedRules.Contains(rule);
                nameIsMine = custom;
                ShowScope(target, true);
                busy = true;
                hp(); rg();
                sizeBox.Text = size;
                speedBox.Text = speed;
                copyName.Text = name;
                busy = false;
                Update();
                if (saved != null)
                {
                    try
                    {
                        library.ReadUpload(saved);
                        Say(message, true);
                        lastCopy = saved;
                    }
                    catch (IOException) { }
                    catch (InvalidDataException) { }
                    catch (UnauthorizedAccessException) { }
                }
                UpdateUpload();
            };
            foreach (var rule in rules) rule.IsChecked = false;
            Open(item);
            if (current == null) EndDemo();
            RefreshGuide();
            guideNext.Focus();
        }

        void EndDemo()
        {
            if (restoreDemo == null) return;
            restoreDemo();
            restoreDemo = null;
        }

        void GuideLayoutUpdated(object sender, EventArgs e) { PlaceGuide(); }

        void PlaceGuide()
        {
            if (guideStep == 0 || !guideCard.IsArrangeValid || guideCard.ActualHeight == 0) return;
            const double gap = 13;
            double w = main.ActualWidth, h = main.ActualHeight, cw = guideCard.ActualWidth, ch = guideCard.ActualHeight;
            if (w < 16 || h < 16) return;
            var zone = Get<FrameworkElement>(MissingBots ? "NotePane" : guidePages[guideStep - 1].Zone);
            Rect spot = Rect.Empty;
            if ((guideStep == 1 || current != null) && zone.IsVisible && zone.IsArrangeValid)
            {
                spot = zone.TransformToAncestor(main).TransformBounds(new Rect(zone.RenderSize));
                spot.Intersect(GuideInterior());
            }
            if (spot.Width <= 0 || spot.Height <= 0) spot = Rect.Empty;
            guideBounds.Rect = new Rect(0, 0, w, h);
            guideHole.Rect = spot;
            if (main.IsKeyboardFocusWithin && !GuideAllows(Keyboard.FocusedElement as DependencyObject)) guideNext.Focus();
            guideSpot.Visibility = guideNotch.Visibility = spot.IsEmpty ? Visibility.Collapsed : Visibility.Visible;
            double x = (w - cw) / 2, y = (h - ch) / 2;
            if (!spot.IsEmpty)
            {
                Canvas.SetLeft(guideSpot, spot.Left);
                Canvas.SetTop(guideSpot, spot.Top);
                guideSpot.Width = spot.Width;
                guideSpot.Height = spot.Height;
                double angle;
                guideNotch.HorizontalAlignment = HorizontalAlignment.Left;
                if (guideStep == 1)
                {
                    x = spot.Right + gap;
                    y = 76;
                    guideNotch.VerticalAlignment = VerticalAlignment.Top;
                    guideNotch.Margin = new Thickness(-6, 32, 0, 0);
                    angle = -45;
                }
                else
                {
                    bool below = spot.Bottom + gap + ch <= h - 8 && (guideStep < 4 || spot.Top - gap - ch < 8);
                    double tip = spot.Left + spot.Width / 2;
                    x = guideStep == 6 ? w - cw - 12 : Math.Round(tip - cw / 2);
                    y = below ? spot.Bottom + gap : spot.Top - gap - ch;
                    if (guideStep == 6) tip = create.TranslatePoint(new Point(create.ActualWidth / 2, 0), main).X;
                    double left = Math.Round(Math.Max(14, Math.Min(cw - 26, tip - x - 6)));
                    guideNotch.VerticalAlignment = below ? VerticalAlignment.Top : VerticalAlignment.Bottom;
                    guideNotch.Margin = new Thickness(left, below ? -6 : 0, 0, below ? 0 : -6);
                    angle = below ? 45 : 225;
                }
                var rotation = guideNotch.RenderTransform as RotateTransform;
                if (rotation == null || rotation.Angle != angle) guideNotch.RenderTransform = new RotateTransform(angle);
            }
            Canvas.SetLeft(guideCard, Math.Max(8, Math.Min(w - cw - 8, x)));
            Canvas.SetTop(guideCard, Math.Max(8, Math.Min(h - ch - 8, y)));
        }

        // ---- The list ----

        async void LoadList()
        {
            if (library == null) { AskForFolder(); return; }
            if (IsOnline && current == null) Message("Pick a scenario", "Choose one on the left, then change its targets.");
            else UpdateFolderButtons();
            int mine = ++loadNumber;
            if (!IsOnline) Get<TextBlock>("Count").Text = "Reading your scenarios...";
            var items = await Task.Run(() => library.List());
            if (mine != loadNumber) return;
            all = items;
            if (!IsOnline) ShowLocalList();
            if (guideStep != 0) FindGuideMaps();
            else if (!guideStarted && guideFile != null && !File.Exists(guideFile) && !IsOnline && all.Count > 0)
                OpenGuide();
        }

        void ShowLocalList()
        {
            Filter();
            if (library == null) { AskForFolder(); return; }
            if (current != null) return;
            if (all.Count == 0) Message("No scenarios found", "Download a scenario in KovaaK's, then press Refresh.");
            else Message("Pick a scenario", "Choose one on the left, then change its targets.");
        }

        bool IsOnline { get { return Get<RadioButton>("Online").IsChecked == true; } }

        void SwitchTab()
        {
            searchNumber++;
            openNumber++;
            lastCopy = null;
            upload.IsEnabled = false;
            list.ItemsSource = null; // clear the selection before changing its mode
            list.SelectionMode = IsOnline ? SelectionMode.Single : SelectionMode.Extended;
            madeByTweaker.Visibility = Get<RadioButton>("Local").IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
            delete.Visibility = IsOnline ? Visibility.Collapsed : Visibility.Visible;
            Get<ScrollViewer>("DeleteReport").Visibility = Visibility.Collapsed;
            if (IsOnline) SearchOnline(false); else ShowLocalList();
        }

        void SelectionChanged()
        {
            lastCopy = null;
            int count = list.SelectedItems.Count;
            bool copies = !IsOnline && count > 0 && list.SelectedItems.Cast<ScenarioInfo>().All(x => x.MadeByTweaker);
            delete.IsEnabled = copies;
            delete.Content = count > 1 ? "Delete " + count + " selected" : "Delete";
            delete.ToolTip = count > 0 && !copies ? "Only copies made with Scenario Tweaker can be deleted." : null;
            Get<ScrollViewer>("DeleteReport").Visibility = Visibility.Collapsed;
            if (count == 1) Choose((ScenarioInfo)list.SelectedItem);
            UpdateUpload();
        }

        ScenarioInfo UploadCandidate()
        {
            if (IsOnline || current == null || list.SelectedItems.Count > 1) return null;
            if (Library.CanUpload(lastCopy)) return lastCopy;
            var item = list.SelectedItem as ScenarioInfo;
            return Library.CanUpload(item) && Equals(Window.Tag, item.Path) ? item : null;
        }

        void UpdateUpload()
        {
            var item = UploadCandidate();
            upload.IsEnabled = item != null;
            upload.ToolTip = item == null ? null : item.Name;
        }

        void ShowHint(string text)
        {
            Get<TextBlock>("SearchHint").Text = text;
            Get<TextBlock>("SearchHint").Visibility = search.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        }

        // Looks through KovaaK's online list. "more" adds the next page to what is already shown.
        async void SearchOnline(bool more)
        {
            ShowHint("Search all online scenarios");
            int mine = ++searchNumber;
            string words = search.Text;
            var count = Get<TextBlock>("Count");
            var button = Get<Button>("Refresh");
            button.IsEnabled = false;
            button.Content = "Show more";
            count.Text = "Searching...";
            if (!more) { found = new List<ScenarioInfo>(); list.ItemsSource = null; }
            try
            {
                await Task.Delay(more ? 0 : 350);           // wait until the typing stops
                if (mine != searchNumber) return;
                int page = found.Count / OnlineList.PageSize;
                OnlinePage answer = await Task.Run(() => onlineSearch(words, page));
                if (mine != searchNumber) return;           // a newer search has started
                var chosen = list.SelectedItem;
                found = found.Concat(answer.Items).ToList();
                foundTotal = answer.Total;
                list.ItemsSource = found;
                list.SelectedItem = chosen;
                count.Text = found.Count == 0 ? "Nothing found" : "Showing " + found.Count + " of " + foundTotal.ToString("N0", CultureInfo.InvariantCulture);
                button.IsEnabled = answer.Items.Count > 0 && found.Count < foundTotal;
            }
            catch (OnlineException e)
            {
                if (mine != searchNumber) return;
                count.Text = "Couldn't search";
                button.Content = "Try again";
                button.IsEnabled = true;
                ShowMessage("Online search isn't working", e.Message);
            }
        }

        void Filter()
        {
            bool tweaks = Get<RadioButton>("MyTweaks").IsChecked == true;
            ShowHint(tweaks ? "Search your tweaks" : "Search your scenarios");
            Get<Button>("Refresh").Content = "Refresh";
            Get<Button>("Refresh").IsEnabled = true;
            string[] words = search.Text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            var chosen = list.SelectedItems.Count == 1 ? list.SelectedItem as ScenarioInfo : null;
            // WPF can retain just one member of a filtered batch and open it as a new selection.
            if (list.SelectedItems.Count > 1) list.UnselectAll();
            var source = tweaks ? all.Where(x => x.IsMine && x.MadeByTweaker && x.OnlineId == 0).ToList() : all;
            bool copiesOnly = !tweaks && madeByTweaker.IsChecked == true;
            var matches = source.Where(x => (!copiesOnly || x.MadeByTweaker) &&
                words.All(w => (x.Name + " " + x.Author).IndexOf(w, StringComparison.CurrentCultureIgnoreCase) >= 0));
            if (tweaks) matches = matches.OrderByDescending(x => x.ModifiedUtc)
                .ThenBy(x => x.Name, StringComparer.CurrentCultureIgnoreCase);
            var shown = matches.ToList();
            list.ItemsSource = shown;
            if (chosen != null) list.SelectedItem = shown.FirstOrDefault(x => x.Path == chosen.Path);
            string unit = tweaks ? (source.Count == 1 ? " tweak" : " tweaks") : " scenarios";
            Get<TextBlock>("Count").Text = (shown.Count == source.Count ? "" : shown.Count + " of ") + source.Count + unit;
        }

        void AskDelete()
        {
            if (IsOnline || !delete.IsEnabled || pendingDelete != null) return;
            CloseGuide(false);
            pendingDelete = list.SelectedItems.Cast<ScenarioInfo>().ToList();
            int count = pendingDelete.Count;
            Get<TextBlock>("DeleteQuestion").Text = "Move " + count + (count == 1 ? " copy" : " copies") + " to the Windows Recycle Bin?";
            var names = pendingDelete.Take(5).Select(x => x.Name).ToList();
            if (count > 5) names.Add("and " + (count - 5) + " more");
            Get<ItemsControl>("DeleteNames").ItemsSource = names;
            Get<Grid>("Main").IsEnabled = false;
            Get<Grid>("DeleteDialog").Visibility = Visibility.Visible;
            motion.PopIn(Get<Grid>("DeleteDialog"));
            Get<Button>("CancelDelete").Focus();
        }

        void CloseDelete()
        {
            pendingDelete = null;
            Get<Grid>("DeleteDialog").Visibility = Visibility.Collapsed;
            Get<Grid>("Main").IsEnabled = true;
            list.Focus();
        }

        async void ConfirmDelete()
        {
            if (pendingDelete == null || IsOnline) return;
            var selected = pendingDelete;
            pendingDelete = null;
            Get<Grid>("DeleteDialog").Visibility = Visibility.Collapsed;
            int mine = ++loadNumber;
            var report = Get<ScrollViewer>("DeleteReport");
            var text = Get<TextBlock>("DeleteStatus");
            text.Text = "Moving copies to the Recycle Bin...";
            report.Visibility = Visibility.Visible;
            try
            {
                // Shell operations run on the window's STA thread. Keep input disabled
                // until the list is fresh, including while Windows processes messages.
                await Task.Yield();
                var results = library.Delete(selected, recycle);
                list.UnselectAll();
                await RefreshAfterDelete(results, mine);
                if (mine != loadNumber) return;
                var skipped = results.Where(r => !r.Recycled).ToList();
                text.Text = "Moved " + (results.Count - skipped.Count) + " to the Recycle Bin.";
                if (skipped.Count > 0)
                    text.Text += " Skipped " + skipped.Count + ".\n" + string.Join("\n", skipped.Select(r => r.Item.Name + " - " + r.Problem));
                report.ScrollToTop();
                report.Visibility = Visibility.Visible;
            }
            finally { CloseDelete(); }
        }

        async Task RefreshAfterDelete(List<DeleteResult> results, int mine)
        {
            if (results.Any(r => r.Recycled && string.Equals(Window.Tag as string, r.Item.Path, StringComparison.OrdinalIgnoreCase)))
                ShowMessage("Pick a scenario", "Choose one on the left, then change its targets.");
            var items = await Task.Run(() => library.List());
            if (mine != loadNumber) return;
            all = items;
            Filter();
            Update();
        }

        void UpdateFolderButtons()
        {
            bool needsFolder = library == null && current == null;
            Get<Button>("PickFolder").Visibility = needsFolder ? Visibility.Visible : Visibility.Collapsed;
            create.Visibility = needsFolder ? Visibility.Collapsed : Visibility.Visible;
        }

        void Message(string title, string text)
        {
            Get<TextBlock>("EmptyTitle").Text = title;
            Get<TextBlock>("EmptyText").Text = text;
            UpdateFolderButtons();
            create.Content = "Create copy";
            create.IsEnabled = upload.IsEnabled = false;
        }

        void AskForFolder()
        {
            Get<TextBlock>("Count").Text = "";
            Message("KovaaK's wasn't found", "Choose the folder where Steam installed KovaaK's. It's usually called FPSAimTrainer.");
        }

        void PickFolder()
        {
            using (var d = new System.Windows.Forms.FolderBrowserDialog { Description = "Choose the FPSAimTrainer folder", ShowNewFolderButton = false })
            {
                if (d.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                library = Library.FromPicked(d.SelectedPath);
            }
            if (library == null) Message("That isn't the KovaaK's folder", "Look for steamapps, then common, then FPSAimTrainer.");
            else LoadList();
        }

        // ---- One scenario ----

        // Shows a message where the editor normally is.
        void ShowMessage(string title, string text)
        {
            current = null; Window.Tag = null;
            Get<Grid>("Editor").Visibility = Visibility.Collapsed;
            Get<Grid>("Empty").Visibility = Visibility.Visible;
            lastCopy = null;
            Message(title, text);
            RefreshGuide();
        }

        // Opens a scenario, fetching it through Steam first if it isn't on this PC.
        async void Choose(ScenarioInfo info)
        {
            int mine = ++openNumber;
            if (info.OnlineId == 0) { Open(info); return; }
            if (library == null) { ShowMessage("KovaaK's wasn't found", "The app needs KovaaK's on this PC to fetch online scenarios."); return; }
            // Workshop copy first. A few come with the game and are only in its own folder.
            ScenarioInfo here = all.OrderBy(x => x.IsMine).FirstOrDefault(x => string.Equals(x.Name, info.Name, StringComparison.OrdinalIgnoreCase));
            if (here != null) { Open(here); return; }

            ShowMessage("Getting " + info.Name, "Steam is fetching it. This usually takes a few seconds.");
            try
            {
                await Task.Delay(300);                      // skip ones the person is only passing with the arrow keys
                if (mine != openNumber) return;
                string path = await Task.Run(() => mine != openNumber ? null : fetch(library.GameFolder, info));
                if (path == null) return;
                here = new ScenarioInfo { Path = path, Name = info.Name, Author = info.Author };
                if (!all.Any(x => x.Path == path)) all = all.Concat(new[] { here }).OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
                if (mine == openNumber) Open(here);
            }
            catch (OnlineException e) { if (mine == openNumber) ShowMessage("Couldn't get this scenario", e.Message); }
        }

        void Open(ScenarioInfo info)
        {
            if (current != null && Equals(Window.Tag, info.Path)) return;
            Scenario scenario;
            try { scenario = Scenario.Load(info.Path); }
            catch (Exception e)
            {
                if (!(e is IOException || e is InvalidDataException || e is UnauthorizedAccessException)) throw;
                ShowMessage("This scenario can't be opened", e.Message);
                return;
            }
            ShowEditor(scenario, info.Path, info.Detail);
            nameIsMine = false;
            ResetTargets();
            RefreshGuide();
        }

        void ShowEditor(Scenario scenario, string path, string detail)
        {
            current = scenario;
            Window.Tag = path;
            Get<TextBlock>("Title").Text = current.Name;
            Get<TextBlock>("Subtitle").Text = detail;
            bool compact = current.Targets.Count > 3;
            rows = current.Targets.Select(t => new TargetRow { Target = t, Compact = compact }).ToList();
            var items = Get<ItemsControl>("TargetsList");
            items.Tag = compact ? 2 : 1;
            items.ItemsSource = rows;
            ((ScrollViewer)items.Parent).ScrollToTop();
            Get<Border>("TargetsPanel").Visibility = current.Targets.Count > 1 || current.Targets.Any(t => !t.Selected) ? Visibility.Visible : Visibility.Collapsed;
            Get<Grid>("Empty").Visibility = Visibility.Collapsed;
            Get<Grid>("Editor").Visibility = Visibility.Visible;
            UpdateFolderButtons();
            if (guideStep == 0) motion.Settle(Get<Grid>("Editor"));
        }

        void ResetTargets()
        {
            settings = current.Targets.ToDictionary(t => t, t => new Change());
            ShowScope(null, true);
        }

        void TargetClick(object sender, RoutedEventArgs e)
        {
            var source = (Control)e.OriginalSource;
            var row = (TargetRow)source.DataContext;
            if (source is Button)
            {
                row.Selected = true;
                ShowScope(row.Target, false);
            }
            else ShowScope(activeTarget != null && activeTarget.Selected ? activeTarget : null, false);
        }

        void ShowScope(Target target, bool reset)
        {
            busy = true;
            activeTarget = target;
            allBots.IsChecked = target == null;
            var scope = target == null ? Picked() : new List<Target> { target };
            ShowPercent(sizeSlider, sizeBox, scope.Select(t => settings[t].Size));
            ShowPercent(speedSlider, speedBox, scope.Select(t => settings[t].Speed));
            var change = target == null ? new Change() : settings[target];
            health.Show(target != null, change.Health == 1 ? -1 : change.Health, reset);
            regen.Show(target != null, change.Regen, reset);
            busy = false;
            Update();
        }

        static void ShowPercent(Slider slider, TextBox box, IEnumerable<double> values)
        {
            var distinct = values.DefaultIfEmpty(1).Distinct().Take(2).ToList();
            bool mixed = distinct.Count > 1;
            box.Tag = mixed ? "Mixed" : null;
            slider.Value = mixed ? 100 : distinct[0] * 100;
            box.Text = mixed ? "" : Math.Round(distinct[0] * 100, 10).ToString(CultureInfo.InvariantCulture);
        }

        void HealthChanged()
        {
            if (busy || current == null) return;
            if (activeTarget != null)
            {
                var c = settings[activeTarget];
                if (!health.Wrong) c.Health = health.Values().DefaultIfEmpty(100).First() / 100;
                if (!regen.Wrong) c.Regen = regen.Values().DefaultIfEmpty(-100).First() / 100;
            }
            Update();
        }

        // Keeps a slider and its number box in step. The box can go past the slider's ends.
        void Connect(Slider slider, TextBox box)
        {
            box.Text = "100";
            slider.ValueChanged += (s, e) => { if (!busy) SetPercent(box, slider.IsKeyboardFocusWithin ? Math.Round(slider.Value) : Math.Round(slider.Value / 5) * 5); };
            box.TextChanged += (s, e) =>
            {
                if (busy || current == null) return;
                box.Tag = null;
                double v;
                if (Percent(box, out v))
                {
                    busy = true;
                    slider.Value = v;
                    busy = false;
                    foreach (var t in current.Targets.Where(t => activeTarget == null ? t.Selected : t == activeTarget))
                    {
                        if (box == sizeBox) settings[t].Size = v / 100;
                        else settings[t].Speed = v / 100;
                    }
                }
                Update();
            };
        }

        static void SetPercent(TextBox box, double v) { box.Text = v.ToString("0.#", CultureInfo.InvariantCulture); }

        static bool Percent(TextBox box, out double v)
        {
            return double.TryParse(box.Text.Trim().TrimEnd('%').Replace(',', '.'), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out v) && v >= 1 && v <= 1000;
        }

        List<Target> Picked() { return current.Targets.Where(t => t.Selected).ToList(); }

        Change Effective(Target t, Change modes)
        {
            var c = modes.WithStats(settings[t]);
            if (!modes.Vbr && t.Speed <= 0) c.Speed = 1;
            return c;
        }

        // A batch overrides only the ticked dimensions. All other values come from the bot.
        List<Plan> Plans(List<TargetEdit> original, Change modes, List<double> hp, List<double> rg)
        {
            var result = new List<Plan>();
            foreach (double h in hp.DefaultIfEmpty(-1))
            foreach (double r in rg.DefaultIfEmpty(-1))
            {
                var edits = original.Select(e => new TargetEdit {
                    Target = e.Target,
                    Change = e.Change.WithHealth(h < 0 ? e.Change.Health : h / 100,
                        r < 0 || e.Target.Regen < 0 ? e.Change.Regen : r / 100)
                }).ToList();
                if (edits.Any(e => !e.Change.IsNothing))
                    result.Add(new Plan { Edits = edits, ScenarioChange = modes,
                        Batch = new Change { Health = h < 0 ? 1 : h / 100, Regen = r < 0 ? -1 : r / 100 } });
            }
            return result;
        }

        Change Modes()
        {
            return new Change {
                NeverMiss = current.CanNeverMiss && neverMiss.IsChecked == true,
                Vbr = current.CanVbr && vbr.IsChecked == true,
                Pressure = current.CanPressure && pressure.IsChecked == true,
                Adaptive = current.CanAdaptive && adaptive.IsChecked == true,
                Shrink = current.CanShrink && shrink.IsChecked == true,
                Pokeball = current.CanPokeball && pokeball.IsChecked == true,
                Bardpill = current.CanBardpill && bardpill.IsChecked == true
            };
        }

        void UpdateModes()
        {
            neverMiss.IsEnabled = current.CanNeverMiss;
            vbr.IsEnabled = current.CanVbr;
            pressure.IsEnabled = current.CanPressure;
            adaptive.IsEnabled = current.CanAdaptive;
            shrink.IsEnabled = current.CanShrink;
            pokeball.IsEnabled = current.CanPokeball;
            bardpill.IsEnabled = current.CanBardpill;
            int count = rules.Count(t => t.IsEnabled && t.IsChecked == true);
            var tag = Get<TextBlock>("NeverMissTag");
            tag.Text = !current.IsStaticClicking ? "STATIC ONLY" : count == 0 ? "READY" : count == 1 ? "ACTIVE" : count + " ACTIVE";
            tag.Foreground = (Brush)Window.FindResource(!current.IsStaticClicking ? "Dim" : count > 0 ? "Ink" : "Soft");
            var hint = Get<TextBlock>("NeverMissHint");
            if (!current.IsStaticClicking) { hint.Text = "Static clicking scenarios only."; return; }
            var existing = new Change {
                Vbr = current.AlreadyVbr, Pressure = current.AlreadyPressure, Adaptive = current.AlreadyAdaptive,
                Shrink = current.AlreadyShrink, Pokeball = current.AlreadyPokeball, Bardpill = current.AlreadyBardpill,
                NeverMiss = current.AlreadyNeverMiss
            };
            var notes = new List<string>();
            if (existing.HasStaticMode) notes.Add("Already on: " + string.Join(", ", existing.Modes()));
            if (vbr.IsEnabled && vbr.IsChecked == true) notes.Add("Short strafes");
            if (pressure.IsEnabled && pressure.IsChecked == true) notes.Add("Targets expire in 0.65 s");
            if (adaptive.IsEnabled && adaptive.IsChecked == true) notes.Add("Size follows accuracy");
            if (shrink.IsEnabled && shrink.IsChecked == true) notes.Add("10 sizes from 130% to 50%");
            if (pokeball.IsEnabled && pokeball.IsChecked == true) notes.Add("Hold to fire");
            if (bardpill.IsEnabled && bardpill.IsChecked == true) notes.Add("4 shots, 1 back per kill, 5 s reload");
            if (neverMiss.IsEnabled && neverMiss.IsChecked == true)
                notes.Add(notes.Count == 0 ? "1 miss ends the run · Hitbox synced 1:1 · Original scoring kept" : "Only a miss ends the run");
            hint.Text = notes.Count == 0 ? "1 miss ends the run · Hitbox synced 1:1" : string.Join(" · ", notes);
        }

        List<Plan> plans = new List<Plan>();

        void Update()
        {
            if (current == null) return;
            UpdateModes();
            List<Target> picked = Picked();
            var modes = Modes();
            var scope = activeTarget == null ? picked : new List<Target> { activeTarget };
            bool moves = modes.Vbr || scope.Any(t => t.Speed > 0);
            speedSlider.IsEnabled = speedBox.IsEnabled = moves;
            bool heals = current.CanKill && scope.Any(t => t.Regen >= 0);
            health.Enabled = current.CanKill;
            regen.Enabled = heals;
            Get<TextBlock>("TargetsTitle").Text = "Targets to change (" + picked.Count + " of " + current.Targets.Count + ")";
            var notes = new List<string>();
            if (picked.Count > 0 && !moves) notes.Add("These targets don't move by themselves.");
            if (!current.CanKill) notes.Add("These targets can't be killed, so HP and Regen are off.");
            else if (!heals && picked.Count > 0) notes.Add("These targets lose health by themselves, so Regen is off.");
            Get<TextBlock>("Note").Text = notes.Count > 0 ? string.Join(" ", notes) : "The timer always stays the same as the original.";

            double number;
            bool invalid = health.Wrong || regen.Wrong ||
                (sizeBox.Tag == null && !Percent(sizeBox, out number)) ||
                (moves && speedBox.Tag == null && !Percent(speedBox, out number));
            var edits = picked.Select(t => new TargetEdit { Target = t, Change = Effective(t, modes) }).ToList();
            var hp = activeTarget == null ? health.Values() : new List<double>();
            var rg = activeTarget == null ? regen.Values() : new List<double>();
            plans = invalid ? new List<Plan>() : Plans(edits, modes, hp, rg);
            bool several = plans.Count > 1;
            if (!invalid && !nameIsMine)
            {
                int limit = copyName.MaxLength;
                if (several)
                {
                    limit -= plans.Max(p => Scenario.Ending(p.Batch).Length);
                    foreach (var e in edits)
                    {
                        if (hp.Count > 0) e.Change.Health = 1;
                        if (rg.Count > 0) e.Change.Regen = -1;
                    }
                }
                busy = true;
                copyName.Text = current.SuggestName(modes, plans.Count == 1 ? plans[0].Edits : edits, limit);
                busy = false;
            }
            foreach (var p in plans)
                p.Name = (copyName.Text.Trim() + (several ? Scenario.Ending(p.Batch) : "")).Trim();
            List<Plan> fresh = Fresh(plans);
            copyName.ToolTip = several ? "Start of each name" : "Name of your copy";
            System.Windows.Automation.AutomationProperties.SetName(copyName, (string)copyName.ToolTip);
            string suffix = activeTarget == null ? "" : " · " + activeTarget.DisplayBot;
            Get<TextBlock>("BeforeLabel").Text = "Original" + suffix;
            Get<TextBlock>("AfterLabel").Text = several ? "Your copies (first of " + plans.Count + ")" : "Your copy" + suffix;
            foreach (var row in rows) row.Show(row.Target == activeTarget, Effective(row.Target, modes));
            resetBot.Visibility = activeTarget != null && !settings[activeTarget].IsNothing ? Visibility.Visible : Visibility.Collapsed;
            create.Content = several ? "Create " + Math.Max(fresh.Count, 1) + (fresh.Count > 1 ? " copies" : " copy") : "Create copy";
            string problem =
                invalid ? Wrong() :
                picked.Count == 0 ? "Tick at least one target to change." :
                plans.Count == 0 ? (current.IsStaticClicking ? "Move a slider, tick a value, or pick a static mode." :
                    "Move a slider or tick a value to change something.") :
                plans.Count > MostCopies ? "That would make " + plans.Count + " copies. The most at once is " + MostCopies + ", so untick a few." :
                fresh.Count == 0 && several ? "You already have all of these copies." :
                library.NameProblem((fresh.FirstOrDefault() ?? plans[0]).Name, all);
            create.IsEnabled = problem == null;
            Say(problem ?? (several ? Names(fresh, plans.Count - fresh.Count) : "Your original stays exactly as it is."), false);
            var candidates = plans.Count == 0 ? edits : plans[0].Edits;
            var edit = activeTarget == null ? candidates.OrderByDescending(e => e.Change.HasStats)
                .ThenByDescending(e => e.Target.Radius).FirstOrDefault() : candidates.FirstOrDefault(e => e.Target == activeTarget);
            Target preview = edit == null ? current.Targets.FirstOrDefault() : edit.Target;
            DrawBalls(preview, edit == null ? new Change() : edit.Change);
        }

        string Wrong()
        {
            return health.Wrong ? "Type an HP percentage from 1 to 10000." :
                regen.Wrong ? "Type a Regen percentage from 0 to 100000." :
                "Type a percentage from 1 to 1000.";
        }

        // Leaves out copies that already exist.
        List<Plan> Fresh(List<Plan> plans)
        {
            var taken = new HashSet<string>(all.Select(s => s.Name), StringComparer.OrdinalIgnoreCase);
            return plans.Where(p => !taken.Contains(p.Name)).ToList();
        }

        static string Names(List<Plan> plans, int skipped)
        {
            string s = string.Join(", ", plans.Take(3).Select(p => "\"" + p.Name + "\""));
            if (plans.Count > 3) s += " and " + (plans.Count - 3) + " more";
            return s + "." + (skipped > 0 ? " Skipping " + skipped + " you already have." : "");
        }

        void Say(string text, bool good)
        {
            lastCopy = null;
            UpdateUpload();
            status.Text = text;
            status.Foreground = (Brush)Window.FindResource(good ? "Accent" : "Soft");
            status.FontWeight = good ? FontWeights.SemiBold : FontWeights.Normal;
        }

        void Create()
        {
            if (!create.IsEnabled || restoreDemo != null ||
                (guideStep != 0 && (guideStep != guidePages.Length || !GuideAllows(create)))) return;
            List<Plan> todo = Fresh(plans);
            ScenarioInfo saved = null;
            int made = 0;
            string trouble = null;
            foreach (Plan p in todo)
            {
                trouble = library.NameProblem(p.Name, all);
                if (trouble != null) break;
                try
                {
                    saved = library.SaveCopy(current, p.Name, p.ScenarioChange, p.Edits);
                    all.Add(saved);
                    made++;
                }
                catch (UnauthorizedAccessException) { trouble = "Windows didn't let the app save into the KovaaK's folder."; break; }
                catch (IOException e) { trouble = e.Message; break; }
            }
            all = all.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
            if (!IsOnline) Filter();
            create.IsEnabled = trouble != null;
            if (trouble != null) Say((made > 0 ? "Made " + made + " of " + todo.Count + ", then stopped. " : "Nothing was saved. ") + trouble, false);
            else Say(made == 1 ? "Done! In KovaaK's, search for \"" + todo[0].Name + "\"." : "Done! Made " + made + " copies. In KovaaK's, search for \"" + copyName.Text.Trim() + "\".", true);
            if (!IsOnline && plans.Count == 1 && trouble == null && Library.CanUpload(saved))
            {
                lastCopy = saved;
                UpdateUpload();
            }
        }

        // ---- Upload a saved copy ----

        WorkshopVisibility Audience
        {
            get
            {
                if (Get<RadioButton>("UploadPublic").IsChecked == true) return WorkshopVisibility.Public;
                if (Get<RadioButton>("UploadFriends").IsChecked == true) return WorkshopVisibility.FriendsOnly;
                return WorkshopVisibility.Private;
            }
        }

        void UpdateUploadAction()
        {
            Get<Button>("ConfirmUpload").Content = Audience == WorkshopVisibility.Public ? "Upload publicly" :
                Audience == WorkshopVisibility.FriendsOnly ? "Upload for friends" : "Upload privately";
        }

        void AskUpload(ScenarioInfo item)
        {
            if (IsOnline || list.SelectedItems.Count > 1 || !Library.CanUpload(item) || !Get<Grid>("Main").IsEnabled) return;
            CloseGuide(false);
            pendingUpload = item;
            uploadedCopy = null;
            recycleLocal.Visibility = Visibility.Collapsed;
            uploadResult = null;
            Get<Grid>("Main").IsEnabled = false;
            Get<Grid>("UploadDialog").Visibility = Visibility.Visible;
            motion.PopIn(Get<Grid>("UploadDialog"));
            Get<TextBlock>("UploadHeading").Text = "Upload to Steam";
            Get<TextBlock>("UploadName").Text = item.Name;
            Get<TextBlock>("UploadLinkError").Visibility = Visibility.Collapsed;
            // Private and unfinished items may never appear in a public search.
            WorkshopItem existing;
            if (workshopItems.TryGetValue(item.Name, out existing))
            {
                // A new copy can reuse the title. Keep the link, but never offer to recycle its replacement.
                bool same = string.Equals(existing.Copy.Path, item.Path, StringComparison.OrdinalIgnoreCase) &&
                    existing.Copy.Fingerprint.SequenceEqual(item.Fingerprint);
                ShowUploadResult(existing.Result, same ? existing.Copy : null);
                Get<TextBlock>("UploadHeading").Text = "Existing Workshop item";
                return;
            }
            Get<TextBlock>("UploadStatus").Text = "Only the saved version will be uploaded. Your local copy stays here.";
            Get<RadioButton>("UploadPrivate").IsChecked = true;
            UpdateUploadAction();
            Get<StackPanel>("UploadOptions").Visibility = Get<Button>("ConfirmUpload").Visibility = Visibility.Visible;
            Get<Button>("OpenSteam").Visibility = Get<Button>("OpenAgreement").Visibility = Visibility.Collapsed;
            Get<Button>("CancelUpload").Content = "Cancel";
            try
            {
                Get<TextBlock>("UploadDescription").Text = library.ReadUpload(item).Description;
            }
            catch (Exception)
            {
                ShowUploadResult(new UploadResult { Problem = "Can't read the same saved copy. Refresh your scenarios and check the file." });
            }
            Get<Button>("CancelUpload").Focus();
        }

        void CloseUpload()
        {
            if (uploading) return;
            pendingUpload = uploadedCopy = null;
            recycleLocal.Visibility = Visibility.Collapsed;
            Get<Grid>("UploadDialog").Visibility = Visibility.Collapsed;
            Get<Grid>("Main").IsEnabled = true;
            list.Focus();
        }

        async void ConfirmUpload()
        {
            if (pendingUpload == null || uploading) return;
            var copy = pendingUpload;
            var visibility = Audience;
            pendingUpload = null;
            uploading = true;
            Get<Button>("CancelUpload").IsEnabled = false;
            Get<StackPanel>("UploadOptions").Visibility = Get<Button>("ConfirmUpload").Visibility = Visibility.Collapsed;
            var progress = Get<TextBlock>("UploadStatus");
            progress.Text = "Checking name...";
            var result = await Task.Run(() => uploader.Upload(library, copy, visibility,
                message => Window.Dispatcher.Invoke(() => { progress.Text = message; })));
            uploading = false;
            if (result.ItemId != 0) workshopItems[copy.Name] = new WorkshopItem { Copy = copy, Result = result };
            ShowUploadResult(result, copy);
        }

        void ShowUploadResult(UploadResult result, ScenarioInfo copy = null)
        {
            pendingUpload = null;
            uploadResult = result;
            Get<StackPanel>("UploadOptions").Visibility = Get<Button>("ConfirmUpload").Visibility = Visibility.Collapsed;
            Get<Button>("OpenSteam").Visibility = result.ItemId != 0 ? Visibility.Visible : Visibility.Collapsed;
            Get<Button>("OpenAgreement").Visibility = result.NeedsAgreement ? Visibility.Visible : Visibility.Collapsed;
            bool done = result.Problem == null;
            uploadedCopy = (done || result.AlreadyUploaded) && copy != null && File.Exists(copy.Path) ? copy : null;
            recycleLocal.Visibility = uploadedCopy == null ? Visibility.Collapsed : Visibility.Visible;
            Get<TextBlock>("UploadHeading").Text = result.AlreadyUploaded ? "Existing Workshop item" : done ? "Uploaded to Steam" : "Upload incomplete";
            Get<TextBlock>("UploadStatus").Text = done ?
                "For online scores, select the Workshop version in KovaaK's." +
                (uploadedCopy == null ? "" : " Move your local copy to the Recycle Bin to avoid a leaderboard conflict.") :
                result.Problem + (result.ItemId == 0 || result.AlreadyUploaded ? "" : "\nSteam created item " + result.ItemId + ". Check it before uploading again.");
            var close = Get<Button>("CancelUpload");
            close.Content = "Close";
            close.IsEnabled = true;
            close.Focus();
        }

        async void RecycleUploadedCopy()
        {
            if (uploading || uploadedCopy == null) return;
            var close = Get<Button>("CancelUpload");
            var message = Get<TextBlock>("UploadStatus");
            uploading = true;
            recycleLocal.IsEnabled = close.IsEnabled = false;
            message.Text = "Moving the local copy to the Recycle Bin...";
            try
            {
                await Task.Yield();
                var results = library.Delete(new[] { uploadedCopy }, recycle);
                var result = results[0];
                message.Text = result.Problem ?? "Local copy moved to the Recycle Bin. Select the Workshop version in KovaaK's for online scores.";
                if (!result.Recycled && File.Exists(uploadedCopy.Path)) return;
                uploadedCopy = null;
                recycleLocal.Visibility = Visibility.Collapsed;
                await RefreshAfterDelete(results, ++loadNumber);
            }
            finally
            {
                uploading = false;
                recycleLocal.IsEnabled = close.IsEnabled = true;
                close.Focus();
            }
        }

        void OpenLink(string link)
        {
            try { openLink(link); }
            catch (Exception) { Get<TextBlock>("UploadLinkError").Visibility = Visibility.Visible; }
        }

        // ---- The preview ----

        void DrawBalls(Target t, Change change)
        {
            areaBefore.Visibility = areaAfter.Visibility = t == null ? Visibility.Hidden : Visibility.Visible;
            if (t == null)
            {
                ballsMove = false;
                Get<ContentControl>("BeforeInfo").Content = Get<ContentControl>("AfterInfo").Content = null;
                return;
            }
            double w = Math.Max(t.Radius * 2, 1), h = t.Shape == "Spheroid" ? w : Math.Max(t.Height, w);
            aspect = h / w;
            sizeShown = change == null ? 1 : change.Size;
            Get<ContentControl>("BeforeInfo").Content = Describe(t, new Change());
            Get<ContentControl>("AfterInfo").Content = Describe(t, change ?? new Change());
            previewVbr = change != null && change.Vbr;
            speedShown = change == null ? 1 : change.Speed;
            ballsMove = speedSlider.IsEnabled && Motion.Animations();
            ConfigureStages();
        }

        object Describe(Target t, Change c)
        {
            string kill = null, hitCount = null;
            if (current.CanKill && t.Health > 0)
            {
                double health = t.Health * c.Health;
                int hits = current.HitsFor(health);
                if (c.Pokeball)
                {
                    double needed = Math.Max(1, Math.Ceiling(health / current.PokeballDamage - 0.0001));
                    hitCount = needed + (needed == 1 ? " hit" : " hits");
                    kill = ((needed - 1) * 0.01).ToString("0.00", CultureInfo.InvariantCulture) + " s";
                }
                else if (hits > 0) kill = hits == 1 || !current.HoldToFire
                    ? hits + (current.HoldToFire ? " hit" : " click") + (hits == 1 ? "" : "s")
                    : current.KillTime(health).ToString("0.00", CultureInfo.InvariantCulture) + " s";
            }
            double heal = c.Regen >= 0 && t.Regen >= 0 ? c.Regen : t.Health > 0 ? t.Regen / (t.Health * c.Health) : 0;
            bool missOnly = c.NeverMiss && c.Modes().Count() == 1;
            return new
            {
                Size = (t.Radius * 2 * c.Size).ToString("0.#", CultureInfo.InvariantCulture),
                Speed = ((c.Vbr ? 105 : t.Speed) * c.Speed).ToString("0.#", CultureInfo.InvariantCulture),
                Kill = kill, HitCount = hitCount,
                ModeLabel = missOnly ? "Miss" : "Mode",
                Miss = missOnly ? "Ends run" : c.HasStaticMode ? string.Join(" · ", c.Modes()) : null,
                Heals = current.CanKill && heal > 0 ? (heal * 100).ToString("0.#", CultureInfo.InvariantCulture) + "% a second" : null
            };
        }

        void ConfigureStages()
        {
            double w = Math.Min(areaBefore.ActualWidth, areaAfter.ActualWidth);
            double h = Math.Min(areaBefore.ActualHeight, areaAfter.ActualHeight);
            if (current == null || w == 0 || h == 0) return;

            // Fit the larger target once so both previews and rulers use the same scale.
            double larger = Math.Max(1, sizeShown);
            // Leave room for the eight-pixel ruler and at least four pixels on each side.
            double available = Math.Min(w - 16, (h - 16) / aspect);
            double diameter = Math.Min(56, available / larger);
            double room = Math.Max(0, Math.Min((w - 120) / 2, (w - diameter * larger - 16) / 2));
            double dpi = VisualTreeHelper.GetDpi(Window).DpiScaleX;
            bool solid = Get<RadioButton>("Solid").IsChecked == true;
            before.Configure(diameter, aspect, room, ballsMove && !previewVbr, solid, dpi);
            after.Configure(diameter * sizeShown, aspect, previewVbr ? Math.Min(room, 18) : room, ballsMove, solid, dpi);
            PlaceBalls();
        }

        // Follows the screen's own refresh rate, and only while this window is the active one,
        // so it never takes power away from KovaaK's. The shimmer on rows, buttons and chips follows the same rule.
        void Run(bool on)
        {
            if (on == running) return;
            running = on;
            motion.Active = on;
            frameClock.Restart();
            if (on) CompositionTarget.Rendering += Animate;
            else CompositionTarget.Rendering -= Animate;
        }

        // Runs hundreds of times a second, so it only updates the cached transforms and clips.
        void Animate(object sender, EventArgs e)
        {
            // A real stopwatch, not the frame's own time: that one can repeat, the balls then stand
            // still for a frame, and Windows drops to 64 frames a second thinking nothing moves.
            double dt = Math.Min(frameClock.Elapsed.TotalSeconds, 0.1);
            frameClock.Restart();
            if (current == null || !ballsMove) return;
            phaseBefore += dt * 1.6;
            phaseAfter += dt * 1.6 * speedShown;
            PlaceBalls();
        }

        void PlaceBalls()
        {
            before.Place(phaseBefore, 1);
            after.Place(phaseAfter, speedShown);
        }
    }
}

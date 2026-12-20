// The window: shows the list, the sliders and the preview, and calls Core.cs.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Shapes;

namespace ScenarioTweaker
{
    public static class Program
    {
        [STAThread]
        public static void Main()
        {
            var app = new Application();
            app.DispatcherUnhandledException += (s, e) =>
            {
                MessageBox.Show("Something went wrong, and nothing was saved.\n\n" + e.Exception.Message, "Scenario Tweaker");
                e.Handled = true;
            };
            app.Run(new MainView(Library.Find()).Window);
        }
    }

    public class MainView
    {
        public Window Window { get; private set; }
        Library library;
        List<ScenarioInfo> all = new List<ScenarioInfo>();
        Scenario current;
        List<ScenarioInfo> found = new List<ScenarioInfo>();
        int foundTotal, searchNumber, openNumber;
        bool nameIsMine, busy;
        double phaseBefore, phaseAfter;
        TimeSpan lastFrame;

        TextBox search, sizeBox, speedBox, copyName;
        ListBox list;
        Slider sizeSlider, speedSlider;
        TextBlock status;
        Button create;

        T Get<T>(string name) where T : class { return (T)Window.FindName(name); }

        public MainView(Library lib)
        {
            library = lib;
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("Window.xaml"))
                Window = (Window)XamlReader.Load(s);
            search = Get<TextBox>("Search"); sizeBox = Get<TextBox>("SizeBox"); speedBox = Get<TextBox>("SpeedBox");
            copyName = Get<TextBox>("CopyName"); list = Get<ListBox>("Scenarios"); status = Get<TextBlock>("Status");
            sizeSlider = Get<Slider>("SizeSlider"); speedSlider = Get<Slider>("SpeedSlider"); create = Get<Button>("Create");

            search.TextChanged += (s, e) => { if (IsOnline) SearchOnline(false); else Filter(); };
            Get<RadioButton>("Local").Checked += (s, e) => { searchNumber++; Filter(); };
            Get<RadioButton>("Online").Checked += (s, e) => SearchOnline(false);
            list.SelectionChanged += (s, e) => { if (list.SelectedItem != null) Choose((ScenarioInfo)list.SelectedItem); };
            Connect(sizeSlider, sizeBox);
            Connect(speedSlider, speedBox);
            copyName.TextChanged += (s, e) => { if (!busy) { nameIsMine = copyName.Text.Trim().Length > 0; Update(); } };
            Get<Button>("Reset").Click += (s, e) => { SetPercent(sizeBox, 100); SetPercent(speedBox, 100); };
            Get<Button>("Refresh").Click += (s, e) => { if (IsOnline) SearchOnline(found.Count > 0); else LoadList(); };
            Get<Button>("PickFolder").Click += (s, e) => PickFolder();
            Get<ItemsControl>("TargetsList").AddHandler(CheckBox.ClickEvent, new RoutedEventHandler((s, e) => Update()));
            create.Click += (s, e) => Create();
            Window.Loaded += (s, e) => LoadList();
            Window.SourceInitialized += (s, e) => Look.DarkTitleBar(Window);
            Get<Image>("Art").Source = Look.DottedBall(930);
            CompositionTarget.Rendering += Animate;
        }

        // ---- The list ----

        async void LoadList()
        {
            if (library == null) { AskForFolder(); return; }
            Get<TextBlock>("Count").Text = "Reading your scenarios...";
            all = await Task.Run(() => library.List());
            if (!IsOnline) Filter();
            if (current != null) return;
            if (all.Count == 0) Message("No scenarios found", "Download a scenario in KovaaK's, then press Refresh.", false);
            else Message("Pick a scenario", "Choose one on the left, then make its targets bigger, smaller, faster or slower.", false);
        }

        bool IsOnline { get { return Get<RadioButton>("Online").IsChecked == true; } }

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
                OnlinePage answer = await Task.Run(() => OnlineList.Search(words, page));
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
            ShowHint("Search your scenarios");
            Get<Button>("Refresh").Content = "Refresh";
            Get<Button>("Refresh").IsEnabled = true;
            string[] words = search.Text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            var chosen = list.SelectedItem as ScenarioInfo;
            var shown = all.Where(x => words.All(w => (x.Name + " " + x.Author).IndexOf(w, StringComparison.CurrentCultureIgnoreCase) >= 0)).ToList();
            list.ItemsSource = shown;
            if (chosen != null) list.SelectedItem = shown.FirstOrDefault(x => x.Path == chosen.Path);
            Get<TextBlock>("Count").Text = shown.Count == all.Count ? all.Count + " scenarios" : shown.Count + " of " + all.Count + " scenarios";
        }

        void Message(string title, string text, bool folder)
        {
            Get<TextBlock>("EmptyTitle").Text = title;
            Get<TextBlock>("EmptyText").Text = text;
            Get<Button>("PickFolder").Visibility = folder ? Visibility.Visible : Visibility.Collapsed;
        }

        void AskForFolder()
        {
            Get<TextBlock>("Count").Text = "";
            Message("KovaaK's wasn't found", "Choose the folder where Steam installed KovaaK's. It's usually called FPSAimTrainer.", true);
        }

        void PickFolder()
        {
            using (var d = new System.Windows.Forms.FolderBrowserDialog { Description = "Choose the FPSAimTrainer folder", ShowNewFolderButton = false })
            {
                if (d.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                library = Library.FromPicked(d.SelectedPath);
            }
            if (library == null) Message("That isn't the KovaaK's folder", "Look for steamapps, then common, then FPSAimTrainer.", true);
            else LoadList();
        }

        // ---- One scenario ----

        // Shows a message where the editor normally is.
        void ShowMessage(string title, string text)
        {
            current = null; Window.Tag = null;
            Get<DockPanel>("Editor").Visibility = Visibility.Collapsed;
            Get<StackPanel>("Empty").Visibility = Visibility.Visible;
            Message(title, text, false);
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
                string path = await Task.Run(() => mine != openNumber ? null : SteamFetcher.Fetch(library.GameFolder, info.Name, OnlineList.Uploader(info.OnlineId)));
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
            try { current = Scenario.Load(info.Path); }
            catch (Exception e)
            {
                if (!(e is IOException || e is InvalidDataException || e is UnauthorizedAccessException)) throw;
                ShowMessage("This scenario can't be opened", e.Message);
                return;
            }
            Window.Tag = info.Path;
            nameIsMine = false;
            Get<TextBlock>("Title").Text = current.Name;
            Get<TextBlock>("Subtitle").Text = info.Detail;
            Get<ItemsControl>("TargetsList").ItemsSource = current.Targets;
            Get<StackPanel>("TargetsPanel").Visibility = current.Targets.Count > 1 || current.Targets.Any(t => !t.Selected) ? Visibility.Visible : Visibility.Collapsed;
            Get<StackPanel>("Empty").Visibility = Visibility.Collapsed;
            Get<DockPanel>("Editor").Visibility = Visibility.Visible;
            Update();
        }

        // Keeps a slider and its number box in step. The box can go past the slider's ends.
        void Connect(Slider slider, TextBox box)
        {
            box.Text = "100";
            slider.ValueChanged += (s, e) => { if (!busy) SetPercent(box, slider.IsKeyboardFocused ? Math.Round(slider.Value) : Math.Round(slider.Value / 5) * 5); };
            box.TextChanged += (s, e) =>
            {
                double v;
                if (Percent(box, out v)) { bool was = busy; busy = true; slider.Value = v; busy = was; }
                Update();
            };
        }

        static void SetPercent(TextBox box, double v) { box.Text = v.ToString("0.#", CultureInfo.InvariantCulture); }

        static bool Percent(TextBox box, out double v)
        {
            return double.TryParse(box.Text.Trim().TrimEnd('%').Replace(',', '.'), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out v) && v >= 1 && v <= 1000;
        }

        List<Target> Picked() { return current.Targets.Where(t => t.Selected).ToList(); }

        // What the person is asking for right now. Returns null if a box has no usable number.
        Change Wanted()
        {
            double size, speed;
            if (!Percent(sizeBox, out size) || !Percent(speedBox, out speed)) return null;
            return new Change { Size = size / 100, Speed = Picked().Any(t => t.Speed > 0) ? speed / 100 : 1 };
        }

        void Update()
        {
            if (current == null) return;
            List<Target> picked = Picked();
            bool moves = picked.Any(t => t.Speed > 0);
            speedSlider.IsEnabled = speedBox.IsEnabled = moves;
            Get<TextBlock>("TargetsTitle").Text = "Targets to change (" + picked.Count + " of " + current.Targets.Count + ")";
            Get<TextBlock>("Note").Text = picked.Count > 0 && !moves
                ? "These targets don't move by themselves, so there's no speed to change."
                : "The timer always stays the same as the original.";

            Change change = Wanted();
            if (change != null && !nameIsMine)
            {
                busy = true;
                copyName.Text = current.SuggestName(change);
                busy = false;
            }
            string problem =
                change == null ? "Type a percentage from 1 to 1000." :
                picked.Count == 0 ? "Tick at least one target to change." :
                change.IsNothing ? "Move a slider to change something." :
                library.NameProblem(copyName.Text.Trim(), all);
            create.IsEnabled = problem == null;
            Say(problem ?? "Your original stays exactly as it is.", false);
            DrawBalls(picked, change);
        }

        void Say(string text, bool good)
        {
            status.Text = text;
            status.Foreground = (Brush)Window.FindResource(good ? "Accent" : "Soft");
            status.FontWeight = good ? FontWeights.SemiBold : FontWeights.Normal;
        }

        void Create()
        {
            string name = copyName.Text.Trim();
            try
            {
                string path = library.Save(name, current.Build(name, Wanted(), Picked()));
                all.Add(new ScenarioInfo { Path = path, Name = name, Author = current.Author, IsMine = true });
                all = all.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
                if (!IsOnline) Filter();
                create.IsEnabled = false;
                Say("Done! In KovaaK's, search for \"" + name + "\".", true);
            }
            catch (UnauthorizedAccessException) { Say("Windows didn't let the app save into the KovaaK's folder. Nothing was saved.", false); }
            catch (IOException e) { Say("The copy couldn't be saved. " + e.Message, false); }
        }

        // ---- The preview ----

        void DrawBalls(List<Target> picked, Change change)
        {
            Target t = picked.OrderByDescending(x => x.Radius).FirstOrDefault() ?? current.Targets.FirstOrDefault();
            if (t == null) return;
            double w = Math.Max(t.Radius * 2, 1), h = t.Shape == "Spheroid" ? w : Math.Max(t.Height, w);
            double fit = 46 / Math.Max(w, h), size = change == null ? 1 : change.Size;
            Shape(Get<Rectangle>("BallBefore"), w * fit, h * fit);
            Shape(Get<Rectangle>("BallAfter"), w * fit * size, h * fit * size);
            Get<TextBlock>("BeforeInfo").Text = Describe(t, new Change());
            Get<TextBlock>("AfterInfo").Text = Describe(t, change ?? new Change());
        }

        static string Describe(Target t, Change c)
        {
            string size = "Size " + (t.Radius * 2 * c.Size).ToString("0.#", CultureInfo.InvariantCulture);
            return t.Speed > 0 ? size + "  ·  Speed " + (t.Speed * c.Speed).ToString("0.#", CultureInfo.InvariantCulture) : size;
        }

        static void Shape(Rectangle r, double w, double h)
        {
            r.Width = Math.Max(w, 3); r.Height = Math.Max(h, 3);
            r.RadiusX = r.RadiusY = r.Width / 2;
        }

        void Animate(object sender, EventArgs e)
        {
            TimeSpan now = ((RenderingEventArgs)e).RenderingTime;
            double dt = Math.Min((now - lastFrame).TotalSeconds, 0.1);
            lastFrame = now;
            if (current == null || Window.WindowState == WindowState.Minimized) return;
            Change c = Wanted();
            bool moves = speedSlider.IsEnabled && SystemParameters.ClientAreaAnimation;
            phaseBefore += dt * 1.6;
            phaseAfter += dt * 1.6 * (c == null ? 1 : c.Speed);
            Place(Get<Canvas>("Before"), Get<Rectangle>("BallBefore"), moves ? Math.Sin(phaseBefore) : 0);
            Place(Get<Canvas>("After"), Get<Rectangle>("BallAfter"), moves ? Math.Sin(phaseAfter) : 0);
        }

        static void Place(Canvas area, Rectangle ball, double at)
        {
            double room = Math.Max(0, (area.ActualWidth - 120) / 2);
            Canvas.SetLeft(ball, area.ActualWidth / 2 + at * room - ball.Width / 2);
            Canvas.SetTop(ball, area.ActualHeight / 2 + 14 - ball.Height / 2);
        }
    }
}

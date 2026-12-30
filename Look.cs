// Artwork, Workshop covers, target previews and interface motion.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Drawing = System.Drawing;
using Path = System.Windows.Shapes.Path;
using Rectangle = System.Windows.Shapes.Rectangle;

namespace ScenarioTweaker
{
    static class Look
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        public static void DarkTitleBar(Window w)
        {
            int on = 1;
            try { DwmSetWindowAttribute(new WindowInteropHelper(w).Handle, 20, ref on, sizeof(int)); }
            catch (DllNotFoundException) { }
            catch (EntryPointNotFoundException) { }
        }

        public static FontFamily DisplayFont()
        {
            // PowerShell has no entry assembly. WPF needs one to enumerate embedded font families.
            if (Application.ResourceAssembly == null) Application.ResourceAssembly = typeof(Look).Assembly;
            var fonts = new Uri(System.IO.Packaging.PackUriHelper.UriSchemePack + "://application:,,,/Scenario Tweaker;component/fonts/");
            return new FontFamily(fonts, "./#Grenze Gotisch, Segoe UI Variable Text, Segoe UI");
        }

        static Stream DaggerStream()
        {
            return typeof(Look).Assembly.GetManifestResourceStream("RelicDagger.png");
        }

        static readonly Lazy<BitmapSource> daggerImage = new Lazy<BitmapSource>(() =>
        {
            using (var stream = DaggerStream())
            {
                var image = BitmapFrame.Create(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                image.Freeze();
                return image;
            }
        });

        public static BitmapSource RelicDagger() { return daggerImage.Value; }

        const string StatSuffix = @" +([0-9]+(?:\.[0-9]+)?)% (Bigger|Smaller|Faster|Slower|HP|Regen)$";

        // Read only the suffix produced by Scenario.SuggestName. Leave custom titles intact.
        internal static string CoverTitle(string name, out string changes)
        {
            return CoverTitle(name, null, out changes);
        }

        internal static string CoverTitle(string name, string description, out string changes)
        {
            string summary;
            string original = Scenario.CopySource(description, out summary);
            // Both names can contain " - ". Only split at the end of the credited title.
            if (original.Length > 0 && name.StartsWith(original + " - ", StringComparison.OrdinalIgnoreCase))
            {
                string suffix = name.Substring(original.Length + 3);
                // Older copies lack the marker. Only accept those when the saved edits match the name.
                bool bots = summary.StartsWith(Scenario.BotSummaryStart, StringComparison.Ordinal) ||
                    (Regex.IsMatch(summary, StatSuffix) &&
                     (suffix + " ").StartsWith(Scenario.Clean(summary) + " ", StringComparison.OrdinalIgnoreCase));
                if (bots && !string.IsNullOrWhiteSpace(suffix))
                {
                    changes = suffix;
                    return name.Substring(0, original.Length);
                }
            }
            var labels = new List<string>();
            while (!name.Equals(original, StringComparison.OrdinalIgnoreCase))
            {
                Match mode = Regex.Match(name, @" +(VBR|Pressure|Adaptive|Shrink|Pokeball|Bardpill|Never Miss|Custom \(\d+ bots?\))$");
                if (mode.Index > 0)
                {
                    labels.Insert(0, mode.Groups[1].Value.ToUpperInvariant());
                    name = name.Substring(0, mode.Index);
                    if (mode.Groups[1].Value.StartsWith("Custom ", StringComparison.Ordinal)) break;
                    continue;
                }
                Match token = Regex.Match(name, StatSuffix);
                double n;
                if (!token.Success || token.Index == 0 ||
                    !double.TryParse(token.Groups[1].Value, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out n)) break;
                string unit = token.Groups[2].Value;
                switch (unit)
                {
                    case "Bigger": case "Smaller":
                        n = 100 + (unit == "Bigger" ? n : -n); unit = "SIZE"; break;
                    case "Faster": case "Slower":
                        n = 100 + (unit == "Faster" ? n : -n); unit = "SPEED"; break;
                    case "Regen": unit = "REGEN"; break;
                }
                labels.Insert(0, Math.Max(0, n).ToString("0.#", CultureInfo.InvariantCulture) + "% " + unit);
                name = name.Substring(0, token.Index);
                // Size always comes first, even when the original title ends in a mode or percentage.
                if (unit == "SIZE") break;
            }
            changes = string.Join("  ·  ", labels);
            return name;
        }

        // GDI+ needs neither a WPF window nor an STA thread. Grayscale antialiasing keeps the PNG neutral.
        public static void SavePreview(string path, string name)
        {
            SavePreview(path, name, null);
        }

        public static void SavePreview(string path, string name, string description)
        {
            using (var image = new Drawing.Bitmap(512, 512))
            using (var g = Drawing.Graphics.FromImage(image))
            using (var stream = DaggerStream())
            using (var dagger = Drawing.Image.FromStream(stream))
            using (var frame = new Drawing.Pen(Drawing.Color.FromArgb(52, 52, 58), 2))
            using (var muted = new Drawing.SolidBrush(Drawing.Color.FromArgb(180, 180, 186)))
            {
                g.Clear(Drawing.Color.FromArgb(9, 9, 11));
                g.DrawRectangle(frame, 16, 16, 480, 480);
                g.DrawLine(frame, 16, 380, 496, 380);
                g.InterpolationMode = Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = Drawing.Drawing2D.PixelOffsetMode.HighQuality;
                g.DrawImage(dagger, 82, 24, 348, 348);

                string changes;
                string title = CoverTitle(name, description, out changes);
                g.TextRenderingHint = Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                DrawTitle(g, title);
                if (changes.Length > 0)
                    using (var mono = new Drawing.FontFamily("Consolas"))
                    {
                        // Balance two lines at a bot boundary, or a space in a long single label.
                        string separator = changes.Contains(", ") ? ", " : changes.Contains("  ·  ") ? "  ·  " : " ";
                        Match split = changes.Length <= 40 && separator != ", " ? null :
                            Regex.Matches(changes, separator).Cast<Match>().OrderBy(m => Math.Abs(2 * m.Index - changes.Length)).FirstOrDefault();
                        if (split == null) DrawLine(g, changes, mono, 27, 20, 471, muted);
                        else
                        {
                            DrawLine(g, changes.Substring(0, split.Index), mono, 19, 16, 455, muted);
                            DrawLine(g, changes.Substring(split.Index + split.Length), mono, 19, 16, 479, muted);
                        }
                    }
                using (var file = new FileStream(path, FileMode.CreateNew, FileAccess.Write))
                    image.Save(file, Drawing.Imaging.ImageFormat.Png);
            }
        }

        static void DrawTitle(Drawing.Graphics g, string title)
        {
            // Each worker owns its collection. Keep the font pinned until GDI+ releases the family.
            using (var reader = new BinaryReader(typeof(Look).Assembly.GetManifestResourceStream("GrenzeGotisch-SemiBold.ttf")))
            {
                var bytes = reader.ReadBytes((int)reader.BaseStream.Length);
                var pin = GCHandle.Alloc(bytes, GCHandleType.Pinned);
                try
                {
                    using (var fonts = new Drawing.Text.PrivateFontCollection())
                    {
                        fonts.AddMemoryFont(pin.AddrOfPinnedObject(), bytes.Length);
                        using (var family = fonts.Families.Single())
                            DrawLine(g, title, family, 42, 22, 430, Drawing.Brushes.White);
                    }
                }
                finally { pin.Free(); }
            }
        }

        static void DrawLine(Drawing.Graphics g, string text, Drawing.FontFamily family, int size, int minimum, int baseline, Drawing.Brush ink)
        {
            // GDI+ substitutes CJK, but can leave boxes for emoji. Keep those runs on the same baseline.
            string[] runs = Regex.Split(text, @"((?:[\uD83C-\uD83E][\uDC00-\uDFFF][\uFE0F\u200D]*)+)");
            var widths = new float[runs.Length];
            // GenericTypographic is one native object for the whole process. Copy it before changing flags.
            using (var format = new Drawing.StringFormat(Drawing.StringFormat.GenericTypographic))
            {
                format.FormatFlags |= Drawing.StringFormatFlags.NoWrap;
                if (runs.Length > 1) format.FormatFlags |= Drawing.StringFormatFlags.MeasureTrailingSpaces;
                for (; size >= minimum; size--)
                using (var font = new Drawing.Font(family, size, Drawing.FontStyle.Regular, Drawing.GraphicsUnit.Pixel))
                using (var emoji = runs.Length == 1 ? null : new Drawing.Font("Segoe UI Emoji", size, Drawing.GraphicsUnit.Pixel))
                using (var emojiFamily = emoji == null ? null : emoji.FontFamily)
                {
                    for (int i = 0; i < runs.Length; i++)
                        widths[i] = g.MeasureString(runs[i], i % 2 == 0 ? font : emoji, int.MaxValue, format).Width;
                    float width = widths.Sum();
                    if (width > 440 && size > minimum) continue;
                    // Even a 100-character custom title must stay inside the frame.
                    g.TranslateTransform(36, baseline);
                    if (width > 440) g.ScaleTransform(440 / width, 1);
                    float x = 0;
                    for (int i = 0; i < runs.Length; i++)
                    {
                        var face = i % 2 == 0 ? font : emoji;
                        var metrics = i % 2 == 0 ? family : emojiFamily;
                        float ascent = (float)size * metrics.GetCellAscent(face.Style) / metrics.GetEmHeight(face.Style);
                        g.DrawString(runs[i], face, ink, x, -ascent, format);
                        x += widths[i];
                    }
                    g.ResetTransform();
                    return;
                }
            }
        }
    }

    // The stage keeps its visuals for the life of the window. Only their transforms and
    // the illuminated portion of the ruler change between frames.
    sealed class TargetStage
    {
        readonly Canvas area;
        readonly bool copy;
        readonly Rectangle[] layers = new Rectangle[5];
        readonly TranslateTransform[] moves = new TranslateTransform[5];
        readonly Path ruler, lit;
        readonly RectangleGeometry clip = new RectangleGeometry();
        readonly Brush solidInk;
        static readonly double[] Opacity = { 1, .34, .20, .11, .06 };
        static readonly double[,] Steps = { { .5, .60, .20 }, { .5, .40, .135 }, { .5, .26, .09 }, { .5, .165, .06 } };
        static readonly double[,] Bayer = MakeBayer();
        double width, height, dpi, center, room;
        bool solid, moving;

        public TargetStage(Canvas area, Rectangle ball, bool copy)
        {
            this.area = area;
            this.copy = copy;
            solidInk = ball.Fill;
            for (int i = 0; i < layers.Length; i++)
            {
                layers[i] = i == 0 ? ball : new Rectangle();
                if (i != 0) area.Children.Insert(0, layers[i]);
                layers[i].RenderTransform = moves[i] = new TranslateTransform();
                RenderOptions.SetBitmapScalingMode(layers[i], BitmapScalingMode.NearestNeighbor);
            }
            ruler = new Path { Fill = new SolidColorBrush(Color.FromRgb(44, 44, 50)) };
            lit = new Path { Fill = copy ? Brushes.White : new SolidColorBrush(Color.FromRgb(146, 146, 153)), Clip = clip };
            area.Children.Add(ruler);
            area.Children.Add(lit);
            area.SizeChanged += (s, e) => DrawRuler();
        }

        void DrawRuler()
        {
            var ticks = new StreamGeometry();
            using (var g = ticks.Open())
            {
                for (int x = 6; x < area.ActualWidth; x += 6)
                {
                    int y = x % 30 == 0 ? 0 : 4;
                    g.BeginFigure(new Point(x, y), true, true);
                    g.LineTo(new Point(x + 1, y), false, false);
                    g.LineTo(new Point(x + 1, 8), false, false);
                    g.LineTo(new Point(x, 8), false, false);
                }
            }
            ticks.Freeze();
            ruler.Data = lit.Data = ticks;
            Canvas.SetTop(ruler, area.ActualHeight - 8);
            Canvas.SetTop(lit, area.ActualHeight - 8);
        }

        public void Configure(double diameter, double aspect, double travel, bool movesEnabled, bool useSolid, double scale)
        {
            center = area.ActualWidth / 2;
            room = travel;
            moving = movesEnabled;
            double w = Math.Max(0.01, diameter);
            double h = Math.Max(0.01, diameter * aspect);
            bool redraw = w != width || h != height || scale != dpi || solid != useSolid;
            width = w; height = h; dpi = scale; solid = useSolid;
            for (int i = 0; i < layers.Length; i++)
            {
                var layer = layers[i];
                layer.Visibility = i == 0 || moving ? Visibility.Visible : Visibility.Collapsed;
                moves[i].Y = (area.ActualHeight - 8 - height) / 2;
                if (!redraw) continue;
                layer.Width = width;
                layer.Height = height;
                layer.RadiusX = layer.RadiusY = solid ? width / 2 : 0;
                layer.Opacity = solid ? Opacity[i] : 1;
                layer.Fill = solid ? solidInk : Dither(i);
            }
        }

        public void Place(double phase, double speed)
        {
            for (int i = 0; i < moves.Length; i++)
            {
                double x = center - width / 2 + (moving ? Math.Sin(phase - i * .15 * speed) * room : 0);
                moves[i].X = x;
                if (i == 0) clip.Rect = new Rect(x, 0, width, 8);
                if (!moving) break;
            }
        }

        static double[,] MakeBayer()
        {
            var matrix = new double[8, 8];
            for (int n = 1; n < 8; n *= 2)
                for (int y = 2 * n - 1; y >= 0; y--)
                    for (int x = 2 * n - 1; x >= 0; x--)
                        matrix[y, x] = 4 * matrix[y % n, x % n] + (y < n ? (x < n ? 0 : 2) : (x < n ? 3 : 1));
            for (int y = 0; y < 8; y++)
                for (int x = 0; x < 8; x++) matrix[y, x] = (matrix[y, x] + .5) / 64;
            return matrix;
        }

        static bool ShadeBall(double nx, double ny, double d, double r, double threshold)
        {
            double nz = Math.Sqrt(1 - d);
            double light = -.5 * nx - .52 * ny + .69 * nz;
            double back = Math.Pow(1 - nz, 3) * Math.Max(0, Math.Min(1, nx * .8 + ny * .6)) * .42;
            double tone = .06 + 1.12 * Math.Pow(Math.Max(0, light), 1.35) + back;
            return tone > threshold || d > Math.Pow(1 - 1.15 / r, 2);
        }

        static int StepDisc(int step, int ink, double threshold)
        {
            double brightness = Steps[step, threshold < Steps[step, 0] ? 1 : 2];
            return (int)Math.Round(ink * brightness, MidpointRounding.AwayFromZero);
        }

        Brush Dither(int step)
        {
            int dot = Math.Max(1, (int)Math.Round(2 * dpi));
            int cols = Math.Max(3, (int)Math.Round(width * dpi / dot, MidpointRounding.AwayFromZero));
            int rows = Math.Max(cols, (int)Math.Round(height * dpi / dot, MidpointRounding.AwayFromZero));
            int stride = cols * dot;
            var pixels = new int[stride * rows * dot];
            double r = cols / 2.0;
            int ink = copy ? 255 : 146;
            for (int y = 0; y < rows; y++)
            {
                // For a capsule, light the barrel at the nearest point of its vertical axis.
                double ny = (y + .5 - Math.Max(r, Math.Min(rows - r, y + .5))) / r;
                for (int x = 0; x < cols; x++)
                {
                    double nx = (x + .5 - r) / r, d = nx * nx + ny * ny;
                    if (d >= 1) continue;
                    double threshold = Bayer[y & 7, x & 7];
                    int gray = step == 0 ? (ShadeBall(nx, ny, d, r, threshold) ? ink : 0) :
                        StepDisc(step - 1, ink, threshold);
                    int pixel = unchecked((int)0xFF000000) | (gray == 0 ? 0x09090B : gray * 0x010101);
                    for (int dy = 0; dy < dot; dy++)
                        for (int dx = 0; dx < dot; dx++)
                            pixels[(y * dot + dy) * stride + x * dot + dx] = pixel;
                }
            }
            var image = BitmapSource.Create(stride, rows * dot, 96 * dpi, 96 * dpi, PixelFormats.Bgra32, null, pixels, stride * 4);
            image.Freeze();
            var brush = new ImageBrush(image) { Stretch = Stretch.Fill };
            brush.Freeze();
            return brush;
        }
    }

    // Rows, buttons and chips whose template has "root", "wash", "band" and "rim" parts come alive: the rim
    // brightens, a soft light shimmers inside the outline, and they press in and pop back out. The light only
    // moves while this window is the active one, so it never takes power from KovaaK's, and nothing moves at
    // all when Windows animations are off. Everything rests at exactly 100% scale, so text stays sharp.
    class Motion
    {
        // Read again whenever something starts, so switching Windows animations off works straight away.
        internal static Func<bool> Animations = () => SystemParameters.ClientAreaAnimation;

        static readonly KeySpline Out = Spline(.2, .8, .2, 1), Ease = Spline(0, 0, .58, 1);
        static readonly Color RimRest = Color.FromArgb(0, 0x3F, 0x3F, 0x46), RimHover = Color.FromRgb(0x68, 0x68, 0x72),
            RimFocus = Color.FromRgb(0x8A, 0x8A, 0x92), RimLock = Color.FromRgb(0xD4, 0xD4, 0xD8);
        const double Still = 0.3, GlowOn = 0.22;

        // How strong the light is over time. The gentle loop starts where a click's flicker ends, so one flows into the other.
        static readonly double[] RestAt = { 0, .442, .832, 1.274, 1.846, 2.288, 2.6 }, Rest = { .27, .375, .28, .34, .23, .33, .27 };
        static readonly double[] BurstAt = { 0, .0476, .0884, .1496, .2176, .34 }, Burst = { 1, .44, .81, .34, .53, .27 };
        static readonly AnimationTimeline RestLight = Flicker(RestAt, Rest, false, true), RestDark = Flicker(RestAt, Rest, true, true),
            BurstLight = Flicker(BurstAt, Burst, false, false), BurstDark = Flicker(BurstAt, Burst, true, false);

        static readonly Dictionary<Window, Motion> open = new Dictionary<Window, Motion>();
        static readonly DependencyProperty FxProperty = DependencyProperty.RegisterAttached("Fx", typeof(Fx), typeof(Motion));

        readonly HashSet<Fx> lit = new HashSet<Fx>(), moving = new HashSet<Fx>();
        readonly Dictionary<Tuple<DependencyObject, DependencyProperty>, Track> tracks = new Dictionary<Tuple<DependencyObject, DependencyProperty>, Track>();
        bool active;

        static Motion()
        {
            // WPF only sends Loaded to elements that already listen for it, so each element is
            // picked up the first time it is laid out instead.
            foreach (Type t in new[] { typeof(Button), typeof(ToggleButton), typeof(ListBoxItem) })
                EventManager.RegisterClassHandler(t, FrameworkElement.SizeChangedEvent, new SizeChangedEventHandler(OnFirstLayout));
            // Before the window's own Click handlers, so the flash starts even if the click then disables the button.
            EventManager.RegisterClassHandler(typeof(Button), ButtonBase.ClickEvent, new RoutedEventHandler(OnClick));
        }

        public Motion(Window window)
        {
            open[window] = this;
            // Windows animations switched off or on while the app is open: everything lit follows at once.
            PropertyChangedEventHandler changed = (s, e) =>
            {
                if (e.PropertyName == "ClientAreaAnimation") foreach (Fx f in lit.Union(moving).ToList()) Sync(f, false);
            };
            SystemParameters.StaticPropertyChanged += changed;
            window.Closed += (s, e) => { SystemParameters.StaticPropertyChanged -= changed; Active = false; open.Remove(window); };
        }

        // True while the window is in front. False pauses every repeating animation where it is.
        public bool Active
        {
            get { return active; }
            set { active = value; foreach (Fx f in lit.Union(moving).ToList()) Ambient(f); }
        }

        // How many elements have a repeating animation running right now.
        internal int Ticking { get { return moving.Count; } }

        // Another scenario opened: the editor fades up and settles 3 px. Its new numbers are already in place.
        // Opened again mid-settle, as when holding an arrow key, it carries on from where it is instead of dipping.
        public void Settle(FrameworkElement editor)
        {
            if (!Animations()) return;
            var rise = editor.RenderTransform as TranslateTransform;
            if (rise == null || rise.IsFrozen) editor.RenderTransform = rise = new TranslateTransform();
            Track fade = TrackOf(editor, UIElement.OpacityProperty), lift = TrackOf(rise, TranslateTransform.YProperty);
            fade.Set(1.0, Glide(fade.Moving ? (double)fade.Now : .45, 1, 160));
            lift.Set(0.0, Glide(lift.Moving ? (double)lift.Now : 3, 0, 160));
        }

        // A dialog fades in while its card grows from 96%.
        public void PopIn(Panel dialog)
        {
            if (!Animations()) return;
            var card = dialog.Children[0];
            var size = card.RenderTransform as ScaleTransform;
            if (size == null || size.IsFrozen) card.RenderTransform = size = new ScaleTransform();
            var grow = Glide(.96, 1, 150);
            TrackOf(dialog, UIElement.OpacityProperty).Set(1.0, Glide(0, 1, 150));
            TrackOf(size, ScaleTransform.ScaleXProperty).Set(1.0, grow);
            TrackOf(size, ScaleTransform.ScaleYProperty).Set(1.0, grow);
        }

        enum Kind { Row, Button, Chip }

        // One row, button or chip: its parts, and what each part is doing.
        sealed class Fx
        {
            public Motion Owner;
            public Control Host;
            public Kind Kind;
            public Border Wash, Band;
            public DropShadowEffect GlowEffect;
            public Track WashFade, BandFade, HaloFade, Tone, Drift, RimColor, GrowX, GrowY, NudgeX, LiftY, Glow;
            public double Level;
            public bool WhiteButton, White, Pressed, Bursting, Flickering, Drifting, Quiet;
            public IEnumerable<Track> Tracks { get { return new[] { WashFade, BandFade, HaloFade, Tone, Drift, RimColor, GrowX, GrowY, NudgeX, LiftY, Glow }.Where(t => t != null); } }
        }

        static void OnFirstLayout(object sender, SizeChangedEventArgs e)
        {
            var host = (Control)sender;
            if (host.GetValue(FxProperty) != null) return;
            Window w = Window.GetWindow(host);
            Motion m;
            Fx f;
            if (w == null || !open.TryGetValue(w, out m) || (f = m.Make(host)) == null) return;
            host.SetValue(FxProperty, f);
            m.Snap(f);
        }

        static void OnClick(object sender, RoutedEventArgs e)
        {
            var f = (Fx)((DependencyObject)sender).GetValue(FxProperty);
            if (f == null) return;
            f.Owner.Flash(f);
            f.Owner.Pop(f);
        }

        Fx Make(Control host)
        {
            var fill = host.Background as SolidColorBrush;
            var f = new Fx { Owner = this, Host = host, GlowEffect = host.Effect as DropShadowEffect,
                Kind = host is ListBoxItem ? Kind.Row : host is ToggleButton ? Kind.Chip : Kind.Button };
            f.WhiteButton = f.Kind == Kind.Button && fill != null && fill.Color == Colors.White;
            if (!Bound(f)) return null;
            if (f.GlowEffect != null) host.ClearValue(UIElement.EffectProperty);

            host.MouseEnter += (s, e) => Sync(f, true);
            host.MouseLeave += (s, e) => { Release(f); Sync(f, true); };
            host.PreviewMouseLeftButtonDown += (s, e) => Press(f);
            host.PreviewMouseLeftButtonUp += (s, e) => Release(f);
            host.LostMouseCapture += (s, e) => Release(f);
            host.IsEnabledChanged += (s, e) => Sync(f, true);
            host.IsKeyboardFocusedChanged += (s, e) => Sync(f, true);
            host.IsVisibleChanged += (s, e) => Snap(f);
            host.Loaded += (s, e) => Snap(f);
            host.Unloaded += (s, e) => Snap(f);
            var row = host as ListBoxItem;
            if (row != null)
            {
                row.Selected += (s, e) => Picked(f, true);
                row.Unselected += (s, e) => Picked(f, false);
                // A scrolled-away row is reused for another scenario: start it clean, with nothing still playing.
                row.DataContextChanged += (s, e) =>
                {
                    f.Quiet = true;
                    Snap(f);
                    host.Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(() => f.Quiet = false));
                };
            }
            var chip = host as ToggleButton;
            if (chip != null)
            {
                chip.Checked += (s, e) => Picked(f, true);
                chip.Unchecked += (s, e) => Picked(f, false);
            }
            return f;
        }

        // Finds the template's parts. WPF rebuilds a row's template when a reused row leaves the list and comes
        // back, so this runs again then: the old parts stop, and the new ones get their own transforms and brushes.
        bool Bound(Fx f)
        {
            Control host = f.Host;
            host.ApplyTemplate();
            ControlTemplate t = host.Template;
            Func<string, FrameworkElement> part = name => t == null ? null : t.FindName(name, host) as FrameworkElement;
            var wash = part("wash") as Border;
            if (wash != null && wash == f.Wash) return true;
            foreach (Track old in f.Tracks) old.Stop();
            f.Tone = f.Drift = null;
            f.Wash = null;
            f.Bursting = f.Flickering = f.Drifting = false;
            lit.Remove(f);
            moving.Remove(f);
            var root = part("root");
            var band = part("band") as Border;
            var rim = part("rim") as Border;
            if (root == null || wash == null || band == null || rim == null) return false;

            // Each element gets its own transforms and rim brush, so animating one never touches another.
            f.Wash = wash;
            f.Band = band;
            var size = new ScaleTransform();
            var shift = new TranslateTransform();
            var moves = new TransformGroup();
            moves.Children.Add(size);
            moves.Children.Add(shift);
            root.RenderTransform = moves;
            var line = new SolidColorBrush(RimRest);
            rim.BorderBrush = line;
            f.WashFade = new Track(wash, UIElement.OpacityProperty);
            f.BandFade = new Track(band, UIElement.OpacityProperty);
            var halo = part("halo");
            f.HaloFade = halo == null ? null : new Track(halo, UIElement.OpacityProperty);
            f.RimColor = new Track(line, SolidColorBrush.ColorProperty);
            f.GrowX = new Track(size, ScaleTransform.ScaleXProperty);
            f.GrowY = new Track(size, ScaleTransform.ScaleYProperty);
            f.NudgeX = new Track(shift, TranslateTransform.XProperty);
            f.LiftY = new Track(shift, TranslateTransform.YProperty);
            var back = part("b");
            f.Glow = null;
            if (f.GlowEffect != null && back != null)
            {
                // The glow sits on the background, so the label keeps its sharp ClearType text.
                if (f.GlowEffect.IsFrozen) f.GlowEffect = f.GlowEffect.Clone();
                back.Effect = f.GlowEffect;
                f.Glow = new Track(f.GlowEffect, DropShadowEffect.OpacityProperty);
            }
            Paint(f, f.WhiteButton);
            return true;
        }

        // Light brushes for dark surfaces; a faint dark tint and a pure white band for white ones.
        void Paint(Fx f, bool white)
        {
            if (f.Tone != null) { f.Tone.Stop(); f.Drift.Stop(); }
            f.White = white;
            f.Bursting = f.Flickering = f.Drifting = false;
            moving.Remove(f);
            Brush wash = ((Brush)f.Host.FindResource(white ? "WashOnWhite" : "Wash")).Clone();
            Brush band = ((Brush)f.Host.FindResource(white ? "BandOnWhite" : "Band")).Clone();
            wash.Opacity = Tint(Still, white);
            f.Wash.Background = wash;
            f.Band.Background = band;
            f.Tone = new Track(wash, Brush.OpacityProperty);
            f.Drift = new Track(((TransformGroup)band.RelativeTransform).Children.OfType<TranslateTransform>().First(), TranslateTransform.XProperty);
        }

        // Brings every part to how it should look now. With move, it glides there; otherwise it jumps.
        void Sync(Fx f, bool move)
        {
            if (f.Wash == null) return;
            bool calm = !Animations();
            move = move && !calm && !f.Quiet;
            Control host = f.Host;
            bool seen = host.IsVisible && host.IsLoaded, on = seen && host.IsEnabled, over = on && host.IsMouseOver, held = on && f.Pressed;
            bool picked = seen && (f.Kind == Kind.Row ? ((ListBoxItem)host).IsSelected : f.Kind == Kind.Chip && ((ToggleButton)host).IsChecked == true);
            bool white = f.Kind == Kind.Chip ? picked : f.WhiteButton;
            if (white != f.White) Paint(f, white);
            double level = !on ? 0 : f.Kind == Kind.Row ? (picked ? 1 : over ? .65 : 0)
                : f.Kind == Kind.Chip ? (picked ? .8 : over ? .65 : 0) : (over || held ? 1 : 0);
            f.Level = level;
            if (level > 0) lit.Add(f); else lit.Remove(f);
            if (!f.Bursting) Fade(f.WashFade, level, move);
            Fade(f.BandFade, calm ? 0 : level, move);
            Ambient(f);
            if (calm && !f.Bursting) f.Tone.Set(Tint(Still, f.White));
            Color rim = white && (picked || over || held) ? Colors.White
                : picked || held ? RimLock
                : on && f.Kind != Kind.Row && host.IsKeyboardFocused ? RimFocus
                : over ? RimHover : RimRest;
            Go(f.RimColor, rim, 140, move);
            Go(f.HaloFade, picked && (f.Kind == Kind.Row || on) ? 1 : 0, 180, move);
            Go(f.NudgeX, f.Kind == Kind.Row && picked ? 3 : 0, 180, move);
            Go(f.LiftY, f.Kind == Kind.Button && over ? -1 : 0, 180, move);
            Go(f.Glow, over || held ? GlowOn : 0, 180, move);
        }

        // Jumps straight to how it should look, with nothing left playing.
        void Snap(Fx f)
        {
            if (!Bound(f)) return;
            if (f.Bursting) { f.Bursting = false; f.Tone.Set(Tint(Still, f.White)); }
            f.Pressed = false;
            f.GrowX.Set(1.0);
            f.GrowY.Set(1.0);
            Sync(f, false);
        }

        // The repeating shimmer runs only on lit elements that can be seen, while the window is in front.
        void Ambient(Fx f)
        {
            bool want = active && f.Level > 0 && f.Host.IsVisible && Animations();
            if (want != f.Drifting)
            {
                f.Drifting = want;
                if (want)
                {
                    double x = (double)f.Drift.Now;
                    x -= Math.Ceiling(x);
                    f.Drift.Set(x, new DoubleAnimation(x, x - 1, TimeSpan.FromSeconds(3.2)) { RepeatBehavior = RepeatBehavior.Forever });
                }
                else f.Drift.Hold();
            }
            bool flicker = want && !f.Bursting;
            if (flicker != f.Flickering)
            {
                f.Flickering = flicker;
                if (flicker) f.Tone.Set(f.Tone.Now, f.White ? RestDark : RestLight);
                else if (!f.Bursting) f.Tone.Hold();
            }
            if (f.Drifting || f.Flickering) moving.Add(f); else moving.Remove(f);
        }

        // A row picked or a chip ticked. A person's own click or key also flashes and pops it.
        void Picked(Fx f, bool on)
        {
            Sync(f, true);
            if (f.Quiet || !(f.Host.IsMouseOver || f.Host.IsKeyboardFocused)) return;
            if (on) Flash(f);
            if (on || f.Kind == Kind.Chip) Pop(f);
        }

        // A quick bright flicker that settles into the gentle shimmer.
        void Flash(Fx f)
        {
            if (f.Wash == null || !Animations() || !f.Host.IsVisible) return;
            f.Bursting = true;
            f.Flickering = false;
            if (!f.Drifting) moving.Remove(f);
            f.WashFade.Set(1.0);
            f.Tone.Set(Tint(Burst[Burst.Length - 1], f.White), f.White ? BurstDark : BurstLight, () => { f.Bursting = false; Sync(f, true); });
        }

        static double PressedSize(Kind k) { return k == Kind.Row ? .98 : k == Kind.Chip ? .94 : .97; }

        void Press(Fx f)
        {
            if (f.Wash == null) return;
            f.Pressed = true;
            if (Animations()) { Go(f.GrowX, PressedSize(f.Kind), 90, true); Go(f.GrowY, PressedSize(f.Kind), 90, true); }
            Sync(f, true);
        }

        void Release(Fx f)
        {
            if (!f.Pressed || f.Wash == null) return;
            f.Pressed = false;
            bool move = Animations();
            Go(f.GrowX, 1, 180, move);
            Go(f.GrowY, 1, 180, move);
            Sync(f, true);
        }

        // Pressed in, just past full size, then exactly 100%. A picked row also slides its 3 px.
        void Pop(Fx f)
        {
            if (f.Wash == null || !Animations() || !f.Host.IsVisible) return;
            double peak = f.Kind == Kind.Row ? 1.018 : f.Kind == Kind.Chip ? 1.04 : f.WhiteButton ? 1.02 : 1.03;
            double ms = f.Kind == Kind.Row ? 260 : f.Kind == Kind.Chip ? 220 : 240;
            var grow = Keys(ms, PressedSize(f.Kind), peak, 1, f.Kind == Kind.Chip ? .5 : .55);
            f.GrowX.Set(1.0, grow);
            f.GrowY.Set(1.0, grow);
            if (f.Kind == Kind.Row && ((ListBoxItem)f.Host).IsSelected) f.NudgeX.Set(3.0, Keys(ms, 1, 3, 3, .55));
        }

        Track TrackOf(DependencyObject target, DependencyProperty property)
        {
            var key = Tuple.Create(target, property);
            Track t;
            if (!tracks.TryGetValue(key, out t)) tracks[key] = t = new Track(target, property);
            return t;
        }

        // On white the light is a faint dark tint that thins out as the light grows, so a flash still reads as lighter.
        static double Tint(double light, bool white) { return white ? Math.Max(0, Math.Min(1, (0.16 - light * 0.32) / 0.085)) : light; }

        static AnimationTimeline Flicker(double[] at, double[] light, bool white, bool loop)
        {
            var a = new DoubleAnimationUsingKeyFrames();
            var sine = new SineEase { EasingMode = EasingMode.EaseInOut };
            for (int i = 0; i < at.Length; i++)
            {
                KeyTime k = KeyTime.FromTimeSpan(TimeSpan.FromSeconds(at[i]));
                double v = Tint(light[i], white);
                a.KeyFrames.Add(loop ? (DoubleKeyFrame)new EasingDoubleKeyFrame(v, k, sine) : new SplineDoubleKeyFrame(v, k, Ease));
            }
            if (loop) a.RepeatBehavior = RepeatBehavior.Forever;
            a.Freeze();
            return a;
        }

        static AnimationTimeline Keys(double ms, double from, double peak, double end, double peakAt)
        {
            var a = new DoubleAnimationUsingKeyFrames();
            a.KeyFrames.Add(new DiscreteDoubleKeyFrame(from, Ms(0)));
            a.KeyFrames.Add(new SplineDoubleKeyFrame(peak, Ms(ms * peakAt), Out));
            a.KeyFrames.Add(new SplineDoubleKeyFrame(end, Ms(ms), Out));
            a.Freeze();
            return a;
        }

        static AnimationTimeline Glide(double from, double to, double ms)
        {
            var a = new DoubleAnimationUsingKeyFrames();
            a.KeyFrames.Add(new DiscreteDoubleKeyFrame(from, Ms(0)));
            a.KeyFrames.Add(new SplineDoubleKeyFrame(to, Ms(ms), Out));
            a.Freeze();
            return a;
        }

        static void Go(Track t, double to, double ms, bool move)
        {
            if (t == null) return;
            if (t.Goal is double && (double)t.Goal == to && (move || !t.Moving)) return;
            if (move) t.Set(to, Glide((double)t.Now, to, ms)); else t.Set(to);
        }

        static void Go(Track t, Color to, double ms, bool move)
        {
            if (t.Goal is Color && (Color)t.Goal == to && (move || !t.Moving)) return;
            if (!move) { t.Set(to); return; }
            var a = new ColorAnimationUsingKeyFrames();
            a.KeyFrames.Add(new DiscreteColorKeyFrame((Color)t.Now, Ms(0)));
            a.KeyFrames.Add(new SplineColorKeyFrame(to, Ms(ms), Out));
            t.Set(to, a);
        }

        // Light layers fade in a little faster than they fade out.
        static void Fade(Track t, double to, bool move) { Go(t, to, t.Goal is double && to > (double)t.Goal ? 180 : 220, move); }

        static KeyTime Ms(double ms) { return KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(ms)); }

        static KeySpline Spline(double x1, double y1, double x2, double y2)
        {
            var k = new KeySpline(x1, y1, x2, y2);
            k.Freeze();
            return k;
        }

        // One animated value: where it rests, plus at most one move playing on it. A finished move lets go,
        // so the resting value shows exactly and nothing keeps ticking.
        sealed class Track
        {
            readonly DependencyObject target;
            readonly DependencyProperty property;
            AnimationClock clock;

            public Track(DependencyObject target, DependencyProperty property)
            {
                this.target = target;
                this.property = property;
                Goal = target.GetValue(property);
            }

            public object Goal { get; private set; }
            public object Now { get { return target.GetValue(property); } }
            public bool Moving { get { return clock != null; } }

            // Rests at goal; a move, if given, plays on the way there, and landed runs once it finishes.
            public void Set(object goal, AnimationTimeline move = null, Action landed = null)
            {
                Stop();
                Goal = goal;
                target.SetValue(property, goal);
                if (move == null) return;
                AnimationClock c = move.CreateClock();
                clock = c;
                c.Completed += (s, e) => { if (clock != c) return; Stop(); if (landed != null) landed(); };
                ((IAnimatable)target).ApplyAnimationClock(property, c);
            }

            // Keeps whatever shows right now and lets go of the move.
            public void Hold()
            {
                object now = Now;
                Stop();
                Goal = now;
                target.SetValue(property, now);
            }

            public void Stop()
            {
                if (clock == null) return;
                AnimationClock c = clock;
                clock = null;
                c.Controller.Stop();
                ((IAnimatable)target).ApplyAnimationClock(property, null);
            }
        }
    }
}

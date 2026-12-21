// The dotted ball behind the window, the dark title bar, and the light and movement on rows, buttons and chips.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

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

        // Flatten the same premultiplied dots onto #090909, including on a worker thread.
        public static void SavePreview(string path)
        {
            const int size = 512;
            var pixels = new byte[size * size * 4];
            DottedBall(size).CopyPixels(pixels, size * 4, 0);
            for (int i = 0; i < pixels.Length; i += 4)
            {
                byte gray = (byte)(pixels[i] + 9 * (255 - pixels[i + 3]) / 255);
                pixels[i] = pixels[i + 1] = pixels[i + 2] = gray;
                pixels[i + 3] = 255;
            }
            var image = BitmapSource.Create(size, size, 96, 96, PixelFormats.Pbgra32, null, pixels, size * 4);
            var png = new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(image));
            using (var stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write)) png.Save(stream);
        }

        // Draws a ball out of small dots: more dots where the light falls, fewer in the shade.
        public static BitmapSource DottedBall(int size)
        {
            var pixels = new byte[size * size * 4];
            var random = new Random(7);
            double r = size * 0.46, c = size / 2.0;
            for (int y = 0; y < size; y += 3)
                for (int x = 0; x < size; x += 3)
                {
                    double nx = (x - c) / r, ny = (y - c) / r, d = nx * nx + ny * ny;
                    double light;
                    if (d < 1)
                    {
                        double nz = Math.Sqrt(1 - d);
                        light = 0.04 + 0.75 * Math.Pow(Math.Max(0, -0.62 * nx + 0.5 * ny + 0.6 * nz), 1.8);
                    }
                    else light = 0.05 * Math.Max(0, 1.16 - d);      // a little dust around the edge
                    if (random.NextDouble() > light) continue;
                    byte a = (byte)(45 + random.Next(95));
                    for (int k = 0; k < 4; k++)
                    {
                        int px = x + (k & 1), py = y + (k >> 1);
                        if (px >= size || py >= size) continue;
                        int i = (py * size + px) * 4;
                        pixels[i] = pixels[i + 1] = pixels[i + 2] = pixels[i + 3] = a;
                    }
                }
            var b = BitmapSource.Create(size, size, 96, 96, PixelFormats.Pbgra32, null, pixels, size * 4);
            b.Freeze();
            return b;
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

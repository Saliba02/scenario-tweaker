# Checks the editing code against every scenario on this PC.
# Only reads the KovaaK's folders; test copies go to a temporary folder.
param([switch]$DeleteOnly, [switch]$UploadOnly, [switch]$UploadFixture)
$ErrorActionPreference = 'Stop'
$core = [IO.File]::ReadAllText("$PSScriptRoot\Core.cs")

$fails = 0
function Assert-That($ok, $what) { if (-not $ok) { $script:fails++; Write-Output "FAIL: $what" } }

# Shared with the window test. Only Steam and the online list are simulated.
if ($UploadOnly -or $UploadFixture) {
    Add-Type -AssemblyName PresentationCore, WindowsBase
    $app = [Reflection.Assembly]::LoadFrom("$PSScriptRoot\Scenario Tweaker.exe")
    function Add-TestCode([string]$code) {
        $compiler = New-Object Microsoft.CSharp.CSharpCodeProvider
        $parameters = New-Object CodeDom.Compiler.CompilerParameters
        $parameters.GenerateInMemory = $true
        $parameters.ReferencedAssemblies.AddRange([string[]]@($app.Location, 'System.dll', 'System.Core.dll', 'System.Xaml.dll', 'System.Drawing.dll',
            [Windows.Media.Imaging.PngBitmapDecoder].Assembly.Location, [Windows.Point].Assembly.Location))
        $compiled = $compiler.CompileAssemblyFromSource($parameters, $code)
        if ($compiled.Errors.HasErrors) { throw (($compiled.Errors | ForEach-Object { "Line $($_.Line): $($_.ErrorText)" }) -join [Environment]::NewLine) }
    }
    $workshopFixture = @'
using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Drawing = System.Drawing;
using ScenarioTweaker;

public static class Background
{
    public static Task<UploadResult> Upload(WorkshopUpload upload, Library lib, ScenarioInfo copy, ConcurrentQueue<string> messages)
    {
        return Task.Run(() => upload.Upload(lib, copy, WorkshopVisibility.Private, messages.Enqueue));
    }
}

public class TestWorkshop : IWorkshop
{
    public const ulong Item = 42;
    public const ulong ExistingItem = 4000000042;
    string requestedTitle;
    public string Mode, Title, Description, Metadata, Tag, Content, Preview, Link;
    public int Creates, Starts, Submits, Reads, Inits, Shutdowns, Requests, UploadPolls, Opened;
    public int PublishedPages, SearchPages;
    public WorkshopVisibility Visibility;
    public byte[] Staged;
    public bool ValidPackage;
    public volatile bool Pause;
    public Action OnSearch;
    public List<string> Messages = new List<string>();

    public WorkshopUpload Uploader() { return new WorkshopUpload(this, Online, Mode == "timeout" ? 0 : 240); }

    public void Open(string url) { Link = url; Opened++; }
    public Action<string> Opener() { return Open; }

    public void Init(string game)
    {
        if (Mode == "init") throw new OnlineException("Offline");
        Inits++;
    }
    public bool ExitOnShutdown;
    public void Shutdown()
    {
        Shutdowns++;
        if (ExitOnShutdown) Environment.Exit(1);
    }

    public TitlePage Online(string title, int page)
    {
        requestedTitle = title;
        return Page("online", title, page);
    }

    public TitlePage Published(int page)
    {
        PublishedPages++;
        return Page("published", requestedTitle, page);
    }

    public TitlePage Search(string title, int page)
    {
        SearchPages++;
        if (OnSearch != null) OnSearch();
        return Page("steam", title, page);
    }

    TitlePage Page(string source, string title, int page)
    {
        Requests++;
        if (Mode == source + "-fail") throw new IOException();
        if (source == "steam" && Mode != null && Mode.StartsWith("fuzzy"))
        {
            if (page == 1 && Mode == "fuzzy-error") throw new OnlineException("Steam couldn't confirm the Workshop results.");
            if (page == 1 && Mode == "fuzzy-timeout") throw new TimeoutException();
            var matches = new TitlePage { Total = 7862 };
            for (int i = 0; i < 50; i++)
            {
                ulong id = i == 0 ? 1UL : (ulong)(page * 50 + i + 1);
                bool exact = Mode == "fuzzy-exact" && page == 1 && i == 49;
                matches.Titles.Add(id, exact ? title.ToUpperInvariant() : title + " " + id);
            }
            return matches;
        }
        if (source == "published" && (Mode == "private" || Mode == "owned-overlap"))
        {
            var items = new TitlePage { Total = 152 };
            for (int i = 0; i < (page == 3 ? 2 : 50); i++)
            {
                ulong id = i == 0 ? 1UL : (ulong)(page * 50 + i + 1);
                if (Mode == "private" && page == 3 && i == 1) items.Titles.Add(ExistingItem, title.ToUpperInvariant());
                else items.Titles.Add(id, "Practice " + id);
            }
            return items;
        }
        var result = new TitlePage { Total = 1 };
        if (Mode == source + "-late") result.Total = 5;
        if (Mode == "broad" || Mode == "incomplete" || Mode == "repeated") result.Total = 5000;
        if (Mode == "incomplete" && page > 0) return result;
        bool duplicate = Mode == source || (Mode == source + "-late" && page == 4);
        result.Titles.Add(Mode == "repeated" ? 1UL : (ulong)page + 1, duplicate ? title.ToUpperInvariant() : title + " II");
        return result;
    }

    public ulong CreateItem() { Creates++; return 11; }
    public bool StartItemUpdate(ulong id) { Starts++; return id == Item && Mode != "start"; }
    public bool SetTitle(string title) { Title = title; return Mode != "title"; }
    public bool SetDescription(string text) { Description = text; return Mode != "description"; }
    public bool SetMetadata(string metadata) { Metadata = metadata; return Mode != "metadata"; }
    public bool SetVisibility(WorkshopVisibility value) { Visibility = value; return Mode != "visibility"; }
    public bool SetTag(string tag) { Tag = tag; return Mode != "tag"; }
    public bool SetContent(string folder) { Content = folder; return Mode != "content"; }
    public bool SetPreview(string file)
    {
        Preview = file;
        if (Mode == "exception") throw new IOException(file);
        return Mode != "preview";
    }

    static bool ValidCover(string path, bool? hasChanges, bool twoLines = false)
    {
        using (var stream = File.OpenRead(path))
        {
            var image = new PngBitmapDecoder(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad).Frames.Single();
            if (image.PixelWidth != 512 || image.PixelHeight != 512) return false;
            var pixels = new byte[512 * 512 * 4];
            new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0).CopyPixels(pixels, 512 * 4, 0);
            int art = 0, title = 0, changes = 0, upper = 0, lower = 0;
            for (int i = 0; i < pixels.Length; i += 4)
            {
                int x = (i / 4) % 512, y = i / (512 * 4);
                int blue = pixels[i], green = pixels[i+1], red = pixels[i+2];
                if (red != green || blue < red || blue - red > 6 || pixels[i+3] != 255) return false;
                if (i == 0 && (red != 9 || blue != 11)) return false;
                if ((x >= 16 && x < 496 && (y == 16 || y == 380 || y == 496)) ||
                    (y >= 16 && y < 496 && (x == 16 || x == 496)))
                    if (red != 52 || blue != 58) return false;
                if (red > 80 && y >= 380 && (x < 24 || x >= 488 || y < 386 || y >= 490)) return false;
                if (red <= 80 || x < 24 || x >= 488) continue;
                if (y >= 24 && y < 372) art++;
                if (y >= 386 && y < 441) title++;
                if (y >= 441 && y < 490) changes++;
                if (y >= 441 && y < 455) upper++;
                if (y >= 475 && y < 490) lower++;
            }
            if (twoLines && (upper < 20 || lower < 20)) return false;
            return art > 1000 && title > 30 && (!hasChanges.HasValue || (hasChanges.Value ? changes > 50 : changes == 0));
        }
    }

    // Compare the rendered title with the original typeface on disk, independent of the embedded copy.
    static void CheckCoverFace(byte[] cover, string title, bool emoji = false)
    {
        string folder = Path.GetDirectoryName(typeof(Library).Assembly.Location);
        using (var fonts = new Drawing.Text.PrivateFontCollection())
        using (var stream = new MemoryStream(cover))
        using (var actual = new Drawing.Bitmap(stream))
        using (var expected = new Drawing.Bitmap(512, 512))
        using (var g = Drawing.Graphics.FromImage(expected))
        using (var format = new Drawing.StringFormat(Drawing.StringFormat.GenericTypographic))
        {
            if (!emoji) fonts.AddFontFile(Path.Combine(folder, "Fonts", "GrenzeGotisch-SemiBold.ttf"));
            using (var family = emoji ? new Drawing.FontFamily("Segoe UI Emoji") : fonts.Families.Single())
            using (var font = new Drawing.Font(family, 42, Drawing.FontStyle.Regular, Drawing.GraphicsUnit.Pixel))
            {
                Check(family.Name.StartsWith(emoji ? "Segoe UI Emoji" : "Grenze Gotisch"), "reference font");
                g.Clear(Drawing.Color.FromArgb(9, 9, 11));
                g.PixelOffsetMode = Drawing.Drawing2D.PixelOffsetMode.HighQuality;
                g.TextRenderingHint = Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                format.FormatFlags |= Drawing.StringFormatFlags.NoWrap;
                g.TranslateTransform(36, 430);
                float ascent = 42f * family.GetCellAscent(font.Style) / family.GetEmHeight(font.Style);
                g.DrawString(title, font, Drawing.Brushes.White, 0, -ascent, format);
            }
            for (int y = 386; y < 441; y++)
                for (int x = 24; x < 488; x++)
                    Check(actual.GetPixel(x, y) == expected.GetPixel(x, y), emoji ? "target emoji pixels" : "Grenze Gotisch SemiBold title pixels");
        }
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern int GetGuiResources(IntPtr process, int flags);

    static readonly Type look = typeof(Library).Assembly.GetType("ScenarioTweaker.Look");
    static readonly Action<string, string, string> saveCopyCover = (Action<string, string, string>)Delegate.CreateDelegate(
        typeof(Action<string, string, string>), look.GetMethod("SavePreview", new[] { typeof(string), typeof(string), typeof(string) }));

    static void CheckTitle(string name, string title, string changes, string description = null)
    {
        var args = description == null ? new object[] { name, null } : new object[] { name, description, null };
        var split = look.GetMethods(System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static)
            .Single(m => m.Name == "CoverTitle" && m.GetParameters().Length == args.Length);
        string actual = (string)split.Invoke(null, args);
        Check(actual == title && (string)args.Last() == changes, "cover text " + name + " -> " + actual + " / " + args.Last());
    }

    static Scenario CheckSavedCover(Library lib, ScenarioInfo copy, string title, string changes, string shot = null)
    {
        var saved = Scenario.Load(copy.Path);
        CheckTitle(saved.Name, title, changes, saved.Description);
        var steam = new TestWorkshop { ExpectChanges = changes.Length > 0 };
        var result = Task.Run(() => steam.Run(lib, copy)).GetAwaiter().GetResult();
        Check(result.Problem == null && steam.ValidPackage, "saved cover " + saved.Name + " " + result.Problem);
        string path = copy.Path + ".png";
        saveCopyCover(path, saved.Name, saved.Description);
        Check(File.ReadAllBytes(path).SequenceEqual(steam.Cover), "staged PNG uses saved description " + saved.Name);
        if (shot != null) File.WriteAllBytes(Path.Combine(Path.GetTempPath(), shot), steam.Cover);
        return saved;
    }

    // Load real maps when installed. Keep the saved-copy tests runnable with an empty library too.
    static Scenario CoverSource(List<ScenarioInfo> maps, string title, params string[] bots)
    {
        var map = maps.FirstOrDefault(m => m.Name == title);
        if (map != null) return Scenario.Load(map.Path);
        string text = "Name=" + title + "\nAuthorsTag=Player\n" + string.Concat(bots.Select(b =>
            "[Bot Profile]\nName=" + b + "\nCharacterProfile=" + b + "\n[Character Profile]\nName=" + b +
            "\nMainBBRadius=20\nMaxSpeed=100\nMaxHealth=50\n"));
        return new Scenario(Encoding.UTF8.GetBytes(text));
    }

    static Scenario CheckCopyTitles(Library lib)
    {
        var installed = Library.Find();
        var maps = installed == null ? new List<ScenarioInfo>() : installed.List();
        var none = new Change();
        var size = new Change { Size = 1.15 };
        foreach (var map in maps)
        {
            var source = Scenario.Load(map.Path);
            string title = source.SuggestName(none); // Clean the original without adding a suffix.
            string name = source.SuggestName(size);
            CheckTitle(name, title, "115% SIZE");
            var saved = new Scenario(source.Build(name, size, source.Targets.Where(t => t.Selected)));
            CheckTitle(saved.Name, title, "115% SIZE", saved.Description);
        }
        Console.WriteLine("ok: {0}/{0} installed titles preserved with 115% SIZE, with and without saved descriptions", maps.Count);

        var reflex = CoverSource(maps, "Reflex Flick - Hard", "Target");
        var hp = new Change { Health = 1.3 };
        CheckSavedCover(lib, lib.SaveCopy(reflex, reflex.SuggestName(hp), hp, reflex.Targets), reflex.Name, "130% HP", "42-reflex-cover.png");

        var hyper = CoverSource(maps, "HyperX Minicomp - Track N Switch", "HyperX - Centering", "HyperX - ControlishSphere");
        var grow = new Change { Size = 1.5 };
        var faster = new Change { Speed = 1.2 };
        var single = new[] { new TargetEdit { Target = hyper.Targets.Single(t => t.BotName == "HyperX - ControlishSphere"), Change = grow } };
        var dashed = CheckSavedCover(lib, lib.SaveCopy(hyper, hyper.SuggestName(none, single), none, single),
            hyper.Name, "HyperX - ControlishSphere 50% Bigger", "43-hyperx-cover.png");
        CheckTitle(dashed.Name, hyper.Name, "HyperX - ControlishSphere 50% Bigger", dashed.Description.Replace("Bots: ", ""));
        var manual = CheckSavedCover(lib, lib.SaveCopy(hyper, "My Aim Drill", none, single), "My Aim Drill", "");
        var next = new[] { new TargetEdit { Target = manual.Targets[0], Change = faster } };
        CheckSavedCover(lib, lib.SaveCopy(manual, manual.SuggestName(none, next), none, next), manual.Name,
            "HyperX - Centering 20% Faster");
        CheckSavedCover(lib, lib.SaveCopy(dashed, dashed.SuggestName(hp), hp, dashed.Targets), dashed.Name, "130% HP");

        var vgs = CoverSource(maps, "Aimerz+ VGS Easy S1", "VGS Close Long", "VGS Far Fast");
        var pair = new[] { new TargetEdit { Target = vgs.Targets[0], Change = grow }, new TargetEdit { Target = vgs.Targets[1], Change = faster } };
        CheckSavedCover(lib, lib.SaveCopy(vgs, vgs.SuggestName(none, pair), none, pair), vgs.Name,
            "VGS Close Long 50% Bigger, VGS Far Fast 20% Faster", "44-aimerz-cover.png");
        // A batch puts HP once in the title but repeats it for every bot in the saved description.
        string batchName = vgs.SuggestName(none, pair.Take(1)) + " 150% HP";
        var batch = vgs.Targets.Select((t, i) => new TargetEdit { Target = t,
            Change = new Change { Health = 1.5, Size = i == 0 ? 1.5 : 1 } }).ToArray();
        CheckSavedCover(lib, lib.SaveCopy(vgs, batchName, none, batch), vgs.Name, "VGS Close Long 50% Bigger 150% HP");
        var plaza = CoverSource(maps, "Ground Plaza Sparky v3 Easy", "First", "Second", "Third", "Fourth", "Fifth", "Sixth");
        var six = plaza.Targets.Select((t, i) => new TargetEdit { Target = t, Change = i == 0 ? grow : faster }).ToArray();
        CheckSavedCover(lib, lib.SaveCopy(plaza, plaza.SuggestName(none, six), none, six), plaza.Name, "CUSTOM (6 BOTS)");
        Console.WriteLine("ok: saved Reflex, HyperX, manual title, chained bot and uniform edits, Aimerz, HP batch and six-bot Plaza match staged 512x512 PNGs");
        return dashed;
    }

    static void CheckCovers(Library lib)
    {
        var cases = new[] {
            new[] { "PRVL Boingsphere Hard 15% Bigger", "PRVL Boingsphere Hard", "115% SIZE" },
            new[] { "Smoothsphere 10% Slower 200% HP", "Smoothsphere", "90% SPEED  \u00b7  200% HP" },
            new[] { "Custom warmup", "Custom warmup", "" },
            new[] { "Reflex Flick - Hard 130% HP", "Reflex Flick - Hard", "130% HP" },
            new[] { "WALLHACK - MonarchTS 20% Faster", "WALLHACK - MonarchTS", "120% SPEED" },
            new[] { "PGTI Voltaic Slower - 80% 10% Bigger", "PGTI Voltaic Slower - 80%", "110% SIZE" },
            new[] { "Ground Plaza Sparky v3 Easy Custom (6 bots)", "Ground Plaza Sparky v3 Easy", "CUSTOM (6 BOTS)" },
            new[] { "Grid Custom (1 bot) VBR Never Miss", "Grid", "CUSTOM (1 BOT)  \u00b7  VBR  \u00b7  NEVER MISS" },
            new[] { "Mix 15% Smaller 7.5% Faster 50% Regen", "Mix", "85% SIZE  \u00b7  107.5% SPEED  \u00b7  50% REGEN" },
            new[] { "VT 1w3ts Intermediate S5 Never Miss", "VT 1w3ts Intermediate S5", "NEVER MISS" },
            new[] { "Mix 15% Smaller Never Miss 150% HP 10% Regen", "Mix", "85% SIZE  \u00b7  NEVER MISS  \u00b7  150% HP  \u00b7  10% REGEN" },
            new[] { "Never Miss", "Never Miss", "" },
            new[] { "Pressure", "Pressure", "" },
            new[] { "Mix VBR Pressure Adaptive Shrink Pokeball Bardpill Never Miss", "Mix",
                "VBR  \u00b7  PRESSURE  \u00b7  ADAPTIVE  \u00b7  SHRINK  \u00b7  POKEBALL  \u00b7  BARDPILL  \u00b7  NEVER MISS" },
            new[] { "Grid 20% Faster VBR Pressure Shrink Never Miss 200% HP", "Grid",
                "120% SPEED  \u00b7  VBR  \u00b7  PRESSURE  \u00b7  SHRINK  \u00b7  NEVER MISS  \u00b7  200% HP" },
            new[] { "10% Faster warmup", "10% Faster warmup", "" }
        };
        var dashed = CheckCopyTitles(new Library(Path.Combine(lib.GameFolder, "covers")));
        const string bots = "Close Long 50% Bigger, Far Fast 20% Faster";
        CheckTitle("VGS - " + bots, "VGS", bots, "Practice | Bots: " + bots + " (Edited copy of \"VGS\" by Player, made with Scenario Tweaker)");
        CheckTitle("A - B - C 50% Bigger", "A - B", "C 50% Bigger",
            "Bots: Old 20% Faster (Edited copy of \"A\", made with Scenario Tweaker) | Bots: C 50% Bigger (Edited copy of \"a: - B\", made with Scenario Tweaker)");
        CheckTitle("Reflex Flick - Hard 130% HP", "Reflex Flick - Hard", "130% HP",
            "Bots: Fast 50% Bigger (Edited copy of \"Old\", made with Scenario Tweaker) (Edited copy of \"Reflex Flick\", made with Scenario Tweaker)");
        CheckTitle("Reflex Flick - Hard 130% HP", "Reflex Flick - Hard", "130% HP",
            "Hard (Edited copy of \"Reflex Flick\", made with Scenario Tweaker)");
        CheckTitle("Drill - First 50% Bigger", "Drill - First", "150% SIZE", "Bots: First 50% Bigger");
        foreach (var sample in cases)
        {
            CheckTitle(sample[0], sample[1], sample[2]);
            CheckTitle(sample[0], sample[1], sample[2], "(Edited copy of \"" + sample[1] + "\", made with Scenario Tweaker)");
            var copy = Fixture(lib, sample[0], "AuthorsTag=Player");
            var steam = new TestWorkshop { ExpectChanges = sample[2].Length > 0 };
            var result = Task.Run(() => {
                var thread = System.Threading.Thread.CurrentThread;
                Check(thread.IsBackground && thread.GetApartmentState() == System.Threading.ApartmentState.MTA, "MTA worker");
                return steam.Run(lib, copy);
            }).GetAwaiter().GetResult();
            Check(result.Problem == null && steam.ValidPackage && steam.Cover != null, "MTA cover " + sample[0] + " " + result.Problem);
            if (sample == cases[0])
            {
                CheckCoverFace(steam.Cover, sample[1]);
                File.WriteAllBytes(Path.Combine(Path.GetTempPath(), "24-workshop-cover.png"), steam.Cover);
                File.WriteAllBytes(Path.Combine(Path.GetTempPath(), "29-gothic-workshop-cover.png"), steam.Cover);
            }
        }
        Console.WriteLine("ok: {0} MTA covers with exact titles, change labels including NEVER MISS, opaque 512x512 zinc pixels, frame, divider, dagger and text", cases.Length);

        // Local filenames are ASCII only. Exercise Unicode and punctuation directly at the cover boundary.
        var save = (Action<string, string>)Delegate.CreateDelegate(typeof(Action<string, string>),
            look.GetMethod("SavePreview", new[] { typeof(string), typeof(string) }));
        var names = new[] { "Track \u4e16\u754c", "Aim \U0001f3af", new string('W', 100), "A/B: ?! <test>", "T\u00e9st \u2014 10% Faster",
            "Static Never Miss", "Grid VBR Pressure Shrink Pokeball Never Miss", "Aim Adaptive Never Miss", "Dots Bardpill", "\U0001f3af" };
        Action<int> draw = i => {
            Check(System.Threading.Thread.CurrentThread.GetApartmentState() == System.Threading.ApartmentState.MTA, "MTA preview");
            string path = Path.Combine(lib.ScenarioFolder, "cover-" + i + ".png");
            string name = names[i % names.Length];
            save(path, name);
            Check(ValidCover(path, name.EndsWith("10% Faster") || name.EndsWith(" Never Miss") || name.EndsWith(" Bardpill")), "odd cover " + i);
            if (i == names.Length - 1) CheckCoverFace(File.ReadAllBytes(path), name, true);
        };
        Task.Run(() => {
            Parallel.For(0, names.Length, draw);
            using (var process = System.Diagnostics.Process.GetCurrentProcess())
            {
                int before = GetGuiResources(process.Handle, 0);
                Parallel.For(names.Length, names.Length + 30, draw);
                var labels = new[] { "A 50% Bigger, B 20% Faster, C 200% HP, D 30% Regen", "Long - " + new string('W', 72) + " 50% Bigger" };
                Parallel.For(0, 9, i => {
                    string path = Path.Combine(lib.ScenarioFolder, "bots-" + i + ".png");
                    if (i % 3 == 0) saveCopyCover(path, dashed.Name, dashed.Description);
                    else
                    {
                        string label = labels[i % 3 - 1];
                        saveCopyCover(path, "Drill - " + label, "Bots: " + label + " (Edited copy of \"Drill\", made with Scenario Tweaker)");
                    }
                    Check(ValidCover(path, true, i % 3 != 0), "per-bot text inside frame " + i);
                });
                int after = GetGuiResources(process.Handle, 0);
                Check(after == before, "GDI handles " + before + " -> " + after);
                Check((Drawing.StringFormat.GenericTypographic.FormatFlags & (Drawing.StringFormatFlags.NoWrap | Drawing.StringFormatFlags.MeasureTrailingSpaces)) == 0,
                    "covers leave the shared text format alone");
                Console.WriteLine("ok: Grenze Gotisch SemiBold matches the TTF, Unicode and long names, 30 direct + 9 per-bot concurrent renders, GDI handles {0} -> {1}", before, after);
            }
        }).GetAwaiter().GetResult();
    }

    public bool? ExpectChanges;
    public byte[] Cover;

    public ulong SubmitItemUpdate()
    {
        Submits++;
        var root = Path.GetDirectoryName(Content);
        var path = Directory.GetFileSystemEntries(Content).Single();
        Staged = File.ReadAllBytes(path);
        ValidPackage = root.StartsWith(Path.GetTempPath(), StringComparison.OrdinalIgnoreCase) &&
            Directory.GetFileSystemEntries(root).Length == 2 && Path.GetFileName(Content) == "content" &&
            Path.GetFileName(path) == Title + ".sce" && Preview == Path.Combine(root, "preview.png") &&
            ValidCover(Preview, ExpectChanges);
        if (ExpectChanges.HasValue) Cover = File.ReadAllBytes(Preview);
        return 12;
    }

    public void Progress(out ulong done, out ulong total) { done = UploadPolls == 0 || Pause ? 1UL : 4UL; total = 4; }

    // Same callback bytes as SDK 1.47, including the two different offsets for the agreement flag.
    public byte[] Poll(ulong call, int callback, int size)
    {
        bool create = call == 11;
        if (create ? callback != 3403 || size != 24 : call != 12 || callback != 3404 || size != 16)
            throw new Exception("Wrong callback.");
        if (create && Mode == "hang-before-id") return null;
        if (!create)
        {
            UploadPolls++;
            if (Pause || UploadPolls == 1 || Mode == "timeout") return null;
        }
        var data = new byte[size];
        data[0] = (byte)(Mode == (create ? "create-error" : "submit-error") ? 2 : 1);
        data[create ? 16 : 4] = (byte)(Mode == (create ? "create-legal" : "submit-legal") ? 1 : 0);
        BitConverter.GetBytes(!create && Mode == "submit-id" ? Item + 1 : Item).CopyTo(data, 8);
        return data;
    }

    public WorkshopDetails Read(ulong id)
    {
        Reads++;
        return new WorkshopDetails {
            ItemId = Mode == "bad-id" ? id + 1 : id,
            Title = Mode == "bad-title" ? "Other" : Title,
            Metadata = Mode == "no-metadata" ? null : Mode == "bad-empty-metadata" ? "" :
                Mode == "bad-metadata" ? Metadata.ToUpperInvariant() : Metadata,
            Visibility = Mode == "bad-visibility" ? WorkshopVisibility.Public : Visibility,
            Tags = Mode == "bad-tag" ? "OtherScenario" : "Extra, " + Tag,
            ContentBytes = Mode == "empty" ? 0 : Staged.Length,
            PreviewBytes = Mode == "no-preview" ? 0 : 256,
            HasPreview = Mode != "no-url"
        };
    }

    public UploadResult Run(Library lib, ScenarioInfo copy, WorkshopVisibility visibility = WorkshopVisibility.Private)
    {
        var result = Uploader().Upload(lib, copy, visibility, Messages.Add);
        Check(Creates <= 1 && Shutdowns == Inits && Submits <= Creates, "lifecycle");
        if (Content != null) Check(!Directory.Exists(Path.GetDirectoryName(Content)), "temporary folder remains");
        return result;
    }

    public static void Check(bool ok, string step)
    {
        if (!ok) throw new Exception("FAIL: " + step);
    }

    static void Refused(Library lib, ScenarioInfo copy, string step)
    {
        var steam = new TestWorkshop();
        var result = steam.Run(lib, copy);
        Check(result.Problem != null && result.ItemId == 0 && steam.Creates == 0 && steam.Requests == 0, step);
    }

    static ScenarioInfo Fixture(Library lib, string name, string header)
    {
        var source = new Scenario(Encoding.UTF8.GetBytes("Name=Original\r\n" + header +
            "\r\n[Character Profile]\r\nName=Player\r\nAimTypeTag=Ignore me\r\nDifficultyTag=5\r\n"));
        return lib.SaveCopy(source, name, new Change(), new Target[0]);
    }

    static void CheckMetadata(Library lib, string name, string header, string expected)
    {
        var copy = Fixture(lib, name, header);
        var steam = new TestWorkshop();
        var result = steam.Run(lib, copy);
        Check(result.Problem == null && steam.Staged.SequenceEqual(File.ReadAllBytes(copy.Path)), name + " staging");
        string hash;
        using (var md5 = System.Security.Cryptography.MD5.Create())
            hash = string.Concat(md5.ComputeHash(steam.Staged).Select(b => b.ToString("x2")));
        Check(steam.Metadata == expected.Replace("{md5}", hash) &&
            steam.Metadata.Split(new[] { ",\t" }, StringSplitOptions.None).Length == 12 &&
            Encoding.UTF8.GetByteCount(steam.Metadata) <= 4999, name + " metadata");
    }

    static void CheckLeaderboard(Library lib)
    {
        CheckMetadata(lib, "PRVL Boingsphere Hard",
            "DifficultyTag=4\r\nIsChallenge=True\r\nAimTypeTag=Tracking\r\nAimSubTypeTag=Smoothness\r\n" +
            "AimTypeFlicking=false\r\nAimTypeProjectile=false\r\nAimTypePlayerMovement=false\r\nSearchTags=wobin, Tracking, Precise, Smoothbot",
            ",\t,\t4,\t,\ttrue,\t{md5},\tTracking,\tSmoothness,\tfalse,\tfalse,\tfalse,\twobin, Tracking, Precise, Smoothbot");
        CheckMetadata(lib, "Legacy", "GameTag=Quake\nWeaponHeroTag=Railgun\nAuthorsTag=Ren\u00e9\nIsChallenge=FaLsE",
            "Quake,\tRailgun,\t3,\tRen\u00e9,\tfalse,\t{md5},\tOther,\tOther,\tfalse,\tfalse,\tfalse,\t");
        CheckMetadata(lib, "Sanitized", "GameTag=  A,\tB\0C  \r\nWeaponHeroTag=\tA\tB\nDifficultyTag=6\nAuthorsTag= P\tQ \n" +
            "AimTypeTag= \t\nAimSubTypeTag=X\tY\nAimTypeFlicking=TRUE\nAimTypeProjectile=yes\nAimTypePlayerMovement=tRuE\n" +
            "SearchTags=  one,\ttw\0o\t \r\nNotATag=ignored",
            "A, BC,\tA B,\t3,\tP Q,\ttrue,\t{md5},\tOther,\tX Y,\ttrue,\tfalse,\ttrue,\tone, two");
        Console.WriteLine("ok: 12 exact fields and staged MD5 for modern, legacy and sanitized headers, ignoring body fields");

        const string header = "DifficultyTag=1\nAimTypeTag=Tracking\nAimSubTypeTag=Smoothness\nAimTypeProjectile=TRUE\n";
        const string core = ",\t1,\t{author},\ttrue,\t{md5},\tTracking,\tSmoothness,\tfalse,\ttrue,\tfalse,\t";
        string prefix = "G,\tW" + core.Replace("{author}", "A");
        int room = 4999 - Encoding.UTF8.GetByteCount(prefix.Replace("{md5}", new string('0', 32)));
        string full = new string('\u754c', room / 3) + new string('x', room % 3);
        string tags = header + "GameTag=G\nWeaponHeroTag=W\nAuthorsTag=A\nSearchTags=";
        CheckMetadata(lib, "At limit", tags + full, prefix + full);
        CheckMetadata(lib, "Split emoji", tags + full.Substring(1) + "\U0001F3AFmore", prefix + full.Substring(1));
        CheckMetadata(lib, "Trim game first", header + "GameTag=G" + new string('x', room + 5) +
            "\nWeaponHeroTag=W\nAuthorsTag=A\nSearchTags=discard", prefix.Insert(1, new string('x', room)));
        CheckMetadata(lib, "Trim weapon next", header + "GameTag=G\nWeaponHeroTag=W" + new string('x', room + 5) +
            "\nAuthorsTag=A\nSearchTags=discard", ",\tW" + new string('x', room + 1) + core.Replace("{author}", "A"));
        string author = new string('a', room + 3);
        CheckMetadata(lib, "Long legacy tags", header + "GameTag=G\nWeaponHeroTag=W\nAuthorsTag=" + author + "extra\nSearchTags=discard",
            ",\t" + core.Replace("{author}", author));
        var oversized = new TestWorkshop();
        var result = oversized.Run(lib, Fixture(lib, "Oversized aim", "AimTypeTag=" + new string('x', 5000)));
        Check(result.Problem != null && oversized.Creates == 0, "required fields cannot fit");
        Console.WriteLine("ok: 4999 UTF-8 bytes, intact emoji boundaries, optional tag trimming and no creation for oversized required fields");
    }

    public static void CheckAll(Library lib)
    {
        var source = Encoding.UTF8.GetBytes("Name=Original\r\nAuthorsTag=Player\r\nDescription=Practice\r\nTimelimit=45\r\nTimescale=1.0\r\n");
        string path = lib.Save("Original", source);
        var copy = lib.SaveCopy(Scenario.Load(path), "My copy", new Change(), new Target[0]);
        var expected = File.ReadAllBytes(copy.Path);
        Directory.CreateDirectory(lib.WorkshopFolder);
        string workshop = Path.Combine(lib.WorkshopFolder, "My copy.sce");
        File.WriteAllBytes(workshop, expected);
        var list = lib.List();
        Refused(lib, list.Single(x => x.Name == "Original"), "original");
        Refused(lib, list.Single(x => !x.IsMine), "Workshop download");
        copy.OnlineId = 1;
        Refused(lib, copy, "online");
        copy.OnlineId = 0;
        copy.IsMine = false;
        Refused(lib, copy, "not local");
        copy.IsMine = true;
        string originalPath = copy.Path;
        copy.Path = workshop;
        Refused(lib, copy, "Workshop path with identical bytes");
        copy.Path = Path.Combine(lib.ScenarioFolder, @"..\Scenarios\My copy.sce");
        Refused(lib, copy, "traversal");
        copy.Path = lib.Save("Other", expected);
        Refused(lib, copy, "renamed file");
        copy.Name = "Other";
        Refused(lib, copy, "mismatched internal name");
        copy.Name = "My copy";
        copy.Path = originalPath;
        File.AppendAllText(copy.Path, "Modified=1");
        Refused(lib, copy, "changed fingerprint");
        File.WriteAllBytes(copy.Path, expected);
        var changed = new TestWorkshop { OnSearch = () => File.AppendAllText(copy.Path, "Changed=1") };
        Check(changed.Run(lib, copy).Problem != null && changed.Creates == 0 && changed.Shutdowns == 1, "changed during search");
        File.WriteAllBytes(copy.Path, expected);
        Console.WriteLine("ok: only saved Tweaker copies, matching folder, filename, credit and fingerprint, rechecked after searches");

        foreach (var mode in new[] { "online", "steam", "online-late", "steam-late", "online-fail", "published-fail", "steam-fail", "broad", "incomplete", "repeated", "init" })
        {
            var steam = new TestWorkshop { Mode = mode };
            var result = steam.Run(lib, copy);
            Check(result.Problem != null && steam.Creates == 0 && steam.Requests <= 10, mode);
            if (mode.EndsWith("-late")) Check(steam.Requests >= 5 && result.Problem.Contains("already"), mode);
        }
        Console.WriteLine("ok: duplicates through page five, failed checks and incomplete, repeated or over-limit web results create nothing");

        var fuzzy = new TestWorkshop { Mode = "fuzzy" };
        var uploaded = fuzzy.Run(lib, copy);
        Check(uploaded.Problem == null && !uploaded.AlreadyUploaded && uploaded.ItemId == Item && fuzzy.PublishedPages == 1 &&
            fuzzy.SearchPages == 3 && fuzzy.Creates == 1 && fuzzy.Submits == 1 && fuzzy.Reads == 1, "fuzzy overlap");
        Console.WriteLine("ok: 7862 fuzzy matches with overlapping IDs, 3 pages searched, 1 create and verified upload");
        foreach (var mode in new[] { "fuzzy-exact", "fuzzy-error", "fuzzy-timeout" })
        {
            var steam = new TestWorkshop { Mode = mode };
            var result = steam.Run(lib, copy);
            Check(result.Problem != null && result.Problem.Contains(mode == "fuzzy-exact" ? "already" : "Couldn't check") &&
                result.ItemId == 0 && steam.SearchPages == 2 && steam.Creates == 0, mode);
        }
        Console.WriteLine("ok: page 2 exact match after a repeated ID, query error and timeout each stop before creation");

        var mine = new TestWorkshop { Mode = "private" };
        var existing = mine.Run(lib, copy);
        Check(existing.AlreadyUploaded && existing.Problem.Contains("already uploaded") && existing.ItemId == ExistingItem &&
            existing.ItemLink == "steam://url/CommunityFilePage/" + ExistingItem && mine.PublishedPages == 4 &&
            mine.SearchPages == 0 && mine.Creates == 0 && mine.Starts == 0 && mine.Submits == 0, "private duplicate");
        var overlap = new TestWorkshop { Mode = "owned-overlap" };
        Check(overlap.Run(lib, copy).Problem == null && overlap.PublishedPages == 4 && overlap.SearchPages == 1 &&
            overlap.Creates == 1, "published overlap without a match");
        Console.WriteLine("ok: overlapping published pages, private match on page 4 returns its existing link with 0 creates, distinct name succeeds");

        foreach (var visibility in new[] { WorkshopVisibility.Private, WorkshopVisibility.FriendsOnly, WorkshopVisibility.Public })
        {
            var steam = new TestWorkshop();
            var result = steam.Run(lib, list.Single(x => x.MadeByTweaker), visibility);
            Check(result.Problem == null && !result.NeedsAgreement && result.ItemId == Item && steam.Inits == 1 &&
                steam.Requests == 3 && steam.PublishedPages == 1 && steam.SearchPages == 1 &&
                steam.Creates == 1 && steam.Starts == 1 && steam.Submits == 1 && steam.Reads == 1, "full upload");
            Check(steam.Title == "My copy" && steam.Tag == "Scenario" && steam.Visibility == visibility &&
                steam.Description == "Practice (Edited copy of \"Original\" by Player, made with Scenario Tweaker)", "metadata");
            Check(steam.ValidPackage && steam.Staged.SequenceEqual(expected) &&
                Encoding.UTF8.GetString(steam.Staged).Contains("Timelimit=45\r\nTimescale=1.0"), "package");
            Check(steam.Messages.SequenceEqual(new[] { "Checking name...", "Preparing files...", "Uploading...", "Uploading... 25%", "Uploading... 100%", "Verifying..." }), "progress");
        }
        Check((int)WorkshopVisibility.Private == 2 && (int)WorkshopVisibility.FriendsOnly == 1 && (int)WorkshopVisibility.Public == 0, "visibility mapping");
        Console.WriteLine("ok: similar names allowed, three visibilities, credited metadata, byte-identical scenario, separate 512x512 monochrome PNG, progress and verification");

        CheckLeaderboard(lib);
        foreach (var mode in new[] { "create-error", "create-legal", "start", "title", "description", "metadata", "visibility", "tag", "content", "preview", "exception",
            "bad-metadata", "bad-empty-metadata", "no-metadata",
            "submit-legal", "timeout", "submit-error", "submit-id", "bad-id", "bad-title", "bad-visibility", "bad-tag", "empty", "no-preview", "no-url" })
        {
            var steam = new TestWorkshop { Mode = mode };
            var result = steam.Run(lib, copy);
            Check(result.Problem != null && !result.Problem.Contains(Path.GetTempPath()) && result.NeedsAgreement == mode.EndsWith("-legal") &&
                result.ItemId == Item && result.ItemLink == "steam://url/CommunityFilePage/" + Item &&
                steam.Creates == 1 && steam.Shutdowns == 1, mode);
            bool verify = mode.StartsWith("bad-") || mode.StartsWith("no-") || mode == "empty";
            Check(steam.Reads == (verify ? 1 : 0) && steam.Submits == (verify || mode.StartsWith("submit-") || mode == "timeout" ? 1 : 0), mode);
            if (mode == "metadata") Check(steam.Metadata != null && result.Problem.Contains("weren't submitted"), mode);
            if (mode.EndsWith("-metadata")) Check(result.Problem.Contains("leaderboard metadata"), mode);
            if (mode.StartsWith("create-")) Check(steam.Starts == 0, mode);
            if (mode == "timeout") Check(result.Problem.Contains("too long"), mode);
        }
        Check(File.ReadAllBytes(path).SequenceEqual(source) && File.ReadAllBytes(copy.Path).SequenceEqual(expected), "saved files unchanged");
        CheckCovers(lib);
        Console.WriteLine("ok: SetMetadata refusal prevents submission, null, empty and mismatched metadata fail verification");
        Console.WriteLine("ok: both agreement flags, failed setters, timeout, exceptions and bad readbacks keep one item link, clean up and shut down");
    }
}
'@
    Add-TestCode $workshopFixture
    # Compile a temporary Windows app with the same startup and pipes. Only this test build
    # can substitute a simulated Workshop. Never point a simulated upload at the live client.
    function New-TestWorker([string]$mode, [double]$seconds = 60) {
        $exe = Join-Path $tmp 'Scenario Tweaker.exe'
        if (![IO.File]::Exists($exe)) {
            $entry = @'
public static class TestEntry
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Length != 2 || args[0] != SteamWorker.Flag ||
            Environment.GetEnvironmentVariable("SteamAppId") != "824270" ||
            Environment.GetEnvironmentVariable("SteamGameId") != "824270") return 2;
        // Keep interrupted test uploads inside this test's temporary folder.
        Environment.SetEnvironmentVariable("TMP", AppDomain.CurrentDomain.BaseDirectory);
        var fake = new TestWorkshop { Mode = args[1].Replace("exit-", ""), Pause = args[1] == "hang",
            ExitOnShutdown = args[1].StartsWith("exit-") };
        return Program.Run(new[] { args[0] }, fake.Uploader);
    }
}
'@
            $source = Join-Path $tmp 'TestEntry.cs'
            [IO.File]::WriteAllText($source, $workshopFixture + [Environment]::NewLine + $entry)
            $net = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
            $output = & "$net\csc.exe" /nologo /target:winexe /optimize+ /codepage:65001 /platform:x64 /main:TestEntry "/out:$exe" `
                "/resource:$PSScriptRoot\Fonts\GrenzeGotisch-SemiBold.ttf,GrenzeGotisch-SemiBold.ttf" `
                "/resource:$PSScriptRoot\RelicDagger.png,RelicDagger.png" /r:System.Drawing.dll `
                "/lib:$net,$net\WPF" /r:PresentationFramework.dll /r:PresentationCore.dll /r:WindowsBase.dll `
                /r:System.Xaml.dll /r:System.Core.dll /r:System.Windows.Forms.dll /r:System.dll /r:System.Web.Extensions.dll `
                "$PSScriptRoot\Core.cs" "$PSScriptRoot\Online.cs" "$PSScriptRoot\Look.cs" "$PSScriptRoot\App.cs" $source
            if ($LASTEXITCODE) { throw ($output -join [Environment]::NewLine) }
        }
        [ScenarioTweaker.SteamWorker]::new($exe, "--steam-worker $mode", [TimeSpan]::FromSeconds($seconds))
    }
    function Count-Workers {
        @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$PID" | Where-Object { $_.Name -eq 'Scenario Tweaker.exe' -or $_.Name -eq 'powershell.exe' }).Count
    }
    if ($UploadFixture) { return }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('st-upload-' + [guid]::NewGuid())
    try { [TestWorkshop]::CheckAll([ScenarioTweaker.Library]::new($tmp)) }
    finally { if ([IO.Directory]::Exists($tmp)) { [IO.Directory]::Delete($tmp, $true) } }

    # The window never talks to Steam itself: Steam would count it as KovaaK's until it closed.
    # Each check goes through a real worker process and its pipes, and leaves no process behind.
    function Check-Worker($ok, $what) {
        if (-not $ok) { throw "FAIL: $what" }
        Write-Output "ok: $what"
    }
    $accents = "$([char]0xE9)$([char]0x6F22)$([char]0x5B57)"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "st-worker-$accents-$([guid]::NewGuid())"
    try {
        $lib = [ScenarioTweaker.Library]::new($tmp)
        $source = $lib.Save('Original', [Text.Encoding]::UTF8.GetBytes("Name=Original`r`nAuthorsTag=Player`r`nDescription=Practice`r`nTimelimit=45`r`nTimescale=1.0`r`n"))
        $copy = $lib.SaveCopy([ScenarioTweaker.Scenario]::Load($source), 'Worker check ' + [guid]::NewGuid().ToString('N').Substring(0, 12),
            [ScenarioTweaker.Change]::new(), [ScenarioTweaker.Target[]]@())
        function Send-Upload($upload) {
            $script:messages = [Collections.Generic.List[string]]::new()
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $result = $upload.Upload($lib, $copy, 'Private', [Action[string]]{ param($m) $script:messages.Add($m) })
            $script:seconds = $clock.Elapsed.TotalSeconds
            if (Count-Workers) { throw 'FAIL: a worker process was left running' }
            return $result
        }
        $sequence = 'Checking name...|Preparing files...|Uploading...|Uploading... 25%|Uploading... 100%|Verifying...'

        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'ok')))
        Check-Worker ($r.Problem -eq $null -and $r.ItemId -eq [TestWorkshop]::Item -and !$r.NeedsAgreement -and !$r.AlreadyUploaded -and
            ($messages -join '|') -ceq $sequence) "worker upload streams every progress step and returns item $($r.ItemId), path with $accents decoded"
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'create-legal')))
        Check-Worker ($r.NeedsAgreement -and $r.ItemId -eq [TestWorkshop]::Item -and $r.Problem -ceq "Accept Steam's Workshop agreement to continue." -and
            $r.ItemLink -eq ('steam://url/CommunityFilePage/' + [TestWorkshop]::Item)) 'agreement flag and its item cross the worker boundary'
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'submit-error')))
        Check-Worker ($r.ItemId -eq [TestWorkshop]::Item -and $r.Problem -ceq "Steam didn't confirm the upload." -and !$r.NeedsAgreement -and
            ($messages -join '|') -ceq 'Checking name...|Preparing files...|Uploading...|Uploading... 25%|Uploading... 100%') 'a partial upload keeps its created item ID'
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'private')))
        Check-Worker ($r.AlreadyUploaded -and $r.ItemId -eq [TestWorkshop]::ExistingItem -and $r.Problem -like '*already uploaded*' -and
            ($messages -join '|') -ceq 'Checking name...') 'an earlier private upload returns its existing ID and stops before Steam creates anything'
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'hang-before-id' 3)))
        Check-Worker ($r.Problem -ceq "Steam took too long to answer. Steam may have created an item. Check your Workshop before trying again." -and
            $r.ItemId -eq 0 -and $messages -contains 'Uploading...' -and $seconds -lt 8) "a stuck worker is ended at its time limit ($([int]$seconds) s) with a check-your-Workshop warning"
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'hang' 3)))
        Check-Worker ($r.Problem -ceq 'Steam took too long to answer.' -and $r.ItemId -eq [TestWorkshop]::Item -and
            $r.ItemLink -eq ('steam://url/CommunityFilePage/' + [TestWorkshop]::Item) -and $messages -contains 'Uploading... 25%' -and
            $seconds -lt 8) 'a timeout during submission keeps the item ID received before the worker was killed'

        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'exit-submit-legal')))
        Check-Worker ($r.Problem -ceq 'Steam stopped before it finished.' -and $r.ItemId -eq [TestWorkshop]::Item -and
            $r.NeedsAgreement) 'abrupt worker exit preserves the agreement flag and item link'
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'exit-private')))
        Check-Worker ($r.Problem -ceq 'Steam stopped before it finished.' -and $r.ItemId -eq [TestWorkshop]::ExistingItem -and
            $r.AlreadyUploaded) 'abrupt worker exit preserves the earlier private item'
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new((New-TestWorker 'online-fail')))
        Check-Worker (($messages -join '|') -ceq 'Checking name...' -and $r.ItemId -eq 0 -and !$r.AlreadyUploaded -and !$r.NeedsAgreement -and
            $r.Problem -like "Couldn't check KovaaK's online list*") 'failed name lookup stops the worker before creation'

        # Exercise the shipped app at a Unicode path, stopping before even a live name lookup.
        [IO.File]::AppendAllText($copy.Path, "Modified=1")
        $r = Send-Upload ([ScenarioTweaker.WorkshopUpload]::new())
        Check-Worker (!$messages.Count -and $r.ItemId -eq 0 -and !$r.AlreadyUploaded -and !$r.NeedsAgreement -and
            $r.Problem -ceq "This copy changed. Refresh your scenarios and check it before uploading.") "Scenario Tweaker.exe --steam-worker rejects a changed copy at a $accents path"
        $problem = $null
        try { $null = [ScenarioTweaker.SteamFetcher]::Fetch($lib.GameFolder, "Smoothsphere $accents", 0) } catch { $problem = $_.Exception.InnerException }
        Check-Worker ($problem -is [ScenarioTweaker.OnlineException] -and $problem.Message -ceq "The Steam part of KovaaK's is missing or incompatible." -and
            !(Count-Workers)) 'a fetch error from the worker reaches the window as the same message'
        $problem = $null
        $clock = [Diagnostics.Stopwatch]::StartNew()
        try { $null = [ScenarioTweaker.SteamWorker]::new([ScenarioTweaker.SteamWorker].Assembly.Location, '--steam-worker', [TimeSpan]::Zero).Run(
            [Collections.Generic.Dictionary[string,object]]::new(), $null) } catch { $problem = $_.Exception.InnerException }
        Check-Worker ($problem.Message -ceq 'Steam took too long to answer.' -and $clock.ElapsedMilliseconds -lt 6000 -and !(Count-Workers)) 'the real worker is ended at its time limit'

        # Without the guard this would fail differently, still without Steam: the folder has no Steam file.
        $native = [Activator]::CreateInstance([ScenarioTweaker.SteamFetcher].GetNestedType('NativeWorkshop', 'NonPublic'))
        $problem = $null
        try { ([ScenarioTweaker.IWorkshop]$native).Init($lib.GameFolder) } catch { $problem = $_.Exception.InnerException }
        Check-Worker ($problem -is [InvalidOperationException]) 'Steam refuses to start inside this process'
        $loaded = @([Diagnostics.Process]::GetCurrentProcess().Modules | Where-Object ModuleName -eq 'steam_api64.dll')
        Check-Worker (!$loaded.Count -and !$env:SteamAppId -and !$env:SteamGameId) 'this process never loaded steam_api64.dll or set SteamAppId or SteamGameId'
    }
    finally { if ([IO.Directory]::Exists($tmp)) { [IO.Directory]::Delete($tmp, $true) } }
    Write-Output 'All checks passed'
    exit 0
}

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
        [IO.File]::SetLastWriteTimeUtc($history, [DateTime]::UtcNow.Date.AddDays(-1))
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
        $older = ($copies | Where-Object Name -eq Historical).ModifiedUtc
        $newer = ($copies | Where-Object Name -eq New).ModifiedUtc
        Check-Delete ($older -eq [IO.File]::GetLastWriteTimeUtc($history) -and $newer -eq [IO.File]::GetLastWriteTimeUtc($new.Path) -and
            $older -lt $newer -and $newer.Kind -eq 'Utc' -and $new.ModifiedUtc.Kind -eq 'Utc' -and $new.ModifiedUtc -gt $older) 'saved and listed copies carry UTC times, with the historical copy older than the new one'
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
Add-Type -AssemblyName System.Web.Extensions
$json = [System.Web.Script.Serialization.JavaScriptSerializer]::new()
$json.MaxJsonLength = [int]::MaxValue
$mapHeader = [regex]'(?m)^\[Map Data\][ \t]*\r?$'
$mapChecks = 0; $jsonChecks = 0

function Assert-MapData($original, $copy, $edit, $label, [switch]$CheckRange) {
    Assert-That ((Fixed-Settings $copy).Equals((Fixed-Settings $original), [StringComparison]::Ordinal)) "$label identical scoring, clock and MapScale bytes"
    $source = $mapHeader.Match($original)
    if (!$source.Success) { return }
    $map = $mapHeader.Match($copy)
    Assert-That $map.Success "$label retains [Map Data]"
    if (!$map.Success) { return }

    # Latin-1 maps one byte to one character. Ordinal equality includes every trailing byte.
    $tail = $copy.Substring($map.Index)
    Assert-That ($tail.Equals($original.Substring($source.Index), [StringComparison]::Ordinal)) "$label identical bytes from [Map Data] to EOF"
    $payload = $tail.Substring($map.Length)
    Assert-That ($payload -cnotmatch '(?m)^\[[^\]\r\n]+\][ \t]*\r?$') "$label no sections after [Map Data]"
    $script:mapChecks++
    if ($payload.TrimStart().StartsWith('{')) {
        try { $geometry = $json.DeserializeObject($payload); $script:jsonChecks++ }
        catch { Assert-That $false "$label invalid JSON after [Map Data]"; return }
        if ($CheckRange) { Assert-NeverMissRange $copy $geometry $label }
    }

    $expected = @()
    if ($edit.Vbr) { $expected += 'Tweaker_VBR' }
    if ($edit.Pressure) { $expected += 'Tweaker_Pressure_650ms','Tweaker_Pressure' }
    if ($edit.NeverMiss) { $expected += 'NeverMiss' }
    elseif ($edit.Pokeball) { $expected += 'Tweaker_Pokeball' }
    elseif ($edit.Bardpill) { $expected += 'Tweaker_Bardpill' }
    if ($edit.Shrink) {
        foreach ($i in 1..10) {
            # One character and one bot per step.
            $expected += "[^\r\n]+_S$i", "[^\r\n]+_S$i"
        }
        $expected += 'Tweaker_Shrink'
    }
    # Each appended profile must occupy its own position before the map, even on name collisions.
    $names = [regex]::Matches($copy.Substring(0, $map.Index), '(?m)^Name=([^\r\n]+)')
    for ($i = 0; $i -lt $expected.Count; $i++) {
        $index = $names.Count - $expected.Count + $i
        Assert-That ($index -ge 0 -and $names[$index].Groups[1].Value -cmatch "^$($expected[$i])\d*$") "$label $($expected[$i]) before [Map Data]"
    }
}

function Read-PracticeText([string]$text) { [ScenarioTweaker.Scenario]::new([Text.Encoding]::UTF8.GetBytes($text)) }
function Get-Profile($text, $type, $name) {
    foreach ($section in [regex]::Matches($text, "(?ms)^\[$type Profile\]\r?\n.*?(?=^\[|\z)")) {
        if ($section.Value -cmatch ("(?m)^Name=" + [regex]::Escape($name) + "\r?$")) { return $section.Value.TrimEnd() }
    }
    throw "Missing $type profile $name"
}
function Get-Setting($block, $key) { [regex]::Match($block, "(?m)^$key=([^\r\n]*)").Groups[1].Value }
function Assert-Hitbox($block, $label) {
    foreach ($part in 'Type','Height','Radius','HasHead','HeadRadius','HeadOffset') {
        $main = Get-Setting $block "MainBB$part"
        if ($main) { Assert-That ((Get-Setting $block "ProjBB$part") -ceq $main) "$label projectile $part equals $main" }
    }
}
function Assert-Refused($scenario, $label) {
    $refused = $false
    try { $null = $scenario.Build('Rejected', $never, $scenario.Targets) }
    catch {
        $cause = $_.Exception.GetBaseException()
        $refused = $cause -is [InvalidOperationException] -and $cause.Message -ceq 'Never Miss is only available for static clicking scenarios.'
    }
    Assert-That ($refused -and !$scenario.CanNeverMiss) "$label refuses Never Miss"
}
$sample = @'
Name=VT 1w3ts Intermediate S5
Description=Keep me.
AuthorsTag=Player
PlayerCharacters=Other;Backup
PlayerProfile=Pilot
PlayerMaxLives=0
InvinciblePlayer=true
InvincibleBots=false
Timelimit=45.599998
Timescale=0.900
ScoreMultAccuracy=2.750
ScorePerKill=7.0
ScorePerHit=2.0
ScorePerDamage=0.25
ScoreLossPerMiss=3
MultSqrtAcc=true
[Character Profile]
Name=Other
WeaponProfileNames=Auto
[Weapon Profile]
Name=Auto
Category=FullyAuto
[Character Profile]
Name=Pilot
MaxHealth=75.0
InvinciblePlayer=true
BlockSelfDamage=true
WeaponProfileNames=BB Gun;;;;;;;
MainBBRadius=7.0
[Bot Profile]
Name=Ball
CharacterProfile=Dot
[Character Profile]
Name=Dot
MaxHealth=1.0
MaxSpeed=0.0
Gravity=0.0
AbilityProfileNames=Spark.abilwep;;;
MainBBType=Spheroid
MainBBHeight=36.0
MainBBRadius=18.0
MainBBHasHead=true
MainBBHeadRadius=3.0
MainBBHeadOffset=5.0
ProjBBType=Capsule
ProjBBRadius=60.0
ProjBBHeight=120.0
ProjBBHasHead=false
[Movement Ability Profile]
Name=Dash
[Weapon Profile]
Name=BB Gun
Type=Hitscan
Category=SemiAuto
ShotsPerClick=1
DamagePerShot=1.250
TimeBetweenShots=0.075
WeaponModel=Pistol
WeaponSkin=Zinc
ShootSound=Click
HeadshotCapable=true
HeadshotMultiplier=2.0
SpreadMin=0.4
RecoilMax=0.8
ADSZoom=1.5
Explosive=false
Radius=22
'@
$lf = [string][char]10
$sample = $sample.Replace([string][char]13, '')
$never = [ScenarioTweaker.Change]::new()
Assert-That $never.IsNothing 'unchanged edit is empty'
$never.NeverMiss = $true
$static = Read-PracticeText $sample
Assert-That (!$never.IsNothing -and $static.IsStaticClicking -and !$static.AlreadyNeverMiss -and $static.CanNeverMiss -and
    $static.Damage -eq 1.25 -and $static.ShotGap -eq 0.075 -and !$static.HoldToFire) 'PlayerProfile overrides PlayerCharacters and a non-movement ability is allowed'
$fallback = Read-PracticeText ($sample.Replace('PlayerProfile=Pilot','PlayerProfile=  ').Replace('Other;Backup',' Pilot ;Other').Replace('BB Gun;;;;;;;','; ;BB Gun;Auto'))
Assert-That ($fallback.CanNeverMiss -and $fallback.Damage -eq 1.25) 'blank PlayerProfile uses first character and first non-empty weapon'
$fallbackCopy = [Text.Encoding]::UTF8.GetString($fallback.Build('Slots', $never, $fallback.Targets))
Assert-That ((Get-Setting (Get-Profile $fallbackCopy Character Pilot) WeaponProfileNames) -ceq 'NeverMiss; ;BB Gun;Auto') 'replace only weapon slot zero'
foreach ($case in @(
    @('moving','MaxSpeed=0.0','MaxSpeed=0.1'), @('falling','Gravity=0.0','Gravity=-9.81'),
    @('movement ability','Spark.abilwep','Spark.abilwep;dASH.AbMove'), @('zero shots','ShotsPerClick=1','ShotsPerClick=0'),
    @('shotgun','ShotsPerClick=1','ShotsPerClick=8'), @('invincible','InvincibleBots=false','InvincibleBots=TRUE'),
    @('tiny helper','MainBBRadius=18.0','MainBBRadius=1.0'), @('unreferenced character','CharacterProfile=Dot','CharacterProfile=Other'),
    @('missing player','PlayerProfile=Pilot','PlayerProfile=Missing'), @('missing weapon','BB Gun;;;;;;;','Missing')
)) {
    $ineligible = Read-PracticeText ($sample.Replace($case[1], $case[2]))
    Assert-That (!$ineligible.IsStaticClicking -and !$ineligible.AlreadyNeverMiss) "$($case[0]) is not static clicking"
    Assert-Refused $ineligible $case[0]
}
$title = $static.Name
Assert-That ($static.SuggestName($never) -ceq "$title Never Miss") 'Never Miss alone names the copy'
$never.Size = 0.85
Assert-That ($static.SuggestName($never) -ceq "$title 15% Smaller Never Miss") 'size precedes Never Miss'
$never.Size = 1; $never.Health = 1.5
Assert-That ($static.SuggestName($never) -ceq "$title Never Miss 150% HP") 'batch HP follows Never Miss'
$never.Health = 1
$settings = @{
    Type='Projectile'; Category='SemiAuto'; ShotsPerClick='1'; MuzzleVelocityMin='X=1000000.000 Y=0.000 Z=0.000'
    MuzzleVelocityMax='X=1000000.000 Y=0.000 Z=0.000'; InheritOwnerVelocity='0.0'; OriginOffset='X=0.000 Y=0.000 Z=0.000'
    GravityScale='0.0'; MaxTravelTime='0.25'; DamageFalloffStartDistance='1000000.0'; DamageFalloffStopDistance='1000000.0'
    DamageAtMaxRange='1.25'; MagazineMax='0'; AmmoPerShot='1'; AmmoReloadedOnKill='0'; CancelReloadOnKill='false'
    Explosive='true'; Radius='1000000.0'; SelfDamageMultiplier='10.0'; ExplodesOnContactWithEnemy='false'; DelayAfterEnemyContact='0.0'
    ExplodesOnContactWithWorld='false'; DelayAfterWorldContact='0.0'; ExplodesOnNextAttack='false'; DelayAfterSpawn='0.0'
    BlockedByWorld='false'; BounceOffWorld='false'; BounceCount='0'; Pierces='false'; ProjectileEnemyHitRadius='0.1'
    ProjectileWorldHitRadius='0.0'; ProjectileAcceleration='0.0'; HomingProjectileAcceleration='0.0'; DelayBeforeShot='0.0'
    ClearAttackersOnSelfDmg='false'
}
$originalGun = Get-Profile $sample Weapon 'BB Gun'
foreach ($key in 'DamagePerShot','TimeBetweenShots','WeaponModel','WeaponSkin','ShootSound','HeadshotCapable','HeadshotMultiplier','SpreadMin','RecoilMax','ADSZoom') {
    $settings[$key] = Get-Setting $originalGun $key
}
foreach ($scale in 1.0,0.5) {
    $newline = if ($scale -eq 1) { $lf } else { [Environment]::NewLine }
    $inputText = [char]0xfeff + $sample.Replace($lf, $newline)
    $source = Read-PracticeText $inputText
    $edit = [ScenarioTweaker.Change]::new(); $edit.NeverMiss = $true; $edit.Size = $scale
    if ($scale -eq 0.5) { $edit.Health = 0.2; $edit.Regen = 0.5 }
    $bytes = $source.Build('Practice', $edit, $source.Targets)
    $outputText = [Text.Encoding]::UTF8.GetString($bytes)
    $reload = [ScenarioTweaker.Scenario]::new($bytes)
    Assert-That ($reload.AlreadyNeverMiss -and $reload.IsStaticClicking -and !$reload.CanNeverMiss -and $reload.MadeByTweaker -and
        $reload.Name -ceq 'Practice' -and $reload.Description -ceq ('Keep me. (Edited copy of "' + $title + '" by Player, made with Scenario Tweaker)')) 'reload detects existing Never Miss and intact credit'
    Assert-Refused $reload 'already Never Miss'
    $head = ($outputText -split '(?m)^\[',2)[0]
    $expectedHead = ($inputText -split '(?m)^\[',2)[0].Replace($title,'Practice').Replace('Keep me.', $reload.Description).Replace('PlayerMaxLives=0','PlayerMaxLives=1').Replace('InvinciblePlayer=true','InvinciblePlayer=false')
    Assert-That ($head -ceq $expectedHead -and $outputText.Replace($newline,'') -notmatch '[\r\n]') 'exact BOM, timer, scores, other headers and consistent newlines'
    $player = Get-Profile $outputText Character Pilot
    $gun = Get-Profile $outputText Weapon NeverMiss
    $bot = Get-Profile $outputText Character Dot
    Assert-That ((Get-Setting $player InvinciblePlayer) -ceq 'false' -and (Get-Setting $player BlockSelfDamage) -ceq 'false' -and
        (Get-Setting $player WeaponProfileNames) -ceq 'NeverMiss;;;;;;;') 'only player slot zero and self-damage protections changed'
    Assert-That ((Get-Profile $outputText Weapon 'BB Gun').Replace($newline,$lf) -ceq $originalGun -and
        $outputText.Contains($originalGun.Replace($lf,$newline) + $newline + $newline + $gun)) 'clone follows untouched original weapon, including when last line had no newline'
    foreach ($key in $settings.Keys) {
        Assert-That ((Get-Setting $gun $key) -ceq $settings[$key] -and [regex]::Matches($gun, "(?m)^$key=").Count -eq 1) "one exact $key on clone"
    }
    Assert-Hitbox $bot "scale $scale"
    Assert-That ($reload.Targets[0].Radius -eq 18 * $scale -and $reload.Targets[0].Health -eq $edit.Health -and
        ($scale -eq 1 -or $reload.Targets[0].Regen -eq 0.1)) 'size, HP and regen applied before syncing'
    $splash = [double](Get-Setting $gun DamageAtCenter); $playerHp = [double](Get-Setting $player MaxHealth)
    $expectedSplash = if ($edit.Health -eq 1) { 0.5 } else { 0.05 }
    Assert-That ($splash -eq $expectedSplash -and [double](Get-Setting $gun DamageAtEdge) -eq $splash -and
        $playerHp -eq 2 * $expectedSplash -and $splash -lt $reload.Targets[0].Health -and $splash * 10 -gt $playerHp) "miss kills only player at $($edit.Health * 100)% HP"
}

# The name alone never establishes whether a file already ends on a miss.
foreach ($key in 'PlayerMaxLives=1','InvinciblePlayer=false','BlockSelfDamage=false','Type=Projectile','Explosive=true','ExplodesOnContactWithEnemy=false','SelfDamageMultiplier=10.0') {
    $disabled = if ($key.EndsWith('=false')) { 'true' } else { '0' }
    $altered = Read-PracticeText ($outputText.Replace($key, $key.Split('=')[0] + '=' + $disabled))
    Assert-That (!$altered.AlreadyNeverMiss -and $altered.CanNeverMiss) "already detection requires $key"
}
$edgeOnly = $outputText.Replace('DamageAtCenter=0.05','DamageAtCenter=0.0')
Assert-That ((Read-PracticeText $edgeOnly).AlreadyNeverMiss -and !(Read-PracticeText ($edgeOnly.Replace('DamageAtEdge=0.05','DamageAtEdge=0.0'))).AlreadyNeverMiss) 'edge damage alone counts, no damage does not'

# Split every shared bot, even when it was unticked and no target settings changed.
$extraBot = @'
[Weapon Profile]
Name=nevermiss
Type=Hitscan
[Bot Profile]
Name=Second
CharacterProfile=Pilot
[Bot Profile]
Name=Third
CharacterProfile=PILOT
'@
$sharedSource = Read-PracticeText ($sample.Replace('BB Gun;;;;;;;','BB Gun') + $lf + $extraBot)
$pilots = @($sharedSource.Targets | Where-Object CharacterName -eq Pilot)
$dot = $sharedSource.Targets | Where-Object Name -eq Dot
foreach ($pilot in $pilots) { $pilot.Selected = $false }
Assert-That (($pilots.Name -join ';') -ceq 'Second;Third' -and ($pilots.Start | Select-Object -Unique).Count -eq 1 -and
    @($pilots | Where-Object SharedWithPlayer).Count -eq 2 -and $sharedSource.CanNeverMiss) 'both bots use the explicit player'
$splitText = [Text.Encoding]::UTF8.GetString($sharedSource.Build('Split', $never, [ScenarioTweaker.Target[]]@($dot)))
$splitCopy = Read-PracticeText $splitText
$splitBot = Get-Profile $splitText Character 'Pilot Target'
Assert-That ($splitCopy.AlreadyNeverMiss -and $splitCopy.Targets.Count -eq 3 -and !($splitCopy.Targets | Where-Object SharedWithPlayer) -and
    @($splitCopy.Targets.Start | Select-Object -Unique).Count -eq 2 -and
    [regex]::Matches($splitText, '(?m)^CharacterProfile=Pilot Target\r?$').Count -eq 2 -and
    $splitBot -cmatch '(?m)^WeaponProfileNames=\r?$' -and (Get-Setting $splitBot BlockSelfDamage) -ceq 'true' -and
    (Get-Setting $splitBot MaxHealth) -ceq '75.0') 'Never Miss redirects both references and disarms the split bot while keeping HP and protections'
Assert-Hitbox $splitBot 'unticked shared bot'
Assert-That ((Get-Setting (Get-Profile $splitText Character Pilot) WeaponProfileNames) -ceq 'NeverMiss2' -and
    (Get-Setting (Get-Profile $splitText Weapon NeverMiss2) Type) -ceq 'Projectile' -and
    (Get-Setting (Get-Profile $splitText Weapon nevermiss) Type) -ceq 'Hitscan') 'case-insensitive collision, no extra slots and original weapon intact'
$scaled = [ScenarioTweaker.Change]::new(); $scaled.NeverMiss = $true; $scaled.Size = 0.5; $scaled.Health = 0.2
$weakBot = Read-PracticeText ($sample.Replace('MaxHealth=75.0','MaxHealth=0.08') + $lf + $extraBot)
$chosen = [ScenarioTweaker.Target[]]@($weakBot.Targets | Where-Object Name -eq Dot)
$weakText = [Text.Encoding]::UTF8.GetString($weakBot.Build('Weak', $scaled, $chosen))
Assert-That ((Get-Setting (Get-Profile $weakText Character 'Pilot Target') MaxHealth) -eq '0.08' -and
    (Get-Setting (Get-Profile $weakText Character 'Pilot Target') ProjBBRadius) -eq '7.0' -and
    (Get-Setting (Get-Profile $weakText Character Dot) ProjBBRadius) -eq '9.0' -and
    (Get-Setting (Get-Profile $weakText Weapon NeverMiss2) DamageAtCenter) -eq '0.02') 'unticked weakest bot sets splash while only the chosen bot scales'
$twoSpeeds = Read-PracticeText ($sample.Replace('MainBBRadius=7.0', "MainBBRadius=7.0$($lf)MaxSpeed=2") + $lf + $extraBot)
$twoSpeeds.Targets[0].Selected = $false
Assert-That (!$twoSpeeds.IsStaticClicking) 'unticking a moving target never makes a mixed scenario static'
Assert-Refused $twoSpeeds 'mixed speeds'
$helper = Read-PracticeText ($sample.Replace('MainBBRadius=7.0', "MainBBRadius=1.0$($lf)MaxSpeed=20") + $lf + $extraBot)
Assert-That $helper.CanNeverMiss 'a moving helper is not a real target'
Write-Output 'Checked Never Miss eligibility, exact projectile and hitboxes, scores, HP, shared profiles, weapon slots, naming and refusal'

function Assert-ModeRefused($source, $edit, $label) {
    $blocked = $false
    try { $null = $source.Build('Reject', $edit, $source.Targets) }
    catch { $blocked = $_.Exception.GetBaseException() -is [InvalidOperationException] }
    Assert-That $blocked "$label rejected before editing"
}
function Assert-Settings($block, $expected, $label) {
    foreach ($key in $expected.Keys) {
        Assert-That ((Get-Setting $block $key) -ceq $expected[$key] -and [regex]::Matches($block, "(?m)^$key=").Count -eq 1) "$label sets $key once to $($expected[$key])"
    }
}
function Fixed-Settings($text) {
    # Keep line endings as well as the original numeric strings.
    [regex]::Matches($text, '(?im)^(Timelimit|Timescale|MapScale|\w*TimeDilation\w*|\w*Score\w*|MBS\w*|MultSqrtAcc|EnableOverDamage)=[^\r\n]*\r?\n?') -join ''
}

function Assert-NeverMissRange($copy, $geometry, $label) {
    $player = Get-Profile $copy Character (Get-Setting $copy PlayerProfile)
    $gun = Get-Profile $copy Weapon ((Get-Setting $player WeaponProfileNames).Split(';')[0])
    Assert-Settings $gun @{ Radius='1000000.0'; MaxTravelTime='0.25'
        MuzzleVelocityMin=$settings.MuzzleVelocityMin; MuzzleVelocityMax=$settings.MuzzleVelocityMax } $label
    $radius = [double](Get-Setting $gun Radius)
    $speed = [double]([regex]::Match((Get-Setting $gun MuzzleVelocityMin), '^X=([\d.]+)').Groups[1].Value)
    $travel = $speed * [double](Get-Setting $gun MaxTravelTime)
    Assert-That ($travel -eq 250000 -and $travel -lt $radius) "$label even an open-sky miss expires inside the blast radius"

    $scale = [double](Get-Setting $copy MapScale)
    $team = [int](Get-Setting $copy PlayerTeam)
    $starts = @(foreach ($object in $geometry.objects) {
        if ($object.name -eq 'SpawnPoint' -and (($object.properties | Where-Object name -eq 'TeamMask').value -band $team)) {
            ,([double[]]$object.location.Split(','))
        }
    })
    Assert-That ($scale -gt 0 -and $starts.Count -gt 0) "$label has a scale and a player spawn"
    $farthest = 0.0; $extent = 0.0
    foreach ($object in $geometry.objects) {
        $point = [double[]]$object.location.Split(',')
        $size = [double[]]$object.scale.Split(',')
        # Allow a full box diagonal from the pivot for rotated walls and spawn volumes.
        $padding = if ($object.name -eq 'SpawnPoint') { 0 } else {
            100 * [Math]::Sqrt($size[0]*$size[0] + $size[1]*$size[1] + $size[2]*$size[2])
        }
        foreach ($origin in $starts) {
            $x = $point[0] - $origin[0]; $y = $point[1] - $origin[1]; $z = $point[2] - $origin[2]
            $distance = $scale * [Math]::Sqrt($x*$x + $y*$y + $z*$z)
            if ($distance -gt $travel) {
                # Two Gridshot maps have remote wall pivots beyond projectile lifetime, even beyond radius.
                Assert-That ($object.type -eq 'brush' -and $point[0] -in -1024000,-924000 -and
                    (Get-Setting $copy MapName) -in 'TileFrenzy_02x.json','gridshot vertical 382 spacing.json' -and
                    $travel -lt $radius) "$label only the known distant Gridshot walls use the open-sky timeout"
                Write-Output "$label wall at $([Math]::Round($distance)) units exceeds travel, timeout at $travel inside radius $radius"
            } else {
                $farthest = [Math]::Max($farthest, $distance)
                $extent = [Math]::Max($extent, $distance + $scale * $padding)
            }
        }
    }
    Assert-That ($farthest -gt 0 -and $extent -lt $travel -and $extent -lt $radius) "$label scaled spawns and walls ($extent) inside travel and radius"
    if ((Get-Setting $copy MapName) -eq 'cube_1wall.json' -and $scale -eq 10) {
        Assert-That ($farthest -ge 20480) "$label measured the long PulseShot shot from the player spawn"
    }
    if ($farthest -gt 10000) { Write-Output "$label farthest in-range object at $([Math]::Round($farthest)) units, including extents up to $([Math]::Ceiling($extent))" }
    $script:rangeChecks++
}

$automatic = Read-PracticeText ($sample.Replace('Category=SemiAuto','Category=FullyAuto'))
$automaticCopy = [ScenarioTweaker.Scenario]::new($automatic.Build('Auto', $never, $automatic.Targets))
Assert-That ($automatic.AlreadyPokeball -and $automatic.CanNeverMiss -and !$automatic.CanBardpill -and !$automatic.CanPokeball -and
    $automaticCopy.AlreadyPokeball -and $automaticCopy.AlreadyNeverMiss -and $automaticCopy.ShotGap -eq 0.075) 'fully automatic static maps preserve fire rate through Never Miss'
$strafe = $sample.Replace('MaxSpeed=0.0','MaxSpeed=350.0').Replace('Name=Ball', "Name=Ball$($lf)DodgeProfileNames=Quick;;") + $lf + @'
[Dodge Profile]
Name=Quick
ToggleLeftRight=true
MaxLRTimeChange=0.25
[Dodge Profile]
Name=Slow
ToggleLeftRight=true
MaxLRTimeChange=1.5
'@
$fastAuto = Read-PracticeText ($strafe.Replace('Category=SemiAuto','Category=FullyAuto'))
Assert-That ($fastAuto.AlreadyVbr -and $fastAuto.AlreadyPokeball -and $fastAuto.CanNeverMiss) 'automatic VBR accepts both inclusive boundaries'
foreach ($bad in 'Quick;Slow','Quick;Missing','Slow','') {
    Assert-That (!(Read-PracticeText ($strafe.Replace('Quick;;',$bad))).IsStaticClicking) "VBR needs every dodge to qualify ($bad)"
}
foreach ($bad in $strafe.Replace('350.0','350.1'), $strafe.Replace('0.25','0.0'), $strafe.Replace('ToggleLeftRight=true','ToggleLeftRight=false'),
    $strafe.Replace('Spark.abilwep','Dash.abilmov'), $strafe.Replace('Gravity=0.0','Gravity=1.0')) {
    Assert-That (!(Read-PracticeText $bad).IsStaticClicking) 'invalid speed, delay, direction, dash or gravity excludes VBR'
}
foreach ($speed in 0.1,2,3) {
    $edit = [ScenarioTweaker.Change]::new()
    $edit.Vbr = $true; $edit.Speed = $speed
    $fast = $latin.GetString($static.Build('Fast', $edit, $static.Targets))
    $reload = Read-PracticeText $fast
    Assert-Settings (Get-Profile $fast Character Dot) @{ MaxSpeed=($speed * 105).ToString('0.0', $inv); Gravity='0.0' } "$($speed * 100)% VBR"
    Assert-That ($reload.IsStaticClicking -and $reload.AlreadyVbr -and $reload.CanNeverMiss) "$($speed * 100)% VBR reloads as static"
    $slowDodge = Read-PracticeText ($fast.Replace('MaxLRTimeChange=0.125','MaxLRTimeChange=1.0'))
    Assert-That (!$slowDodge.IsStaticClicking) "zero gravity and a one-second strafe at $($speed * 100)% are not VBR"
}
Write-Output 'Checked VBR reloads at 10%, 200% and 300% speed and rejected one-second strafes'
$balloons = $sample.Replace('Spark.abilwep','Approach.abilmov;Depart.abilmov;Blow.abilwep') + $lf + @'
[Movement Ability Profile]
Name=Approach
MainVelocity=5000.0
AIMinTargDist=2000.0
AIDamageReaction=false
[Movement Ability Profile]
Name=Depart
MainVelocity=-7500.0
AIMaxTargDist=1000.0
[Weapon Ability Profile]
Name=Blow
WeaponProfile=Mutual Annihilation
[Weapon Profile]
Name=Mutual Annihilation
Radius=10000.0
Explosive=true
SelfDamageMultiplier=1.0
[Weapon Profile]
Name=Unattached
Radius=10000.0
Explosive=true
'@
$approach = Read-PracticeText ($balloons.Replace('Blow.abilwep',''))
Assert-That ($approach.AlreadyPressure -and $approach.CanNeverMiss -and !$approach.CanVbr -and !$approach.CanShrink) 'distance-gated movement alone identifies Pressure'
Assert-That (Read-PracticeText ($balloons.Replace('-7500','7500').Replace('Blow.abilwep',''))).AlreadyPressure 'two forward moves are still distance-gated approaches'
foreach ($bad in $balloons.Replace('=5000','=-5000'), $balloons.Replace('-7500','0'), $balloons.Replace('2000.0','0.0'),
    $balloons.Replace('1000.0','0.0'), $balloons.Replace('AIDamageReaction=false','AIDamageReaction=true'),
    $balloons.Replace('Name=Depart',"Name=Depart$($lf)UpVelocity=-0.1"), $balloons.Replace('Name=Approach',"Name=Approach$($lf)MainVelocitySetToMovementKeys=TRUE"),
    $balloons.Replace('Gravity=0.0','Gravity=1.0'), $balloons.Replace('MaxSpeed=0.0','MaxSpeed=0.1')) {
    Assert-That (!(Read-PracticeText $bad).IsStaticClicking) 'Pressure requires an approach and rejects any zero, ungated, reactive, vertical or key-driven move, gravity or speed'
}
$pressureSource = Read-PracticeText $balloons
$safe = $latin.GetString($pressureSource.Build('Safe', $never, $pressureSource.Targets))
Assert-That ((Get-Setting (Get-Profile $safe Weapon 'Mutual Annihilation') Radius) -ceq '3.0' -and
    (Get-Setting (Get-Profile $safe Weapon Unattached) Radius) -ceq '10000.0' -and
    (Get-Setting (Get-Profile $safe Weapon NeverMiss) Radius) -ceq '1000000.0' -and
    (Fixed-Settings $safe) -ceq (Fixed-Settings $balloons)) 'only bot explosives are limited on Pressure with Never Miss'

function Assert-Disarmed($copy, $label) {
    $player = Get-Profile $copy Character (Get-Setting $copy PlayerProfile)
    Assert-That ((Get-Setting $player WeaponProfileNames).Split(';')[0] -ceq 'NeverMiss') "$label keeps the player armed"
    foreach ($name in (Get-Setting $copy AddedBots).Split(';') -replace '\.bot$' | Select-Object -Unique) {
        $bot = Get-Profile $copy Bot $name
        Assert-Settings $bot @{ WeaponsProfileNames='' } "$label / $name"
        Assert-Settings (Get-Profile $copy Character (Get-Setting $bot CharacterProfile)) @{ WeaponProfileNames='' } "$label / $name"
    }
}

function Assert-ContactDamage($player, $gun, $pop, [decimal]$botHp, [decimal]$minHp, $label) {
    # Compare the actual decimal values written to the file, including the edge of each blast.
    $chip = [decimal](Get-Setting $pop DamageAtCenter)
    $playerHp = [decimal](Get-Setting $player MaxHealth)
    $splash = [decimal](Get-Setting $gun DamageAtCenter)
    $self = $chip * [decimal](Get-Setting $pop SelfDamageMultiplier)
    Assert-That ($chip -gt 0 -and $chip -eq [decimal](Get-Setting $pop DamageAtEdge) -and
        $self -gt $botHp -and $self -ge $botHp * 1.1d) "$label contact pops the balloon with at least 10% margin"
    Assert-That ($chip * 3 -lt $playerHp -and [decimal](Get-Setting $player HealthRegenPerSec) -eq $playerHp * 100 -and
        (Get-Setting $player HealthRegenDelay) -ceq '0.0') "$label player survives three contacts and heals fully in 10 ms"
    Assert-That ($splash -eq [decimal](Get-Setting $gun DamageAtEdge) -and $splash -lt $minHp -and
        $splash * [decimal](Get-Setting $gun SelfDamageMultiplier) -gt $playerHp) "$label a miss kills the player and spares the weakest bot"
}

function Assert-PulseShot($scenario, $original, $contact) {
    Assert-That ($scenario.IsStaticClicking -and $scenario.AlreadyPressure -and $scenario.CanNeverMiss -and
        !$scenario.CanVbr -and !$scenario.CanShrink -and !$scenario.CanPressure) "$($scenario.Name) accepts Never Miss as existing Pressure"
    $playerName = Get-Setting $original PlayerProfile
    $weaponName = (Get-Setting (Get-Profile $original Character $playerName) WeaponProfileNames).Split(';')[0]
    $target = $scenario.Targets[0]
    foreach ($hp in 1.0,0.2) {
        $edit = [ScenarioTweaker.Change]::new()
        $edit.NeverMiss = $true; $edit.Health = $hp
        if ($hp -eq 0.2) { $edit.Size = 0.75 }
        $label = "$($scenario.Name) / $($hp * 100)% HP"
        $bytes = $scenario.Build('Pulse test', $edit, $scenario.Targets)
        $copy = $latin.GetString($bytes)
        Assert-MapData $original $copy $edit $label
        $reload = [ScenarioTweaker.Scenario]::new($bytes)
        Assert-That ($reload.AlreadyNeverMiss -and $reload.AlreadyPressure -and $reload.IsStaticClicking -and !$reload.CanNeverMiss -and
            $reload.Damage -eq $scenario.Damage -and (Fixed-Settings $copy) -ceq (Fixed-Settings $original)) "$label reloads with intact scoring and timing"
        $header = ($copy -split '(?m)^\[',2)[0]
        Assert-Settings $header @{ PlayerMaxLives='1'; InvinciblePlayer='false' } "$label header"
        $unchanged = '^(?!(?:Name|Description|PlayerMaxLives|InvinciblePlayer)=)\w+='
        Assert-That ((($header -split '\r?\n' -match $unchanged) -join $lf) -ceq
            (((($original -split '(?m)^\[',2)[0]) -split '\r?\n' -match $unchanged) -join $lf)) "$label keeps every other scenario setting"
        $player = Get-Profile $copy Character $playerName
        Assert-Settings $player @{ InvinciblePlayer='false'; BlockSelfDamage='false' } "$label player"
        Assert-That ((Get-Setting $player WeaponProfileNames).Split(';')[0] -ceq 'NeverMiss' -and
            (Get-Profile $copy Weapon $weaponName) -ceq (Get-Profile $original Weapon $weaponName)) "$label keeps original player gun"
        $gun = Get-Profile $copy Weapon NeverMiss
        Assert-Settings $gun @{ SelfDamageMultiplier='10.0'; ExplodesOnContactWithEnemy='false' } "$label miss"
        $bot = Get-Profile $copy Character $target.Name
        Assert-Hitbox $bot $label
        $botHp = [double](Get-Setting $bot MaxHealth)
        $playerHp = [double](Get-Setting $player MaxHealth)
        $splash = [double](Get-Setting $gun DamageAtCenter)
        Assert-That ($botHp -eq $target.Health * $hp -and $reload.Targets[0].Radius -eq $target.Radius * $edit.Size -and
            $splash -eq [double](Get-Setting $gun DamageAtEdge) -and $splash -lt $botHp -and $splash * 10 -gt $playerHp) "$label one miss kills only the player"
        if ($contact) {
            $pop = Get-Profile $copy Weapon killa
            Assert-Settings $pop @{ DamagePerShot='0.0'; SelfDamageMultiplier='10.0'; Explosive='true'; ExplodesOnContactWithEnemy='true' } "$label contact"
            Assert-That ((Get-Setting $bot WeaponProfileNames).Split(';')[0] -eq 'killa' -and
                (Get-Setting $copy WeaponsProfileNames).Split(';')[0] -eq 'killa') "$label balloon keeps its contact weapon"
            Assert-ContactDamage $player $gun $pop $botHp $botHp $label
            Assert-That ([decimal](Get-Setting $pop DamageAtCenter) -eq [decimal]$botHp * 0.11d -and
                [decimal]$playerHp -eq [decimal]$botHp * 0.44d -and [decimal]$splash -eq [decimal]$botHp * 0.055d -and
                $splash -le $botHp * 0.1) "$label miss splashes only 5.5% of balloon HP"
            Assert-That ((Get-Profile $copy 'Melee Ability' 'hurt thing') -ceq (Get-Profile $original 'Melee Ability' 'hurt thing')) "$label preserves player melee"
        } else {
            Assert-Settings (Get-Profile $copy 'Melee Ability' Melee) @{ HurtboxDamage='0.0' } "$label harmless melee"
            Assert-Settings $bot @{ WeaponProfileNames='' } "$label disarmed target"
        }
    }
    Write-Output "Checked $($scenario.Name) as Pressure with Never Miss at 100% and 20% HP, including resized hitboxes"
}

$pulse = "AddedBots=Ball.bot$($lf)ScoreLossPerDamageTaken=2.0$($lf)IsTimeDilationActive=true$($lf)TimeDilationBaseMultiplier=1.25$lf" +
    $sample.Replace('Spark.abilwep','Approach.abilmov').Replace('Name=Pilot',"Name=Pilot$($lf)AbilityProfileNames=hurt thing.abilmelee") + $lf + @'
[Movement Ability Profile]
Name=Approach
MainVelocity=2500.0
MainVelocitySetToMovementKeys=false
UpVelocity=0.0
AIMinTargDist=2000.0
AIDamageReaction=false
[Melee Ability Profile]
Name=hurt thing
HurtboxDamage=99.0
'@
$popSource = $pulse.Replace($title,'Synthetic contact').Replace('MaxHealth=1.0','MaxHealth=50.0').Replace('Name=Dot',"Name=Dot$($lf)WeaponProfileNames=killa;;;;;;;").Replace('Name=Ball',"Name=Ball$($lf)WeaponsProfileNames=killa;;;;;;;") + $lf + @'
[Weapon Profile]
Name=killa
Explosive=true
ExplodesOnContactWithEnemy=true
SelfDamageMultiplier=10.0
DamagePerShot=25.0
DamageAtCenter=100.0
DamageAtEdge=100.0
'@
$meleeSource = $pulse.Replace($title,'Synthetic melee').Replace('Approach.abilmov','Approach.abilmov;Melee.abilmelee').Replace('AIMinTargDist','AIMaxTargDist') + $lf + @'
[Melee Ability Profile]
Name=Melee
HurtboxDamage=1.0
'@
Assert-PulseShot (Read-PracticeText $popSource) $popSource $true
Assert-PulseShot (Read-PracticeText $meleeSource) $meleeSource $false

$weakHelper = $popSource + $lf + @'
[Bot Profile]
Name=Helper
CharacterProfile=Weak
DisableScoring=true
[Character Profile]
Name=Weak
MaxHealth=1.0
MainBBRadius=1.0
'@
foreach ($case in @(
    @{ Label='50 HP with 1 HP helper'; Text=$weakHelper; Bot=50; Min=1; Player='8.0'; Chip='2.0'; Mult='28.0'; Splash='0.9' },
    @{ Label='0.01 HP'; Text=$popSource.Replace('MaxHealth=50.0','MaxHealth=0.01'); Bot=0.01; Min=0.01; Player='0.01'; Chip='0.0011'; Mult='10.0'; Splash='0.005' }
)) {
    $source = Read-PracticeText $case.Text
    $copy = $latin.GetString($source.Build('Contact', $never, $source.Targets))
    $player = Get-Profile $copy Character Pilot
    $gun = Get-Profile $copy Weapon NeverMiss
    $pop = Get-Profile $copy Weapon killa
    Assert-Settings $player @{ MaxHealth=$case.Player } $case.Label
    Assert-Settings $pop @{ DamageAtCenter=$case.Chip; SelfDamageMultiplier=$case.Mult } $case.Label
    Assert-Settings $gun @{ DamageAtCenter=$case.Splash } $case.Label
    Assert-ContactDamage $player $gun $pop $case.Bot $case.Min $case.Label
}
foreach ($tinyHp in '0.00001','0.0001') {
    $source = Read-PracticeText ($popSource.Replace('MaxHealth=50.0',"MaxHealth=$tinyHp"))
    $pop = Get-Profile ($latin.GetString($source.Build('Tiny', $never, $source.Targets))) Weapon killa
    $chip = [decimal](Get-Setting $pop DamageAtCenter)
    Assert-That ($chip -gt 0 -and $chip * [decimal](Get-Setting $pop SelfDamageMultiplier) -ge [decimal]$tinyHp * 1.1d) "contact still pops $tinyHp HP after rounding"
}
Write-Output 'Checked mixed and tiny contact damage, including five-decimal rounding'
foreach ($invalid in 'MainVelocity=-1','MainVelocity=0','MainVelocitySetToMovementKeys=true','UpVelocity=1','AIMinTargDist=0','AIDamageReaction=true') {
    $bad = Read-PracticeText ($pulse -replace ("(?m)^" + $invalid.Split('=')[0] + "=[^\r\n]*"),$invalid)
    Assert-That (!$bad.IsStaticClicking -and !$bad.CanNeverMiss) "reject single move with $invalid"
}
foreach ($key in 'WeaponProfileNames','WeaponsProfileNames') {
    $single = Read-PracticeText ($popSource.Replace("$key=killa;;;;;;;", "$key="))
    $oneSlot = $latin.GetString($single.Build('Single', $never, $single.Targets))
    Assert-Settings (Get-Profile $oneSlot Weapon killa) @{ DamageAtCenter='5.5'; DamagePerShot='0.0' } "contact without $key"
    Assert-That ([regex]::Matches($oneSlot, '(?m)^Weapons?ProfileNames=killa;').Count -eq 1) "no extra contact slot without $key"
}
foreach ($ordinary in $popSource.Replace('Explosive=true','Explosive=false'), $popSource.Replace('ExplodesOnContactWithEnemy=true','ExplodesOnContactWithEnemy=false'),
    $popSource.Replace('SelfDamageMultiplier=10.0','SelfDamageMultiplier=0.0'), $popSource.Replace('Approach.abilmov','')) {
    $source = Read-PracticeText $ordinary
    $disarmed = $latin.GetString($source.Build('Ordinary', $never, $source.Targets))
    Assert-Disarmed $disarmed 'ordinary gun'
    Assert-That ((Get-Profile $disarmed Weapon killa) -ceq (Get-Profile $ordinary Weapon killa)) 'ordinary gun is unequipped without changing its damage'
    Assert-Settings (Get-Profile $disarmed Character Pilot) @{ MaxHealth='1.0' } 'ordinary Never Miss player'
}

# Separate the player's gun from a bot override and a character slot sharing it at different HP.
$mixed = $popSource.Replace('AddedBots=Ball.bot','AddedBots=Ball.bot;Large.bot').Replace('BB Gun;;;;;;;','killa;BB Gun').Replace('WeaponProfileNames=killa;;;;;;;','WeaponProfileNames=Auto') + $lf + @'
[Bot Profile]
Name=Large
CharacterProfile=Large
[Character Profile]
Name=Large
MaxHealth=100.0
MainBBRadius=10.0
WeaponProfileNames=killa;Auto
AbilityProfileNames=hurt thing.abilmelee
[Bot Profile]
Name=Unused
CharacterProfile=Tiny
WeaponsProfileNames=Auto
[Character Profile]
Name=Tiny
MaxHealth=0.01
MainBBRadius=1.0
WeaponProfileNames=Auto
'@
$mixedSource = Read-PracticeText $mixed
$mixedCopy = $latin.GetString($mixedSource.Build('Mixed', $never, $mixedSource.Targets))
$botGun = (Get-Setting (Get-Profile $mixedCopy Bot Ball) WeaponsProfileNames).Split(';')[0]
Assert-That ($botGun -and $botGun -ne 'killa' -and (Get-Profile $mixedCopy Weapon killa) -ceq (Get-Profile $mixed Weapon killa) -and
    (Get-Profile $mixedCopy 'Melee Ability' 'hurt thing') -ceq (Get-Profile $mixed 'Melee Ability' 'hurt thing')) 'shared weapon cloned and player melee unchanged'
Assert-Settings (Get-Profile $mixedCopy Weapon $botGun) @{ DamageAtCenter='0.02'; DamageAtEdge='0.02'; SelfDamageMultiplier='5500.0'; DamagePerShot='0.0' } 'strongest balloon pops despite weak helper'
Assert-Settings (Get-Profile $mixedCopy Character Large) @{ WeaponProfileNames="$botGun;" } 'only the cloned contact weapon remains'
Assert-Settings (Get-Profile $mixedCopy Character Dot) @{ WeaponProfileNames='' } 'bot override keeps contact, strips stray gun'
Assert-Settings (Get-Profile $mixedCopy Character Pilot) @{ MaxHealth='0.08'; WeaponProfileNames='NeverMiss;BB Gun'; HealthRegenPerSec='8.0' } 'weak helper sets player health'
Assert-Settings (Get-Profile $mixedCopy Weapon NeverMiss) @{ DamageAtCenter='0.009'; DamageAtEdge='0.009' } 'weak helper survives splash'
Assert-Settings (Get-Profile $mixedCopy Bot Unused) @{ WeaponsProfileNames='Auto' } 'unspawned bot keeps equipment'
Assert-Settings (Get-Profile $mixedCopy Character Tiny) @{ WeaponProfileNames='Auto' } 'unspawned character keeps equipment'

function Assert-PressureCopies($scenario, $original) {
    $player = Get-Setting $original PlayerProfile
    $slots = Get-Setting (Get-Profile $original Character $player) WeaponProfileNames
    $gun = $slots.Split(';')[0]
    $bots = @((Get-Setting $original AddedBots).Split(';') -replace '\.bot$' | Select-Object -Unique)
    foreach ($mode in 'Pressure','Pressure Never Miss','Pressure Shrink Never Miss') {
        $edit = [ScenarioTweaker.Change]::new()
        $edit.Pressure = $true; $edit.NeverMiss = $mode.Contains('Never Miss'); $edit.Shrink = $mode.Contains('Shrink')
        $copy = $latin.GetString($scenario.Build('Test', $edit, $scenario.Targets))
        $label = "$($scenario.Name) / $mode"
        Assert-MapData $original $copy $edit $label
        $expected = if ($edit.NeverMiss) { $slots -replace '^[^;]*','NeverMiss' } else { $slots }
        Assert-Settings (Get-Profile $copy Character $player) @{ WeaponProfileNames=$expected } "$label player"
        Assert-That ((Get-Profile $copy Weapon $gun) -ceq (Get-Profile $original Weapon $gun)) "$label keeps the original gun"
        foreach ($shared in $scenario.Targets | Where-Object SharedWithPlayer) {
            Assert-Settings (Get-Profile $copy Character "$($shared.Name) Target") @{ WeaponProfileNames='' } "$label split target"
            if ($shared.Name -ne $player) {
                $originalSlots = Get-Setting (Get-Profile $original Character $shared.Name) WeaponProfileNames
                Assert-Settings (Get-Profile $copy Character $shared.Name) @{ WeaponProfileNames=$originalSlots } "$label alternate player"
            }
        }
        $steps = @()
        if ($edit.Shrink) {
            $rotation = (Get-Setting $copy AddedBots).Split(';')[0] -replace '\.rot$',''
            $steps = (Get-Setting (Get-Profile $copy 'Bot Rotation' $rotation) ProfileNames).Split(';')
            Assert-That (($steps | Select-Object -Unique).Count -eq 10) "$label has ten distinct steps"
        }
        foreach ($name in $bots + $steps) {
            $bot = Get-Profile $copy Bot $name
            $target = Get-Setting $bot CharacterProfile
            Assert-Settings (Get-Profile $copy Character $target) @{ WeaponProfileNames='' } "$label target $target"
            $template = if ($name -in $steps) { $bots[0] } else { $name }
            if ($edit.NeverMiss -or (Get-Profile $original Bot $template) -cmatch '(?m)^WeaponsProfileNames=') {
                Assert-Settings $bot @{ WeaponsProfileNames='' } "$label bot $name"
            } else {
                Assert-That ($bot -cnotmatch '(?m)^WeaponsProfileNames=') "$label leaves absent bot weapon slots absent"
            }
        }
    }
    Write-Output "Checked Pressure with and without Never Miss and all ten Shrink steps on $($scenario.Name)"
}
$armed = "AddedBots=Twin.bot;Ball.bot$lf" + $sample.Replace($title,'Synthetic armed shared player').Replace('Name=Dot',"Name=Dot$($lf)WeaponProfileNames=Auto;BB Gun") + $lf + @'
[Bot Profile]
Name=Twin
CharacterProfile=Pilot
WeaponsProfileNames=BB Gun;Auto
'@
$armedSource = Read-PracticeText $armed
Assert-PressureCopies $armedSource $armed
Assert-Disarmed ($latin.GetString($armedSource.Build('Shared', $never, $armedSource.Targets))) 'SharedWithPlayer'

$modes = 'Vbr','Pressure','Adaptive','Shrink','Pokeball','Bardpill'
foreach ($mode in $modes) {
    $edit = [ScenarioTweaker.Change]::new()
    $edit.$mode = $true
    Assert-That ($edit.HasStaticMode -and !$edit.IsNothing -and $static."Can$mode") "$mode is a standalone edit"
    Assert-ModeRefused $twoSpeeds $edit "moving $mode"
    $textOnly = $latin.GetString($sharedSource.Build('Split', $edit, [ScenarioTweaker.Target[]]@($dot)))
    $botGun = if ($mode -eq 'Pressure') { '' } else { 'BB Gun' }
    Assert-That (!(Read-PracticeText $textOnly).Targets.SharedWithPlayer.Contains($true) -and
        (Get-Setting (Get-Profile $textOnly Character 'Pilot Target') WeaponProfileNames) -ceq $botGun) "$mode isolates the player even with the shared bot unticked"
    foreach ($combine in $false,$true) {
        $edit.NeverMiss = $combine
        if ($mode -eq 'Bardpill' -and $combine) {
            Assert-ModeRefused $static $edit 'Bardpill with Never Miss'
            continue
        }
        $written = $latin.GetString($static.Build('Variant', $edit, $static.Targets))
        $variant = Read-PracticeText $written
        Assert-That ($variant."Already$mode" -and !$variant."Can$mode" -and $variant.AlreadyNeverMiss -eq $combine -and
            (Fixed-Settings $written) -ceq (Fixed-Settings $sample) -and (Get-Profile $written Weapon 'BB Gun') -ceq $originalGun) "$mode with Never Miss=$combine reloads without changing scoring, timer or original gun"
        $duplicate = [ScenarioTweaker.Change]::new(); $duplicate.$mode = $true
        Assert-ModeRefused $variant $duplicate "duplicate $mode"
        if ($combine) { Assert-Hitbox (Get-Profile $written Character Dot) $mode }
        $gunCount = 2 + [int]($mode -eq 'Pressure') + [int]($combine -or $mode -in 'Bardpill','Pokeball')
        Assert-That ([regex]::Matches($written,'(?m)^\[Weapon Profile\]').Count -eq $gunCount) "$mode never clones the player weapon twice"
        switch ($mode) {
            Vbr {
                Assert-Settings (Get-Profile $written Dodge Tweaker_VBR) @{ ToggleLeftRight='true'; ToggleForwardBack='false'; MinLRTimeChange='0.125'; MaxLRTimeChange='0.125'; CounterStrafeOnCollision='false' } 'VBR dodge'
                Assert-Settings (Get-Profile $written Character Dot) @{ MaxSpeed='105.0'; FlightVelocityUp='105.0'; FlightVelocityDown='105.0'; Acceleration='1600.0'; Friction='64.0'; IsFlyer='true'; Gravity='0.0' } 'VBR target'
            }
            Pressure {
                Assert-Settings (Get-Profile $written Weapon Tweaker_Pressure_650ms) @{ DelayAfterSpawn='0.65'; Radius='3.0'; DamageAtCenter='10.0'; DamageAtEdge='10.0'; SelfDamageMultiplier='1.0'; Explosive='true' } 'timed weapon'
                Assert-Settings (Get-Profile $written 'Weapon Ability' Tweaker_Pressure) @{ WeaponProfile='Tweaker_Pressure_650ms'; ChargesOnSpawn='1.0'; AIReuseTimer='0.01'; AIUseOutOfCombat='true' } 'timed ability'
                Assert-Settings (Get-Profile $written Character Dot) @{ AbilityProfileNames='Spark.abilwep;Tweaker_Pressure.abilwep'; BlockSelfDamage='false' } 'timed target'
            }
            Adaptive {
                Assert-Settings (($written -split '(?m)^\[',2)[0]) @{ IsTargetSizeActive='true'; IsHeightLocked='false'; PerformanceMetricType='Accuracy'; TargetSizeBaseMultiplier='1.0'; MinTargetSizeMultiplier='0.5'; MaxTargetSizeMultiplier='1.5'; PerformanceTarget='0.95'; PerformanceThreshold='0.01'; AdjustmentRate='0.05'; AdjustmentInterval='1.5' } 'adaptive header'
            }
            Shrink { Assert-That ((Get-Setting $written AddedBots) -ceq 'Tweaker_Shrink.rot') 'missing AddedBots gets one rotation' }
            Pokeball {
                $primaryName = if ($combine) { 'NeverMiss' } else { 'Tweaker_Pokeball' }
                Assert-Settings (Get-Profile $written Weapon $primaryName) @{ DamagePerShot='0.2'; DamageAtMaxRange='0.2'; TimeBetweenShots='0.01'; Category='FullyAuto'; MagazineMax='0'; AmmoReloadedOnKill='0' } 'Pokeball weapon'
                Assert-That ($variant.HitsFor(1) -eq 5 -and $variant.KillTime(1) -eq 0.04) 'Pokeball takes five hits'
            }
            Bardpill {
                Assert-Settings (Get-Profile $written Weapon Tweaker_Bardpill) @{ Category='SemiAuto'; MagazineMax='4'; AmmoPerShot='1'; AmmoReloadedOnKill='1'; ReloadTimeFromEmpty='5.0'; ReloadTimeFromPartial='5.0'; CancelReloadOnKill='false' } 'Bardpill weapon'
            }
        }
    }
}
foreach ($pair in @(@('Adaptive','Shrink'), @('Pokeball','Bardpill'))) {
    $invalid = [ScenarioTweaker.Change]::new()
    foreach ($mode in $pair) { $invalid.$mode = $true }
    Assert-ModeRefused $static $invalid ($pair -join ' and ')
}
$order = [ScenarioTweaker.Change]::new()
foreach ($mode in $modes + 'NeverMiss') { $order.$mode = $true }
$order.Size = 0.8; $order.Speed = 1.2; $order.Health = 2; $order.Regen = 0.1
Assert-That ($static.SuggestName($order) -ceq "$title 20% Smaller 20% Faster VBR Pressure Adaptive Shrink Pokeball Bardpill Never Miss 200% HP 10% Regen") 'all suffixes in canonical order'

$fixture = @'
AddedBots=Helper.bot;First.bot;Ball.bot;first.BOT
BotCharacters=Helper.bot;Ball.bot;First.bot
'@ + $lf + $sample + $lf + @'
[Bot Profile]
Name=Helper
CharacterProfile=Moving
DisableScoring=TRUE
[Character Profile]
Name=Moving
MaxHealth=900.0
MainBBRadius=22.0
MaxSpeed=3000.0
[Bot Profile]
Name=First
CharacterProfile=Big
[Character Profile]
Name=Big
MaxHealth=20.0
MaxSpeed=0.0
MainBBType=Spheroid
MainBBRadius=10.0
MainBBHeight=20.0
ProjBBRadius=85.0
[Bot Profile]
Name=Template
CharacterProfile=Unused
[Character Profile]
Name=Unused
MainBBRadius=13.0
MaxHealth=0.1
AbilityProfileNames=Burst.abilwep
[Weapon Ability Profile]
Name=Burst
WeaponProfile=Unused bomb
[Weapon Profile]
Name=Unused bomb
Explosive=true
SelfDamageMultiplier=1.0
[Dodge Profile]
Name=tweaker_vbr
[Weapon Profile]
Name=Tweaker_Pressure_650ms
[Weapon Ability Profile]
Name=Tweaker_Pressure
[Bot Rotation Profile]
Name=Tweaker_Shrink
ProfileNames=Template
'@
$source = Read-PracticeText $fixture
Assert-That ($source.CanShrink -and $source.CanVbr -and $source.CanPressure -and $source.Targets.Count -eq 4 -and
    @($source.Targets | Where-Object Selected).Count -eq 4) 'classification ignores disabled helpers and templates without changing UI selection'
Assert-That (!(Read-PracticeText ($fixture.Replace('DisableScoring=TRUE','DisableScoring=false'))).IsStaticClicking) 'a scored moving helper blocks all static edits'
$rotSource = Read-PracticeText ($fixture.Replace('Helper.bot;First.bot;Ball.bot;first.BOT','Tweaker_Shrink.rot'))
Assert-That ($rotSource.AlreadyPressure -and $rotSource.AlreadyShrink -and $rotSource.CanNeverMiss) 'rotation resolves an explosive target by name'
$order.Adaptive = $order.Bardpill = $false
$stack = $latin.GetString($source.Build('Stack', $order, $source.Targets))
$reloadStack = Read-PracticeText $stack
Assert-That ($reloadStack.AlreadyPressure -and $reloadStack.AlreadyVbr -and $reloadStack.AlreadyShrink -and $reloadStack.AlreadyPokeball -and
    $reloadStack.AlreadyNeverMiss -and $reloadStack.Targets.Count -eq 14 -and (Fixed-Settings $stack) -ceq (Fixed-Settings $fixture)) 'full stack reloads with correct flags and scoring'
Assert-Settings $stack @{ AddedBots='Helper.bot;Tweaker_Shrink2.rot;Tweaker_Shrink2.rot;Tweaker_Shrink2.rot'; BotCharacters='Helper.bot;Ball.bot;First.bot;Tweaker_Shrink2.rot' } 'spawn slots'
$rotation = Get-Profile $stack 'Bot Rotation' Tweaker_Shrink2
Assert-Settings $rotation @{ ProfileNames=((1..10 | ForEach-Object { "First_S$_" }) -join ';'); ProfileWeights=(@('1.0') * 10 -join ';'); Randomized='false'; AllowRepeatEntries='true' } 'shrink sequence'
Assert-Settings (Get-Profile $stack Weapon Tweaker_Pressure_650ms2) @{ DamageAtEdge='80.0'; DamageAtCenter='80.0'; Radius='3.0' } 'pressure uses maximum final scored HP'
Assert-Settings (Get-Profile $stack Weapon NeverMiss) @{ DamagePerShot='0.2'; DamageAtMaxRange='0.2'; DamageAtCenter='0.05'; Category='FullyAuto' } 'Pokeball uses original scored HP, splash uses all final HP'
Assert-Settings (Get-Profile $stack Character Pilot) @{ MaxHealth='0.1'; WeaponProfileNames='NeverMiss;;;;;;;' } 'final player HP and slots'
foreach ($other in 'Helper','Template') {
    Assert-That ((Get-Profile $stack Bot $other) -ceq (Get-Profile $fixture Bot $other)) "unchanged $other behavior"
}
Assert-That ((Get-Setting (Get-Profile $stack Character Unused) AbilityProfileNames) -ceq 'Burst.abilwep' -and
    !(Get-Setting (Get-Profile $stack Character Moving) AbilityProfileNames)) 'no Pressure ability on helpers or templates'
$factors = 1.30,1.20,1.10,1.00,0.90,0.82,0.74,0.66,0.58,0.50
foreach ($i in 1..10) {
    $step = Get-Profile $stack Character "Big_S$i"
    Assert-That ([Math]::Abs([double](Get-Setting $step MainBBRadius) - 8 * $factors[$i-1]) -lt 0.00001) "step $i scales final size"
    Assert-Settings $step @{ MaxSpeed='126.0'; MaxHealth='40.0'; HealthRegenPerSec='4.0'; AbilityProfileNames='Tweaker_Pressure2.abilwep' } "step $i"
    Assert-Settings (Get-Profile $stack Bot "First_S$i") @{ CharacterProfile="Big_S$i"; DodgeProfileNames='Tweaker_VBR2'; DodgeProfileWeights='1.0'; NoDodging='false'; UseWeapons='true'; NoAiming='false'; UseAbilityFrequency='1.0' } "step $i bot"
}
foreach ($target in $reloadStack.Targets) { Assert-Hitbox ($stack.Substring($target.Start, $target.Length)) $target.Name }
Write-Output 'Checked 6 generators, supported Never Miss combinations, invalid pairs, spawn slots, collisions and all 10 inherited Shrink steps'

$combo = [ScenarioTweaker.Change]::new()
$combo.Vbr = $combo.Pressure = $combo.Shrink = $combo.NeverMiss = $true
foreach ($nl in "`n","`r`n") {
    $ending = if ($nl -eq $lf) { '' } else { "$nl$nl" }
    $map = "[Map Data] `t$nl{" + $nl + '  "name": "caf' + [char]0xe9 + ' [Weapon Profile]", "points": [1,2]' + $nl + '}' + $ending
    $inputText = $sample.Replace($lf, $nl) + $nl + $map
    $raw = [Text.Encoding]::UTF8.GetBytes($inputText)
    $mapped = [ScenarioTweaker.Scenario]::new($raw)
    $label = "JSON map with $($nl.Length)-byte newline"
    foreach ($edit in $never,$combo,$order) {
        $copy = $latin.GetString($mapped.Build('Map test', $edit, $mapped.Targets))
        Assert-MapData ($latin.GetString($raw)) $copy $edit $label
        $plain = $latin.GetString($static.Build('Map test', $edit, $static.Targets)).TrimEnd().Replace($lf, $nl)
        $expected = $plain + $nl + $nl + $latin.GetString([Text.Encoding]::UTF8.GetBytes($map))
        Assert-That ($copy.Equals($expected, [StringComparison]::Ordinal)) "$label all profiles in order, one blank line before the map"
    }
}
function New-BotEdit($target, $size = 1, $speed = 1, $health = 1, $regen = -1) {
    [ScenarioTweaker.TargetEdit]@{ Target=$target; Change=@{ Size=$size; Speed=$speed; Health=$health; Regen=$regen } }
}

# Reverse the character order so file order cannot accidentally pass the rotation check.
function New-Rotation($names, $characters) {
    $text = "Name=Practice$lf" + "Timelimit=54.00$lf" + "Timescale=0.90$lf" + "AddedBots=Shuffle.rot$lf" +
        "[Bot Rotation Profile]$lf" + "Name=Shuffle$lf" + "ProfileNames=$($names -join ';')$lf"
    for ($i = $names.Count - 1; $i -ge 0; $i--) {
        $text += "[Bot Profile]$lf" + "Name=$($names[$i])$lf" + "CharacterProfile=$($characters[$i])$lf"
    }
    foreach ($charName in ($characters | Select-Object -Unique | Sort-Object -Descending)) {
        $text += "[Character Profile]$lf" + "Name=$charName$lf" + "MainBBRadius=40$lf" + "MainBBHeight=200$lf" +
            "MaxSpeed=1500$lf" + "Gravity=100$lf" + "Acceleration=16000$lf" + "MaxHealth=50$lf"
        if ($charName -like '*blink*') { $text += "AbilityProfileNames=;Blink.abilmov;;Blink.abilwep;$lf" }
    }
    $text + "[Movement Ability Profile]$lf" + "Name=Blink$lf" + "MainVelocity=15000.0$lf" + "UpVelocity=250.0$lf" +
        "[Map Data]$lf" + '{"geometry":[]}'
}

$identity = [ScenarioTweaker.Change]::new()
$vgsBots = 'VGS Close Long','VGS Far Fast','VGS Close Fast','VGS Far Long'
$plazaBots = 'fast strafes blink','long strafe ufo blink','air1_UFO','ufo slow','air1F_far_long','air1F_close_long'
$vgsText = New-Rotation $vgsBots @('VGS close long','VGS Far Fast','VGS Close Fast','VGS Far Long')
$plazaText = New-Rotation $plazaBots @('air1_UFO blink','air1_UFO blink fast','air1_UFO','air ufo nonF','air1_fast','air1_fast')

function Assert-Vgs($s, $original) {
    $bots = $s.Targets
    Assert-That (($bots.BotName -join ';') -ceq ($vgsBots -join ';') -and $bots[0].Name -ceq 'VGS close long') "$($s.Name) VGS rotation and original display name"
    $edits = [ScenarioTweaker.TargetEdit[]]@((New-BotEdit $bots[0] -size 1.5), (New-BotEdit $bots[1] -speed 1.2))
    $name = $s.SuggestName($identity, $edits)
    $bytes = $s.Build($name, $identity, $edits)
    $again = [ScenarioTweaker.Scenario]::new($bytes)
    $copy = $latin.GetString($bytes)
    $summary = 'VGS Close Long 50% Bigger, VGS Far Fast 20% Faster'
    Assert-That ($name -ceq "$($s.Name) - $summary" -and $again.Description.Contains("Bots: $summary (Edited copy of ") -and
        $again.MadeByTweaker -and $again.Name -ceq $name) 'VGS name, both edits and final credit'
    Assert-MapData $original $copy $identity $s.Name
    $first = $again.Targets[0]; $second = $again.Targets[1]
    Assert-That ($first.Radius -eq 1.5 * $bots[0].Radius -and $first.Height -eq 1.5 * $bots[0].Height -and $first.Speed -eq $bots[0].Speed -and
        $second.Speed -eq 1.2 * $bots[1].Speed -and $second.Radius -eq $bots[1].Radius -and $second.Height -eq $bots[1].Height) 'VGS bot 1 size only and bot 2 speed only'
    foreach ($k in 'Gravity','Acceleration') {
        $factor = if ($k -eq 'Gravity') { 1.44 } else { 1.2 }
        $old = [double](Get-Setting (Get-Profile $original Character $second.CharacterName) $k)
        $new = [double](Get-Setting (Get-Profile $copy Character $second.CharacterName) $k)
        Assert-That ($old -gt 0 -and $new -eq $old * $factor) "VGS scales $k"
    }
    foreach ($i in 2,3) {
        $a = $bots[$i]; $b = $again.Targets[$i]
        Assert-That ($original.Substring($a.Start,$a.Length).Equals($copy.Substring($b.Start,$b.Length)) -and
            (Get-Profile $original Bot $a.BotName).Equals((Get-Profile $copy Bot $b.BotName))) "VGS unchanged bot and character $i"
    }
    Write-Output "Checked VGS rotation, independent size and speed, bytes, map and credit on $($s.Name)"
}

function Assert-Plaza($s, $original, $far, $close) {
    $bots = $s.Targets
    $a = $bots | Where-Object BotName -eq $far
    $b = $bots | Where-Object BotName -eq $close
    Assert-That ($a.Name -ceq $far -and $b.Name -ceq $close -and $a.Start -eq $b.Start -and $a.CharacterName -ceq 'air1_fast') 'two independent rows share one original profile'
    $edits = [ScenarioTweaker.TargetEdit[]]@((New-BotEdit $a -size 1.5))
    Assert-That ($s.SuggestName($identity, $edits).Contains("$far 50% Bigger")) 'single changed bot gets a specific name'
    foreach ($rate in 1,1.2) {
        if ($rate -ne 1) { $edits += New-BotEdit $b -speed $rate }
        $bytes = $s.Build('Independent', $identity, [ScenarioTweaker.TargetEdit[]]$edits)
        $copy = $latin.GetString($bytes)
        Assert-MapData $original $copy $identity $s.Name
        $again = [ScenarioTweaker.Scenario]::new($bytes)
        $left = $again.Targets | Where-Object BotName -eq $far
        $right = $again.Targets | Where-Object BotName -eq $close
        Assert-That (($again.Targets.BotName -join ';') -ceq ($bots.BotName -join ';') -and $left.CharacterName -ne $right.CharacterName -and
            $left.Radius -eq 1.5 * $a.Radius -and $left.Speed -eq $a.Speed -and $right.Radius -eq $b.Radius -and
            $right.Speed -eq $b.Speed * $rate -and [regex]::Matches($copy,'(?m)^\[Character Profile\]').Count -eq
            1 + [regex]::Matches($original,'(?m)^\[Character Profile\]').Count) "$far and $close reload independently at speed $rate"
        if ($rate -eq 1) {
            Assert-That ($right.CharacterName -ceq 'air1_fast' -and (Get-Setting (Get-Profile $copy Bot $far) CharacterProfile) -ceq $left.CharacterName -and
                (Get-Profile $copy Character air1_fast).Equals((Get-Profile $original Character air1_fast))) 'omitted sibling retains exact original character'
            foreach ($bot in $bots | Where-Object BotName -ne $far) {
                Assert-That ((Get-Profile $copy Bot $bot.BotName).Equals((Get-Profile $original Bot $bot.BotName))) "unchanged binding for $($bot.BotName)"
            }
        }
    }
    $uniform = [ScenarioTweaker.Change]@{ Speed=1.2 }
    $allEdits = [ScenarioTweaker.TargetEdit[]]@($bots | ForEach-Object { New-BotEdit $_ -speed 1.2 })
    $plain = $latin.GetString($s.Build('Uniform', $identity, $allEdits))
    Assert-That ($s.SuggestName($identity,$allEdits) -ceq $s.SuggestName($uniform) -and
        $plain.Equals($latin.GetString($s.Build('Uniform',$uniform,$bots))) -and
        [regex]::Matches($original,'(?m)^\[').Count -eq [regex]::Matches($plain,'(?m)^\[').Count) 'uniform edits keep original API and section count'
    if ($bots.Count -eq 6) {
        Assert-That (($bots.BotName -join ';') -ceq ($plazaBots -join ';')) 'six bots in exact rotation order'
        $single = [ScenarioTweaker.TargetEdit[]]@((New-BotEdit $bots[0] -speed 1.2))
        $copy = $latin.GetString($s.Build('Blink test',$identity,$single))
        Assert-MapData $original $copy $identity $s.Name
        $old = Get-Setting (Get-Profile $original Character $bots[0].CharacterName) AbilityProfileNames
        $slots = Get-Setting (Get-Profile $copy Character $bots[0].CharacterName) AbilityProfileNames
        Assert-That ($slots -ceq $old.Replace('Blink.abilmov','Blink 2.abilmov') -and
            (Get-Profile $copy Character $bots[1].CharacterName).Equals((Get-Profile $original Character $bots[1].CharacterName))) 'only the first Blink slot changes, preserving other abilities and separators'
        Assert-Settings (Get-Profile $copy 'Movement Ability' Blink) @{ MainVelocity='15000.0' } 'original Blink'
        Assert-Settings (Get-Profile $copy 'Movement Ability' 'Blink 2') @{ MainVelocity='18000.0' } 'cloned Blink'
        Assert-Settings (Get-Profile $plain 'Movement Ability' Blink) @{ MainVelocity='18000.0' } 'uniform Blink'
    }
    Write-Output "Checked $($bots.Count) bots, split and uniform edits on $($s.Name)"
}

Assert-Vgs (Read-PracticeText $vgsText) $vgsText
Assert-Plaza (Read-PracticeText $plazaText) $plazaText 'air1F_far_long' 'air1F_close_long'
$long = Read-PracticeText ($vgsText.Replace('Practice', ('Long title ' * 10).Trim()))
$custom = [ScenarioTweaker.TargetEdit[]]@((New-BotEdit $long.Targets[0] -size 1.5), (New-BotEdit $long.Targets[1] -speed 1.2))
$suggested = $long.SuggestName($identity,$custom)
Assert-That ($suggested.Length -le 100 -and $suggested -cmatch '^(Long title )+(Long )?Custom \(2 bots\)$') 'long title falls back at word boundaries'
$withPlayer = "PlayerProfile=air1_fast$lf" + $plazaText.Replace("Name=air1_fast$lf","Name=air1_fast$lf" + "AbilityProfileNames=Blink.abilmov;;$lf")
$players = Read-PracticeText $withPlayer
$edits = [ScenarioTweaker.TargetEdit[]]@((New-BotEdit $players.Targets[4] -speed 1.2), (New-BotEdit $players.Targets[5] -speed 0.8))
$copy = $latin.GetString($players.Build('Split twice',$identity,$edits))
Assert-MapData $withPlayer $copy $identity 'shared player and two speeds'
Assert-That ((Get-Profile $withPlayer Character air1_fast).Equals((Get-Profile $copy Character air1_fast))) 'player character unchanged'
foreach ($i in 4,5) {
    $charName = Get-Setting (Get-Profile $copy Bot $players.Targets[$i].BotName) CharacterProfile
    $ability = (Get-Setting (Get-Profile $copy Character $charName) AbilityProfileNames).Split('.')[0]
    $rate = $edits[$i-4].Change.Speed
    $dash = Get-Profile $copy 'Movement Ability' $ability
    Assert-That ($ability -ne 'Blink' -and [double](Get-Setting $dash MainVelocity) -eq 15000 * $rate -and
        [double](Get-Setting $dash UpVelocity) -eq 250 * $rate) "player-safe character and ability at speed $rate"
}
$duoText = "AddedBots=Ball.bot;Twin.bot$lf" + $sample + "$lf[Bot Profile]$lf" + "Name=Twin$lf" + "CharacterProfile=Dot$lf[Map Data]$lf{}"
$duo = Read-PracticeText $duoText
$edits = [ScenarioTweaker.TargetEdit[]]@((New-BotEdit $duo.Targets[0] -size 1.5), (New-BotEdit $duo.Targets[1] -speed 1.2 -health 2 -regen 0.5))
$stacked = [ScenarioTweaker.Change]@{ Vbr=$true; NeverMiss=$true; Pressure=$true }
$bytes = $duo.Build('Stacked',$stacked,$edits)
$copy = $latin.GetString($bytes)
$again = [ScenarioTweaker.Scenario]::new($bytes)
Assert-MapData $duoText $copy $stacked 'per-bot static modes'
Assert-Settings (Get-Profile $copy Weapon NeverMiss) @{ Radius='1000000.0' } 'per-bot Never Miss'
Assert-That ($again.AlreadyNeverMiss -and $again.AlreadyPressure -and $again.AlreadyVbr -and
    $again.Targets[0].Radius -eq 27 -and $again.Targets[0].Speed -eq 105 -and
    $again.Targets[1].Radius -eq 18 -and $again.Targets[1].Speed -eq 126 -and
    $again.Targets[1].Health -eq 2 -and $again.Targets[1].Regen -eq 1) 'split profiles retain individual VBR, size, HP and regen with Pressure and Never Miss'
foreach ($bot in $again.Targets) { Assert-Hitbox (Get-Profile $copy Character $bot.CharacterName) $bot.Name }
$stacked.Shrink = $true
$copy = $latin.GetString($duo.Build('Both sequences',$stacked,$edits))
$slots = (Get-Setting $copy AddedBots).Split(';')
Assert-That ($slots.Count -eq 2 -and $slots[0] -ne $slots[1] -and
    $duoText.Substring($mapHeader.Match($duoText).Index).Equals($copy.Substring($mapHeader.Match($copy).Index))) 'separate Shrink rotations precede the original map'
foreach ($i in 0,1) {
    $rotation = Get-Profile $copy 'Bot Rotation' ($slots[$i] -replace '\.rot$','')
    $steps = (Get-Setting $rotation ProfileNames).Split(';')
    $step = Get-Profile $copy Bot $steps[3]
    $char = Get-Profile $copy Character (Get-Setting $step CharacterProfile)
    Assert-That ($steps.Count -eq 10 -and [double](Get-Setting $char MainBBRadius) -eq $again.Targets[$i].Radius -and
        [double](Get-Setting $char MaxSpeed) -eq $again.Targets[$i].Speed -and [double](Get-Setting $char MaxHealth) -eq $again.Targets[$i].Health) "Shrink keeps final stats for bot $i"
    Assert-Hitbox $char "Shrink step bot $i"
}
Write-Output 'Checked shared player, independent movement abilities, per-bot VBR, Pressure, Never Miss and Shrink rotations'

# A broken older copy may point at a weapon appended inside the map payload.
$broken = Read-PracticeText ($sample.Replace('BB Gun;;;;;;;','NeverMiss') + "`n[Map Data]`n{}`n[Weapon Profile]`nName=NeverMiss`nDamagePerShot=9")
Assert-That (!$broken.IsStaticClicking -and $broken.Damage -eq 0) 'profile lookup stops at [Map Data] even in an older damaged copy'
Write-Output 'Checked JSON map bytes and profile order with LF and CRLF, with and without a final newline'

$change = New-Object ScenarioTweaker.Change
$change.Size = 1.5; $change.Speed = 0.8
$allowed = '^(Name|Description|(Main|Proj)BB(Height|Radius|HeadRadius|HeadOffset)|MaxSpeed|MaxCrouchSpeed|MaxAirSpeed|StopSpeed|StopSpeedThreshold|(Crouching|Air)?Acceleration|BrakingDeceleration|Gravity|JumpVelocity(Min|Max)?|AirJumpVelocity|TerminalVelocity|Flight(Velocity|Accel)(Up|Down)|JetpackThrust|JetpackMaxZVelocity|MainVelocity|UpVelocity)='
$none = 0; $wrapped = 0; $compared = 0; $split = 0; $bounces = 0; $dash = 0
$eligible = 0; $existing = 0; $variants = 0; $combos = 0; $rangeChecks = 0
$mapChecks = 0; $jsonChecks = 0
foreach ($item in $list) {
    $raw = [IO.File]::ReadAllBytes($item.Path)
    $s = [ScenarioTweaker.Scenario]::new($raw)
    # Wrapped files carry a length-prefixed scenario followed by unrelated wrapper bytes.
    $original = if ($s.WasWrapped) { $latin.GetString($raw, 12, [BitConverter]::ToInt32($raw, 8)) } else { $latin.GetString($raw) }
    $picked = [ScenarioTweaker.Target[]]@($s.Targets | Where-Object Selected)
    if ($picked.Count -eq 0) { $none++; Write-Output "no target ticked by default: $($s.Name)" }

    $same = $latin.GetString($s.Build('X', (New-Object ScenarioTweaker.Change), $picked)) -split "`n"
    switch ($s.Name) {
        'Aimerz+ VGS Easy S1' { Assert-Vgs $s $original }
        'Ground Plaza Sparky v3 Easy' { Assert-Plaza $s $original 'air1F_far_long' 'air1F_close_long' }
        'Ground Plaza Voltaic Easy' { Assert-Plaza $s $original 'air1F_far_short' 'air1F_close_short' }
        'VT 1w3ts Intermediate S5' { Assert-That ($s.CanNeverMiss -and $s.IsStaticClicking -and !$s.AlreadyNeverMiss) 'real VT static clicking' }
        '1wall6targets TE NeverMiss' { Assert-That ($s.AlreadyNeverMiss -and $s.IsStaticClicking) 'real NeverMiss static clicking' }
        'Smoothsphere' { Assert-That (!$s.IsStaticClicking -and !$s.CanNeverMiss) 'moving real Smoothsphere' }
        '1wall6targets TE' { Assert-That (!$s.AlreadyPressure -and $s.CanPressure) 'unspawned target_250ms is ignored' }
        '1w1ts flick pressure' { Assert-That ($s.CanNeverMiss -and $s.Targets.Count -gt 1) 'real moving helper disabled for scoring' }
        { $_ -in 'VT PulseShot Valorant','VT PulseShot Valorant 20% Bigger','VT PulseShot Valorant Faster','1w2ts PulseShot','PulseShot Valorant Adapt' } {
            Assert-PulseShot $s $original ($s.Name -ne 'PulseShot Valorant Adapt')
        }
        { $_ -in 'Tile Frenzy','1wall 6targets extra small','Gridshot Ultimate','rx 1w4ts vbr','rx 1w4ts vbr Varied','cA voxTSs smaller' } {
            Assert-PressureCopies $s $original
        }
        { $_ -in 'Pokeball Frenzy Auto Wide Wall 4 Targets Small','Pokeball 1w4ts 30%' } {
            Assert-That ($s.AlreadyPokeball -and $s.HoldToFire -and $s.CanNeverMiss -and !$s.CanBardpill) "real automatic $($s.Name)"
        }
        { $_ -in '1w4t_vbr Raspberry','rx 1w4ts vbr','rx 1w4ts vbr Varied','uv VBR Micro 2ts' } {
            Assert-That ($s.AlreadyVbr -and $s.CanNeverMiss -and !$s.CanVbr) "real VBR $($s.Name)"
        }
        { $_ -in 'Pressure Aiming - 7 Targets','Pressure Aiming - 10 Targets','fuglaaPressure','fuglaaPressure 6 Sphere Hipfire','1w5t smallflicks - Pressure Aiming' } {
            Assert-That ($s.CanNeverMiss -and $s.AlreadyPressure -and !$s.CanShrink -and !$s.CanVbr -and !$s.CanPressure) "real Pressure $($s.Name)"
        }
        { $_ -in '1w4t shrink','6 Sphere Hipfire Shrink' } { Assert-That ($s.AlreadyShrink -and !$s.CanShrink -and $s.CanNeverMiss) "real rotation $($s.Name)" }
        'ww3t Voltaic Bardpill 50% smaller' { Assert-That ($s.AlreadyBardpill -and !$s.CanBardpill -and $s.CanNeverMiss) 'real Bardpill' }
        'Valorant Fourshot Adaptive Medium' { Assert-That ($s.AlreadyAdaptive -and !$s.CanAdaptive -and $s.CanNeverMiss) 'real Adaptive' }
        { $_ -match 'Pasu|Deadlock Overhead|mccoyfrozentrack|Reactive Flick|Skeet Tracking|Piano Tiles|^Controlsphere$' } {
            Assert-That (!$s.IsStaticClicking -and !$s.CanNeverMiss) "reject moving $($s.Name)"
        }
    }
    if ($s.AlreadyNeverMiss) { $existing++; Assert-Refused $s $s.Name }
    foreach ($mode in $modes) {
        if (!$s."Can$mode") { continue }
        $variantEdit = [ScenarioTweaker.Change]::new()
        $variantEdit.$mode = $true
        $variantEdit.NeverMiss = $s.CanNeverMiss -and $mode -ne 'Bardpill'
        $variantBytes = $s.Build('Variant', $variantEdit, $picked)
        $variantText = $latin.GetString($variantBytes)
        Assert-MapData $original $variantText $variantEdit "$($s.Name) / $mode"
        $variant = [ScenarioTweaker.Scenario]::new($variantBytes)
        Assert-That ($variant."Already$mode" -and !$variant."Can$mode" -and
            $variant.AlreadyNeverMiss -eq ($variantEdit.NeverMiss -or $s.AlreadyNeverMiss) -and
            (Fixed-Settings $variantText) -ceq (Fixed-Settings ($same -join $lf))) "$($s.Name) reloads $mode and keeps scoring, clock and Never Miss"
        $variants++
    }
    if ($s.CanNeverMiss) {
        $eligible++
        $built = $s.Build('X', $never, $picked)
        $again = [ScenarioTweaker.Scenario]::new($built)
        Assert-That ($again.IsStaticClicking -and $again.HoldToFire -eq $s.HoldToFire -and $again.AlreadyNeverMiss -and !$again.CanNeverMiss -and $again.MadeByTweaker -and $again.Damage -eq $s.Damage -and
            $again.ShotGap -eq $s.ShotGap) "$($s.Name) keeps damage and timing, reloads as Never Miss"
        $copyText = $latin.GetString($built)
        $before = $rangeChecks
        Assert-MapData $original $copyText $never "$($s.Name) / Never Miss" -CheckRange
        if ((Get-Setting $original MapName) -like '*.json') {
            Assert-That ($rangeChecks -eq $before + 1) "$($s.Name) checked JSON geometry"
        }
        if ($s.CanVbr -and $s.CanPressure -and $s.CanShrink) {
            $combined = $latin.GetString($s.Build('Combined', $combo, $picked))
            Assert-MapData $original $combined $combo "$($s.Name) / VBR Pressure Shrink Never Miss"
            $combos++
        }
        if ($s.Name -in 'Gridshot Ultimate','fuglaaPressure','Tile Frenzy','Pressure Aiming - 7 Targets','Pressure Aiming - 10 Targets') {
            Assert-Disarmed $copyText $s.Name
            Write-Output "Checked standalone Never Miss disarms bots in $($s.Name)"
        }
        if ($s.AlreadyPressure -and ($same -match '^Name=Mutual Annihilation\r?$')) {
            Assert-That ((Get-Setting (Get-Profile $copyText Weapon 'Mutual Annihilation') Radius) -ceq '3.0') "expired targets spare the player in $($s.Name)"
            if ($same -match '^Name=Balloon\r?$') {
                $aim = (Get-Setting (Get-Profile $copyText Bot Balloon) AimingProfileNames).Split(';')[0]
                Assert-Settings (Get-Profile $copyText Aim $aim) @{ ShootFOV='0.0' } "$($s.Name) keeps the balloon's firing angle at zero"
            }
        }
        foreach ($target in $again.Targets | Where-Object Selected) {
            Assert-Hitbox ($copyText.Substring($target.Start, $target.Length)) "$($s.Name) / $($target.Name)"
        }
    }
    $new = $latin.GetString($s.Build('X', $change, $picked)) -split "`n"
    $shared = @($picked | Where-Object SharedWithPlayer)
    if (-not $shared) { Assert-That ($same.Count -eq $new.Count) "$($s.Name): same number of lines" }

    if ($s.WasWrapped) { $wrapped++ }
    else {
        # An unchanged copy must equal the original except for name and credit.
        $orig = $original -split "`n"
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
            $on = [bool]@($picked | Where-Object CharacterName -eq $name)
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
            $b = @($back.Targets | Where-Object { $_.CharacterName -like "$($a.CharacterName) Target*" -and $_.BotName -ceq $a.BotName })
            Assert-That ($b.Count -eq 1 -and -not $b[0].SharedWithPlayer -and $b[0].Selected) "$($s.Name): bots moved to their own character"
            Assert-That ([Math]::Abs($b[0].Radius - $a.Radius * 1.5) -lt 0.001 -and [Math]::Abs($b[0].Speed - $a.Speed * 0.8) -lt 0.001) "$($s.Name): bots' numbers"
            Assert-That (-not @($back.Targets | Where-Object CharacterName -eq $a.CharacterName)) "$($s.Name): no bot still uses the player's character"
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
Write-Output "Never Miss: $eligible real eligible scenarios rebuilt in memory, $existing existing variants refused"
Write-Output "Never Miss range: $rangeChecks eligible JSON maps checked from every player spawn"
Write-Output "Static modes: $variants eligible generator combinations rebuilt and reloaded across the library"
Write-Output "Map Data: $mapChecks real copies checked through EOF, $jsonChecks JSON payloads parsed, $combos combined VBR Pressure Shrink Never Miss copies"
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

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

    static bool ValidCover(string path, bool? hasChanges)
    {
        using (var stream = File.OpenRead(path))
        {
            var image = new PngBitmapDecoder(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad).Frames.Single();
            if (image.PixelWidth != 512 || image.PixelHeight != 512) return false;
            var pixels = new byte[512 * 512 * 4];
            new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0).CopyPixels(pixels, 512 * 4, 0);
            int art = 0, title = 0, changes = 0;
            for (int i = 0; i < pixels.Length; i += 4)
            {
                int x = (i / 4) % 512, y = i / (512 * 4);
                int blue = pixels[i], green = pixels[i+1], red = pixels[i+2];
                if (red != green || blue < red || blue - red > 6 || pixels[i+3] != 255) return false;
                if (i == 0 && (red != 9 || blue != 11)) return false;
                if ((x >= 16 && x < 496 && (y == 16 || y == 380 || y == 496)) ||
                    (y >= 16 && y < 496 && (x == 16 || x == 496)))
                    if (red != 52 || blue != 58) return false;
                if (red <= 80 || x < 24 || x >= 488) continue;
                if (y >= 24 && y < 372) art++;
                if (y >= 386 && y < 441) title++;
                if (y >= 441 && y < 490) changes++;
            }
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

    static void CheckCovers(Library lib)
    {
        var cases = new[] {
            new[] { "PRVL Boingsphere Hard 15% Bigger", "PRVL Boingsphere Hard", "115% SIZE" },
            new[] { "Smoothsphere 10% Slower 200% HP", "Smoothsphere", "90% SPEED  \u00b7  200% HP" },
            new[] { "Custom warmup", "Custom warmup", "" },
            new[] { "Mix 15% Smaller 7.5% Faster 50% Regen", "Mix", "85% SIZE  \u00b7  107.5% SPEED  \u00b7  50% REGEN" },
            new[] { "10% Faster warmup", "10% Faster warmup", "" }
        };
        var look = typeof(Library).Assembly.GetType("ScenarioTweaker.Look");
        var split = look.GetMethod("CoverTitle", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static);
        foreach (var sample in cases)
        {
            object[] args = { sample[0], null };
            Check((string)split.Invoke(null, args) == sample[1] && (string)args[1] == sample[2], "cover text " + sample[0]);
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
        Console.WriteLine("ok: five MTA covers with exact titles, change labels, opaque 512x512 zinc pixels, frame, divider, dagger and text");

        // Local filenames are ASCII only. Exercise Unicode and punctuation directly at the cover boundary.
        var save = (Action<string, string>)Delegate.CreateDelegate(typeof(Action<string, string>), look.GetMethod("SavePreview"));
        var names = new[] { "Track \u4e16\u754c", "Aim \U0001f3af", new string('W', 100), "A/B: ?! <test>", "T\u00e9st \u2014 10% Faster", "\U0001f3af" };
        Action<int> draw = i => {
            Check(System.Threading.Thread.CurrentThread.GetApartmentState() == System.Threading.ApartmentState.MTA, "MTA preview");
            string path = Path.Combine(lib.ScenarioFolder, "cover-" + i + ".png");
            string name = names[i % names.Length];
            save(path, name);
            Check(ValidCover(path, name.EndsWith("10% Faster")), "odd cover " + i);
            if (i == names.Length - 1) CheckCoverFace(File.ReadAllBytes(path), name, true);
        };
        Task.Run(() => {
            Parallel.For(0, names.Length, draw);
            using (var process = System.Diagnostics.Process.GetCurrentProcess())
            {
                int before = GetGuiResources(process.Handle, 0);
                Parallel.For(names.Length, names.Length + 30, draw);
                int after = GetGuiResources(process.Handle, 0);
                Check(after == before, "GDI handles " + before + " -> " + after);
                Check((Drawing.StringFormat.GenericTypographic.FormatFlags & (Drawing.StringFormatFlags.NoWrap | Drawing.StringFormatFlags.MeasureTrailingSpaces)) == 0,
                    "covers leave the shared text format alone");
                Console.WriteLine("ok: Grenze Gotisch SemiBold matches the TTF, Unicode and long names, 30 concurrent MTA renders, GDI handles {0} -> {1}", before, after);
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

// Finds, reads and copies KovaaK's scenarios. No window code in here.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace ScenarioTweaker
{
    // One line in the scenario list.
    public class ScenarioInfo
    {
        public string Path { get; set; }
        public string Name { get; set; }
        public string Author { get; set; }
        public bool IsMine { get; set; }
        public long Plays { get; set; }
        public int OnlineId { get; set; }   // 0 for scenarios that are on this PC
        public string Detail
        {
            get
            {
                string by = string.IsNullOrEmpty(Author) ? "" : "by " + Author;
                if (OnlineId != 0) return (by.Length > 0 ? by + "  ·  " : "") + Plays.ToString("N0", CultureInfo.InvariantCulture) + " plays";
                if (!IsMine) return by.Length > 0 ? by : "Workshop";
                return by.Length > 0 ? by + "  ·  in your folder" : "In your folder";
            }
        }
    }

    // A character inside a scenario: usually a target, sometimes a helper.
    public class Target
    {
        public int Start, Length;
        public string Name { get; set; }
        public string Shape { get; set; }
        public double Height { get; set; }
        public double Radius { get; set; }
        public double Speed { get; set; }
        // True when the player uses this same character too.
        public bool SharedWithPlayer;
        public bool Selected { get; set; }
        public string Detail
        {
            get
            {
                return string.Format(CultureInfo.InvariantCulture, "{0:0.##} tall, {1:0.##} wide, {2}",
                    Height, Radius * 2, Speed > 0 ? "speed " + Speed.ToString("0.##", CultureInfo.InvariantCulture) : "doesn't move");
            }
        }
    }

    public class Change
    {
        public double Size = 1, Speed = 1;
        public bool IsNothing { get { return Size == 1 && Speed == 1; } }
    }

    public class Scenario
    {
        // Latin-1 turns every byte into one character and back, so anything we
        // don't deliberately change is written out exactly as it was read.
        static readonly Encoding Bytes = Encoding.GetEncoding(28591);
        static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
        static readonly byte[] WrappedMark = { 0xE6, 0xAC, 0x5B, 0xF5 };
        const string Bom = "\u00EF\u00BB\u00BF";

        static readonly string[] SizeKeys = {
            "MainBBHeight", "MainBBRadius", "MainBBHeadRadius", "MainBBHeadOffset",
            "ProjBBHeight", "ProjBBRadius", "ProjBBHeadRadius", "ProjBBHeadOffset" };

        // Only the targets' own movement. The timer and the game's clock (Timelimit,
        // Timescale) are never touched.
        // Speeds and accelerations scale together. Scaling only the top speed would
        // do almost nothing to targets that turn before they reach it.
        static readonly string[] SpeedKeys = {
            "MaxSpeed", "MaxCrouchSpeed", "Acceleration", "AirAcceleration", "Gravity",
            "JumpVelocity", "AirJumpVelocity", "JetpackThrust", "JetpackMaxZVelocity" };

        string text;
        public string Name { get; private set; }
        public string Author { get; private set; }
        public List<Target> Targets { get; private set; }
        public bool WasWrapped { get; private set; }

        public static Scenario Load(string path) { return new Scenario(File.ReadAllBytes(path)); }

        public Scenario(byte[] raw)
        {
            bool wrapped;
            text = Unwrap(raw, out wrapped);
            WasWrapped = wrapped;
            string head = Head(text);
            Name = Readable(Value(head, "Name"));
            Author = Readable(Value(head, "AuthorsTag"));
            if (Name.Length == 0) throw new InvalidDataException("This file has no scenario name in it.");
            Targets = FindTargets(head);
        }

        // Some newer files hold the same text inside a wrapper: a 4-byte mark, a
        // 4-byte version, a 4-byte text length, the text, then extra bytes.
        static string Unwrap(byte[] raw, out bool wrapped)
        {
            wrapped = raw.Length > 12 && WrappedMark.SequenceEqual(raw.Take(4));
            if (!wrapped) return Bytes.GetString(raw);
            int length = BitConverter.ToInt32(raw, 8);
            if (length <= 0 || length > raw.Length - 12) throw new InvalidDataException("This scenario is stored in a way the app can't read yet.");
            return Bytes.GetString(raw, 12, length);
        }

        // Everything before the first [Section] describes the scenario itself.
        static string Head(string t)
        {
            Match m = Regex.Match(t, @"(?m)^\[[A-Za-z ]+\]");
            return m.Success ? t.Substring(0, m.Index) : t;
        }

        static string Value(string block, string key)
        {
            Match m = Regex.Match(block, @"(?m)^(?:" + Bom + ")?" + key + @"=([^\r\n]*)");
            return m.Success ? m.Groups[1].Value.Trim() : "";
        }

        static double Number(string s, double fallback)
        {
            double d;
            return double.TryParse(s, NumberStyles.Float, Inv, out d) ? d : fallback;
        }

        static string Readable(string s)
        {
            byte[] b = Bytes.GetBytes(s);
            try { return new UTF8Encoding(false, true).GetString(b); }
            catch (DecoderFallbackException) { return Encoding.GetEncoding(1252).GetString(b); }
        }

        List<Target> FindTargets(string head)
        {
            var player = new HashSet<string>(Value(head, "PlayerCharacters").Split(';').Select(s => s.Trim()), StringComparer.OrdinalIgnoreCase);
            var bots = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (Match m in Sections("Bot Profile")) bots.Add(Value(m.Value, "CharacterProfile"));

            var found = new List<Target>();
            foreach (Match m in Sections("Character Profile"))
            {
                string raw = Value(m.Value, "Name");
                bool isPlayer = player.Contains(raw), isBot = bots.Contains(raw);
                if (isPlayer && !isBot) continue;
                var t = new Target {
                    Start = m.Index, Length = m.Length, Name = Readable(raw), SharedWithPlayer = isPlayer,
                    Shape = Value(m.Value, "MainBBType"),
                    Height = Number(Value(m.Value, "MainBBHeight"), 0),
                    Radius = Number(Value(m.Value, "MainBBRadius"), 0),
                    Speed = Number(Value(m.Value, "MaxSpeed"), 0) };
                // Tiny characters are invisible helpers that launch the real targets.
                t.Selected = isBot && t.Radius > 1;
                found.Add(t);
            }
            return found;
        }

        const string BotSection = @"(?ms)^\[Bot Profile\]\r?\n.*?(?=^\[|\z)";

        MatchCollection Sections(string name)
        {
            return Regex.Matches(text, @"(?ms)^\[" + name + @"\]\r?\n.*?(?=^\[|\z)");
        }

        static string Scale(string block, string[] keys, double by)
        {
            if (by == 1) return block;
            return Regex.Replace(block, @"(?m)^(" + string.Join("|", keys) + @")=(-?\d+(?:\.\d+)?)(?=\r?$)", m =>
                m.Groups[1].Value + "=" + Format(double.Parse(m.Groups[2].Value, Inv) * by));
        }

        static string Format(double d) { return Math.Round(d, 5).ToString("0.0####", Inv); }

        // Returns the bytes of the new copy. The loaded scenario itself never changes.
        public byte[] Build(string newName, Change change, IEnumerable<Target> targets)
        {
            string result = text;
            var moved = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            // Last one first, so earlier positions stay correct.
            foreach (Target t in targets.OrderByDescending(x => x.Start))
            {
                string block = Scale(Scale(text.Substring(t.Start, t.Length), SizeKeys, change.Size), SpeedKeys, change.Speed);
                string original = text.Substring(t.Start, t.Length);
                if (t.SharedWithPlayer && block != original)
                {
                    // Give the bots their own character, so the player stays the same.
                    string oldName = Value(original, "Name"), botName = oldName + " Target";
                    while (text.Contains("Name=" + botName)) botName += "2";
                    block = original + new Regex(@"(?m)^Name=[^\r\n]*").Replace(block, m => "Name=" + botName, 1);
                    moved[oldName] = botName;
                }
                result = result.Substring(0, t.Start) + block + result.Substring(t.Start + t.Length);
            }
            if (moved.Count > 0)
                result = Regex.Replace(result, BotSection, s => Regex.Replace(s.Value, @"(?m)^CharacterProfile=([^\r\n]*)", m =>
                    moved.ContainsKey(m.Groups[1].Value.Trim()) ? "CharacterProfile=" + moved[m.Groups[1].Value.Trim()] : m.Value));
            string head = Head(text), body = result.Substring(head.Length);
            string credit = " (Edited copy of \"" + Value(head, "Name") + "\"" +
                (Value(head, "AuthorsTag").Length > 0 ? " by " + Value(head, "AuthorsTag") : "") + ", made with Scenario Tweaker)";
            head = new Regex(@"(?m)^(" + Bom + @")?Name=[^\r\n]*").Replace(head, m => m.Groups[1].Value + "Name=" + newName, 1);
            head = new Regex(@"(?m)^(Description=[^\r\n]*)").Replace(head, m => m.Value + credit, 1);
            return Bytes.GetBytes(head + body);
        }

        public string SuggestName(Change c)
        {
            var parts = new List<string>();
            if (c.Size != 1) parts.Add(Percent(c.Size) + (c.Size > 1 ? " Bigger" : " Smaller"));
            if (c.Speed != 1) parts.Add(Percent(c.Speed) + (c.Speed > 1 ? " Faster" : " Slower"));
            string clean = Regex.Replace(Name, @"[^\x20-\x7E]|[<>:""/\\|?*]", "");
            return (Regex.Replace(clean, " {2,}", " ").Trim() + " " + string.Join(" ", parts)).Trim();
        }

        static string Percent(double d) { return Math.Round(Math.Abs(d - 1) * 100, 1).ToString("0.#", Inv) + "%"; }
    }

    // Where KovaaK's lives, and the only place this app ever writes to.
    public class Library
    {
        const string AppId = "824270";
        public string ScenarioFolder { get; private set; }
        public string WorkshopFolder { get; private set; }
        public string GameFolder { get; private set; }

        // steamApps is the "steamapps" folder that KovaaK's is installed in.
        public Library(string steamApps)
        {
            ScenarioFolder = Path.Combine(steamApps, @"common\FPSAimTrainer\FPSAimTrainer\Saved\SaveGames\Scenarios");
            WorkshopFolder = Path.Combine(steamApps, @"workshop\content\" + AppId);
            GameFolder = Path.Combine(steamApps, @"common\FPSAimTrainer");
        }

        public static Library Find()
        {
            foreach (string steam in SteamFolders())
            {
                string apps = Path.Combine(steam, "steamapps");
                if (Directory.Exists(Path.Combine(apps, @"common\FPSAimTrainer\FPSAimTrainer"))) return new Library(apps);
            }
            return null;
        }

        // Accepts any folder the person picks at or below "steamapps".
        public static Library FromPicked(string folder)
        {
            for (var d = new DirectoryInfo(folder); d != null; d = d.Parent)
                foreach (string apps in new[] { d.FullName, Path.Combine(d.FullName, "steamapps") })
                    if (Directory.Exists(Path.Combine(apps, @"common\FPSAimTrainer\FPSAimTrainer"))) return new Library(apps);
            return null;
        }

        static IEnumerable<string> SteamFolders()
        {
            var roots = new[] {
                Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", null) as string,
                Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath", null) as string,
                @"C:\Program Files (x86)\Steam" };
            foreach (string root in roots.Where(r => !string.IsNullOrEmpty(r)))
            {
                yield return root.Replace('/', '\\');
                string list = Path.Combine(root, @"steamapps\libraryfolders.vdf");
                if (!File.Exists(list)) continue;
                foreach (Match m in Regex.Matches(File.ReadAllText(list), "\"path\"\\s+\"([^\"]+)\""))
                    yield return m.Groups[1].Value.Replace(@"\\", @"\");
            }
        }

        public List<ScenarioInfo> List()
        {
            var all = new List<ScenarioInfo>();
            foreach (string folder in new[] { ScenarioFolder, WorkshopFolder })
            {
                if (!Directory.Exists(folder)) continue;
                foreach (string file in Directory.EnumerateFiles(folder, "*.sce", SearchOption.AllDirectories))
                {
                    try
                    {
                        Scenario s = Scenario.Load(file);
                        all.Add(new ScenarioInfo { Path = file, Name = s.Name, Author = s.Author, IsMine = folder == ScenarioFolder });
                    }
                    catch (InvalidDataException) { }
                    catch (IOException) { }
                }
            }
            return all.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        }

        // Says what is wrong with a name, or returns null when it's fine.
        public string NameProblem(string name, IEnumerable<ScenarioInfo> existing)
        {
            if (name.Trim().Length == 0) return "Give your copy a name.";
            if (name.Length > 100) return "That name is too long.";
            if (Regex.IsMatch(name, @"[^\x20-\x7E]")) return "Use plain English letters, numbers and symbols in the name.";
            if (name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return "A name can't contain  < > : \" / \\ | ? *";
            if (name.EndsWith(".")) return "A name can't end with a full stop.";
            if (Regex.IsMatch(name, @"^(con|prn|aux|nul|com\d|lpt\d)(\.|$)", RegexOptions.IgnoreCase)) return "Windows doesn't allow that name.";
            if (existing.Any(s => string.Equals(s.Name, name, StringComparison.OrdinalIgnoreCase)) || File.Exists(FileFor(name)))
                return "You already have a scenario with that name.";
            return null;
        }

        string FileFor(string name) { return Path.Combine(ScenarioFolder, name + ".sce"); }

        // CreateNew makes Windows refuse if the file exists, so nothing is ever overwritten.
        public string Save(string name, byte[] content)
        {
            Directory.CreateDirectory(ScenarioFolder);
            string path = FileFor(name);
            using (var f = new FileStream(path, FileMode.CreateNew, FileAccess.Write)) f.Write(content, 0, content.Length);
            return path;
        }
    }
}

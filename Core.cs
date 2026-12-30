// Finds, reads and copies KovaaK's scenarios. No window code in here.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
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
        public DateTime ModifiedUtc { get; internal set; }
        public bool IsMine { get; set; }
        public bool MadeByTweaker { get; internal set; }
        internal byte[] Fingerprint;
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
        public string BotName { get; internal set; }
        public string CharacterName { get; internal set; }
        internal string DisplayBot { get { return BotName == null ? Name : Scenario.Readable(BotName); } }
        public string Shape { get; set; }
        public double Height { get; set; }
        public double Radius { get; set; }
        public double Speed { get; set; }
        public double Health { get; set; }
        public double Regen { get; set; }       // health per second; below zero means it drains by itself
        // True when the player uses this same character too.
        public bool SharedWithPlayer;
        internal bool IsBot, IsActive, SharedCharacter, DisableScoring;

        internal Target ForBot(string botName)
        {
            var target = (Target)MemberwiseClone();
            target.BotName = botName;
            target.Name = Scenario.Readable(SharedCharacter ? botName : CharacterName);
            target.Selected = IsBot && Radius > 1;
            return target;
        }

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

    public class TargetEdit
    {
        public Target Target;
        public Change Change;
    }

    public class Change
    {
        public double Size = 1, Speed = 1, Health = 1;
        public double Regen = -1;   // share of full health healed each second; below zero leaves it alone
        public bool NeverMiss, Vbr, Pressure, Adaptive, Shrink, Pokeball, Bardpill;
        public bool HasStaticMode { get { return NeverMiss || Vbr || Pressure || Adaptive || Shrink || Pokeball || Bardpill; } }
        internal bool HasStats { get { return Size != 1 || Speed != 1 || Health != 1 || Regen >= 0; } }
        public bool IsNothing { get { return !HasStats && !HasStaticMode; } }

        internal Change WithHealth(double health, double regen)
        {
            var copy = (Change)MemberwiseClone();
            copy.Health = health;
            copy.Regen = regen;
            return copy;
        }

        internal Change WithStats(Change stats)
        {
            var copy = WithHealth(stats.Health, stats.Regen);
            copy.Size = stats.Size;
            copy.Speed = stats.Speed;
            return copy;
        }

        internal Tuple<double, double, double, double> Stats
        {
            get { return Tuple.Create(Size, Speed, Health, Regen); }
        }

        internal IEnumerable<string> Modes()
        {
            if (Vbr) yield return "VBR";
            if (Pressure) yield return "Pressure";
            if (Adaptive) yield return "Adaptive";
            if (Shrink) yield return "Shrink";
            if (Pokeball) yield return "Pokeball";
            if (Bardpill) yield return "Bardpill";
            if (NeverMiss) yield return "Never Miss";
        }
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
            "MaxSpeed", "MaxCrouchSpeed", "MaxAirSpeed", "StopSpeed", "StopSpeedThreshold",
            "Acceleration", "CrouchingAcceleration", "AirAcceleration", "BrakingDeceleration",
            "JumpVelocity", "JumpVelocityMin", "JumpVelocityMax", "AirJumpVelocity", "TerminalVelocity",
            "FlightVelocityUp", "FlightVelocityDown", "FlightAccelUp", "FlightAccelDown", "JetpackMaxZVelocity" };
        static readonly string[] DashKeys = { "MainVelocity", "UpVelocity" };

        string text, playerName, weaponName;
        public string Name { get; private set; }
        public string Author { get; private set; }
        public string Description { get; private set; }
        public List<Target> Targets { get; private set; }
        public bool CanKill { get; private set; }
        public bool IsStaticClicking { get; private set; }
        public bool AlreadyNeverMiss { get; private set; }
        public bool AlreadyVbr { get; private set; }
        public bool AlreadyPressure { get; private set; }
        public bool AlreadyAdaptive { get; private set; }
        public bool AlreadyShrink { get; private set; }
        public bool AlreadyPokeball { get { return IsStaticClicking && HoldToFire; } }
        public bool AlreadyBardpill { get; private set; }
        public bool CanNeverMiss { get { return IsStaticClicking && !AlreadyNeverMiss; } }
        public bool CanVbr { get { return IsStaticClicking && !AlreadyVbr && !AlreadyPressure; } }
        public bool CanPressure { get { return IsStaticClicking && !AlreadyPressure; } }
        public bool CanAdaptive { get { return IsStaticClicking && !AlreadyAdaptive; } }
        public bool CanShrink { get { return IsStaticClicking && !AlreadyShrink && !AlreadyPressure && primaryBot != null; } }
        public bool CanPokeball { get { return IsStaticClicking && !AlreadyPokeball; } }
        public bool CanBardpill { get { return IsStaticClicking && !AlreadyBardpill && !AlreadyPokeball && !AlreadyNeverMiss; } }

        HashSet<string> scoredBots, scoredCharacters;
        string primaryBot;
        internal double PokeballDamage { get; private set; }

        // The player's main weapon. Damage is 0 when the scenario doesn't say.
        public double Damage { get; private set; }
        public double ShotGap { get; private set; }     // seconds between shots
        public bool HoldToFire { get; private set; }
        public bool WasWrapped { get; private set; }
        internal const string BotSummaryStart = "Bots: ";
        const string CreditStart = "(Edited copy of \"";
        const string CreditEnding = ", made with Scenario Tweaker)";
        public bool MadeByTweaker { get; private set; }

        public static Scenario Load(string path) { return new Scenario(File.ReadAllBytes(path)); }

        public Scenario(byte[] raw)
        {
            bool wrapped;
            text = Unwrap(raw, out wrapped);
            WasWrapped = wrapped;
            string head = Head(text);
            Name = Readable(Value(head, "Name"));
            Author = Readable(Value(head, "AuthorsTag"));
            string description = Value(head, "Description");
            Description = Readable(description);
            MadeByTweaker = description.EndsWith(CreditEnding, StringComparison.Ordinal) &&
                Regex.IsMatch(description.Substring(0, description.Length - CreditEnding.Length),
                    @"\(Edited copy of "".+""(?: by .+)?\z");
            if (Name.Length == 0) throw new InvalidDataException("This file has no scenario name in it.");
            playerName = Value(head, "PlayerProfile");
            if (playerName.Length == 0) playerName = Value(head, "PlayerCharacters").Split(';')[0].Trim();
            Targets = FindTargets(head);
            CanKill = !string.Equals(Value(head, "InvincibleBots"), "true", StringComparison.OrdinalIgnoreCase);
            ReadWeapon(head);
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

        static string Value(string block, string key, bool trim = true)
        {
            Match m = Regex.Match(block, @"(?m)^(?:" + Bom + ")?" + key + @"=([^\r\n]*)");
            string value = m.Groups[1].Value;
            return trim ? value.Trim() : value;
        }

        static double Number(string s, double fallback)
        {
            double d;
            return double.TryParse(s, NumberStyles.Float, Inv, out d) ? d : fallback;
        }

        internal static string Readable(string s)
        {
            byte[] b = Bytes.GetBytes(s);
            try { return new UTF8Encoding(false, true).GetString(b); }
            catch (DecoderFallbackException) { return Encoding.GetEncoding(1252).GetString(b); }
        }

        internal string WorkshopMetadata(byte[] bytes)
        {
            string head = Head(text);
            // Trim after decoding: a UTF-8 continuation byte can look like Latin-1 whitespace.
            Func<string, string> field = key => Readable(Value(head, key, false))
                .Replace("\0", "").Replace('\t', ' ').Replace('\r', ' ').Replace('\n', ' ').Trim();
            Func<string, string> flag = key => Same(field(key), "true") ? "true" : "false";
            int difficulty;
            if (!int.TryParse(field("DifficultyTag"), NumberStyles.Integer, Inv, out difficulty) || difficulty < 1 || difficulty > 5)
                difficulty = 3;
            string aim = field("AimTypeTag"), sub = field("AimSubTypeTag");
            string hash;
            using (var md5 = MD5.Create()) hash = BitConverter.ToString(md5.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
            var fields = new[] {
                field("GameTag"), field("WeaponHeroTag"), difficulty.ToString(Inv), field("AuthorsTag"),
                Same(field("IsChallenge"), "false") ? "false" : "true", hash,
                aim.Length == 0 ? "Other" : aim, sub.Length == 0 ? "Other" : sub,
                flag("AimTypeFlicking"), flag("AimTypeProjectile"), flag("AimTypePlayerMovement"), field("SearchTags")
            };

            // Steam allows 5000 bytes including the terminator. Trim search tags, then legacy tags.
            const int limit = 4999;
            int excess = Encoding.UTF8.GetByteCount(string.Join(",\t", fields)) - limit;
            foreach (int i in new[] { 11, 0, 1, 3 })
            {
                if (excess <= 0) break;
                byte[] tag = Encoding.UTF8.GetBytes(fields[i]);
                int keep = Math.Max(0, tag.Length - excess);
                while (keep > 0 && (tag[keep] & 0xC0) == 0x80) keep--;
                fields[i] = Encoding.UTF8.GetString(tag, 0, keep).TrimEnd();
                excess -= tag.Length - keep;
            }
            if (excess > 0) throw new InvalidDataException("The aim type or subtype is too long for Steam. Nothing was created.");
            return string.Join(",\t", fields);
        }

        static Match Profile(string source, string type, string name)
        {
            if (string.IsNullOrEmpty(name)) return Match.Empty;
            return Sections(type, source).Cast<Match>().FirstOrDefault(m => Same(Value(m.Value, "Name"), name)) ?? Match.Empty;
        }

        void ReadWeapon(string head)
        {
            string body = Profile(text, "Character Profile", playerName).Value;
            weaponName = Value(body, "WeaponProfileNames").Split(';').Select(s => s.Trim()).FirstOrDefault(s => s.Length > 0);
            string weapon = Profile(text, "Weapon Profile", weaponName).Value;
            if (weapon.Length == 0) return;
            double shots = Math.Max(1, Number(Value(weapon, "ShotsPerClick"), 1));
            Damage = Math.Max(0, Number(Value(weapon, "DamagePerShot"), 0) * shots);
            ShotGap = Number(Value(weapon, "TimeBetweenShots"), 0);
            HoldToFire = Same(Value(weapon, "Category"), "FullyAuto");
            AlreadyNeverMiss = Number(Value(head, "PlayerMaxLives"), 0) == 1 &&
                !Same(Value(head, "InvinciblePlayer"), "true") && !Same(Value(body, "InvinciblePlayer"), "true") &&
                !Same(Value(body, "BlockSelfDamage"), "true") && Same(Value(weapon, "Type"), "Projectile") &&
                Same(Value(weapon, "Explosive"), "true") && !Same(Value(weapon, "ExplodesOnContactWithEnemy"), "true") &&
                Number(Value(weapon, "SelfDamageMultiplier"), 0) > 0 &&
                (Number(Value(weapon, "DamageAtCenter"), 0) > 0 || Number(Value(weapon, "DamageAtEdge"), 0) > 0);

            if (CanKill && Number(Value(weapon, "ShotsPerClick"), 1) == 1) ReadStaticModes(head, weapon);
        }

        static IEnumerable<string> Blocks(string source, string type)
        {
            return Sections(type + " Profile", source).Cast<Match>().Select(m => m.Value);
        }

        static IEnumerable<string> Entries(string value)
        {
            return value.Split(';').Select(s => s.Trim()).Where(s => s.Length > 0);
        }

        static string BotName(string entry) { return Regex.Replace(entry.Trim(), @"(?i)\.bot$", ""); }

        static HashSet<string> Names(IEnumerable<string> names)
        {
            return new HashSet<string>(names, StringComparer.OrdinalIgnoreCase);
        }

        bool hasRotation;

        // A bot can appear in more than one slot. Its first spawn determines its row.
        List<string> SpawnOrder(string head)
        {
            var active = new List<string>();
            foreach (string entry in Entries(Value(head, "AddedBots")).Distinct(StringComparer.OrdinalIgnoreCase))
            {
                if (!entry.EndsWith(".rot", StringComparison.OrdinalIgnoreCase)) active.Add(BotName(entry));
                else
                {
                    var rot = Profile(text, "Bot Rotation Profile", entry.Substring(0, entry.Length - 4));
                    if (!rot.Success) continue;
                    hasRotation = true;
                    active.AddRange(Entries(Value(rot.Value, "ProfileNames")).Select(BotName));
                }
            }
            return active.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        }

        void ReadStaticModes(string head, string weapon)
        {
            var slots = Entries(Value(head, "AddedBots")).ToList();
            var real = Targets.Where(t => t.IsBot && t.Radius > 1).ToList();
            if (real.Count == 0) return;
            scoredBots = Names(real.Where(t => t.IsActive && !t.DisableScoring).Select(t => t.BotName));
            var bots = Blocks(text, "Bot").Where(b => scoredBots.Contains(Value(b, "Name"))).ToList();
            scoredCharacters = Names(bots.Select(b => Value(b, "CharacterProfile")));
            if (scoredCharacters.Count == 0) scoredCharacters = Names(real.Select(t => t.CharacterName));
            var targets = real.Where(t => scoredCharacters.Contains(t.CharacterName)).GroupBy(t => t.Start).Select(g => g.First()).ToList();
            var movement = Blocks(text, "Movement Ability").ToList();
            bool vbr = false, pressure = false;
            foreach (Target t in targets)
            {
                string block = text.Substring(t.Start, t.Length);
                if (Number(Value(block, "Gravity"), 0) != 0) return;
                var attached = Names(Abilities(block));
                var moves = movement.Where(m => attached.Contains(Value(m, "Name"))).ToList();
                if (moves.Count > 0)
                {
                    if (t.Speed != 0 || !IsPressureTarget(moves)) return;
                    pressure = true;
                }
                else if (t.Speed != 0)
                {
                    string name = t.CharacterName;
                    if (!IsVbrTarget(t.Speed, bots.Where(b => Same(Value(b, "CharacterProfile"), name)))) return;
                    vbr = true;
                }
            }
            IsStaticClicking = true;
            AlreadyVbr = vbr;
            AlreadyPressure = pressure || AbilityWeapons(text, scoredCharacters).Any(w =>
                Same(Value(w, "Explosive"), "true") && Number(Value(w, "SelfDamageMultiplier"), 0) > 0);
            AlreadyAdaptive = Same(Value(head, "IsTargetSizeActive"), "true");
            AlreadyShrink = hasRotation;
            double magazine = Number(Value(weapon, "MagazineMax"), 0);
            AlreadyBardpill = magazine > 0 && magazine <= 4 && Number(Value(weapon, "ReloadTimeFromEmpty"), 0) >= 3 &&
                Number(Value(weapon, "AmmoReloadedOnKill"), 0) > 0;
            primaryBot = slots.Count == 0 ? bots.Select(b => Value(b, "Name")).FirstOrDefault(n => n.Length > 0) :
                slots.Select(BotName).FirstOrDefault(scoredBots.Contains);
            double baseHp = targets.Select(t => t.Health).Where(h => h > 0).DefaultIfEmpty(1).Min();
            PokeballDamage = Math.Round(Math.Max(0.001, baseHp / 5), 5);
        }

        bool IsVbrTarget(double speed, IEnumerable<string> bots)
        {
            if (speed <= 0 || speed > 350) return false;
            var dodges = Names(bots.SelectMany(b => Entries(Value(b, "DodgeProfileNames"))));
            if (dodges.Count == 0) return false;
            foreach (string name in dodges)
            {
                string dodge = Profile(text, "Dodge Profile", name).Value;
                double delay = Number(Value(dodge, "MaxLRTimeChange"), 0);
                if (!Same(Value(dodge, "ToggleLeftRight"), "true") || delay <= 0 || delay > 0.25) return false;
            }
            return true;
        }

        static bool IsPressureTarget(List<string> moves)
        {
            // PulseShot only approaches. Other Pressure targets can also retreat.
            return moves.Any(m => Number(Value(m, "MainVelocity"), 0) > 0) && moves.All(m =>
                Math.Abs(Number(Value(m, "MainVelocity"), 0)) > 0 &&
                !Same(Value(m, "AIDamageReaction"), "true") &&
                !Same(Value(m, "MainVelocitySetToMovementKeys"), "true") &&
                Number(Value(m, "UpVelocity"), 0) == 0 &&
                (Number(Value(m, "AIMinTargDist"), 0) > 0 || Number(Value(m, "AIMaxTargDist"), 0) > 0));
        }

        static IEnumerable<string> AbilityWeapons(string body, HashSet<string> characters)
        {
            var abilities = Names(Blocks(body, "Character").Where(c => characters.Contains(Value(c, "Name"))).SelectMany(Abilities));
            var weapons = Names(Blocks(body, "Weapon Ability").Where(a => abilities.Contains(Value(a, "Name")))
                .Select(a => Value(a, "WeaponProfile")));
            return Blocks(body, "Weapon").Where(w => weapons.Contains(Value(w, "Name")));
        }

        static bool Same(string a, string b) { return string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }

        // How many hits a target with this much health takes. 0 means unknown.
        public int HitsFor(double health)
        {
            return Damage <= 0 ? 0 : (int)Math.Min(int.MaxValue, Math.Max(1, Math.Ceiling(health / Damage - 0.0001)));
        }

        // Seconds of perfect aim needed. The first shot is instant, so it adds no time.
        public double KillTime(double health) { return (HitsFor(health) - 1) * ShotGap; }

        // Replaces a setting, or adds it under MaxHealth when an older file doesn't have it.
        static string Set(string block, string key, double value)
        {
            string line = key + "=" + Format(value);
            var there = new Regex(@"(?m)^" + key + @"=[^\r\n]*");
            if (there.IsMatch(block)) return there.Replace(block, m => line, 1);
            return new Regex(@"(?m)^MaxHealth=[^\r\n]*(\r?\n)").Replace(block, m => m.Value + line + m.Groups[1].Value, 1);
        }

        string ChangeHealth(string block, Target t, Change c)
        {
            if (c.Health != 1) block = Set(block, "MaxHealth", t.Health * c.Health);
            if (c.Regen < 0 || t.Regen < 0) return block;       // never touch targets that drain by themselves
            block = Set(block, "HealthRegenPerSec", t.Health * c.Health * c.Regen);
            // Targets that didn't heal before start healing only once you stop hitting them.
            if (t.Regen == 0) block = Set(block, "HealthRegenDelay", Math.Max(0.03, ShotGap + 0.02));
            return block;
        }

        List<Target> FindTargets(string head)
        {
            var player = new HashSet<string>(Value(head, "PlayerCharacters").Split(';').Select(s => s.Trim()), StringComparer.OrdinalIgnoreCase);
            player.Add(playerName);
            var bots = Blocks(text, "Bot").ToLookup(b => Value(b, "CharacterProfile"), StringComparer.OrdinalIgnoreCase);
            var order = SpawnOrder(head);
            bool all = !Entries(Value(head, "AddedBots")).Any();
            var found = new List<Target>();
            foreach (Match m in Sections("Character Profile", text))
            {
                string raw = Value(m.Value, "Name");
                var users = bots[raw].ToList();
                if (player.Contains(raw) && users.Count == 0) continue;
                var character = new Target {
                    Start = m.Index, Length = m.Length, CharacterName = raw, SharedWithPlayer = player.Contains(raw),
                    IsBot = users.Count > 0, SharedCharacter = users.Count > 1,
                    Shape = Value(m.Value, "MainBBType"),
                    Height = Number(Value(m.Value, "MainBBHeight"), 0),
                    Radius = Number(Value(m.Value, "MainBBRadius"), 0),
                    Speed = Number(Value(m.Value, "MaxSpeed"), 0),
                    Health = Number(Value(m.Value, "MaxHealth"), 0),
                    Regen = Number(Value(m.Value, "HealthRegenPerSec"), 0) };
                foreach (string bot in users.DefaultIfEmpty())
                {
                    var t = character.ForBot(bot == null ? null : Value(bot, "Name"));
                    t.IsActive = t.IsBot && (all || order.Contains(t.BotName, StringComparer.OrdinalIgnoreCase));
                    t.DisableScoring = bot != null && Same(Value(bot, "DisableScoring"), "true");
                    found.Add(t);
                }
            }
            return found.OrderBy(t => t.IsActive && !t.DisableScoring && t.Radius > 1
                ? order.FindIndex(n => Same(n, t.BotName)) : int.MaxValue).ToList();
        }

        const string BotSection = @"(?ms)^\[Bot Profile\]\r?\n.*?(?=^\[|\z)";
        static readonly Regex MapHeader = new Regex(@"(?m)^\[Map Data\][ \t]*\r?$");

        static MatchCollection Sections(string name, string source)
        {
            // Older broken copies can have a weapon after the map. The game cannot use it.
            Match map = MapHeader.Match(source);
            if (map.Success) source = source.Substring(0, map.Index);
            return Regex.Matches(source, @"(?ms)^\[" + name + @"\]\r?\n.*?(?=^\[|\z)");
        }

        static string Scale(string block, string[] keys, double by)
        {
            if (by == 1) return block;
            return Regex.Replace(block, @"(?m)^(" + string.Join("|", keys) + @")=(-?\d+(?:\.\d+)?)(?=\r?$)", m =>
                m.Groups[1].Value + "=" + Format(double.Parse(m.Groups[2].Value, Inv) * by));
        }

        // Gravity grows with the square of the speed. Bounces then keep their height and
        // just happen quicker, which is also how Voltaic's harder PGT versions are made.
        static string Speed(string block, double by)
        {
            bool falls = Number(Value(block, "Gravity"), 0) > 0;
            block = Scale(Scale(block, SpeedKeys, by), new[] { "Gravity" }, by * by);
            return Scale(block, new[] { "JetpackThrust" }, falls ? by * by : by);
        }

        static IEnumerable<string> Abilities(string block)
        {
            return Value(block, "AbilityProfileNames").Split(';').Select(s => Regex.Replace(s.Trim(), @"(?i)\.ab\w+$", "")).Where(s => s.Length > 0);
        }

        static double Multiplier(Dictionary<string, double> speeds, string character)
        {
            double by;
            return speeds.TryGetValue(character, out by) ? by : 1;
        }

        // Resolve users after character splitting. A player, helper or untouched sibling
        // still needs the original ability when another user changes speed.
        static string Dashes(string body, Dictionary<string, double> speeds)
        {
            if (speeds.Count == 0) return body;
            var users = Blocks(body, "Character").SelectMany(b =>
                Value(b, "AbilityProfileNames").Split(';').Select(slot => slot.Trim())
                    .Where(slot => !slot.Contains(".") || slot.EndsWith(".abilmov", StringComparison.OrdinalIgnoreCase))
                    .Select(slot => new { Ability = Regex.Replace(slot, @"(?i)\.abilmov$", ""), Character = Value(b, "Name") }))
                .ToLookup(u => u.Ability, StringComparer.OrdinalIgnoreCase);
            var names = ProfileNames(body, "Movement Ability");
            foreach (string name in names.ToList())
            {
                var groups = users[name].GroupBy(u => Multiplier(speeds, u.Character)).ToList();
                foreach (var group in groups.Where(g => g.Key != 1))
                {
                    if (groups.Count == 1)
                    {
                        body = Edit(body, "Movement Ability", Names(new[] { name }), b => Scale(b, DashKeys, group.Key));
                        continue;
                    }
                    string clone = Unique(names, name + " 2");
                    string original = Profile(body, "Movement Ability Profile", name).Value;
                    body = AppendProfile(body, SetFields(Scale(original, DashKeys, group.Key),
                        new Dictionary<string, string> { { "Name", clone } }));
                    var slots = new Regex(@"(?i)(^|;)([ \t]*)" + Regex.Escape(name) + @"(?=(?:\.abilmov)?[ \t]*(?:;|$))");
                    body = Edit(body, "Character", Names(group.Select(u => u.Character)), b =>
                        SetFields(b, new Dictionary<string, string> {
                            { "AbilityProfileNames", slots.Replace(Value(b, "AbilityProfileNames", false), m =>
                                m.Groups[1].Value + m.Groups[2].Value + clone) }
                        }));
                }
            }
            return body;
        }

        static string Format(double d) { return Math.Round(d, 5).ToString("0.0####", Inv); }

        // Keep existing settings in place, inserting missing ones before the section's trailing newlines.
        static string SetFields(string block, Dictionary<string, string> fields)
        {
            var written = new HashSet<string>();
            block = Regex.Replace(block, @"(?m)^(" + Bom + @")?(\w+)=[^\r\n]*", m => {
                string key = m.Groups[2].Value, value;
                if (!fields.TryGetValue(key, out value)) return m.Value;
                written.Add(key);
                return m.Groups[1].Value + key + "=" + value;
            });
            string newline = block.Contains("\r\n") ? "\r\n" : "\n";
            string extra = string.Concat(fields.Where(f => !written.Contains(f.Key)).Select(f => newline + f.Key + "=" + f.Value));
            return block.Insert(block.TrimEnd('\r', '\n').Length, extra);
        }

        static string AppendProfile(string original, string copy)
        {
            string newline = original.Contains("\r\n") ? "\r\n" : "\n";
            original = original.TrimEnd('\r', '\n');
            return original.Length == 0 ? copy : original + newline + newline + copy;
        }

        static string SyncHitbox(string block)
        {
            var fields = new Dictionary<string, string>();
            foreach (string part in new[] { "Type", "Height", "Radius", "HasHead", "HeadRadius", "HeadOffset" })
            {
                string value = Value(block, "MainBB" + part);
                if (value.Length > 0) fields["ProjBB" + part] = value;
            }
            return SetFields(block, fields);
        }

        static string Unique(HashSet<string> used, string stem)
        {
            string name = stem;
            for (int i = 2; !used.Add(name); i++) name = stem + i.ToString(Inv);
            return name;
        }

        static HashSet<string> ProfileNames(string body, string type)
        {
            return Names(Blocks(body, type).Select(b => Value(b, "Name")));
        }

        static string Edit(string body, string type, HashSet<string> names, Func<string, string> edit)
        {
            return Regex.Replace(body, @"(?ms)^\[" + type + @" Profile\]\r?\n.*?(?=^\[|\z)", m =>
                names.Contains(Value(m.Value, "Name")) ? edit(m.Value) : m.Value);
        }

        static string AddProfile(string body, string type, string name, params string[] settings)
        {
            string nl = body.Contains("\r\n") ? "\r\n" : "\n";
            return AppendProfile(body, "[" + type + " Profile]" + nl + "Name=" + name + nl + string.Join(nl, settings) + nl);
        }

        string AddVbr(string body, HashSet<string> characters, Dictionary<string, double> speeds)
        {
            string dodge = Unique(ProfileNames(body, "Dodge"), "Tweaker_VBR");
            body = AddProfile(body, "Dodge", dodge,
                "MaxTargetDistance=100000.0", "MinTargetDistance=100000.0", "ToggleLeftRight=true", "ToggleForwardBack=false",
                "MinLRTimeChange=0.125", "MaxLRTimeChange=0.125", "MinFBTimeChange=0.05", "MaxFBTimeChange=0.1",
                "DamageReactionChangesDirection=false", "DamageReactionChanceToIgnore=0.5",
                "DamageReactionMinimumDelay=0.125", "DamageReactionMaximumDelay=0.25", "DamageReactionCooldown=1.0",
                "DamageReactionThreshold=0.0", "DamageReactionResetTimer=0.1", "JumpFrequency=0.5",
                "CrouchInAirFrequency=0.0", "CrouchOnGroundFrequency=0.0", "TargetStrafeOverride=Ignore",
                "TargetStrafeMinDelay=0.125", "TargetStrafeMaxDelay=0.25", "MinProfileChangeTime=0.0",
                "MaxProfileChangeTime=0.0", "MinCrouchTime=0.3", "MaxCrouchTime=0.6", "MinJumpTime=0.3",
                "MaxJumpTime=0.6", "AlterateJumpCrouchInput=true", "ToggleUpDownMinTime=0.125", "ToggleUpDownMaxTime=0.125",
                "UpDownSwapPauseMinTime=0.125", "UpDownSwapPauseMaxTime=0.125", "LeftStrafeTimeMult=1.0",
                "RightStrafeTimeMult=1.0", "StrafeSwapMinPause=0.0", "StrafeSwapMaxPause=0.0", "BlockedMovementPercent=0.5",
                "BlockedMovementReactionMin=0.125", "BlockedMovementReactionMax=0.2", "WaypointLogic=Ignore",
                "WaypointTurnRate=200.0", "MinTimeBeforeShot=0.15", "MaxTimeBeforeShot=0.25", "IgnoreShotChance=0.0",
                "ForwardTimeMult=1.0", "BackTimeMult=1.0", "DamageReactionChangesFB=false", "CooldownTime=0.0",
                "DamageReactionTriggersProfileChange=false", "LOSReactType=None", "LOSReactInitMin=0.175",
                "LOSReactInitMax=0.25", "LOSReactChanceIgnore=0.0", "LOSReactCooldownTime=1.0", "LOSReactDurationMin=1.0",
                "LOSReactDurationMax=1.0", "LOSReactKillBot=false", "LOSReactKillBotTimerMin=0.5",
                "LOSReactKillBotTimerMax=0.75", "InitialForwardMovementState=Forward", "InitialRightMovementState=Random",
                "CounterStrafeOnCollision=false");
            body = Edit(body, "Character", characters, b => {
                string velocity = Format(105 * Multiplier(speeds, Value(b, "Name")));
                return SetFields(b, new Dictionary<string, string> {
                    { "MaxSpeed", velocity }, { "FlightVelocityUp", velocity }, { "FlightVelocityDown", velocity },
                    { "Acceleration", "1600.0" }, { "FlightAccelUp", "1600.0" }, { "FlightAccelDown", "1600.0" },
                    { "Friction", "64.0" }, { "BrakingFrictionFactor", "32.0" }, { "BrakingDeceleration", "0.0" },
                    { "Gravity", "0.0" }, { "AirControl", "1.0" }, { "IsFlyer", "true" }, { "FlightObeysPitch", "false" },
                    { "IsFlyUpOnJumpAndCrouch", "false" }, { "ClampVelocityToInputSpeed", "true" },
                    { "BounceOffWalls", "false" }, { "DragCoefficient", "10.0" }
                });
            });
            return Edit(body, "Bot", scoredBots, b => SetFields(b, new Dictionary<string, string> {
                { "DodgeProfileNames", dodge }, { "DodgeProfileWeights", "1.0" }, { "NoDodging", "false" }
            }));
        }

        string AddPressure(string body, HashSet<string> characters)
        {
            string weapon = Unique(ProfileNames(body, "Weapon"), "Tweaker_Pressure_650ms");
            string ability = Unique(ProfileNames(body, "Weapon Ability"), "Tweaker_Pressure");
            double maxHp = Blocks(body, "Character").Where(b => characters.Contains(Value(b, "Name")))
                .Max(b => Number(Value(b, "MaxHealth"), 0));
            string damage = Format(Math.Max(10, maxHp * 2));
            body = AddProfile(body, "Weapon", weapon,
                "Type=Projectile", "Category=SemiAuto", "ShotsPerClick=1", "DamagePerShot=0.0", "TimeBetweenShots=1.0",
                "MuzzleVelocityMin=X=0.100 Y=0.000 Z=0.000", "MuzzleVelocityMax=X=0.100 Y=0.000 Z=0.000",
                "OriginOffset=X=0.000 Y=0.000 Z=0.000", "MaxTravelTime=1.0", "GravityScale=0.0", "MagazineMax=0",
                "AmmoPerShot=1", "Explosive=true", "Radius=3.0", "DamageAtCenter=" + damage, "DamageAtEdge=" + damage,
                "SelfDamageMultiplier=1.0", "ExplodesOnContactWithEnemy=false", "DelayAfterEnemyContact=0.0",
                "ExplodesOnContactWithWorld=false", "DelayAfterWorldContact=0.0", "ExplodesOnNextAttack=false",
                "DelayAfterSpawn=0.65", "BlockedByWorld=false", "BounceOffWorld=false", "ProjectileEnemyHitRadius=0.1",
                "ProjectileWorldHitRadius=0.0", "DelayBeforeShot=0.0", "KnockbackFactor=0.0");
            body = AddProfile(body, "Weapon Ability", ability,
                "MaxCharges=1.0", "ChargesOnSpawn=1.0", "ChargeTimer=60.0", "ChargesRefundedOnKill=0.0",
                "DelayAfterUse=0.0", "FullyAuto=true", "WeaponProfile=" + weapon, "BlockAttackTimer=0.0",
                "AbilityBlockedWhenAttacking=false", "AmmoPerShot=0", "AIUseInCombat=true", "AIUseOutOfCombat=true",
                "AIUseOnGround=true", "AIUseInAir=true", "AIReuseTimer=0.01", "AIMinSelfHealth=0.0",
                "AIMaxSelfHealth=100.0", "AIMinTargHealth=0.0", "AIMaxTargHealth=100.0", "AIMinTargDist=0.0",
                "AIMaxTargDist=900000.0", "AIMaxTargFOV=360.0", "AIDamageReaction=false");
            // UseWeapons activates the timer ability, but must not let targets fire their own guns.
            body = Edit(body, "Character", characters, b => SetFields(b, new Dictionary<string, string> {
                { "WeaponProfileNames", "" }, { "BlockSelfDamage", "false" },
                { "AbilityProfileNames", string.Join(";", Entries(Value(b, "AbilityProfileNames")).Concat(new[] { ability + ".abilwep" })) }
            }));
            return Edit(body, "Bot", scoredBots, b => {
                var fields = new Dictionary<string, string> {
                    { "UseWeapons", "true" }, { "NoAiming", "false" }, { "UseAbilityFrequency", "1.0" },
                    { "UseAbilityFreqMinTime", "0.0" }, { "UseAbilityFreqMaxTime", "0.0" }
                };
                if (Value(b, "WeaponsProfileNames", false).Length > 0) fields["WeaponsProfileNames"] = "";
                return SetFields(b, fields);
            });
        }

        static string ShrinkSteps(string body, string source, string rotation)
        {
            string bot = Profile(body, "Bot Profile", source).Value;
            string character = Profile(body, "Character Profile", Value(bot, "CharacterProfile")).Value;
            var botNames = ProfileNames(body, "Bot");
            var characterNames = ProfileNames(body, "Character");
            var steps = new List<string>();
            double[] factors = { 1.30, 1.20, 1.10, 1.00, 0.90, 0.82, 0.74, 0.66, 0.58, 0.50 };
            foreach (double factor in factors)
            {
                string suffix = "_S" + (steps.Count + 1).ToString(Inv);
                string target = Unique(characterNames, Value(character, "Name") + suffix);
                string step = Unique(botNames, Value(bot, "Name") + suffix);
                body = AppendProfile(body, SetFields(Scale(character, SizeKeys, factor),
                    new Dictionary<string, string> { { "Name", target } }));
                body = AppendProfile(body, SetFields(bot, new Dictionary<string, string> {
                    { "Name", step }, { "CharacterProfile", target }
                }));
                steps.Add(step);
            }
            return AddProfile(body, "Bot Rotation", rotation, "ProfileNames=" + string.Join(";", steps),
                "ProfileWeights=" + string.Join(";", Enumerable.Repeat("1.0", steps.Count)),
                "Randomized=false", "AllowRepeatEntries=true");
        }

        string AddShrink(string body, ref string head, List<TargetEdit> edits)
        {
            // Uniform maps use the original single sequence. Distinct bots need their own
            // sequences or every spawn slot would silently inherit the first bot's stats.
            var bots = edits.Where(e => scoredBots.Contains(e.Target.BotName)).ToList();
            bool distinct = bots.Select(e => e.Change.Stats).Distinct().Count() > 1;
            var names = ProfileNames(body, "Bot Rotation");
            var rotations = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var available = Entries(Value(head, "BotCharacters")).ToList();
            foreach (string source in distinct ? bots.Select(e => e.Target.BotName) : new[] { primaryBot })
            {
                string rotation = Unique(names, "Tweaker_Shrink");
                body = ShrinkSteps(body, source, rotation);
                string entry = rotation + ".rot";
                rotations[source] = entry;
                if (!available.Contains(entry, StringComparer.OrdinalIgnoreCase)) available.Add(entry);
            }
            var slots = Entries(Value(head, "AddedBots")).Select(s => scoredBots.Contains(BotName(s))
                ? rotations[distinct ? BotName(s) : primaryBot] : s).ToList();
            head = SetFields(head, new Dictionary<string, string> {
                { "AddedBots", string.Join(";", slots.Count > 0 ? slots.AsEnumerable() : rotations.Values) },
                { "BotCharacters", string.Join(";", available) }
            });
            return body;
        }

        // A bot can equip a weapon on either profile. One weapon can serve several different targets.
        static Dictionary<string, double> HealthByContactWeapon(string body, List<string> bots, List<string> characters)
        {
            var contact = Names(Blocks(body, "Weapon").Where(w => Same(Value(w, "Explosive"), "true") &&
                Same(Value(w, "ExplodesOnContactWithEnemy"), "true") && Number(Value(w, "SelfDamageMultiplier"), 0) > 0)
                .Select(w => Value(w, "Name")));
            var health = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
            foreach (string character in characters)
            {
                string name = Value(character, "Name");
                double hp = Number(Value(character, "MaxHealth"), 1);
                var weapons = Entries(Value(character, "WeaponProfileNames")).Concat(bots
                    .Where(b => Same(Value(b, "CharacterProfile"), name)).SelectMany(b => Entries(Value(b, "WeaponsProfileNames"))));
                foreach (string weapon in weapons.Where(contact.Contains))
                    if (!health.ContainsKey(weapon) || health[weapon] < hp) health[weapon] = hp;
            }
            return health;
        }

        // Multiply before dividing so 50 HP needs exactly 55 damage, not 55.00000000000001.
        static double ContactSelfDamage(double hp) { return hp * 11 / 10; }

        static string ContactWeapons(string body, Dictionary<string, double> health, double limit,
            HashSet<string> playerGuns, Dictionary<string, string> keep)
        {
            var used = ProfileNames(body, "Weapon");
            return Edit(body, "Weapon", Names(health.Keys), weapon => {
                string name = Value(weapon, "Name");
                double targetSelf = ContactSelfDamage(health[name]);
                // Base the multiplier on the damage the game will actually read after rounding.
                double damage = Math.Max(0.00001, Math.Round(Math.Min(targetSelf / 10, limit), 5));
                double multiplier = damage * 10 >= targetSelf ? 10 : Math.Ceiling(targetSelf / damage);
                bool shared = playerGuns.Contains(name);
                keep[name] = shared ? Unique(used, "Tweaker_Contact") : name;
                string tuned = SetFields(weapon, new Dictionary<string, string> {
                    { "Name", keep[name] }, { "DamagePerShot", "0.0" }, { "DamageAtCenter", Format(damage) },
                    { "DamageAtEdge", Format(damage) }, { "SelfDamageMultiplier", Format(multiplier) }
                });
                return shared ? AppendProfile(weapon, tuned) : tuned;
            });
        }

        static string KeepContactWeapons(string block, string key, Dictionary<string, string> keep)
        {
            string[] slots = Value(block, key).Split(';');
            for (int i = 0; i < slots.Length; i++)
                keep.TryGetValue(slots[i].Trim(), out slots[i]);
            string weapons = slots.Any(s => s != null) ? string.Join(";", slots) : "";
            return SetFields(block, new Dictionary<string, string> { { key, weapons } });
        }

        string NeverMissBots(string body, Dictionary<string, string> playerFields, out double splash)
        {
            var bots = Blocks(body, "Bot").ToList();
            var allBots = Names(bots.Select(b => Value(b, "CharacterProfile")));
            var active = bots.Where(b => scoredBots.Contains(Value(b, "Name"))).ToList();
            var targets = Names(active.Select(b => Value(b, "CharacterProfile")));
            var characters = Blocks(body, "Character").ToList();
            var scored = characters.Where(c => targets.Contains(Value(c, "Name"))).ToList();
            var players = Names(Entries(Value(Head(text), "PlayerCharacters")));
            players.Add(playerName);
            var playerCharacters = characters.Where(c => players.Contains(Value(c, "Name"))).ToList();
            var melee = Names(scored.SelectMany(Abilities));
            melee.ExceptWith(playerCharacters.SelectMany(Abilities));
            body = Edit(body, "Melee Ability", melee, m => SetFields(m, new Dictionary<string, string> { { "HurtboxDamage", "0.0" } }));

            // Even an unticked helper must survive the splash from a miss.
            double minHp = characters.Where(c => allBots.Contains(Value(c, "Name")))
                .Select(c => Number(Value(c, "MaxHealth"), 0)).Where(h => h > 0).DefaultIfEmpty(1).Min();
            double playerHp = minHp >= 1 ? 1 : Math.Max(0.01, minHp * 0.5);
            splash = minHp >= 1 ? 0.5 : Math.Max(0.005, minHp * 0.25);
            var keep = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (AlreadyPressure)
            {
                var playerGuns = Names(playerCharacters.SelectMany(c => Entries(Value(c, "WeaponProfileNames"))));
                playerGuns.UnionWith(AbilityWeapons(body, players).Select(w => Value(w, "Name")));
                var dangerous = Names(AbilityWeapons(body, allBots).Where(w => !playerGuns.Contains(Value(w, "Name")) &&
                    Same(Value(w, "Explosive"), "true") && Number(Value(w, "Radius"), 0) > 10).Select(w => Value(w, "Name")));
                body = Edit(body, "Weapon", dangerous, w => SetFields(w, new Dictionary<string, string> { { "Radius", "3.0" } }));

                var health = HealthByContactWeapon(body, active, scored);
                if (health.Count > 0)
                {
                    // Survive three contacts, but die to a single miss even at the edge of the blast.
                    double idealChip = ContactSelfDamage(health.Values.Max()) / 10;
                    playerHp = Math.Max(0.01, Math.Min(minHp * 8, idealChip * 4));
                    double limit = Math.Min(idealChip, playerHp * 0.25);
                    splash = Math.Max(0.005, Math.Min(minHp * 0.9, playerHp * 0.125));
                    playerFields["HealthRegenPerSec"] = Format(playerHp * 100);
                    playerFields["HealthRegenDelay"] = "0.0";
                    body = ContactWeapons(body, health, limit, playerGuns, keep);
                }
            }
            playerFields["MaxHealth"] = Format(playerHp);
            body = Edit(body, "Character", targets, c => KeepContactWeapons(c, "WeaponProfileNames", keep));
            body = Edit(body, "Bot", scoredBots, b => KeepContactWeapons(b, "WeaponsProfileNames", keep));
            return Edit(body, "Character", allBots, SyncHitbox);
        }

        string PlayerWeapon(string body, Change change)
        {
            string name = Unique(ProfileNames(body, "Weapon"), change.NeverMiss ? "NeverMiss" :
                change.Pokeball ? "Tweaker_Pokeball" : "Tweaker_Bardpill");
            Match player = Profile(body, "Character Profile", playerName);
            string[] slots = Value(player.Value, "WeaponProfileNames", false).Split(';');
            slots[0] = name;
            var playerFields = new Dictionary<string, string> { { "WeaponProfileNames", string.Join(";", slots) } };
            string gun = Profile(body, "Weapon Profile", weaponName).Value;
            gun = SetFields(gun, new Dictionary<string, string> { { "Name", name } });
            if (change.Pokeball)
                gun = SetFields(gun, new Dictionary<string, string> {
                    { "Category", "FullyAuto" }, { "ShotsPerClick", "1" }, { "TimeBetweenShots", "0.01" },
                    { "DamagePerShot", Format(PokeballDamage) }, { "DamageAtMaxRange", Format(PokeballDamage) },
                    { "DamageFalloffStartDistance", "1000000.0" }, { "DamageFalloffStopDistance", "1000000.0" },
                    { "MagazineMax", "0" }, { "AmmoReloadedOnKill", "0" }, { "CancelReloadOnKill", "false" }
                });
            if (change.Bardpill)
                gun = SetFields(gun, new Dictionary<string, string> {
                    { "Category", "SemiAuto" }, { "ShotsPerClick", "1" }, { "MagazineMax", "4" }, { "AmmoPerShot", "1" },
                    { "AmmoReloadedOnKill", "1" }, { "ReloadTimeFromEmpty", "5.0" }, { "ReloadTimeFromPartial", "5.0" },
                    { "CancelReloadOnKill", "false" }
                });
            if (change.NeverMiss)
            {
                double splash;
                body = NeverMissBots(body, playerFields, out splash);
                playerFields["InvinciblePlayer"] = playerFields["BlockSelfDamage"] = "false";
                gun = NeverMissWeapon(gun, HoldToFire || change.Pokeball, splash);
            }
            body = Edit(body, "Character", Names(new[] { playerName }), b => SetFields(b, playerFields));
            return AppendProfile(body, gun);
        }

        static string NeverMissWeapon(string gun, bool automatic, double splash)
        {
            const string velocity = "X=1000000.000 Y=0.000 Z=0.000";
            var settings = new Dictionary<string, string> {
                { "Type", "Projectile" }, { "Category", automatic ? "FullyAuto" : "SemiAuto" }, { "ShotsPerClick", "1" },
                { "MuzzleVelocityMin", velocity }, { "MuzzleVelocityMax", velocity },
                { "InheritOwnerVelocity", "0.0" }, { "OriginOffset", "X=0.000 Y=0.000 Z=0.000" },
                { "GravityScale", "0.0" }, { "MaxTravelTime", "0.25" },
                { "DamageFalloffStartDistance", "1000000.0" }, { "DamageFalloffStopDistance", "1000000.0" },
                { "MagazineMax", "0" }, { "AmmoPerShot", "1" }, { "AmmoReloadedOnKill", "0" }, { "CancelReloadOnKill", "false" },
                { "Explosive", "true" }, { "Radius", "1000000.0" }, { "DamageAtCenter", Format(splash) },
                { "DamageAtEdge", Format(splash) }, { "SelfDamageMultiplier", "10.0" },
                { "ExplodesOnContactWithEnemy", "false" }, { "DelayAfterEnemyContact", "0.0" },
                { "ExplodesOnContactWithWorld", "false" }, { "DelayAfterWorldContact", "0.0" },
                { "ExplodesOnNextAttack", "false" }, { "DelayAfterSpawn", "0.0" },
                { "BlockedByWorld", "false" }, { "BounceOffWorld", "false" }, { "BounceCount", "0" }, { "Pierces", "false" },
                { "ProjectileEnemyHitRadius", "0.1" }, { "ProjectileWorldHitRadius", "0.0" },
                { "ProjectileAcceleration", "0.0" }, { "HomingProjectileAcceleration", "0.0" },
                { "DelayBeforeShot", "0.0" }, { "ClearAttackersOnSelfDmg", "false" }
            };
            settings["DamageAtMaxRange"] = Format(Number(Value(gun, "DamagePerShot"), 0));
            return SetFields(gun, settings);
        }

        void Validate(Change change)
        {
            if (change.NeverMiss && !CanNeverMiss)
                throw new InvalidOperationException("Never Miss is only available for static clicking scenarios.");
            if (change.Vbr && !CanVbr) throw new InvalidOperationException("VBR needs a static scenario without VBR or Pressure.");
            if (change.Pressure && !CanPressure) throw new InvalidOperationException("Pressure needs a static scenario without Pressure.");
            if (change.Adaptive && !CanAdaptive) throw new InvalidOperationException("Adaptive needs a static scenario without adaptive sizing.");
            if (change.Shrink && !CanShrink) throw new InvalidOperationException("Shrink needs a static target without a rotation or Pressure.");
            if (change.Pokeball && !CanPokeball) throw new InvalidOperationException("Pokeball needs a static scenario without automatic fire.");
            if (change.Bardpill && !CanBardpill) throw new InvalidOperationException("Bardpill needs a static scenario without Bardpill, Pokeball or Never Miss.");
            if (change.Adaptive && change.Shrink) throw new InvalidOperationException("Choose either Adaptive or Shrink.");
            if (change.Bardpill && (change.NeverMiss || change.Pokeball))
                throw new InvalidOperationException("Bardpill cannot be combined with Never Miss or Pokeball.");
        }

        // Returns the bytes of the new copy. The loaded scenario itself never changes.
        public byte[] Build(string newName, Change change, IEnumerable<Target> targets)
        {
            return Build(newName, change, targets.Select(t => new TargetEdit { Target = t, Change = change }));
        }

        List<TargetEdit> EffectiveEdits(IEnumerable<TargetEdit> edits)
        {
            var changes = edits.ToDictionary(e => e.Target, e => e.Change);
            var original = new Change();
            return Targets.Select(t => new TargetEdit {
                Target = t, Change = changes.ContainsKey(t) ? changes[t] : original
            }).ToList();
        }

        string EditCharacters(string body, int offset, List<TargetEdit> edits, bool mode,
            Dictionary<string, double> speeds, HashSet<string> scored)
        {
            var names = ProfileNames(body, "Character");
            var moved = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var copies = new List<string>();
            // Change the original blocks backwards so their recorded offsets stay valid.
            foreach (var family in edits.GroupBy(e => e.Target.Start).OrderByDescending(g => g.Key))
            {
                Target t = family.First().Target;
                string original = text.Substring(t.Start, t.Length);
                var buckets = family.GroupBy(e => e.Change.Stats).ToList();
                var keep = buckets.FirstOrDefault(b => !b.First().Change.HasStats) ?? buckets.First();
                foreach (var bucket in buckets)
                {
                    Change c = bucket.First().Change;
                    string name = t.CharacterName;
                    string block = ChangeHealth(Speed(Scale(original, SizeKeys, c.Size), c.Speed), t, c);
                    bool split = t.SharedWithPlayer ? mode || c.HasStats : bucket != keep;
                    if (split)
                    {
                        name = Unique(names, name + " Target");
                        copies.Add(SetFields(block, new Dictionary<string, string> { { "Name", name } }));
                        foreach (var edit in bucket) moved[edit.Target.BotName] = name;
                    }
                    else if (block != original)
                    {
                        int start = t.Start - offset;
                        body = body.Remove(start, t.Length).Insert(start, block);
                    }
                    if (c.Speed != 1) speeds[name] = c.Speed;
                    if (mode && bucket.Any(e => e.Target.IsBot && (scoredBots.Contains(e.Target.BotName) ||
                        (scoredBots.Count == 0 && scoredCharacters.Contains(t.CharacterName))))) scored.Add(name);
                }
            }
            foreach (string copy in copies) body = AppendProfile(body, copy);
            if (moved.Count == 0) return body;
            return Regex.Replace(body, BotSection, m => {
                string name;
                return moved.TryGetValue(Value(m.Value, "Name"), out name)
                    ? SetFields(m.Value, new Dictionary<string, string> { { "CharacterProfile", name } }) : m.Value;
            });
        }

        public byte[] Build(string newName, Change scenarioChange, IEnumerable<TargetEdit> edits)
        {
            Change change = scenarioChange;
            Validate(change);
            // Everything from [Map Data] through EOF belongs to the map, even on non-static copies.
            string head = Head(text);
            Match map = MapHeader.Match(text);
            string mapData = map.Success ? text.Substring(map.Index) : "";
            string body = text.Substring(head.Length, text.Length - head.Length - mapData.Length);
            var effective = EffectiveEdits(edits);
            var speeds = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
            var characters = Names(new string[0]);
            body = EditCharacters(body, head.Length, effective, change.HasStaticMode, speeds, characters);
            body = Dashes(body, speeds);
            if (change.Vbr) body = AddVbr(body, characters, speeds);
            if (change.Pressure) body = AddPressure(body, characters);
            // Shrink copies the final equipment, health and matched hitboxes into each step.
            if (change.Pokeball || change.Bardpill || change.NeverMiss) body = PlayerWeapon(body, change);
            if (change.Shrink) body = AddShrink(body, ref head, effective);
            if (mapData.Length > 0)
                body = change.HasStaticMode || !body.EndsWith("\n") ? AppendProfile(body, mapData) : body + mapData;
            if (change.Adaptive)
                head = SetFields(head, new Dictionary<string, string> {
                    { "IsTargetSizeActive", "true" }, { "IsHeightLocked", "false" }, { "PerformanceMetricType", "Accuracy" },
                    { "TargetSizeBaseMultiplier", "1.0" }, { "MinTargetSizeMultiplier", "0.5" }, { "MaxTargetSizeMultiplier", "1.5" },
                    { "PerformanceTarget", "0.95" }, { "PerformanceThreshold", "0.01" }, { "AdjustmentRate", "0.05" },
                    { "AdjustmentInterval", "1.5" }
                });
            if (change.NeverMiss)
                head = SetFields(head, new Dictionary<string, string> {
                    { "PlayerMaxLives", "1" }, { "InvinciblePlayer", "false" }
                });
            string credit = " " + CreditStart + Value(head, "Name") + "\"" +
                (Value(head, "AuthorsTag").Length > 0 ? " by " + Value(head, "AuthorsTag") : "") + CreditEnding;
            string summary = CustomSummary(effective);
            if (summary.Length > 0)
                credit = (Value(head, "Description").Length > 0 ? " | " : "") + BotSummaryStart + summary + credit;
            head = new Regex(@"(?m)^(" + Bom + @")?Name=[^\r\n]*").Replace(head, m => m.Groups[1].Value + "Name=" + newName, 1);
            var description = new Regex(@"(?m)^(?:" + Bom + @")?Description=[^\r\n]*");
            if (description.IsMatch(head)) head = description.Replace(head, m => m.Value + credit, 1);
            else
            {
                string newline = head.Contains("\r\n") ? "\r\n" : "\n";
                if (!head.EndsWith("\n")) head += newline;
                head += "Description=" + credit.TrimStart() + newline;
            }
            return Bytes.GetBytes(head + body);
        }

        // A copy can itself be edited. Only the last credit and its own summary describe this edit.
        internal static string CopySource(string description, out string summary)
        {
            summary = "";
            if (string.IsNullOrEmpty(description) || !description.EndsWith(CreditEnding, StringComparison.Ordinal)) return "";
            int credit = description.LastIndexOf(CreditStart, StringComparison.Ordinal);
            if (credit < 0) return "";
            int start = credit + CreditStart.Length;
            string fields = description.Substring(start, description.Length - CreditEnding.Length - start);
            Match source = Regex.Match(fields, @"^(.+)""(?: by .+)?\z");
            if (!source.Success) return "";

            string before = description.Substring(0, credit).TrimEnd();
            int previous = before.LastIndexOf(CreditEnding, StringComparison.Ordinal);
            if (previous >= 0) before = before.Substring(previous + CreditEnding.Length);
            int marker = before.LastIndexOf(BotSummaryStart, StringComparison.Ordinal);
            int separator = before.LastIndexOf(" | ", StringComparison.Ordinal);
            summary = marker >= 0 ? before.Substring(marker) : separator >= 0 ? before.Substring(separator + 3) : before;
            return Clean(source.Groups[1].Value);
        }

        internal static string Clean(string name)
        {
            return Regex.Replace(Regex.Replace(name, @"[^\x20-\x7E]|[<>:""/\\|?*]", ""), " {2,}", " ").Trim();
        }

        static string Changes(Change c)
        {
            var parts = new List<string>();
            if (c.Size != 1) parts.Add(Percent(c.Size) + (c.Size > 1 ? " Bigger" : " Smaller"));
            if (c.Speed != 1) parts.Add(Percent(c.Speed) + (c.Speed > 1 ? " Faster" : " Slower"));
            parts.AddRange(c.Modes());
            return (string.Join(" ", parts) + Ending(c)).Trim();
        }

        public string SuggestName(Change c) { return Clean(Name + " " + Changes(c)); }

        // Keep the raw profile bytes for the description. Only filenames need sanitizing.
        static string CustomSummary(List<TargetEdit> edits)
        {
            var relevant = edits.Where(e => (e.Target.IsBot && e.Target.Radius > 1) || e.Change.HasStats);
            if (relevant.Select(e => e.Change.Stats).Distinct().Take(2).Count() < 2) return "";
            return string.Join(", ", edits.Where(e => e.Change.HasStats).Select(e =>
                (e.Target.BotName ?? e.Target.CharacterName) + " " + Changes(new Change().WithStats(e.Change))));
        }

        public string SuggestName(Change scenarioChange, IEnumerable<TargetEdit> edits)
        {
            return SuggestName(scenarioChange, edits, 100);
        }

        internal string SuggestName(Change scenarioChange, IEnumerable<TargetEdit> edits, int limit)
        {
            var effective = EffectiveEdits(edits);
            string summary = CustomSummary(effective);
            var changed = effective.Where(e => e.Change.HasStats).ToList();
            if (summary.Length == 0)
                return SuggestName(scenarioChange.WithStats(changed.Count == 0 ? new Change() : changed[0].Change));
            string modes = string.Join(" ", scenarioChange.Modes());
            string name = Clean(Name + " - " + Readable(summary) + " " + modes);
            if (name.Length <= limit) return name;
            string suffix = Clean("Custom (" + changed.Count + (changed.Count == 1 ? " bot) " : " bots) ") + modes);
            string prefix = Clean(Name);
            while (prefix.Length + suffix.Length + 1 > limit && prefix.Length > 0)
                prefix = prefix.Substring(0, Math.Max(0, prefix.LastIndexOf(' ')));
            return (prefix + " " + suffix).Trim();
        }

        // The part of the name that tells variants apart, such as " 130% HP 50% Regen".
        public static string Ending(Change c)
        {
            string s = "";
            if (c.Health != 1) s += " " + Short(c.Health * 100) + "% HP";
            if (c.Regen >= 0) s += " " + Short(c.Regen * 100) + "% Regen";
            return s;
        }

        static string Short(double d) { return Math.Round(d, 1).ToString("0.#", Inv); }

        static string Percent(double d) { return Math.Round(Math.Abs(d - 1) * 100, 1).ToString("0.#", Inv) + "%"; }
    }

    public class DeleteResult
    {
        public ScenarioInfo Item { get; internal set; }
        public string Problem { get; internal set; }
        public bool Recycled { get { return Problem == null; } }
        internal IShellItem BinItem;
    }

    // Where KovaaK's lives and where local copies are saved.
    public class Library
    {
        const string AppId = "824270";
        public string ScenarioFolder { get; private set; }
        public string WorkshopFolder { get; private set; }
        public string GameFolder { get; private set; }
        internal string SteamApps { get; private set; }

        // steamApps is the "steamapps" folder that KovaaK's is installed in.
        public Library(string steamApps)
        {
            SteamApps = steamApps;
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

        // Never follow a link into another library or back into the same folder.
        static IEnumerable<string> ScenarioFiles(string root)
        {
            var pending = new Stack<DirectoryInfo>();
            pending.Push(new DirectoryInfo(root));
            while (pending.Count > 0)
            {
                var folder = pending.Pop();
                FileSystemInfo[] entries;
                try
                {
                    if (!folder.Exists || (folder.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    entries = folder.GetFileSystemInfos();
                }
                catch (UnauthorizedAccessException) { continue; }
                catch (IOException) { continue; }
                foreach (var entry in entries)
                {
                    if ((entry.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    if (entry is DirectoryInfo) pending.Push((DirectoryInfo)entry);
                    else if (entry.Extension.Equals(".sce", StringComparison.OrdinalIgnoreCase)) yield return entry.FullName;
                }
            }
        }

        static byte[] Fingerprint(byte[] bytes)
        {
            using (var hash = SHA256.Create()) return hash.ComputeHash(bytes);
        }

        static ScenarioInfo CopyInfo(string path, string name, string author, byte[] bytes)
        {
            return new ScenarioInfo { Path = path, Name = name, Author = author, IsMine = true,
                MadeByTweaker = true, Fingerprint = Fingerprint(bytes) };
        }

        public List<ScenarioInfo> List()
        {
            var all = new List<ScenarioInfo>();
            foreach (string folder in new[] { ScenarioFolder, WorkshopFolder })
            {
                foreach (string file in ScenarioFiles(folder))
                {
                    try
                    {
                        byte[] bytes = File.ReadAllBytes(file);
                        var s = new Scenario(bytes);
                        bool local = folder == ScenarioFolder;
                        var item = local && s.MadeByTweaker && SafePath(file) != null
                            ? CopyInfo(file, s.Name, s.Author, bytes)
                            : new ScenarioInfo { Path = file, Name = s.Name, Author = s.Author, IsMine = local };
                        item.ModifiedUtc = File.GetLastWriteTimeUtc(file);
                        all.Add(item);
                    }
                    catch (InvalidDataException) { }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
            }
            return all.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        }

        // Says what is wrong with a name, or returns null when it's fine.
        public string NameProblem(string name, IEnumerable<ScenarioInfo> existing)
        {
            string problem = InvalidName(name);
            if (problem != null) return problem;
            if (existing.Any(s => string.Equals(s.Name, name, StringComparison.OrdinalIgnoreCase)) || File.Exists(FileFor(name)))
                return "You already have a scenario with that name.";
            return null;
        }

        static string InvalidName(string name)
        {
            if (string.IsNullOrWhiteSpace(name)) return "Give your copy a name.";
            if (name.Length > 100) return "That name is too long.";
            if (Regex.IsMatch(name, @"[^\x20-\x7E]")) return "Use plain English letters, numbers and symbols in the name.";
            if (name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return "A name can't contain  < > : \" / \\ | ? *";
            if (name.EndsWith(".")) return "A name can't end with a full stop.";
            if (Regex.IsMatch(name, @"^(con|prn|aux|nul|com\d|lpt\d)(\.|$)", RegexOptions.IgnoreCase)) return "Windows doesn't allow that name.";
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

        public ScenarioInfo SaveCopy(Scenario source, string name, Change change, IEnumerable<Target> picked)
        {
            return SaveCopy(source, name, change, picked.Select(t => new TargetEdit { Target = t, Change = change }));
        }

        public ScenarioInfo SaveCopy(Scenario source, string newName, Change scenarioChange, IEnumerable<TargetEdit> edits)
        {
            string name = newName;
            byte[] bytes = source.Build(name, scenarioChange, edits);
            var copy = CopyInfo(Save(name, bytes), name, source.Author, bytes);
            copy.ModifiedUtc = DateTime.UtcNow;
            return copy;
        }

        string SafePath(string path)
        {
            if (string.IsNullOrEmpty(path) || !Regex.IsMatch(path, @"^[A-Za-z]:[\\/]") || path.IndexOf(':', 2) >= 0)
                return null;
            string full = Path.GetFullPath(path);
            string root = Path.GetFullPath(ScenarioFolder).TrimEnd('\\') + "\\";
            // Reject traversal even if the normalized destination ends up back inside.
            if (!full.Equals(path.Replace('/', '\\'), StringComparison.OrdinalIgnoreCase) ||
                !full.StartsWith(root, StringComparison.OrdinalIgnoreCase) ||
                !Path.GetExtension(full).Equals(".sce", StringComparison.OrdinalIgnoreCase) ||
                full.IndexOf(@"\workshop\content\", StringComparison.OrdinalIgnoreCase) >= 0) return null;

            if ((File.GetAttributes(full) & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0) return null;
            for (var dir = Directory.GetParent(full); dir != null; dir = dir.Parent)
                if ((File.GetAttributes(dir.FullName) & FileAttributes.ReparsePoint) != 0) return null;
            return full;
        }

        // Even a different Tweaker copy at the same path isn't the one the person selected.
        static bool Unchanged(ScenarioInfo item, string path)
        {
            byte[] bytes = File.ReadAllBytes(path);
            return new Scenario(bytes).MadeByTweaker && Fingerprint(bytes).SequenceEqual(item.Fingerprint);
        }

        public static bool CanUpload(ScenarioInfo item)
        {
            return item != null && item.IsMine && item.MadeByTweaker && item.OnlineId == 0 &&
                item.Fingerprint != null && InvalidName(item.Name) == null &&
                Path.GetFileName(item.Path) == item.Name + ".sce";
        }

        internal Scenario ReadUpload(ScenarioInfo item)
        {
            byte[] bytes;
            return ReadUpload(item, out bytes);
        }

        // Read again after the name searches. Only these verified bytes go into the package.
        Scenario ReadUpload(ScenarioInfo item, out byte[] bytes)
        {
            string path = CanUpload(item) ? SafePath(item.Path) : null;
            if (path == null) throw new InvalidDataException("Choose a saved Tweaker copy whose filename matches its scenario name.");
            bytes = File.ReadAllBytes(path);
            if (!Fingerprint(bytes).SequenceEqual(item.Fingerprint))
                throw new InvalidDataException("This copy changed. Refresh your scenarios and check it before uploading.");
            var scenario = new Scenario(bytes);
            if (!scenario.MadeByTweaker || scenario.Name != item.Name)
                throw new InvalidDataException("The saved name or editing credit doesn't match this copy.");
            return scenario;
        }

        internal void WithUpload(ScenarioInfo item, Action<string, string, string> draw, Action<Scenario, string, string, string> send)
        {
            byte[] bytes;
            Scenario saved = ReadUpload(item, out bytes);
            string root = Path.Combine(Path.GetTempPath(), "st-" + Guid.NewGuid().ToString("N"));
            string content = Path.Combine(root, "content");
            string file = Path.Combine(content, saved.Name + ".sce");
            string preview = Path.Combine(root, "preview.png");
            try
            {
                Directory.CreateDirectory(content);
                File.WriteAllBytes(file, bytes);
                draw(preview, saved.Name, saved.Description);
                using (File.OpenRead(file))
                using (var png = File.OpenRead(preview))
                {
                    if (png.Length == 0 || !Directory.GetFileSystemEntries(content).SequenceEqual(new[] { file }) ||
                        !File.ReadAllBytes(file).SequenceEqual(bytes))
                        throw new InvalidDataException("The upload files couldn't be prepared.");
                    send(saved, content, preview, saved.WorkshopMetadata(bytes));
                }
            }
            finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
        }

        public List<DeleteResult> Delete(IEnumerable<ScenarioInfo> selected, Func<string, bool> recycle = null)
        {
            var results = new List<DeleteResult>();
            foreach (var item in selected)
            {
                var result = new DeleteResult { Item = item };
                results.Add(result);
                try
                {
                    string path = item != null && item.IsMine && item.MadeByTweaker && item.OnlineId == 0
                        ? SafePath(item.Path) : null;
                    if (path == null) result.Problem = "Only local copies made with Scenario Tweaker can be deleted.";
                    else if (!Unchanged(item, path)) result.Problem = "The file has changed.";
                    else
                    {
                        bool moved;
                        if (recycle != null) moved = recycle(path);
                        else
                        {
                            result.BinItem = RecycleBin.Move(path, () => SafePath(path) != null && Unchanged(item, path));
                            moved = result.BinItem != null;
                        }
                        if (!moved || File.Exists(path)) result.Problem = "Windows couldn't confirm the move to the Recycle Bin.";
                    }
                }
                catch (FileNotFoundException) { result.Problem = "The file is missing."; }
                catch (DirectoryNotFoundException) { result.Problem = "The folder is missing."; }
                catch (UnauthorizedAccessException) { result.Problem = "Windows denied access."; }
                catch (InvalidDataException) { result.Problem = "The file has changed."; }
                catch (IOException) { result.Problem = "The file is in use or can't be read."; }
                catch (Exception) { result.Problem = "Windows couldn't move the file to the Recycle Bin."; }
            }
            return results;
        }
    }

    // One Shell operation per file. A veto or cancellation stops just that file.
    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    sealed class RecycleBin : IFileOperationProgressSink
    {
        internal const uint FOF_NO_UI = 0x0614;
        const uint FOF_NO_CONNECTED_ELEMENTS = 0x2000;
        const uint FOFX_RECYCLEONDELETE = 0x00080000, TSF_DELETE_RECYCLE_IF_POSSIBLE = 0x80;
        const int E_ABORT = unchecked((int)0x80004004);
        readonly Func<bool> stillSafe;
        IShellItem recycled;

        internal RecycleBin(Func<bool> stillSafe) { this.stillSafe = stillSafe; }

        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        static extern void SHCreateItemFromParsingName(string path, IntPtr context, ref Guid iid, out IShellItem item);

        internal static IShellItem Move(string path, Func<bool> stillSafe)
        {
            var sink = new RecycleBin(stillSafe);
            var operation = (IFileOperation)new FileOperation();
            IShellItem source = null;
            try
            {
                Guid iid = typeof(IShellItem).GUID;
                SHCreateItemFromParsingName(path, IntPtr.Zero, ref iid, out source);
                operation.SetOperationFlags(FOFX_RECYCLEONDELETE | FOF_NO_UI | FOF_NO_CONNECTED_ELEMENTS);
                operation.DeleteItem(source, sink);
                int hr = operation.PerformOperations();
                bool aborted;
                operation.GetAnyOperationsAborted(out aborted);
                return hr >= 0 && !aborted ? sink.recycled : null;
            }
            finally
            {
                Marshal.ReleaseComObject(operation);
                if (source != null) Marshal.ReleaseComObject(source);
            }
        }

        public int PreDeleteItem(uint flags, IntPtr item)
        {
            // Windows can drop the recycle flag if this item would be deleted permanently.
            if ((flags & TSF_DELETE_RECYCLE_IF_POSSIBLE) == 0) return E_ABORT;
            try { return stillSafe() ? 0 : E_ABORT; }
            catch (Exception) { return E_ABORT; }
        }

        public void PostDeleteItem(uint flags, IntPtr item, int hr, IShellItem binItem)
        {
            // A successful queue or even a missing source alone doesn't prove recycling.
            recycled = hr >= 0 ? binItem : null;
        }

        public void StartOperations() { }
        public void FinishOperations(int hr) { }
        public void PreRenameItem(uint flags, IntPtr item, IntPtr name) { }
        public void PostRenameItem(uint flags, IntPtr item, IntPtr name, int hr, IntPtr created) { }
        public void PreMoveItem(uint flags, IntPtr item, IntPtr folder, IntPtr name) { }
        public void PostMoveItem(uint flags, IntPtr item, IntPtr folder, IntPtr name, int hr, IntPtr created) { }
        public void PreCopyItem(uint flags, IntPtr item, IntPtr folder, IntPtr name) { }
        public void PostCopyItem(uint flags, IntPtr item, IntPtr folder, IntPtr name, int hr, IntPtr created) { }
        public void PreNewItem(uint flags, IntPtr folder, IntPtr name) { }
        public void PostNewItem(uint flags, IntPtr folder, IntPtr name, IntPtr template, uint attributes, int hr, IntPtr created) { }
        public void UpdateProgress(uint total, uint done) { }
        public void ResetTimer() { }
        public void PauseTimer() { }
        public void ResumeTimer() { }
    }

    // Shell interfaces in native method order. Keep the slots for unused operations.
    [ComImport, Guid("3AD05575-8857-4850-9277-11B85BDB8E09")]
    class FileOperation { }

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellItem
    {
        void BindToHandler(IntPtr context, ref Guid handler, ref Guid iid, out IntPtr result);
        void GetParent(out IShellItem parent);
        void GetDisplayName(uint kind, [MarshalAs(UnmanagedType.LPWStr)] out string name);
    }

    [ComImport, Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileOperation
    {
        void Advise(IFileOperationProgressSink sink, out uint cookie);
        void Unadvise(uint cookie);
        void SetOperationFlags(uint flags);
        void SetProgressMessage(IntPtr message);
        void SetProgressDialog(IntPtr dialog);
        void SetProperties(IntPtr properties);
        void SetOwnerWindow(IntPtr window);
        void ApplyPropertiesToItem(IntPtr item);
        void ApplyPropertiesToItems(IntPtr items);
        void RenameItem(IntPtr item, IntPtr name, IntPtr sink);
        void RenameItems(IntPtr items, IntPtr name);
        void MoveItem(IntPtr item, IntPtr folder, IntPtr name, IntPtr sink);
        void MoveItems(IntPtr items, IntPtr folder);
        void CopyItem(IntPtr item, IntPtr folder, IntPtr name, IntPtr sink);
        void CopyItems(IntPtr items, IntPtr folder);
        void DeleteItem(IShellItem item, IFileOperationProgressSink sink);
        void DeleteItems(IntPtr items);
        void NewItem(IntPtr folder, uint attributes, IntPtr name, IntPtr template, IntPtr sink);
        [PreserveSig] int PerformOperations();
        void GetAnyOperationsAborted([MarshalAs(UnmanagedType.Bool)] out bool aborted);
    }

    [ComVisible(true), Guid("04B0F1A7-9490-44BC-96E1-4296A31252E2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IFileOperationProgressSink
    {
        void StartOperations();
        void FinishOperations(int hr);
        void PreRenameItem(uint flags, IntPtr item, IntPtr name);
        void PostRenameItem(uint flags, IntPtr item, IntPtr name, int hr, IntPtr created);
        void PreMoveItem(uint flags, IntPtr item, IntPtr folder, IntPtr name);
        void PostMoveItem(uint flags, IntPtr item, IntPtr folder, IntPtr name, int hr, IntPtr created);
        void PreCopyItem(uint flags, IntPtr item, IntPtr folder, IntPtr name);
        void PostCopyItem(uint flags, IntPtr item, IntPtr folder, IntPtr name, int hr, IntPtr created);
        [PreserveSig] int PreDeleteItem(uint flags, IntPtr item);
        void PostDeleteItem(uint flags, IntPtr item, int hr, IShellItem binItem);
        void PreNewItem(uint flags, IntPtr folder, IntPtr name);
        void PostNewItem(uint flags, IntPtr folder, IntPtr name, IntPtr template, uint attributes, int hr, IntPtr created);
        void UpdateProgress(uint total, uint done);
        void ResetTimer();
        void PauseTimer();
        void ResumeTimer();
    }
}

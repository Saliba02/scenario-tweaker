// Finds scenarios in KovaaK's online list and asks the Steam program to fetch them.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace ScenarioTweaker
{
    // Something the person can understand and act on.
    public class OnlineException : Exception { public OnlineException(string message) : base(message) { } }

    public class OnlinePage
    {
        public List<ScenarioInfo> Items = new List<ScenarioInfo>();
        public int Total;
    }

    // KovaaK's own public list of scenarios, most played first.
    public static class OnlineList
    {
        const string Base = "https://kovaaks.com/webapp-backend/scenario/";
        public const int PageSize = 50;

        static Dictionary<string, object> Get(string address)
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            try
            {
                var request = (HttpWebRequest)WebRequest.Create(Base + address);
                request.Timeout = request.ReadWriteTimeout = 15000;
                request.UserAgent = "ScenarioTweaker";
                request.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;
                using (var response = request.GetResponse())
                using (var reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
                    return (Dictionary<string, object>)new JavaScriptSerializer { MaxJsonLength = int.MaxValue }.DeserializeObject(reader.ReadToEnd());
            }
            catch (WebException e)
            {
                if (e.Response != null) throw new OnlineException("KovaaK's online list refused that search. Try different words.");
                throw new OnlineException("KovaaK's online list can't be reached. Check your internet, then try again.");
            }
            catch (IOException) { throw new OnlineException("KovaaK's online list stopped answering. Try again."); }
            catch (Exception e)
            {
                if (e is ArgumentException || e is InvalidCastException || e is InvalidOperationException)
                    throw new OnlineException("KovaaK's online list sent something the app doesn't understand.");
                throw;
            }
        }

        static object Field(object o, string key)
        {
            var d = o as Dictionary<string, object>;
            object v;
            return d != null && d.TryGetValue(key, out v) ? v : null;
        }

        const int BigPage = 100;       // the most KovaaK's gives at once
        const int MostPages = 20;

        // KovaaK's only finds words that sit right next to each other, in that order.
        // So for several words, this gets everything with the rarest word and checks the others here.
        public static OnlinePage Search(string text, int page)
        {
            return Search(text, page, Ask);
        }

        public static OnlinePage Search(string text, int page, Func<string, int, int, OnlinePage> ask)
        {
            string[] words = text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            if (words.Length < 2) return ask(string.Concat(words), page, PageSize);

            var result = new OnlinePage();
            if (page > 0) return result;                    // everything is in the first answer
            ServicePointManager.DefaultConnectionLimit = Math.Max(ServicePointManager.DefaultConnectionLimit, 6);
            OnlinePage[] first = InOrder(words, w => ask(w, 0, BigPage));
            int rarest = Enumerable.Range(0, words.Length).OrderBy(i => first[i].Total).First();
            int pages = Math.Min(MostPages, (first[rarest].Total + BigPage - 1) / BigPage);
            var rows = first[rarest].Items.Concat(InOrder(Enumerable.Range(1, Math.Max(0, pages - 1)).ToArray(), p => ask(words[rarest], p, BigPage)).SelectMany(p => p.Items));
            // Only very common words are cut off; KovaaK's own answer then fills in exact matches.
            if (first[rarest].Total > BigPage * MostPages) rows = rows.Concat(ask(text, 0, BigPage).Items);

            result.Items = rows.Where(s => words.All(w => s.Name.IndexOf(w, StringComparison.OrdinalIgnoreCase) >= 0))
                .GroupBy(s => s.OnlineId).Select(g => g.First()).ToList();
            result.Total = result.Items.Count;
            return result;
        }

        // Runs a few requests at the same time and keeps the answers in order.
        static TOut[] InOrder<TIn, TOut>(TIn[] inputs, Func<TIn, TOut> work)
        {
            var answers = new TOut[inputs.Length];
            try { Parallel.For(0, inputs.Length, new ParallelOptions { MaxDegreeOfParallelism = 4 }, i => answers[i] = work(inputs[i])); }
            catch (AggregateException e)
            {
                OnlineException known = e.Flatten().InnerExceptions.OfType<OnlineException>().FirstOrDefault();
                if (known != null) throw known;
                throw;
            }
            return answers;
        }

        static Dictionary<string, object> Popular(string words, int page, int size)
        {
            return Get("popular?page=" + page + "&max=" + size +
                (words.Trim().Length > 0 ? "&scenarioNameSearch=" + Uri.EscapeDataString(words.Trim()) : ""));   // a blank search is refused
        }

        // Use the entire name as a phrase. The interactive word search can truncate common words.
        internal static TitlePage Titles(string name, int page)
        {
            var answer = Popular(name, page, BigPage);
            var rows = Field(answer, "data") as object[];
            int total;
            if (rows == null || !int.TryParse(Convert.ToString(Field(answer, "total")), out total))
                throw new InvalidDataException();
            var result = new TitlePage { Total = total };
            foreach (var row in rows)
                result.Titles.Add(Convert.ToUInt64(Field(row, "leaderboardId")), Field(row, "scenarioName") as string);
            return result;
        }

        static OnlinePage Ask(string words, int page, int size)
        {
            var answer = Popular(words, page, size);
            var result = new OnlinePage { Total = Convert.ToInt32(Field(answer, "total") ?? 0) };
            foreach (object row in (Field(answer, "data") as object[]) ?? new object[0])
            {
                string name = Field(row, "scenarioName") as string;
                if (string.IsNullOrEmpty(name)) continue;
                var authors = (Field(Field(row, "scenario"), "authors") as object[]) ?? new object[0];
                result.Items.Add(new ScenarioInfo {
                    Name = name,
                    Author = string.Join(", ", authors.OfType<string>().Where(a => a.Trim().Length > 0)),
                    Plays = Convert.ToInt64(Field(Field(row, "counts"), "plays") ?? 0),
                    OnlineId = Convert.ToInt32(Field(row, "leaderboardId") ?? 0) });
            }
            return result;
        }

        // The Steam number of whoever uploaded it. Many scenarios share a name, so this picks the right one.
        public static ulong Uploader(int onlineId)
        {
            ulong id;
            return ulong.TryParse(Field(Get("details?leaderboardId=" + onlineId), "steamId") as string, out id) ? id : 0;
        }
    }

    public enum WorkshopVisibility { Private = 2, FriendsOnly = 1, Public = 0 }

    public class TitlePage
    {
        public int Total;
        public readonly Dictionary<ulong, string> Titles = new Dictionary<ulong, string>();
    }

    public class WorkshopDetails
    {
        public ulong ItemId;
        public string Title, Tags;
        public WorkshopVisibility Visibility;
        public int ContentBytes, PreviewBytes;
        public bool HasPreview;
    }

    public interface IWorkshop
    {
        void Init(string gameFolder);
        void Shutdown();
        TitlePage Published(int page);
        TitlePage Search(string title, int page);
        ulong CreateItem();
        bool StartItemUpdate(ulong id);
        bool SetTitle(string title);
        bool SetDescription(string description);
        bool SetVisibility(WorkshopVisibility visibility);
        bool SetTag(string tag);
        bool SetContent(string folder);
        bool SetPreview(string file);
        ulong SubmitItemUpdate();
        void Progress(out ulong done, out ulong total);
        byte[] Poll(ulong call, int callback, int size);
        WorkshopDetails Read(ulong id);
    }

    public class UploadResult
    {
        public ulong ItemId { get; internal set; }
        public string ItemLink { get { return ItemId == 0 ? null : "steam://url/CommunityFilePage/" + ItemId.ToString(CultureInfo.InvariantCulture); } }
        public bool AlreadyUploaded { get; internal set; }
        public bool NeedsAgreement { get; internal set; }
        public string Problem { get; internal set; }
    }

    public sealed class WorkshopUpload
    {
        readonly IWorkshop steam;
        readonly Func<string, int, TitlePage> online;
        readonly int submitSeconds;

        public WorkshopUpload() : this(new SteamFetcher.NativeWorkshop(), OnlineList.Titles) { }

        public WorkshopUpload(IWorkshop steam, Func<string, int, TitlePage> online, int submitSeconds = 240)
        {
            this.steam = steam;
            this.online = online;
            this.submitSeconds = submitSeconds;
        }

        void CheckOnlineName(string title)
        {
            const string source = "KovaaK's online list";
            var seen = new HashSet<ulong>();
            int total = -1;
            var timer = Stopwatch.StartNew();
            for (int page = 0; page < 10 && timer.Elapsed.TotalSeconds < 30; page++)
            {
                TitlePage answer;
                try { answer = online(title, page); }
                catch (Exception) { throw new OnlineException("Couldn't check " + source + ". Nothing was created. Try again later."); }
                if (answer == null || answer.Total < 0 || (page > 0 && answer.Total != total)) break;
                total = answer.Total;
                foreach (var row in answer.Titles)
                {
                    if (row.Key == 0 || row.Key == ulong.MaxValue || !seen.Add(row.Key) || string.IsNullOrWhiteSpace(row.Value))
                        throw new OnlineException("The results from " + source + " were incomplete. Nothing was created.");
                    if (string.Equals(row.Value.Trim(), title, StringComparison.OrdinalIgnoreCase))
                        throw new OnlineException("That name is already on " + source + ". Save a copy with a different name.");
                }
                if (seen.Count == total) return;
                if (seen.Count > total || answer.Titles.Count == 0) break;
            }
            throw new OnlineException("Couldn't check every match on " + source + ". Nothing was created. Try a more specific name.");
        }

        // Steam ranks fuzzy matches and can repeat items. Count returned rows for
        // paging, but compare each item only once. Only public search is capped.
        ulong FindWorkshopTitle(string title, bool mine)
        {
            const int maxMatches = 150, maxPages = 5;
            var seen = new HashSet<ulong>();
            int rows = 0, total = 0;
            for (int page = 0; mine || page < maxPages; page++)
            {
                TitlePage answer;
                try { answer = mine ? steam.Published(page) : steam.Search(title, page); }
                catch (Exception) { throw new OnlineException("Couldn't check Steam Workshop. Nothing was created. Try again later."); }
                if (answer == null || answer.Total < answer.Titles.Count ||
                    (answer.Titles.Count == 0 && (page > 0 || answer.Total > 0)))
                    throw new OnlineException("The results from Steam Workshop were incomplete. Nothing was created.");
                if (page == 0) total = answer.Total;
                foreach (var row in answer.Titles)
                {
                    if (row.Key == 0 || row.Key == ulong.MaxValue || string.IsNullOrWhiteSpace(row.Value))
                        throw new OnlineException("The results from Steam Workshop were incomplete. Nothing was created.");
                    if (seen.Add(row.Key) && string.Equals(row.Value.Trim(), title, StringComparison.OrdinalIgnoreCase))
                        return row.Key;
                    rows++;
                    if (!mine && rows >= maxMatches) return 0;
                }
                if (rows >= total) break;
            }
            return 0;
        }

        void CheckName(string title, UploadResult result)
        {
            // Public search leaves out private and friends-only uploads.
            ulong existing = FindWorkshopTitle(title, true);
            if (existing != 0)
            {
                result.AlreadyUploaded = true;
                result.ItemId = existing;
                throw new OnlineException("You already uploaded this scenario. Workshop item " + existing + ".");
            }
            if (FindWorkshopTitle(title, false) != 0)
                throw new OnlineException("That name is already on Steam Workshop. Save a copy with a different name.");
        }

        public UploadResult Upload(Library library, ScenarioInfo copy, WorkshopVisibility visibility, Action<string> report)
        {
            var result = new UploadResult();
            bool requested = false;
            try
            {
                if (!Enum.IsDefined(typeof(WorkshopVisibility), visibility)) throw new OnlineException("Choose who can see this copy.");
                string name = library.ReadUpload(copy).Name;
                report("Checking name...");
                CheckOnlineName(name);
                lock (SteamFetcher.OneAtATime)
                {
                    steam.Init(library.GameFolder);
                    try
                    {
                        CheckName(name, result);
                        report("Preparing files...");
                        library.WithUpload(copy, Look.SavePreview, (saved, content, preview) =>
                        {
                            if (saved.Name != name) throw new OnlineException("The name changed. Check your copy again.");
                            if (saved.Description.Contains('\0') || Encoding.UTF8.GetByteCount(saved.Description) >= 8000)
                                throw new OnlineException("Steam can't accept the saved description. Nothing was created.");
                            report("Uploading...");
                            requested = true;
                            Publish(result, saved, visibility, content, preview, report);
                        });
                    }
                    finally { steam.Shutdown(); }
                }
            }
            catch (OnlineException e) { result.Problem = e.Message; }
            catch (InvalidDataException e) { result.Problem = e.Message; }
            catch (Exception) { result.Problem = requested ? "Couldn't confirm the upload." : "Couldn't prepare the upload. Check the saved file and Steam."; }
            if (result.Problem != null && requested && result.ItemId == 0)
                result.Problem += " Steam may have created an item. Check your Workshop before trying again.";
            return result;
        }

        void Publish(UploadResult result, Scenario saved, WorkshopVisibility visibility, string content, string preview, Action<string> report)
        {
            // CreateItemResult_t: result, padding, published file ID, agreement flag.
            byte[] created = Wait(steam.CreateItem(), 3403, 24, 60, null);
            ulong id = BitConverter.ToUInt64(created, 8);
            if (id != 0 && id != ulong.MaxValue) result.ItemId = id;
            result.NeedsAgreement = created[16] != 0;
            if (result.NeedsAgreement) throw new OnlineException("Accept Steam's Workshop agreement to continue.");
            if (BitConverter.ToInt32(created, 0) != 1 || result.ItemId == 0)
                throw new OnlineException("Steam couldn't confirm the new item.");
            if (!steam.StartItemUpdate(id) || !steam.SetTitle(saved.Name) || !steam.SetDescription(saved.Description) ||
                !steam.SetVisibility(visibility) || !steam.SetTag("Scenario") || !steam.SetContent(content) || !steam.SetPreview(preview))
                throw new OnlineException("Steam refused the scenario or its settings. The files weren't submitted.");

            // SubmitItemUpdateResult_t: result, agreement flag, padding, published file ID.
            int last = -1;
            byte[] submitted = Wait(steam.SubmitItemUpdate(), 3404, 16, submitSeconds, () =>
            {
                ulong done, total;
                steam.Progress(out done, out total);
                if (total == 0) return;
                int percent = (int)Math.Min(100, 100.0 * done / total);
                if (percent != last) report("Uploading... " + percent + "%");
                last = percent;
            });
            result.NeedsAgreement = submitted[4] != 0;
            if (result.NeedsAgreement) throw new OnlineException("Accept Steam's Workshop agreement, then check the item in Steam.");
            if (BitConverter.ToInt32(submitted, 0) != 1 || BitConverter.ToUInt64(submitted, 8) != id)
                throw new OnlineException("Steam didn't confirm the upload.");

            report("Verifying...");
            WorkshopDetails item = steam.Read(id);
            if (item == null || item.ItemId != id || item.Title != saved.Name || item.Visibility != visibility ||
                !(item.Tags ?? "").Split(',').Any(tag => tag.Trim() == "Scenario") ||
                item.ContentBytes <= 0 || item.PreviewBytes <= 0 || !item.HasPreview)
                throw new OnlineException("Couldn't verify the scenario, visibility and preview on Steam.");
        }

        byte[] Wait(ulong call, int callback, int size, int seconds, Action progress)
        {
            if (call == 0) throw new OnlineException("Steam refused the request.");
            var timer = Stopwatch.StartNew();
            while (true)
            {
                if (progress != null) progress();
                var answer = steam.Poll(call, callback, size);
                if (answer != null) return answer;
                if (timer.Elapsed.TotalSeconds >= seconds) throw new OnlineException("Steam took too long to answer.");
                Thread.Sleep(50);
            }
        }
    }

    // Talks to the Steam program, using the Steam file that comes with KovaaK's.
    public static class SteamFetcher
    {
        const string Dll = "steam_api64.dll";
        const string Kovaaks = "824270";
        const CallingConvention C = CallingConvention.Cdecl;
        internal static readonly object OneAtATime = new object();

        [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr LoadLibrary(string path);
        [DllImport("kernel32")] static extern bool FreeLibrary(IntPtr module);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_Init();
        [DllImport(Dll, CallingConvention = C)] static extern void SteamAPI_Shutdown();
        [DllImport(Dll, CallingConvention = C)] static extern void SteamAPI_RunCallbacks();
        [DllImport(Dll, CallingConvention = C)] static extern int SteamAPI_GetHSteamUser();
        [DllImport(Dll, CallingConvention = C, CharSet = CharSet.Ansi)] static extern IntPtr SteamInternal_FindOrCreateUserInterface(int user, string version);
        [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_CreateQueryAllUGCRequest(IntPtr ugc, int order, int kind, uint creatorApp, uint app, uint page);
        [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_CreateQueryUserUGCRequest(IntPtr ugc, uint account, int list, int kind, int order, uint creatorApp, uint app, uint page);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetSearchText(IntPtr ugc, ulong query, byte[] text);
        [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_SendQueryUGCRequest(IntPtr ugc, ulong query);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_GetQueryUGCResult(IntPtr ugc, ulong query, uint index, [Out] byte[] details);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_ReleaseQueryUGCRequest(IntPtr ugc, ulong query);
        [DllImport(Dll, CallingConvention = C)] static extern uint SteamAPI_ISteamUGC_GetItemState(IntPtr ugc, ulong item);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_DownloadItem(IntPtr ugc, ulong item, [MarshalAs(UnmanagedType.I1)] bool soon);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_GetItemInstallInfo(IntPtr ugc, ulong item, out ulong size, byte[] folder, uint folderSize, out uint time);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUtils_IsAPICallCompleted(IntPtr utils, ulong call, [MarshalAs(UnmanagedType.I1)] out bool failed);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUtils_GetAPICallResult(IntPtr utils, ulong call, [Out] byte[] result, int size, int kind, [MarshalAs(UnmanagedType.I1)] out bool failed);

        // Returns the fetched .sce file.
        public static string Fetch(string gameFolder, string name, ulong uploader)
        {
            return Connected(gameFolder, () => FetchConnected(name, uploader));
        }

        // Returns the Workshop number, or 0 if Steam doesn't have it. Downloads nothing.
        public static ulong Locate(string gameFolder, string name, ulong uploader)
        {
            return Connected(gameFolder, () => { IntPtr ugc, utils; Connect(out ugc, out utils); return FindItem(ugc, utils, name, uploader); });
        }

        // Connects only while it works, so Steam
        // shows KovaaK's as running for as short a time as possible.
        static T Connected<T>(string gameFolder, Func<T> work)
        {
            lock (OneAtATime)
            {
                string engine = Path.Combine(gameFolder, "Engine");
                string dll = Directory.Exists(engine)
                    ? Directory.EnumerateFiles(engine, Dll, SearchOption.AllDirectories).FirstOrDefault() : null;
                try
                {
                    IntPtr module = Init(dll);
                    try { return work(); }
                    finally { Shutdown(module); }
                }
                catch (EntryPointNotFoundException) { throw new OnlineException("KovaaK's was updated and the app doesn't fit it yet, so online scenarios can't be fetched."); }
            }
        }

        static IntPtr Init(string dll)
        {
            IntPtr module = dll != null && Environment.Is64BitProcess ? LoadLibrary(dll) : IntPtr.Zero;
            if (module == IntPtr.Zero)
                throw new OnlineException("The Steam part of KovaaK's is missing or incompatible.");
            try
            {
                Environment.SetEnvironmentVariable("SteamAppId", Kovaaks);
                Environment.SetEnvironmentVariable("SteamGameId", Kovaaks);
                if (!SteamAPI_Init()) throw new OnlineException("Open Steam and sign in, then try again.");
                return module;
            }
            catch { FreeLibrary(module); throw; }
        }

        static void Shutdown(IntPtr module)
        {
            try { SteamAPI_Shutdown(); }
            finally { FreeLibrary(module); }
        }

        static void Connect(out IntPtr ugc, out IntPtr utils)
        {
            int user = SteamAPI_GetHSteamUser();
            ugc = SteamInternal_FindOrCreateUserInterface(user, "STEAMUGC_INTERFACE_VERSION014");
            utils = SteamInternal_FindOrCreateUserInterface(user, "SteamUtils009");
            if (user == 0 || ugc == IntPtr.Zero || utils == IntPtr.Zero) throw new OnlineException("Steam didn't answer. Restart Steam, then try again.");
        }

        static string FetchConnected(string name, ulong uploader)
        {
            IntPtr ugc, utils;
            Connect(out ugc, out utils);
            ulong item = FindItem(ugc, utils, name, uploader);
            if (item == 0) throw new OnlineException("This one isn't on the Steam Workshop any more, so it can't be fetched.");

            const uint installed = 4, unfinished = 8 | 16 | 32;
            Func<bool> ready = () => { uint s = SteamAPI_ISteamUGC_GetItemState(ugc, item); return (s & installed) != 0 && (s & unfinished) == 0; };
            if (!ready())
            {
                if (!SteamAPI_ISteamUGC_DownloadItem(ugc, item, true)) throw new OnlineException("Steam refused to fetch this scenario.");
                if (!WaitFor(ready, 60)) throw new OnlineException("Steam is taking too long. Try again in a moment.");
            }
            ulong size; uint time;
            var folder = new byte[2048];
            if (!SteamAPI_ISteamUGC_GetItemInstallInfo(ugc, item, out size, folder, (uint)folder.Length, out time)) throw new OnlineException("Steam fetched it, but the file can't be found.");
            string where = Text(folder, 0, folder.Length);
            // An item can hold several scenarios; take the one with the right name.
            foreach (string file in Directory.Exists(where) ? Directory.GetFiles(where, "*.sce", SearchOption.AllDirectories) : new string[0])
                try { if (string.Equals(Scenario.Load(file).Name, name, StringComparison.OrdinalIgnoreCase)) return file; }
                catch (InvalidDataException) { }
            throw new OnlineException("Steam's file for this one holds a different scenario, so the app left it alone.");
        }

        static ulong FindItem(IntPtr ugc, IntPtr utils, string name, ulong uploader)
        {
            const uint app = 824270;
            const int textSearch = 11, allItems = 0, published = 0, newestFirst = 0;
            for (uint page = 1; page <= 3; page++)
            {
                ulong q = SteamAPI_ISteamUGC_CreateQueryAllUGCRequest(ugc, textSearch, allItems, app, app, page);
                SteamAPI_ISteamUGC_SetSearchText(ugc, q, Encoding.UTF8.GetBytes(name + "\0"));
                uint count; ulong found = RunQuery(ugc, utils, q, name, uploader, out count);
                if (found != 0) return found;
                if (count < 50) break;
            }
            // Very common words can bury it, so look through the uploader's own items.
            if (uploader == 0) return 0;
            for (uint page = 1; page <= 40; page++)
            {
                ulong q = SteamAPI_ISteamUGC_CreateQueryUserUGCRequest(ugc, (uint)(uploader & 0xFFFFFFFF), published, allItems, newestFirst, app, app, page);
                uint count; ulong found = RunQuery(ugc, utils, q, name, uploader, out count);
                if (found != 0) return found;
                if (count < 50) break;
            }
            return 0;
        }

        static ulong RunQuery(IntPtr ugc, IntPtr utils, ulong query, string name, ulong uploader, out uint count)
        {
            const int queryCompleted = 3401;
            count = 0;
            try
            {
                ulong call = SteamAPI_ISteamUGC_SendQueryUGCRequest(ugc, query);
                bool failed = false;
                if (!WaitFor(() => SteamAPI_ISteamUtils_IsAPICallCompleted(utils, call, out failed), 20))
                    throw new OnlineException("Steam is taking too long. Try again in a moment.");
                // Layout: query (8 bytes), result (4), count (4), total (4), cached (1), cursor (256).
                var answer = new byte[280];
                if (!SteamAPI_ISteamUtils_GetAPICallResult(utils, call, answer, answer.Length, queryCompleted, out failed) || failed || BitConverter.ToInt32(answer, 8) != 1)
                    throw new OnlineException("Steam couldn't search the Workshop just now. Try again in a moment.");
                count = BitConverter.ToUInt32(answer, 12);
                for (uint i = 0; i < count; i++)
                {
                    // Layout: item (8 bytes), four numbers (16), title (129), description (8000), then the owner.
                    var d = new byte[32768];
                    if (!SteamAPI_ISteamUGC_GetQueryUGCResult(ugc, query, i, d)) continue;
                    bool rightOwner = uploader == 0 || BitConverter.ToUInt64(d, 8160) == uploader;
                    if (rightOwner && string.Equals(Text(d, 24, 129).Trim(), name.Trim(), StringComparison.OrdinalIgnoreCase)) return BitConverter.ToUInt64(d, 0);
                }
                return 0;
            }
            finally { SteamAPI_ISteamUGC_ReleaseQueryUGCRequest(ugc, query); }
        }

        // Steamworks 1.47, Win64. Share the Steam session lock with downloads.
        internal sealed class NativeWorkshop : IWorkshop
        {
            const uint App = 824270;
            IntPtr module, ugc, utils;
            ulong update;

            [StructLayout(LayoutKind.Explicit, Size = 16)]
            struct SteamParamStringArray
            {
                [FieldOffset(0)] public IntPtr Values;
                [FieldOffset(8)] public int Count;
            }

            [DllImport(Dll, CallingConvention = C)] static extern uint SteamAPI_ISteamUtils_GetAppID(IntPtr utils);
            [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUser_GetSteamID(IntPtr user);
            [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_CreateQueryUGCDetailsRequest(IntPtr ugc, ref ulong id, uint count);
            [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_GetQueryUGCPreviewURL(IntPtr ugc, ulong query, uint index, [Out] byte[] url, uint size);
            [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_CreateItem(IntPtr ugc, uint app, int fileType);
            [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_StartItemUpdate(IntPtr ugc, uint app, ulong id);
            [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetItemTitle(IntPtr ugc, ulong update, byte[] title);
            [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetItemDescription(IntPtr ugc, ulong update, byte[] text);
            [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetItemVisibility(IntPtr ugc, ulong update, int visibility);
            [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetItemTags(IntPtr ugc, ulong update, ref SteamParamStringArray tags);
            [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetItemContent(IntPtr ugc, ulong update, byte[] folder);
            [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetItemPreview(IntPtr ugc, ulong update, byte[] file);
            [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_SubmitItemUpdate(IntPtr ugc, ulong update, byte[] note);
            [DllImport(Dll, CallingConvention = C)] static extern int SteamAPI_ISteamUGC_GetItemUpdateProgress(IntPtr ugc, ulong update, out ulong done, out ulong total);

            static byte[] Utf8(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }

            public void Init(string gameFolder)
            {
                module = SteamFetcher.Init(Path.Combine(gameFolder, @"Engine\Binaries\ThirdParty\Steamworks\Steamv147\Win64", Dll));
                try
                {
                    Connect(out ugc, out utils);
                    if (SteamAPI_ISteamUtils_GetAppID(utils) != App)
                        throw new OnlineException("Steam didn't connect to KovaaK's.");
                }
                catch { Shutdown(); throw; }
            }

            public void Shutdown() { SteamFetcher.Shutdown(module); }

            public byte[] Poll(ulong call, int callback, int size)
            {
                bool failed;
                SteamAPI_RunCallbacks();
                if (!SteamAPI_ISteamUtils_IsAPICallCompleted(utils, call, out failed)) return null;
                var data = new byte[size];
                if (failed || !SteamAPI_ISteamUtils_GetAPICallResult(utils, call, data, size, callback, out failed) || failed)
                    throw new OnlineException("Steam couldn't confirm the request.");
                return data;
            }

            // A missing row is a failed check, never evidence that a name is available.
            uint Query(ulong q, out int total)
            {
                ulong call = SteamAPI_ISteamUGC_SendQueryUGCRequest(ugc, q);
                byte[] answer = null;
                var timer = Stopwatch.StartNew();
                while (call != 0 && timer.Elapsed.TotalSeconds < 15)
                {
                    answer = Poll(call, 3401, 280);
                    if (answer != null) break;
                    Thread.Sleep(50);
                }
                if (answer == null || BitConverter.ToUInt64(answer, 0) != q || BitConverter.ToInt32(answer, 8) != 1)
                    throw new OnlineException("Steam couldn't confirm the Workshop results.");
                total = BitConverter.ToInt32(answer, 16);
                return BitConverter.ToUInt32(answer, 12);
            }

            byte[] Row(ulong q, uint index)
            {
                var d = new byte[32768];
                if (!SteamAPI_ISteamUGC_GetQueryUGCResult(ugc, q, index, d) ||
                    BitConverter.ToInt32(d, 8) != 1 || BitConverter.ToUInt32(d, 20) != App)
                    throw new OnlineException("Steam couldn't read the Workshop item.");
                return d;
            }

            public TitlePage Published(int page)
            {
                const int published = 0, allItems = 0, newestFirst = 0;
                IntPtr user = SteamInternal_FindOrCreateUserInterface(SteamAPI_GetHSteamUser(), "SteamUser020");
                uint account = user == IntPtr.Zero ? 0 : (uint)(SteamAPI_ISteamUser_GetSteamID(user) & 0xFFFFFFFF);
                if (account == 0) throw new OnlineException("Open Steam and sign in, then try again.");
                return Titles(SteamAPI_ISteamUGC_CreateQueryUserUGCRequest(ugc, account, published, allItems, newestFirst, App, App, (uint)page + 1), null);
            }

            public TitlePage Search(string name, int page)
            {
                const int textSearch = 11, allItems = 0;
                return Titles(SteamAPI_ISteamUGC_CreateQueryAllUGCRequest(ugc, textSearch, allItems, App, App, (uint)page + 1), name);
            }

            TitlePage Titles(ulong q, string name)
            {
                if (q == ulong.MaxValue) throw new OnlineException("Steam couldn't start a search.");
                try
                {
                    if (name != null && !SteamAPI_ISteamUGC_SetSearchText(ugc, q, Utf8(name)))
                        throw new OnlineException("Steam couldn't search for this name.");
                    var result = new TitlePage();
                    uint count = Query(q, out result.Total);
                    if (count > 50) throw new InvalidDataException();
                    for (uint i = 0; i < count; i++)
                    {
                        byte[] d = Row(q, i);
                        result.Titles.Add(BitConverter.ToUInt64(d, 0), Text(d, 24, 129));
                    }
                    return result;
                }
                finally { SteamAPI_ISteamUGC_ReleaseQueryUGCRequest(ugc, q); }
            }

            public WorkshopDetails Read(ulong id)
            {
                ulong q = SteamAPI_ISteamUGC_CreateQueryUGCDetailsRequest(ugc, ref id, 1);
                if (q == ulong.MaxValue) throw new OnlineException("Steam couldn't look up the new item.");
                try
                {
                    int total;
                    if (Query(q, out total) != 1) throw new OnlineException("Steam hasn't confirmed the new item.");
                    byte[] d = Row(q, 0);
                    var url = new byte[4096];
                    return new WorkshopDetails {
                        ItemId = BitConverter.ToUInt64(d, 0), Title = Text(d, 24, 129),
                        Visibility = (WorkshopVisibility)BitConverter.ToInt32(d, 8180), Tags = Text(d, 8187, 1025),
                        ContentBytes = BitConverter.ToInt32(d, 9492), PreviewBytes = BitConverter.ToInt32(d, 9496),
                        HasPreview = SteamAPI_ISteamUGC_GetQueryUGCPreviewURL(ugc, q, 0, url, (uint)url.Length) && url[0] != 0
                    };
                }
                finally { SteamAPI_ISteamUGC_ReleaseQueryUGCRequest(ugc, q); }
            }

            public ulong CreateItem() { return SteamAPI_ISteamUGC_CreateItem(ugc, App, 0); }
            public bool StartItemUpdate(ulong id)
            {
                update = SteamAPI_ISteamUGC_StartItemUpdate(ugc, App, id);
                return update != ulong.MaxValue;
            }

            public bool SetTitle(string title) { return SteamAPI_ISteamUGC_SetItemTitle(ugc, update, Utf8(title)); }
            public bool SetDescription(string text) { return SteamAPI_ISteamUGC_SetItemDescription(ugc, update, Utf8(text)); }
            public bool SetVisibility(WorkshopVisibility value) { return SteamAPI_ISteamUGC_SetItemVisibility(ugc, update, (int)value); }
            public bool SetTag(string tag)
            {
                IntPtr value = Marshal.StringToHGlobalAnsi(tag), ptr = IntPtr.Zero;
                try
                {
                    ptr = Marshal.AllocHGlobal(IntPtr.Size);
                    Marshal.WriteIntPtr(ptr, value);
                    var tags = new SteamParamStringArray { Values = ptr, Count = 1 };
                    return SteamAPI_ISteamUGC_SetItemTags(ugc, update, ref tags);
                }
                finally { Marshal.FreeHGlobal(ptr); Marshal.FreeHGlobal(value); }
            }
            public bool SetContent(string folder) { return SteamAPI_ISteamUGC_SetItemContent(ugc, update, Utf8(folder)); }
            public bool SetPreview(string file) { return SteamAPI_ISteamUGC_SetItemPreview(ugc, update, Utf8(file)); }
            public ulong SubmitItemUpdate() { return SteamAPI_ISteamUGC_SubmitItemUpdate(ugc, update, Utf8("Initial upload")); }
            public void Progress(out ulong done, out ulong total) { SteamAPI_ISteamUGC_GetItemUpdateProgress(ugc, update, out done, out total); }
        }

        static string Text(byte[] b, int start, int max)
        {
            int n = 0;
            while (n < max && b[start + n] != 0) n++;
            return Encoding.UTF8.GetString(b, start, n);
        }

        static bool WaitFor(Func<bool> done, int seconds)
        {
            DateTime end = DateTime.UtcNow.AddSeconds(seconds);
            while (!done())
            {
                if (DateTime.UtcNow > end) return false;
                Thread.Sleep(50);
                SteamAPI_RunCallbacks();
            }
            return true;
        }
    }
}

// Finds scenarios in KovaaK's online list and asks the Steam program to fetch them.
using System;
using System.Collections.Generic;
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
            string[] words = text.Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
            if (words.Length < 2) return Ask(string.Concat(words), page, PageSize);

            var result = new OnlinePage();
            if (page > 0) return result;                    // everything is in the first answer
            ServicePointManager.DefaultConnectionLimit = Math.Max(ServicePointManager.DefaultConnectionLimit, 6);
            OnlinePage[] first = InOrder(words, w => Ask(w, 0, BigPage));
            int rarest = Enumerable.Range(0, words.Length).OrderBy(i => first[i].Total).First();
            int pages = Math.Min(MostPages, (first[rarest].Total + BigPage - 1) / BigPage);
            var rows = first[rarest].Items.Concat(InOrder(Enumerable.Range(1, Math.Max(0, pages - 1)).ToArray(), p => Ask(words[rarest], p, BigPage)).SelectMany(p => p.Items));
            // Only very common words are cut off; KovaaK's own answer then fills in exact matches.
            if (first[rarest].Total > BigPage * MostPages) rows = rows.Concat(Ask(text, 0, BigPage).Items);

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

        static OnlinePage Ask(string words, int page, int size)
        {
            var answer = Get("popular?page=" + page + "&max=" + size +
                (words.Trim().Length > 0 ? "&scenarioNameSearch=" + Uri.EscapeDataString(words.Trim()) : ""));   // a blank search is refused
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

    // Talks to the Steam program, using the Steam file that comes with KovaaK's.
    // It only looks things up and fetches files. It never subscribes, posts or changes anything.
    public static class SteamFetcher
    {
        const string Dll = "steam_api64.dll";
        const string Kovaaks = "824270";
        const CallingConvention C = CallingConvention.Cdecl;
        static readonly object OneAtATime = new object();

        [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr LoadLibrary(string path);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_Init();
        [DllImport(Dll, CallingConvention = C)] static extern void SteamAPI_Shutdown();
        [DllImport(Dll, CallingConvention = C)] static extern void SteamAPI_RunCallbacks();
        [DllImport(Dll, CallingConvention = C)] static extern int SteamAPI_GetHSteamUser();
        [DllImport(Dll, CallingConvention = C, CharSet = CharSet.Ansi)] static extern IntPtr SteamInternal_FindOrCreateUserInterface(int user, string version);
        [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_CreateQueryAllUGCRequest(IntPtr ugc, int order, int kind, uint creatorApp, uint app, uint page);
        [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_CreateQueryUserUGCRequest(IntPtr ugc, uint account, int list, int kind, int order, uint creatorApp, uint app, uint page);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_SetSearchText(IntPtr ugc, ulong query, byte[] text);
        [DllImport(Dll, CallingConvention = C)] static extern ulong SteamAPI_ISteamUGC_SendQueryUGCRequest(IntPtr ugc, ulong query);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_GetQueryUGCResult(IntPtr ugc, ulong query, uint index, byte[] details);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_ReleaseQueryUGCRequest(IntPtr ugc, ulong query);
        [DllImport(Dll, CallingConvention = C)] static extern uint SteamAPI_ISteamUGC_GetItemState(IntPtr ugc, ulong item);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_DownloadItem(IntPtr ugc, ulong item, [MarshalAs(UnmanagedType.I1)] bool soon);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUGC_GetItemInstallInfo(IntPtr ugc, ulong item, out ulong size, byte[] folder, uint folderSize, out uint time);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUtils_IsAPICallCompleted(IntPtr utils, ulong call, [MarshalAs(UnmanagedType.I1)] out bool failed);
        [DllImport(Dll, CallingConvention = C)] [return: MarshalAs(UnmanagedType.I1)] static extern bool SteamAPI_ISteamUtils_GetAPICallResult(IntPtr utils, ulong call, byte[] result, int size, int kind, [MarshalAs(UnmanagedType.I1)] out bool failed);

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
                if (dll == null || !Environment.Is64BitProcess || LoadLibrary(dll) == IntPtr.Zero)
                    throw new OnlineException("The Steam part of KovaaK's is missing, so the app can't fetch online scenarios.");
                Environment.SetEnvironmentVariable("SteamAppId", Kovaaks);
                Environment.SetEnvironmentVariable("SteamGameId", Kovaaks);
                try
                {
                    if (!SteamAPI_Init()) throw new OnlineException("Open Steam and sign in, then click the scenario again.");
                    try { return work(); }
                    finally { SteamAPI_Shutdown(); }
                }
                catch (EntryPointNotFoundException) { throw new OnlineException("KovaaK's was updated and the app doesn't fit it yet, so online scenarios can't be fetched."); }
            }
        }

        static void Connect(out IntPtr ugc, out IntPtr utils)
        {
            int user = SteamAPI_GetHSteamUser();
            ugc = SteamInternal_FindOrCreateUserInterface(user, "STEAMUGC_INTERFACE_VERSION014");
            utils = SteamInternal_FindOrCreateUserInterface(user, "SteamUtils009");
            if (ugc == IntPtr.Zero || utils == IntPtr.Zero) throw new OnlineException("Steam didn't answer. Restart Steam, then try again.");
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

// Helper classes for AutoPkg Win Wizard (C# 5, compiled by Add-Type in Windows PowerShell 5.1)
using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;

namespace AutoPkgWinWizard
{
    // ------------------------------------------------------------------ Windows Credential Manager

    // Windows credentials (type "domain password", as created by "cmdkey /add") - only the
    // user name is read, the password never leaves the credential store.
    public static class CredentialStore
    {
        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        private struct CREDENTIAL
        {
            public int Flags;
            public int Type;
            public string TargetName;
            public string Comment;
            public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
            public int CredentialBlobSize;
            public IntPtr CredentialBlob;
            public int Persist;
            public int AttributeCount;
            public IntPtr Attributes;
            public string TargetAlias;
            public string UserName;
        }

        [System.Runtime.InteropServices.DllImport("advapi32.dll", EntryPoint = "CredReadW", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
        private static extern bool CredRead(string target, int type, int flags, out IntPtr credential);

        [System.Runtime.InteropServices.DllImport("advapi32.dll", EntryPoint = "CredDeleteW", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
        private static extern bool CredDelete(string target, int type, int flags);

        [System.Runtime.InteropServices.DllImport("advapi32.dll")]
        private static extern void CredFree(IntPtr buffer);

        private const int DomainPassword = 2;

        // User name of the credential, or null if there is none
        public static string GetUserName(string target)
        {
            IntPtr p;
            if (string.IsNullOrEmpty(target) || !CredRead(target, DomainPassword, 0, out p)) return null;
            try
            {
                var c = (CREDENTIAL)System.Runtime.InteropServices.Marshal.PtrToStructure(p, typeof(CREDENTIAL));
                return c.UserName ?? "";
            }
            finally { CredFree(p); }
        }

        public static bool Delete(string target)
        {
            return !string.IsNullOrEmpty(target) && CredDelete(target, DomainPassword, 0);
        }

        [System.Runtime.InteropServices.DllImport("advapi32.dll", EntryPoint = "CredEnumerateW", CharSet = System.Runtime.InteropServices.CharSet.Unicode, SetLastError = true)]
        private static extern bool CredEnumerate(string filter, int flags, out int count, out IntPtr credentials);

        // All credentials whose target matches the filter (e.g. "git:https://gitlab.example.com*"):
        // "target|user" - again without the secret
        public static string[] Find(string filter)
        {
            int count; IntPtr p;
            var result = new List<string>();
            if (!CredEnumerate(filter, 0, out count, out p)) return result.ToArray();
            try
            {
                for (int i = 0; i < count; i++)
                {
                    IntPtr cp = System.Runtime.InteropServices.Marshal.ReadIntPtr(p, i * IntPtr.Size);
                    var c = (CREDENTIAL)System.Runtime.InteropServices.Marshal.PtrToStructure(cp, typeof(CREDENTIAL));
                    result.Add(c.TargetName + "|" + (c.UserName ?? ""));
                }
            }
            finally { CredFree(p); }
            result.Sort(StringComparer.OrdinalIgnoreCase);
            return result.ToArray();
        }
    }

    // ------------------------------------------------------------------ command line

    public static class CommandLine
    {
        // Quotes one argument for CreateProcess / MSVCRT argument parsing
        public static string Quote(string arg)
        {
            if (arg == null) arg = "";
            if (arg.Length > 0 && arg.IndexOfAny(new[] { ' ', '\t', '\n', '\v', '"' }) < 0) return arg;
            var sb = new StringBuilder("\"");
            int bs = 0;
            foreach (char c in arg)
            {
                if (c == '\\') { bs++; continue; }
                if (c == '"') { sb.Append('\\', bs * 2 + 1); sb.Append('"'); bs = 0; continue; }
                sb.Append('\\', bs); bs = 0;
                sb.Append(c);
            }
            sb.Append('\\', bs * 2);
            sb.Append('"');
            return sb.ToString();
        }

        public static string Join(IEnumerable<string> args)
        {
            var parts = new List<string>();
            if (args != null) foreach (var a in args) parts.Add(Quote(a));
            return string.Join(" ", parts);
        }

        // Splits a user-entered argument string (whitespace separated, "double quotes" group)
        public static string[] Split(string s)
        {
            var result = new List<string>();
            if (string.IsNullOrWhiteSpace(s)) return result.ToArray();
            var cur = new StringBuilder();
            bool inQuotes = false, has = false;
            foreach (char c in s)
            {
                if (c == '"') { inQuotes = !inQuotes; has = true; continue; }
                if (!inQuotes && char.IsWhiteSpace(c))
                {
                    if (has) { result.Add(cur.ToString()); cur.Clear(); has = false; }
                    continue;
                }
                cur.Append(c); has = true;
            }
            if (has) result.Add(cur.ToString());
            return result.ToArray();
        }
    }

    // ------------------------------------------------------------------ log (headless)

    public static class RunLog
    {
        private static readonly object sync = new object();
        private static StreamWriter writer;
        public static bool EchoConsole = true;

        public static void Open(string path)
        {
            lock (sync)
            {
                Close();
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                writer = new StreamWriter(path, true, new UTF8Encoding(false));
                writer.AutoFlush = true;
            }
        }

        public static void Close()
        {
            lock (sync) { if (writer != null) { writer.Dispose(); writer = null; } }
        }

        public static void Line(string text)
        {
            if (text == null) return;
            lock (sync)
            {
                if (EchoConsole) { try { Console.Out.WriteLine(text); Console.Out.Flush(); } catch { } }
                if (writer != null) writer.WriteLine(DateTime.Now.ToString("HH:mm:ss", CultureInfo.InvariantCulture) + "  " + text);
            }
        }
    }

    // ------------------------------------------------------------------ process runner

    public class ProcessRunner
    {
        private readonly ConcurrentQueue<string> queue = new ConcurrentQueue<string>();
        private readonly List<string> all = new List<string>();
        private Process proc;
        private volatile bool outDone, errDone;

        public string Title { get; set; }
        public object Tag { get; set; }

        public int Id { get { return proc == null ? 0 : proc.Id; } }
        public bool IsDone { get { return proc != null && outDone && errDone && proc.HasExited; } }
        public int ExitCode { get { return proc == null ? -1 : proc.ExitCode; } }

        public static ProcessStartInfo CreateStartInfo(string file, string[] args, IDictionary env, string workDir)
        {
            var psi = new ProcessStartInfo(file, CommandLine.Join(args));
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.RedirectStandardInput = true;
            psi.StandardOutputEncoding = new UTF8Encoding(false);
            psi.StandardErrorEncoding = new UTF8Encoding(false);
            if (!string.IsNullOrEmpty(workDir) && Directory.Exists(workDir)) psi.WorkingDirectory = workDir;
            if (env != null)
            {
                foreach (DictionaryEntry e in env)
                {
                    string key = Convert.ToString(e.Key);
                    if (e.Value == null) { if (psi.EnvironmentVariables.ContainsKey(key)) psi.EnvironmentVariables.Remove(key); }
                    else psi.EnvironmentVariables[key] = Convert.ToString(e.Value);
                }
            }
            return psi;
        }

        private static string Clean(string line)
        {
            return line.Length > 0 && line[0] == '﻿' ? line.Substring(1) : line;
        }

        private void Add(string line)
        {
            line = Clean(line);
            queue.Enqueue(line);
            lock (all) all.Add(line);
        }

        public void Start(string file, string[] args, IDictionary env, string workDir)
        {
            proc = new Process();
            proc.StartInfo = CreateStartInfo(file, args, env, workDir);
            proc.OutputDataReceived += (s, e) => { if (e.Data == null) outDone = true; else Add(e.Data); };
            proc.ErrorDataReceived += (s, e) => { if (e.Data == null) errDone = true; else Add(e.Data); };
            proc.Start();
            try { proc.StandardInput.Close(); } catch { }   // prompts get EOF instead of hanging
            proc.BeginOutputReadLine();
            proc.BeginErrorReadLine();
        }

        public string[] Drain()
        {
            var l = new List<string>();
            string s;
            while (queue.TryDequeue(out s)) l.Add(s);
            return l.ToArray();
        }

        public string[] AllLines { get { lock (all) return all.ToArray(); } }

        public void KillTree()
        {
            if (proc == null) return;
            try
            {
                if (proc.HasExited) return;
                var k = Process.Start(new ProcessStartInfo("taskkill.exe", "/T /F /PID " + proc.Id) { UseShellExecute = false, CreateNoWindow = true });
                k.WaitForExit(10000);
            }
            catch { }
        }

        // Runs synchronously, every output line goes to RunLog (console + log file). Returns the exit code.
        public static int RunSync(string file, string[] args, IDictionary env, string workDir)
        {
            using (var p = new Process())
            {
                p.StartInfo = CreateStartInfo(file, args, env, workDir);
                p.OutputDataReceived += (s, e) => { if (e.Data != null) RunLog.Line(Clean(e.Data)); };
                p.ErrorDataReceived += (s, e) => { if (e.Data != null) RunLog.Line(Clean(e.Data)); };
                p.Start();
                try { p.StandardInput.Close(); } catch { }
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
                p.WaitForExit();
                return p.ExitCode;
            }
        }

        // Runs synchronously and returns stdout+stderr lines (for short queries like "git --version")
        public static string[] Capture(string file, string[] args, IDictionary env, string workDir, int timeoutMs, out int exitCode)
        {
            var lines = new List<string>();
            using (var p = new Process())
            {
                p.StartInfo = CreateStartInfo(file, args, env, workDir);
                p.OutputDataReceived += (s, e) => { if (e.Data != null) lock (lines) lines.Add(Clean(e.Data)); };
                p.ErrorDataReceived += (s, e) => { if (e.Data != null) lock (lines) lines.Add(Clean(e.Data)); };
                p.Start();
                try { p.StandardInput.Close(); } catch { }
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
                if (!p.WaitForExit(timeoutMs))
                {
                    try { p.Kill(); } catch { }
                    exitCode = -1;
                    lock (lines) { lines.Add("(Zeitueberschreitung)"); return lines.ToArray(); }
                }
                p.WaitForExit();
                exitCode = p.ExitCode;
                lock (lines) return lines.ToArray();
            }
        }
    }

    // ------------------------------------------------------------------ bindable rows

    public abstract class Notifier : INotifyPropertyChanged
    {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void Set<T>(ref T field, T value, string name)
        {
            if (EqualityComparer<T>.Default.Equals(field, value)) return;
            field = value;
            var h = PropertyChanged;
            if (h != null) h(this, new PropertyChangedEventArgs(name));
        }
    }

    public class RecipeInfo : Notifier
    {
        private bool selected;
        public bool Selected { get { return selected; } set { Set(ref selected, value, "Selected"); } }
        public string Name { get; set; }
        public string Identifier { get; set; }
        public string Description { get; set; }
        public string ParentRecipe { get; set; }
        public string MinimumVersion { get; set; }
        public string Path { get; set; }
        public string Repo { get; set; }
        public string Type { get; set; }
        public string Format { get; set; }
        public bool IsOverride { get; set; }
        public string OverrideName { get; set; }
        public bool HasOverride { get { return !string.IsNullOrEmpty(OverrideName); } }
        // What goes into the run list: overrides by name (resolved before repos), others by identifier
        public string RunKey { get { return IsOverride || string.IsNullOrEmpty(Identifier) ? Name : Identifier; } }
    }

    public class RepoInfo : Notifier
    {
        private bool installed;
        public bool Installed { get { return installed; } set { Set(ref installed, value, "Installed"); } }
        public string Name { get; set; }
        public string Url { get; set; }
        public int Stars { get; set; }
        public string Description { get; set; }
        public string LocalPath { get; set; }
        public string Updated { get; set; }
        public bool IsDefault { get; set; }
    }

    public class ConfigEntry : Notifier
    {
        private string key, value, kind;
        public string Key { get { return key; } set { Set(ref key, value, "Key"); } }
        public string Value { get { return this.value; } set { Set(ref this.value, value, "Value"); } }
        // string | bool | number | json
        public string Kind { get { return kind; } set { Set(ref kind, value, "Kind"); } }
    }

    public class SetupItem
    {
        public bool Ok { get; set; }
        public bool Optional { get; set; }
        public string State { get { return Ok ? "✔" : (Optional ? "–" : "✘"); } }
        public string Name { get; set; }
        public string Detail { get; set; }
    }

    public class SearchResult
    {
        public string Name { get; set; }
        public string Repo { get; set; }
        public string Path { get; set; }
    }

    // ------------------------------------------------------------------ recipe scanner

    public static class RecipeScanner
    {
        private static readonly Regex YamlKey = new Regex(@"^(Identifier|Description|ParentRecipe|MinimumVersion)[ \t]*:[ \t]*(.*?)[ \t]*\r?$", RegexOptions.Multiline);

        public static bool IsRecipeFile(string path)
        {
            string n = System.IO.Path.GetFileName(path).ToLowerInvariant();
            return n.EndsWith(".recipe") || n.EndsWith(".recipe.yaml") || n.EndsWith(".recipe.plist");
        }

        public static string RecipeName(string path)
        {
            string n = System.IO.Path.GetFileName(path);
            string l = n.ToLowerInvariant();
            if (l.EndsWith(".yaml") || l.EndsWith(".plist")) { n = System.IO.Path.GetFileNameWithoutExtension(n); l = n.ToLowerInvariant(); }
            if (l.EndsWith(".recipe")) n = n.Substring(0, n.Length - 7);
            return n;
        }

        private static IEnumerable<string> EnumerateRecipeFiles(string root)
        {
            var stack = new Stack<string>();
            stack.Push(root);
            while (stack.Count > 0)
            {
                string dir = stack.Pop();
                string[] files = new string[0], dirs = new string[0];
                try { files = Directory.GetFiles(dir); dirs = Directory.GetDirectories(dir); } catch { }
                foreach (var f in files) if (IsRecipeFile(f)) yield return f;
                foreach (var d in dirs)
                {
                    string dn = System.IO.Path.GetFileName(d);
                    if (dn.StartsWith(".")) continue;   // .git, .github, ...
                    stack.Push(d);
                }
            }
        }

        public static List<RecipeInfo> Scan(string[] dirs, string[] labels, bool[] overrides)
        {
            var result = new List<RecipeInfo>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 0; i < dirs.Length; i++)
            {
                if (string.IsNullOrEmpty(dirs[i]) || !Directory.Exists(dirs[i])) continue;
                foreach (var f in EnumerateRecipeFiles(dirs[i]))
                {
                    if (!seen.Add(System.IO.Path.GetFullPath(f))) continue;
                    var r = ParseFile(f);
                    if (r == null) continue;
                    r.Repo = labels[i];
                    r.IsOverride = overrides[i];
                    result.Add(r);
                }
            }
            // link overrides to their parents
            var byId = new Dictionary<string, List<RecipeInfo>>(StringComparer.OrdinalIgnoreCase);
            foreach (var r in result)
            {
                if (r.IsOverride || string.IsNullOrEmpty(r.Identifier)) continue;
                List<RecipeInfo> l;
                if (!byId.TryGetValue(r.Identifier, out l)) byId[r.Identifier] = l = new List<RecipeInfo>();
                l.Add(r);
            }
            foreach (var o in result)
            {
                if (!o.IsOverride || string.IsNullOrEmpty(o.ParentRecipe)) continue;
                List<RecipeInfo> l;
                if (byId.TryGetValue(o.ParentRecipe, out l)) foreach (var p in l) p.OverrideName = o.Name;
                if (l == null || l.Count == 0) continue;
                if (string.IsNullOrEmpty(o.Description)) o.Description = l[0].Description;
                // Type of the override = type of the parent recipe (override names can be chosen freely)
                if (!string.IsNullOrEmpty(l[0].Type)) o.Type = l[0].Type;
            }
            result.Sort((a, b) => string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase));
            return result;
        }

        public static RecipeInfo ParseFile(string path)
        {
            var r = new RecipeInfo();
            r.Path = path;
            r.Name = RecipeName(path);
            int dot = r.Name.LastIndexOf('.');
            r.Type = dot > 0 ? r.Name.Substring(dot + 1) : "";
            try
            {
                string text = File.ReadAllText(path);
                if (path.EndsWith(".yaml", StringComparison.OrdinalIgnoreCase)) { r.Format = "yaml"; ParseYaml(text, r); }
                else { r.Format = "plist"; ParsePlist(text, r); }
            }
            catch { }
            return r;
        }

        private static string Unquote(string v)
        {
            v = v.Trim();
            if (v.Length >= 2 && ((v[0] == '"' && v[v.Length - 1] == '"') || (v[0] == '\'' && v[v.Length - 1] == '\'')))
                return v.Substring(1, v.Length - 2);
            int hash = v.IndexOf(" #", StringComparison.Ordinal);
            if (hash >= 0) v = v.Substring(0, hash).TrimEnd();
            return v;
        }

        private static void ParseYaml(string text, RecipeInfo r)
        {
            foreach (Match m in YamlKey.Matches(text))
            {
                string key = m.Groups[1].Value;
                string val = m.Groups[2].Value;
                if (val.StartsWith("|") || val.StartsWith(">"))
                {
                    // block scalar: following indented lines
                    int pos = m.Index + m.Length;
                    var sb = new StringBuilder();
                    foreach (var line in text.Substring(Math.Min(pos, text.Length)).Split('\n'))
                    {
                        string l = line.TrimEnd('\r');
                        if (l.Length == 0) { if (sb.Length > 0) sb.Append(' '); continue; }
                        if (!char.IsWhiteSpace(l[0])) { if (sb.Length > 0 || l.Trim().Length > 0) break; }
                        if (sb.Length > 0) sb.Append(' ');
                        sb.Append(l.Trim());
                    }
                    val = sb.ToString().Trim();
                }
                else val = Unquote(val);
                Assign(r, key, val);
            }
        }

        private static void Assign(RecipeInfo r, string key, string val)
        {
            switch (key)
            {
                case "Identifier": if (r.Identifier == null) r.Identifier = val; break;
                case "Description": if (r.Description == null) r.Description = val; break;
                case "ParentRecipe": if (r.ParentRecipe == null) r.ParentRecipe = val; break;
                case "MinimumVersion": if (r.MinimumVersion == null) r.MinimumVersion = val; break;
            }
        }

        private static void ParsePlist(string text, RecipeInfo r)
        {
            var doc = Plist.LoadXml(text);
            var dict = doc.SelectSingleNode("/plist/dict");
            if (dict == null) return;
            string key = null;
            foreach (XmlNode n in dict.ChildNodes)
            {
                if (n.NodeType != XmlNodeType.Element) continue;
                if (n.Name == "key") { key = n.InnerText; continue; }
                if (key != null && n.Name == "string") Assign(r, key, n.InnerText.Trim());
                key = null;
            }
        }
    }

    // ------------------------------------------------------------------ XML plist reader

    public static class Plist
    {
        public static XmlDocument LoadXml(string text)
        {
            var settings = new XmlReaderSettings();
            settings.DtdProcessing = DtdProcessing.Ignore;
            settings.XmlResolver = null;
            var doc = new XmlDocument();
            doc.XmlResolver = null;
            using (var sr = new StringReader(text))
            using (var xr = XmlReader.Create(sr, settings))
                doc.Load(xr);
            return doc;
        }

        // Returns Dictionary<string,object> / List<object> / string / long / double / bool / DateTime / byte[]
        public static object ReadFile(string path)
        {
            var doc = LoadXml(File.ReadAllText(path));
            var root = doc.SelectSingleNode("/plist");
            if (root == null) throw new FormatException("Keine XML-Plist: " + path);
            foreach (XmlNode n in root.ChildNodes) if (n.NodeType == XmlNodeType.Element) return Read(n);
            return null;
        }

        private static object Read(XmlNode n)
        {
            switch (n.Name)
            {
                case "dict":
                    var d = new Dictionary<string, object>();
                    string key = null;
                    foreach (XmlNode c in n.ChildNodes)
                    {
                        if (c.NodeType != XmlNodeType.Element) continue;
                        if (c.Name == "key") { key = c.InnerText; continue; }
                        if (key != null) d[key] = Read(c);
                        key = null;
                    }
                    return d;
                case "array":
                    var l = new List<object>();
                    foreach (XmlNode c in n.ChildNodes) if (c.NodeType == XmlNodeType.Element) l.Add(Read(c));
                    return l;
                case "string": return n.InnerText;
                case "integer": long iv; return long.TryParse(n.InnerText.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out iv) ? (object)iv : n.InnerText;
                case "real": double dv; return double.TryParse(n.InnerText.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out dv) ? (object)dv : n.InnerText;
                case "true": return true;
                case "false": return false;
                case "date": DateTime t; return DateTime.TryParse(n.InnerText.Trim(), CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal, out t) ? (object)t : n.InnerText;
                case "data": try { return Convert.FromBase64String(n.InnerText.Trim()); } catch { return n.InnerText; }
                default: return n.InnerText;
            }
        }
    }
}

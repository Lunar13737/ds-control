// What the Windows installer does, without its window: installs or updates DS Control for
// the person who runs it, installs the keyboard driver, and takes DS Control away again. Built with the C# compiler that
// is part of Windows (.NET Framework 4.8), so the language stops at C# 5.
//
// DS Control itself asks for no administrator: everything is this user's own. The driver does, through Windows' prompt.
// Settings, notes and the driver stay when DS Control is removed. Every place it touches is a field, for SetupCheck.cs.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;

/// Something the person is told: its words are `app.installer.<Key>.title` and `.text` in the dictionaries.
public class SetupProblem : Exception
{
    public readonly string Key;
    /// The programs in the way, as the person knows them; empty when Windows does not say.
    public readonly string[] Programs;
    public SetupProblem(string key, Exception inner = null, string[] programs = null) : base(key + (programs == null ? "" : ": " + string.Join(", ", programs)), inner) { Key = key; Programs = programs ?? new string[0]; }
}

public enum DriverResult { Installed, Declined, Failed }

public class Setup
{
    public const string Name = "DS Control";
    const string Windows = @"\Microsoft\Windows\CurrentVersion\";

    public string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\DS Control");
    public string Menu = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
    public string People = Environment.GetEnvironmentVariable("DS_CONTROL_SKILL_HOME") ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
    /// The person's own (AppFolders.configuration); they stay when DS Control is removed.
    public string Settings = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), Name);
    /// Under the current user.
    public string Registry = "Software";
    // The same file and the same check as in the app (WindowsVoiceDriver.swift) and in the package (usbip.ps1).
    public string Driver = "USBip-0.9.8.1-x64.exe";
    public string DriverHash = "38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a";
    public string DriverTool = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"USBip\usbip.exe");
    public const string DriverArguments = "/SP- /SILENT /SUPPRESSMSGBOXES /NORESTART /RESTARTEXITCODE=3010 /TYPE=compact /NOICONS";
    /// Runs it as an administrator and waits: its exit code, null when the person said no.
    public Func<string, int?> RunDriver = Elevated;
    /// Asks a running DS Control to quit (null: any copy, else only that program); false when it is still there.
    public Func<string, bool> CloseRunning = Close;

    public Action<string, string, string> MakeLink = Link;

    public string Program { get { return Path.Combine(Folder, Name + ".exe"); } }
    public string Remover { get { return Path.Combine(Folder, "Uninstall.exe"); } }
    string Shortcut { get { return Path.Combine(Menu, Name + ".lnk"); } }

    /// Something else in the way is never replaced or removed. install.json: older versions have it too.
    static bool Ours(string folder)
    {
        return File.Exists(Path.Combine(folder, Name + ".exe")) && File.Exists(Path.Combine(folder, "install.json"));
    }
    /// The version that is installed, null when there is none.
    public string Installed
    {
        get { return Ours(Folder) ? FileVersionInfo.GetVersionInfo(Program).ProductVersion ?? "" : null; }
    }

    // MARK: The language

    /// DS Control has run here: it goes on in its language, and nothing is asked.
    public bool HasSettings
    {
        get { return new[] { "config.json", "local.json" }.Any(name => File.Exists(Path.Combine(Settings, name))) || Directory.Exists(Path.Combine(Settings, "history")); }
    }
    /// `zh-Hans` or `en` where DS Control is set to one, null where it follows Windows.
    public string Language
    {
        get
        {
            try
            {
                var all = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(File.ReadAllText(Path.Combine(Settings, "config.json")));
                object look, language;
                if (!all.TryGetValue("appearance", out look) || !(look is Dictionary<string, object>) || !((Dictionary<string, object>)look).TryGetValue("language", out language)) return null;
                return language as string == "zh-Hans" || language as string == "en" ? (string)language : null;
            }
            catch (Exception) { return null; }
        }
    }
    /// What the person picked in the installer: DS Control begins with a configuration that holds only this, and still
    /// knows that it has not run before (AppSettings.fresh).
    public string Chosen;
    void KeepLanguage()
    {
        if (Chosen == null || HasSettings) return;
        try { Directory.CreateDirectory(Settings); File.WriteAllText(Path.Combine(Settings, "config.json"), "{\"schemaVersion\":1,\"appearance\":{\"language\":\"" + Chosen + "\"}}"); }
        catch (IOException) { } catch (UnauthorizedAccessException) { }      // it follows Windows then
    }

    // MARK: Installing

    /// `payload`: the zip of the program's folder. The new one is complete beside the old one before the old one goes.
    public void Install(Stream payload, Action<double> progress)
    {
        if (Directory.Exists(Folder) && Directory.EnumerateFileSystemEntries(Folder).Any() && !Ours(Folder)) throw new SetupProblem("folderTaken");
        string made = Folder + ".new", old = Folder + ".old";
        // An update that was cut off between its two moves left the program only here.
        if (!Directory.Exists(Folder) && Ours(old)) Directory.Move(old, Folder);
        ClearAway(made); ClearAway(old);
        try
        {
            Unpack(payload, made, part => progress(part * 0.9));
            if (!Ours(made)) throw new SetupProblem("damaged");
            if (!CloseRunning(null)) throw new SetupProblem("stillRunning");
            var had = Directory.Exists(Folder);
            if (had) Move(Folder, old);
            try { Move(made, Folder); }
            catch { if (had) Move(old, Folder); throw; }
        }
        catch { TryRemove(made); throw; }
        TryRemove(old);
        progress(0.95);
        Register();
        StartWithWindows();
        KeepLanguage();
        progress(1);
    }

    static void Unpack(Stream payload, string folder, Action<double> progress)
    {
        var root = Path.GetFullPath(folder) + Path.DirectorySeparatorChar;
        try
        {
            using (var zip = new ZipArchive(payload, ZipArchiveMode.Read))
            {
                double all = Math.Max(1, zip.Entries.Sum(entry => entry.Length)), done = 0;
                var buffer = new byte[1 << 18];
                Directory.CreateDirectory(folder);
                Ordinary(folder);
                foreach (var entry in zip.Entries)
                {
                    var path = Path.GetFullPath(Path.Combine(folder, entry.FullName.Replace('/', Path.DirectorySeparatorChar)));
                    if (!path.StartsWith(root, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException(entry.FullName);
                    if (entry.Name == "") { Directory.CreateDirectory(path); continue; }
                    Directory.CreateDirectory(Path.GetDirectoryName(path));
                    using (var from = entry.Open()) using (var to = File.Create(path))
                    {
                        for (int read; (read = from.Read(buffer, 0, buffer.Length)) > 0; ) { to.Write(buffer, 0, read); done += read; progress(done / all); }
                    }
                }
            }
        }
        catch (InvalidDataException error) { throw new SetupProblem("damaged", error); }
    }

    /// An Agent's sandbox may have marked the folder above as one of low integrity (DeepSeek Harness marks its workspace so, and
    /// leaves it). What is made in there takes the mark over, and a program with it can write nothing of the person's:
    /// no log, no window (issue 15). A mark of its own, before anything is in it, keeps that out. Without it, as before.
    static void Ordinary(string folder)
    {
        try
        {
            using (var process = Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "icacls.exe"), "\"" + folder + "\" /setintegritylevel (OI)(CI)M /Q") { UseShellExecute = false, CreateNoWindow = true }))
                process.WaitForExit(10000);
        }
        catch (Win32Exception) { }
    }

    /// The Start menu and "Installed apps".
    void Register()
    {
        Directory.CreateDirectory(Menu);
        MakeLink(Shortcut, Program, Folder);
        using (var entry = Key("Uninstall\\" + Name))
        {
            var remove = "\"" + Remover + "\" --uninstall";
            entry.SetValue("DisplayName", Name);
            entry.SetValue("DisplayVersion", FileVersionInfo.GetVersionInfo(Program).ProductVersion ?? "");
            entry.SetValue("Publisher", Name);
            entry.SetValue("DisplayIcon", Program);
            entry.SetValue("InstallLocation", Folder);
            entry.SetValue("UninstallString", remove);
            entry.SetValue("QuietUninstallString", remove + " --quiet");
            entry.SetValue("NoModify", 1); entry.SetValue("NoRepair", 1);
            entry.SetValue("EstimatedSize", (int)(new DirectoryInfo(Folder).EnumerateFiles("*", SearchOption.AllDirectories).Sum(file => file.Length) / 1024));
        }
    }
    RegistryKey Key(string path) { return Microsoft.Win32.Registry.CurrentUser.CreateSubKey(Registry + Windows + path); }

    // MARK: Starting with Windows

    /// This run switched it on: the person is told, and where to switch it off.
    public bool SwitchedOn;
    // As the App writes and reads it (WindowsLoginItem).
    string StartCommand { get { return "\"" + Program + "\" --background"; } }
    // That it was switched on once, beside nothing else of the App's: from then on it is the person's to switch.
    string Own { get { return Registry + "\\" + Name; } }
    const string Once = "StartsWithWindows";

    /// On without being asked (maintainer 2026-12-28), once: whoever switched it off, in DS Control or in Windows' own
    /// list, finds it off after every update. An entry that is there, this copy's or another's, stays as it is.
    void StartWithWindows()
    {
        SwitchedOn = false;
        try
        {
            using (var own = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(Own))
            {
                if (own.GetValue(Once) != null) return;
                using (var run = Key("Run"))
                    if (run.GetValue(Name) == null && !OffInWindows) { run.SetValue(Name, StartCommand); SwitchedOn = true; }
                own.SetValue(Once, 1);
            }
        }
        // Something guards the list: DS Control works without it, and its settings say that it is off.
        catch (UnauthorizedAccessException) { } catch (System.Security.SecurityException) { } catch (IOException) { }
    }
    /// Windows keeps beside the entry what the person did in Task Manager or Settings; its first byte is odd for off.
    bool OffInWindows
    {
        get { using (var approved = Key(@"Explorer\StartupApproved\Run")) { var kept = approved.GetValue(Name) as byte[]; return kept != null && kept.Length > 0 && (kept[0] & 1) == 1; } }
    }

    // MARK: The driver

    /// One that is there is left as it is, whoever installed it.
    public bool HasDriver { get { return File.Exists(DriverTool); } }
    /// Installed since Windows started: it works after a restart (as WindowsVoiceDriver.state tells).
    public bool DriverWaits
    {
        get { return HasDriver && File.GetCreationTimeUtc(DriverTool) > DateTime.UtcNow.AddMilliseconds(-(double)GetTickCount64()); }
    }
    /// From the installed folder. DS Control works without it: a failure is an answer, not an exception.
    public DriverResult InstallDriver()
    {
        try
        {
            var path = Path.Combine(Folder, "drivers", Driver);
            // Held open from the check until it ends, so that nobody can change it in between.
            using (var held = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read)) using (var sha = SHA256.Create())
            {
                if (BitConverter.ToString(sha.ComputeHash(held)).Replace("-", "").ToLowerInvariant() != DriverHash) return DriverResult.Failed;
                var code = RunDriver(path);
                return code == null ? DriverResult.Declined : code == 0 || code == 3010 ? DriverResult.Installed : DriverResult.Failed;
            }
        }
        catch (Exception) { return DriverResult.Failed; }
    }
    static int? Elevated(string path)
    {
        try
        {
            using (var process = Process.Start(new ProcessStartInfo(path, DriverArguments) { UseShellExecute = true, Verb = "runas" }))
            {
                process.WaitForExit();
                return process.ExitCode;
            }
        }
        catch (Win32Exception error) { if (error.NativeErrorCode == 1223) return null; throw; }
    }

    // MARK: Afterwards

    /// Windows opens DS Control once at the next sign-in, and the first-run guide begins there.
    public void OpenAfterRestart() { using (var once = Key("RunOnce")) once.SetValue(Name, "\"" + Program + "\""); }
    public static void Restart()
    {
        Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "shutdown.exe"), "/r /t 0") { UseShellExecute = false, CreateNoWindow = true });
    }
    public void Open() { Process.Start("explorer.exe", "\"" + Program + "\""); }

    // MARK: Removing

    public void Uninstall()
    {
        if (!Ours(Folder)) throw new SetupProblem("notFound");
        if (!CloseRunning(Program)) throw new SetupProblem("stillRunning");
        // Moved first: when a file in it is held, nothing is gone yet.
        var old = Folder + ".old";
        ClearAway(old);
        Move(Folder, old);
        TryRemove(old);
        File.Delete(Shortcut);
        var user = Microsoft.Win32.Registry.CurrentUser;
        user.DeleteSubKeyTree(Registry + Windows + "Uninstall\\" + Name, false);
        foreach (var browser in new[] { @"Google\Chrome", @"Microsoft\Edge" })
            user.DeleteSubKeyTree(Registry + "\\" + browser + @"\NativeMessagingHosts\com.dscontrol.web_bridge", false);
        // Starting with the session: only this copy's entry, and what Windows keeps beside it.
        var mine = "\"" + Program + "\"";
        var starts = false;
        var off = OffInWindows;
        foreach (var run in new[] { "Run", "RunOnce" })
            using (var key = Key(run))
            {
                var entry = key.GetValue(Name) as string;
                if (entry == null || !entry.StartsWith(mine, StringComparison.OrdinalIgnoreCase)) continue;
                key.DeleteValue(Name, false);
                starts |= run == "Run";
            }
        if (starts) using (var approved = Key(@"Explorer\StartupApproved\Run")) approved.DeleteValue(Name, false);
        // It was on, so installing again switches it on again; one that was switched off stays off.
        if (starts && !off) user.DeleteSubKeyTree(Own, false);
        // The Agents' copies of the Skill that name this program.
        foreach (var skills in new[] { @".agents\skills\ds-control", @".claude\skills\ds-control" })
        {
            var copy = Path.Combine(People, skills);
            var file = Path.Combine(copy, "SKILL.md");
            if (!File.Exists(file) || (File.GetAttributes(copy) & FileAttributes.ReparsePoint) != 0) continue;
            var text = File.ReadAllText(file);
            if (text.Contains("installedBy: DS Control") && text.Contains(Folder.Replace('\\', '/') + "/dsctl.exe")) TryRemove(copy);
        }
    }

    // MARK: Files

    static void Remove(string folder) { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    /// What an earlier time left behind, because something in it was still running.
    static void ClearAway(string folder)
    {
        EndHelper(folder);
        try { Remove(folder); }
        catch (IOException error) { throw new SetupProblem("filesHeld", error, Holders(folder)); }
        catch (UnauthorizedAccessException error) { throw new SetupProblem("filesHeld", error, Holders(folder)); }
    }
    static void TryRemove(string folder)
    {
        try { Remove(folder); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }
    /// A virus scanner may hold what was just written for a moment, and a browser starts its helper again after a second.
    static void Move(string from, string to)
    {
        for (var tries = 0; ; tries++)
        {
            EndHelper(from);
            try { Directory.Move(from, to); return; }
            catch (IOException error) { if (tries == 20) throw new SetupProblem("filesHeld", error, Holders(from)); }
            catch (UnauthorizedAccessException error) { if (tries == 20) throw new SetupProblem("filesHeld", error, Holders(from)); }
            Thread.Sleep(150);
        }
    }
    static void Link(string path, string target, string folder)
    {
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        var link = shell.CreateShortcut(path);
        link.TargetPath = target; link.WorkingDirectory = folder; link.Save();
    }

    // MARK: What holds the folder

    static bool Inside(string path, string folder) { return path.StartsWith(folder + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase); }

    /// The browser extension's helper: Chrome and Edge run it out of this folder, also while DS Control is not running. It
    /// only passes messages on and keeps nothing. The browser's cmd.exe around it, which has the folder as its own, ends with it;
    /// the extension starts both again a second later, so this is done before every try.
    static void EndHelper(string folder)
    {
        foreach (var process in Process.GetProcessesByName("ds-control-web-host"))
            using (process)
                try { if (Inside(PathOf(process), folder)) { process.Kill(); process.WaitForExit(2000); } }
                catch (Win32Exception) { } catch (InvalidOperationException) { }      // it ended meanwhile
    }

    /// Asks Windows (Restart Manager) who has files of the folder open. A folder that is only open in a window is not found.
    static string[] Holders(string folder)
    {
        uint session;
        if (RmStartSession(out session, 0, new System.Text.StringBuilder(33)) != 0) return new string[0];
        try
        {
            var files = Directory.GetFiles(folder, "*", SearchOption.AllDirectories);
            uint needed = 0, count = 64, reasons;
            var found = new Holder[count];
            if (RmRegisterResources(session, (uint)files.Length, files, 0, IntPtr.Zero, 0, null) != 0 || RmGetList(session, out needed, ref count, found, out reasons) != 0) return new string[0];
            var own = Process.GetCurrentProcess().Id;
            return found.Take((int)count).Where(one => one.Process != own).Select(one => string.IsNullOrWhiteSpace(one.Name) ? FileOf(one.Process) : one.Name.Trim()).Where(name => name != "").Distinct().ToArray();
        }
        catch (IOException) { return new string[0]; }
        catch (UnauthorizedAccessException) { return new string[0]; }
        finally { RmEndSession(session); }
    }
    static string FileOf(int id) { try { using (var process = Process.GetProcessById(id)) return process.ProcessName + ".exe"; } catch (Exception) { return ""; } }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Holder
    {
        public int Process;
        public System.Runtime.InteropServices.ComTypes.FILETIME Started;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string Service;
        public int Kind;
        public uint Status, Session;
        [MarshalAs(UnmanagedType.Bool)] public bool Restartable;
    }
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmStartSession(out uint session, int flags, System.Text.StringBuilder key);
    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmRegisterResources(uint session, uint files, string[] names, uint programs, IntPtr applications, uint services, string[] serviceNames);
    [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint session, out uint needed, ref uint count, [In, Out] Holder[] found, out uint reasons);
    [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint session);

    // MARK: The running program

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string name, string title);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern ulong GetTickCount64();

    static string PathOf(Process process) { try { return process.MainModule.FileName; } catch (Exception) { return ""; } }
    static bool Is(string path, string only) { return only == null || string.Equals(path, only, StringComparison.OrdinalIgnoreCase); }

    /// Asked to quit, never ended: it lets go of keys and of the controller first.
    static bool Close(string only)
    {
        var window = FindWindowW("DSControl.Interface", null);
        if (window == IntPtr.Zero) return true;
        uint id;
        GetWindowThreadProcessId(window, out id);
        try
        {
            using (var process = Process.GetProcessById((int)id))
            {
                if (!Is(PathOf(process), only)) return true;
                PostMessageW(window, 0x10, IntPtr.Zero, IntPtr.Zero);
                if (!process.WaitForExit(15000)) return false;
            }
        }
        catch (ArgumentException) { }      // it ended meanwhile
        // Its helper goes a moment later and holds the same files.
        for (var i = 0; i < 50; i++)
        {
            if (!Process.GetProcessesByName(Name).Any(left => Is(PathOf(left), only))) return true;
            Thread.Sleep(100);
        }
        return false;
    }
}

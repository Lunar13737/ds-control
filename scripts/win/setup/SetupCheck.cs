// Walks Setup.cs through every way an installation can go, in a temporary folder and a registry key of its own: nothing on
// this computer is installed, closed or restarted. scripts/win/setup-check.ps1 builds and runs it; ends with 1 when a way
// goes wrong. Not covered: the window, Windows' administrator prompt, the real driver and the restart.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

static class SetupCheck
{
    static int failed;
    static string root;
    static void Check(string what, bool right) { if (!right) failed++; Console.WriteLine((right ? "ok    " : "FAIL  ") + what); }
    static string Problem(Action act) { try { act(); return ""; } catch (SetupProblem problem) { return problem.Key; } }

    static Stream Package(string mark, bool whole = true)
    {
        var made = new MemoryStream();
        using (var zip = new ZipArchive(made, ZipArchiveMode.Create, true))
        {
            Action<string, string> add = (name, text) => { using (var to = new StreamWriter(zip.CreateEntry(name).Open())) to.Write(text); };
            if (whole) add("DS Control.exe", mark);
            add("install.json", "{}"); add("Uninstall.exe", "remover"); add("drivers/stand-in.exe", "driver"); add("only-" + mark, "x");
        }
        made.Position = 0;
        return made;
    }
    static Setup Fresh(string name)
    {
        var folder = Path.Combine(root, name);
        return new Setup {
            Folder = Path.Combine(folder, "DS Control"), Menu = Path.Combine(folder, "menu"), People = Path.Combine(folder, "home"), Settings = Path.Combine(folder, "settings"),
            Registry = @"Software\" + Path.GetFileName(root) + "\\" + name, Driver = "stand-in.exe", DriverHash = Hash("driver"),
            DriverTool = Path.Combine(folder, "usbip.exe"), CloseRunning = only => true, RunDriver = path => { throw new Exception("not asked for"); },
            MakeLink = (path, target, at) => File.WriteAllText(path, target)
        };
    }
    static string Hash(string text) { using (var sha = SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(text))).Replace("-", "").ToLowerInvariant(); }
    static object Value(Setup setup, string key, string name)
    {
        using (var at = Registry.CurrentUser.OpenSubKey(setup.Registry + @"\Microsoft\Windows\CurrentVersion\" + key)) return at == null ? null : at.GetValue(name);
    }
    static string Mark(Setup setup) { return File.Exists(setup.Program) ? File.ReadAllText(setup.Program) : ""; }
    static bool Tidy(Setup setup) { return !Directory.Exists(setup.Folder + ".new") && !Directory.Exists(setup.Folder + ".old"); }

    /// This program itself, under another name in the installed folder, running until it is ended. Windows moves a folder
    /// although a program in it runs, but not while it is the folder a program works in.
    static Process Runs(Setup setup, string name)
    {
        var path = Path.Combine(setup.Folder, name);
        File.Copy(System.Reflection.Assembly.GetExecutingAssembly().Location, path);
        return Process.Start(new ProcessStartInfo(path, "--wait") { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = setup.Folder });
    }

    static void CopyAside(Setup setup, string name)
    {
        Directory.CreateDirectory(setup.Folder + ".old");
        File.Copy(Path.Combine(setup.Folder, name), Path.Combine(setup.Folder + ".old", name));
    }
    /// The helper the way Chrome runs it: through cmd.exe, both with the folder as their own, and again a second after it ends.
    static void AsChrome(Setup setup)
    {
        File.Copy(System.Reflection.Assembly.GetExecutingAssembly().Location, Path.Combine(setup.Folder, "ds-control-web-host.exe"));
        Func<Process> start = () => Process.Start(new ProcessStartInfo("cmd.exe", "/d /c \"\"" + Path.Combine(setup.Folder, "ds-control-web-host.exe") + "\" --wait\"") { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = setup.Folder });
        var shell = start();
        for (var i = 0; i < 50 && Process.GetProcessesByName("ds-control-web-host").Length == 0; i++) System.Threading.Thread.Sleep(100);
        System.Threading.Tasks.Task.Factory.StartNew(() =>
        {
            for (;;)
            {
                shell.WaitForExit(); System.Threading.Thread.Sleep(1000);
                if (!File.Exists(Path.Combine(setup.Folder, "ds-control-web-host.exe"))) return;
                shell = start();
            }
        }, System.Threading.Tasks.TaskCreationOptions.LongRunning);
    }

    static int Main(string[] arguments)
    {
        if (arguments.Contains("--wait")) { System.Threading.Thread.Sleep(60000); return 0; }
        root = Path.Combine(Path.GetTempPath(), "ds-setup-check-" + System.Diagnostics.Process.GetCurrentProcess().Id);
        Directory.CreateDirectory(root);
        try { Installing(); Language(); Driver(); Removing(); Starting(); }
        finally
        {
            try { Directory.Delete(root, true); } catch (Exception error) { Console.WriteLine("left behind: " + error.Message); }
            Registry.CurrentUser.DeleteSubKeyTree(@"Software\" + Path.GetFileName(root), false);
        }
        Console.WriteLine(failed == 0 ? "all right" : failed + " went wrong");
        return failed == 0 ? 0 : 1;
    }

    /// The integrity mark of a file, as Windows writes it down: LW low, ME medium.
    static string Label(string path)
    {
        IntPtr owner, group, access, audit, descriptor, text;
        uint length;
        if (GetNamedSecurityInfoW(path, 1, 0x10, out owner, out group, out access, out audit, out descriptor) != 0) return "";
        try
        {
            if (!ConvertSecurityDescriptorToStringSecurityDescriptorW(descriptor, 1, 0x10, out text, out length)) return "";
            try { return Marshal.PtrToStringUni(text); } finally { LocalFree(text); }
        }
        finally { LocalFree(descriptor); }
    }
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern uint GetNamedSecurityInfoW(string name, int kind, uint what, out IntPtr owner, out IntPtr group, out IntPtr access, out IntPtr audit, out IntPtr descriptor);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern bool ConvertSecurityDescriptorToStringSecurityDescriptorW(IntPtr descriptor, uint revision, uint what, out IntPtr text, out uint length);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr memory);

    static void Installing()
    {
        var setup = Fresh("install");
        var parts = new List<double>();
        Check("nothing there yet", setup.Installed == null);
        setup.Install(Package("one"), parts.Add);
        Check("new: the program, its shortcut and its entry", Mark(setup) == "one" && Tidy(setup) && setup.Installed != null
            && File.ReadAllText(Path.Combine(setup.Menu, "DS Control.lnk")) == setup.Program
            && (string)Value(setup, @"Uninstall\DS Control", "UninstallString") == "\"" + setup.Remover + "\" --uninstall");
        Check("the progress only goes up, and to the end", parts.SequenceEqual(parts.OrderBy(part => part)) && parts.Last() == 1);
        setup.Install(Package("two"), part => { });
        Check("update: the new one, nothing of the old one", Mark(setup) == "two" && Tidy(setup) && !File.Exists(Path.Combine(setup.Folder, "only-one")));

        Check("a damaged package leaves the old one", Problem(() => setup.Install(new MemoryStream(new byte[100]), part => { })) == "damaged" && Mark(setup) == "two" && Tidy(setup));
        Check("a package without the program leaves the old one", Problem(() => setup.Install(Package("three", false), part => { })) == "damaged" && Mark(setup) == "two" && Tidy(setup));
        setup.CloseRunning = only => false;
        Check("still running leaves the old one", Problem(() => setup.Install(Package("three"), part => { })) == "stillRunning" && Mark(setup) == "two" && Tidy(setup));
        setup.CloseRunning = only => true;
        using (new FileStream(setup.Program, FileMode.Open, FileAccess.Read, FileShare.Read))
            Check("a file in use leaves the old one", Problem(() => setup.Install(Package("three"), part => { })) == "filesHeld" && Mark(setup) == "two");
        using (var other = Runs(setup, "other.exe"))
        {
            SetupProblem held = null;
            try { setup.Install(Package("three"), part => { }); } catch (SetupProblem problem) { held = problem; }
            Check("a program that runs in the folder is left alone, and named: " + (held == null ? "" : string.Join(", ", held.Programs)),
                held != null && held.Key == "filesHeld" && held.Programs.Length == 1 && held.Programs[0].Contains("other") && !other.HasExited && Mark(setup) == "two");
            // The same, in what an earlier update could not delete.
            CopyAside(setup, "other.exe");
            using (var left = Process.Start(new ProcessStartInfo(Path.Combine(setup.Folder + ".old", "other.exe"), "--wait") { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = root }))
            {
                held = null;
                try { setup.Install(Package("three"), part => { }); } catch (SetupProblem problem) { held = problem; }
                Check("one that runs in the leftovers is named too", held != null && held.Key == "filesHeld" && held.Programs.Length == 1 && Mark(setup) == "two");
                left.Kill(); left.WaitForExit();
            }
            other.Kill(); other.WaitForExit();
        }
        AsChrome(setup);
        Check("the browser's helper does not stop an update", Problem(() => setup.Install(Package("two"), part => { })) == "" && Mark(setup) == "two" && Tidy(setup));
        Directory.Move(setup.Folder, setup.Folder + ".old");
        setup.Install(Package("three"), part => { });
        Check("goes on after an update that was cut off", Mark(setup) == "three" && Tidy(setup));

        var marked = Fresh("marked");
        var above = Path.GetDirectoryName(marked.Folder);
        Directory.CreateDirectory(above);
        using (var icacls = Process.Start(new ProcessStartInfo("icacls.exe", "\"" + above + "\" /setintegritylevel (OI)(CI)L /Q") { UseShellExecute = false, CreateNoWindow = true })) icacls.WaitForExit();
        var beside = Path.Combine(above, "beside.exe");
        File.WriteAllText(beside, "x");
        marked.Install(Package("one"), part => { });
        Check("a folder above that a sandbox marked low does not lower the program: " + Label(beside) + ", " + Label(marked.Program),
            Label(beside).Contains(";;;LW)") && Label(marked.Program).Contains(";;;ME)") && !Label(marked.Program).Contains(";;;LW)"));

        var taken = Fresh("taken");
        Directory.CreateDirectory(taken.Folder); File.WriteAllText(Path.Combine(taken.Folder, "theirs"), "theirs");
        Check("somebody else's folder is left alone", Problem(() => taken.Install(Package("one"), part => { })) == "folderTaken" && File.Exists(Path.Combine(taken.Folder, "theirs")));
    }

    static void Language()
    {
        var setup = Fresh("language");
        var file = Path.Combine(setup.Settings, "config.json");
        setup.Install(Package("one"), part => { });
        Check("no language picked: nothing is written", !setup.HasSettings && setup.Language == null && !Directory.Exists(setup.Settings));
        setup.Chosen = "en";
        setup.Install(Package("one"), part => { });
        Check("the language that was picked is DS Control's", setup.HasSettings && setup.Language == "en" && File.ReadAllBytes(file)[0] == '{');
        setup.Chosen = "zh-Hans";
        setup.Install(Package("two"), part => { });
        Check("settings that are there stay as they are", setup.Language == "en");
        File.WriteAllText(file, "{\"appearance\":{\"language\":\"system\"}}");
        var follows = setup.Language == null;
        File.WriteAllText(file, "not json");
        Check("one that follows Windows, or cannot be read, names none", follows && setup.Language == null && setup.HasSettings);
        setup.Uninstall();
        Check("the settings stay when it is removed", File.Exists(file));
    }

    static void Driver()
    {
        var setup = Fresh("driver");
        setup.Install(Package("one"), part => { });
        Check("no driver yet", !setup.HasDriver && !setup.DriverWaits);
        setup.RunDriver = path => null;
        Check("the person says no", setup.InstallDriver() == DriverResult.Declined);
        setup.RunDriver = path => 5;
        Check("its installer fails", setup.InstallDriver() == DriverResult.Failed);
        setup.RunDriver = path => { throw new Exception(); };
        Check("its installer does not start", setup.InstallDriver() == DriverResult.Failed);
        var kept = false;
        setup.RunDriver = path =>
        {
            try { File.WriteAllText(path, "changed"); } catch (IOException) { kept = true; }
            File.WriteAllText(setup.DriverTool, "tool");
            return 3010;
        };
        Check("it is installed, and could not be swapped meanwhile", setup.InstallDriver() == DriverResult.Installed && kept);
        Check("it waits for a restart", setup.HasDriver && setup.DriverWaits);
        setup.OpenAfterRestart();
        Check("opens once after the restart", (string)Value(setup, "RunOnce", "DS Control") == "\"" + setup.Program + "\"");
        File.SetCreationTimeUtc(setup.DriverTool, DateTime.UtcNow.AddYears(-1));
        Check("one that was there does not", setup.HasDriver && !setup.DriverWaits);
        setup.DriverHash = Hash("another");
        setup.RunDriver = path => { failed++; return 0; };
        Check("another file is not run", setup.InstallDriver() == DriverResult.Failed);
    }

    static void Starting()
    {
        var setup = Fresh("starting");
        var windows = setup.Registry + @"\Microsoft\Windows\CurrentVersion\";
        Action<string> install = mark => setup.Install(Package(mark), part => { });
        Func<bool> on = () => (string)Value(setup, "Run", "DS Control") == "\"" + setup.Program + "\" --background";
        Action off = () => { using (var run = Registry.CurrentUser.CreateSubKey(windows + "Run")) run.DeleteValue("DS Control", false); };
        Action<byte> inWindows = first => { using (var approved = Registry.CurrentUser.CreateSubKey(windows + @"Explorer\StartupApproved\Run")) approved.SetValue("DS Control", new byte[] { first, 0 }); };
        install("one");
        Check("new: starts with Windows, and says so", on() && setup.SwitchedOn);
        install("two");
        Check("update: still does, said only once", on() && !setup.SwitchedOn);
        off(); install("three");
        Check("switched off in DS Control: an update leaves it off", Value(setup, "Run", "DS Control") == null && !setup.SwitchedOn);
        setup.Uninstall(); install("four");
        Check("switched off, removed, installed again: still off", Value(setup, "Run", "DS Control") == null && !setup.SwitchedOn);
        using (var run = Registry.CurrentUser.CreateSubKey(windows + "Run")) run.SetValue("DS Control", "\"" + setup.Program + "\" --background");
        setup.Uninstall();
        Check("removed: nothing of it is left", Value(setup, "Run", "DS Control") == null && Registry.CurrentUser.OpenSubKey(setup.Registry + @"\DS Control") == null);
        install("five");
        Check("it was on when it was removed: on again", on() && setup.SwitchedOn);
        inWindows(3); install("six");
        Check("switched off in Windows: an update leaves both as they are", on() && ((byte[])Value(setup, @"Explorer\StartupApproved\Run", "DS Control"))[0] == 3 && !setup.SwitchedOn);
        setup.Uninstall(); install("seven");
        Check("switched off in Windows, removed, installed again: still off", Value(setup, "Run", "DS Control") == null);

        // From a version that never switched it on by itself: there is a program, and no mark.
        var old = Fresh("starting-old");
        Action forget = () => Registry.CurrentUser.DeleteSubKeyTree(old.Registry + @"\DS Control", false);
        old.Install(Package("one"), part => { }); forget();
        using (var run = Registry.CurrentUser.CreateSubKey(old.Registry + @"\Microsoft\Windows\CurrentVersion\Run")) run.DeleteValue("DS Control");
        old.Install(Package("two"), part => { });
        Check("update from an older version: switched on once", Value(old, "Run", "DS Control") != null && old.SwitchedOn);
        forget();
        using (var approved = Registry.CurrentUser.CreateSubKey(old.Registry + @"\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run")) approved.SetValue("DS Control", new byte[] { 3, 0 });
        using (var run = Registry.CurrentUser.CreateSubKey(old.Registry + @"\Microsoft\Windows\CurrentVersion\Run")) run.DeleteValue("DS Control");
        old.Install(Package("three"), part => { });
        Check("an older version, switched off in Windows: stays off", Value(old, "Run", "DS Control") == null && !old.SwitchedOn);
    }

    static void Removing()
    {
        var setup = Fresh("remove");
        Check("nothing to remove", Problem(setup.Uninstall) == "notFound");
        setup.Install(Package("one"), part => { });
        File.WriteAllText(setup.DriverTool, "tool");
        setup.OpenAfterRestart();
        var windows = setup.Registry + @"\Microsoft\Windows\CurrentVersion\";
        using (var run = Registry.CurrentUser.CreateSubKey(windows + "Run")) { run.SetValue("DS Control", "\"" + setup.Program + "\" --background"); run.SetValue("Theirs", "x"); }
        using (var approved = Registry.CurrentUser.CreateSubKey(windows + @"Explorer\StartupApproved\Run")) approved.SetValue("DS Control", new byte[] { 2 });
        Func<string, string, string> skill = (agent, program) =>
        {
            var folder = Path.Combine(setup.People, agent, "skills", "ds-control");
            Directory.CreateDirectory(folder); File.WriteAllText(Path.Combine(folder, "SKILL.md"), "installedBy: DS Control\n" + program + "/dsctl.exe");
            return folder;
        };
        string mine = skill(".claude", setup.Folder.Replace('\\', '/')), theirs = skill(".agents", "C:/elsewhere");
        setup.CloseRunning = only => false;
        Check("still running: nothing is removed", Problem(setup.Uninstall) == "stillRunning" && Mark(setup) == "one");
        setup.CloseRunning = only => true;
        AsChrome(setup);
        Check("removed, with the browser's helper running", Problem(setup.Uninstall) == "" && !Directory.Exists(setup.Folder) && Tidy(setup) && !File.Exists(Path.Combine(setup.Menu, "DS Control.lnk"))
            && Value(setup, @"Uninstall\DS Control", "DisplayName") == null);
        Check("starts with Windows no more, other programs still do", Value(setup, "Run", "DS Control") == null && Value(setup, "RunOnce", "DS Control") == null
            && Value(setup, @"Explorer\StartupApproved\Run", "DS Control") == null && (string)Value(setup, "Run", "Theirs") == "x");
        Check("the driver and another copy's Skill stay", File.Exists(setup.DriverTool) && !Directory.Exists(mine) && Directory.Exists(theirs));

        setup.Install(Package("two"), part => { });
        using (var run = Registry.CurrentUser.CreateSubKey(windows + "Run")) run.SetValue("DS Control", "\"C:\\another\\DS Control.exe\"");
        setup.Uninstall();
        Check("another copy still starts with Windows", Value(setup, "Run", "DS Control") != null);
    }
}

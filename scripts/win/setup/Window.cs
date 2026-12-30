// The Windows installer's window. White paper, a white
// controller and one blue slab, which is the progress bar: its slanted edge crosses the window while DS Control is installed.
//
//   DS-Control-<version>-windows-x64.exe [--quiet]      installs or updates; quiet: no window, no driver, opens nothing;
//                                                       with --reopen DS Control is open again afterwards (its own update)
//   Uninstall.exe --uninstall [--quiet]                 the same program without the package inside
//   ... --draw <folder>                                 every page as a picture, in both languages; does nothing else
//
// Every word is in the dictionaries under app.installer.*; build-app.ps1 puts them in as texts.json.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Shell;
using Path = System.IO.Path;

public class SetupWindow : Window
{
    // design.md §3.2, the theme "clear sky", or "night flight" where Windows is dark; the slab leans 12 degrees.
    static readonly Brush White = Brushes.White, Navy = Colour("#0b1026"), Slab = Colour("#0062f2"), Alert = Colour("#ff4b26");
    const double Wide = 760, High = 470, Cut = High * 0.2126, Rest = 470, Full = -Cut - 12;
    static Brush Colour(string hex) { var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex)); brush.Freeze(); return brush; }

    readonly bool dark;
    readonly Brush paper, ink, line;
    readonly Setup setup;
    /// Of both languages (`zh`, `en`), and of the one that is spoken.
    readonly Dictionary<string, Dictionary<string, string>> words;
    Dictionary<string, string> texts;
    readonly string version;
    /// What is on this computer when the page is shown: the version, and the driver.
    string installed;
    bool hasDriver;

    readonly Canvas under = new Canvas(), over = new Canvas(), slab = new Canvas();
    readonly Image pad = new Image();
    readonly RotateTransform turn = new RotateTransform();
    readonly ScaleTransform size = new ScaleTransform(1, 1);
    readonly TranslateTransform lift = new TranslateTransform();
    readonly Button shut;
    /// Where the slab's edge meets the bottom, and where it is going; the controller goes with it.
    double edge = Rest, aim = Rest, tilt, tiltAim;
    /// While it works: what is shown, what is done, and the most the driver's part may creep to.
    double shown, done, creep;
    bool working, driver = true;
    readonly List<TextBlock> percents = new List<TextBlock>();
    Action primary, secondary;

    public SetupWindow(Setup setup, Dictionary<string, Dictionary<string, string>> words, string version, bool removing, bool dark, string language)
    {
        this.dark = dark; paper = dark ? Navy : White; ink = dark ? Colour("#eef2ff") : Navy; line = Colour(dark ? "#33eef2ff" : "#220b1026");
        this.setup = setup; this.words = words; this.removing = removing; this.version = version;
        installed = setup.Installed; hasDriver = setup.HasDriver;
        Width = Wide; Height = High; WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.CanMinimize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen; Background = paper; UseLayoutRounding = true;
        FontSize = 15; Foreground = ink;
        // Keeps Windows' own shadow and round corners, and moves by its upper part.
        WindowChrome.SetWindowChrome(this, new WindowChrome { CaptionHeight = 120, ResizeBorderThickness = new Thickness(0), GlassFrameThickness = new Thickness(0, 0, 0, 1), CornerRadius = new CornerRadius(0) });
        SourceInitialized += (sender, at) => { var round = 2; DwmSetWindowAttribute(new WindowInteropHelper(this).Handle, 33, ref round, 4); };

        var root = new Canvas { ClipToBounds = true, Width = Wide, Height = High + 1, Background = paper };
        slab.Width = over.Width = under.Width = Wide; slab.Height = High + 1; over.Height = under.Height = High;
        slab.Children.Add(over);
        pad.Source = Picture(dark ? "pad-dark.png" : "pad.png"); pad.Width = 415; pad.IsHitTestVisible = false;
        RenderOptions.SetBitmapScalingMode(pad, BitmapScalingMode.HighQuality);
        pad.RenderTransformOrigin = new Point(0.5, 0.5);
        pad.RenderTransform = new TransformGroup { Children = { size, turn, lift } };
        pad.Effect = new DropShadowEffect { Color = ((SolidColorBrush)Navy).Color, Opacity = 0.12, Direction = 270, ShadowDepth = 14, BlurRadius = 0 };
        shut = Press("\u2715", Quiet, () => Close());
        shut.Width = 48; shut.Height = 40; Speak(language);
        WindowChrome.SetIsHitTestVisibleInChrome(shut, true);
        root.Children.Add(under); root.Children.Add(slab); root.Children.Add(pad); root.Children.Add(shut);
        Put(shut, Wide - 48, 0); Put(pad, Wide - 415 + 36, 64);
        Content = root;

        PreviewKeyDown += (sender, at) => { if (at.Key == Key.Escape && !working) Close(); };
        Closing += (sender, at) => at.Cancel = working;
        CompositionTarget.Rendering += (sender, at) => Step();
        if (removing) Removing(); else if (setup.HasSettings) Hello(); else Ask();
        Settle();
    }

    /// The programs in the way, when something is.
    string[] holders = new string[0];
    string T(string key)
    {
        string text;
        return (texts.TryGetValue(key, out text) ? text : key).Replace("{version}", version).Replace("{folder}", setup.Folder).Replace("{installed}", installed ?? "").Replace("{programs}", string.Join(language == "zh" ? "、" : ", ", holders.Take(3)));
    }

    readonly bool removing;
    string language;
    void Speak(string language)
    {
        this.language = language; texts = words[language];
        FontFamily = new FontFamily(language == "zh" ? "Microsoft YaHei UI" : "Segoe UI, Microsoft YaHei UI");
        Title = T(removing ? "app.installer.remove.title" : "app.installer.window.title");
        AutomationProperties.SetName(shut, T("app.installer.close.action"));
    }

    // MARK: Pages

    /// Someone new: the language of the installer, and then of DS Control. Read before it is known, so it says both.
    void Ask()
    {
        var other = language == "zh" ? "en" : "zh";
        string chinese = T("app.installer.language.zh.action"), english = T("app.installer.language.en.action");
        var page = Page(false, T("app.installer.language.title") + "\n" + words[other]["app.installer.language.title"]);
        Acts(page, false, other == "en" ? chinese : english, () => Choose(language), other == "en" ? english : chinese, () => Choose(other));
    }
    void Choose(string language) { Speak(language); setup.Chosen = language == "zh" ? "zh-Hans" : "en"; Hello(); }

    void Hello()
    {
        var old = installed != null;
        var page = Page(false, T(old ? "app.installer.update.title" : "app.installer.new.title"));
        page.Children.Add(Put(Row(Setup.Name, T(old ? "app.installer.current.text" : "app.installer.own.text")), 40, 196));
        page.Children.Add(Put(hasDriver ? Row(T("app.installer.driver.title"), T("app.installer.driver.there.text")) : Choice(T("app.installer.driver.title"), T("app.installer.driver.text")), 40, 249));
        Acts(page, false, T(old ? "app.installer.update.action" : "app.installer.install.action"), Install, setup.Chosen == null ? null : T("app.installer.back.action"), Ask);
    }
    void Restart()
    {
        setup.OpenAfterRestart();
        // Someone new begins after the restart; someone who updates goes on with what was running.
        Say(Page(true, T("app.installer.restart.title")), T(updating ? "app.installer.restart.known.text" : "app.installer.restart.text") + Startup());
        Acts(over, true, T("app.installer.restart.action"), () => { Setup.Restart(); Close(); }, T("app.installer.later.action"), () => { if (updating) setup.Open(); Close(); });
    }
    void Done()
    {
        Say(Page(true, T(updating ? "app.installer.updated.title" : "app.installer.done.title")), T(updating ? "app.installer.updated.text" : "app.installer.done.text") + Startup());
        Acts(over, true, T("app.installer.open.action"), OpenAndClose);
    }
    void NoDriver()
    {
        Say(Page(true, T("app.installer.noDriver.title")), T("app.installer.noDriver.text") + Startup());
        Acts(over, true, T("app.installer.again.action"), () => Driver(0.6), T("app.installer.openFirst.action"), OpenAndClose);
    }
    /// Nothing starts with Windows unannounced: said the one time it is switched on.
    string Startup() { return setup.SwitchedOn ? "\n" + T("app.installer.startup.text") : ""; }
    /// By the names Setup gives them.
    static readonly Dictionary<string, string[]> problems = new Dictionary<string, string[]> {
        { "stillRunning", new[] { "app.installer.stillRunning.title", "app.installer.stillRunning.text" } },
        { "damaged", new[] { "app.installer.damaged.title", "app.installer.damaged.text" } },
        { "folderTaken", new[] { "app.installer.folderTaken.title", "app.installer.folderTaken.text" } },
        { "filesHeld", new[] { "app.installer.filesHeld.title", "app.installer.filesHeld.text" } },
        { "notFound", new[] { "app.installer.notFound.title", "app.installer.notFound.text" } },
        { "failed", new[] { "app.installer.failed.title", "app.installer.failed.text" } },
    };
    void Wrong(string key, Action again)
    {
        Say(Page(true, T(problems[key][0]), Alert), T(key == "filesHeld" && holders.Length > 0 ? "app.installer.filesHeld.by.text" : problems[key][1]));
        // Trying again would end the same way.
        if (key == "damaged" || key == "notFound") Acts(over, true, T("app.installer.close.action"), Close);
        else Acts(over, true, T("app.installer.retry.action"), again, T("app.installer.close.action"), Close);
    }
    void Removing()
    {
        var page = Page(false, T("app.installer.remove.title"));
        page.Children.Add(Put(Row(T("app.installer.goes.title"), T("app.installer.goes.text")), 40, 196));
        page.Children.Add(Put(Row(T("app.installer.stays.title"), T("app.installer.stays.text")), 40, 249));
        Acts(page, false, T("app.installer.remove.action"), Remove, T("app.installer.keep.action"), Close);
        tiltAim = 14;
    }
    void Removed()
    {
        Say(Page(false, T("app.installer.removed.title")), T("app.installer.removed.text"));
        Acts(under, false, T("app.installer.close.action"), Close);
        tiltAim = 14;
    }
    void OpenAndClose() { setup.Open(); Close(); }

    // MARK: Work

    bool updating;
    void Install()
    {
        updating = installed != null;
        var withDriver = driver && !hasDriver;
        var part = withDriver ? 0.6 : 1;
        Work(T(updating ? "app.installer.updating.title" : "app.installer.installing.title"), 0);
        Run(() => { using (var package = Resource("package.zip")) setup.Install(package, now => done = now * part); }, error =>
        {
            if (error != null) Wrong(error, Install);
            else if (withDriver) Driver(part);
            else if (setup.DriverWaits) Restart();
            else Done();
        });
    }
    void Driver(double from)
    {
        Work(T("app.installer.allow.title"), from);
        creep = 0.97;
        var result = DriverResult.Failed;
        Run(() => result = setup.InstallDriver(), error => { if (result == DriverResult.Installed) Restart(); else NoDriver(); });
    }
    void Remove()
    {
        Work(T("app.installer.removing.title"), 0);
        creep = 0.9;
        Run(setup.Uninstall, error => { if (error != null) Wrong(error, Remove); else Removed(); });
    }
    /// Off the window's thread; `then` gets the name of what went wrong. What is done is seen to arrive before the next page.
    void Run(Action work, Action<string> then)
    {
        Task.Factory.StartNew(() =>
        {
            string error = null;
            try { work(); }
            catch (SetupProblem problem) { error = problem.Key; holders = problem.Programs; Log(problem); }
            catch (Exception problem) { error = "failed"; Log(problem); }
            Dispatcher.BeginInvoke(new Action(() => { working = false; then(error); }));
        }, TaskCreationOptions.LongRunning);
    }
    static void Log(Exception problem)
    {
        try { File.AppendAllText(Path.Combine(Path.GetTempPath(), "DSControlSetup.log"), DateTime.Now.ToString("s") + " " + problem + Environment.NewLine); } catch (Exception) { }
    }

    void Work(string title, double from)
    {
        working = true; shown = done = from; creep = 0;
        Page(false, title); Page(true, title, null, false);
        foreach (var canvas in new[] { under, over })
        {
            var number = new TextBlock { FontFamily = new FontFamily("Bahnschrift SemiBold Condensed, Bahnschrift, Segoe UI"), FontWeight = FontWeights.SemiBold, FontSize = 132, LineHeight = 132, LineStackingStrategy = LineStackingStrategy.BlockLineHeight, Foreground = canvas == under ? ink : White };
            percents.Add(number); canvas.Children.Add(Put(number, 36, 310));
        }
        shut.Visibility = Visibility.Hidden;
        Step();
    }

    /// Once for every picture Windows draws.
    void Step()
    {
        if (working)
        {
            if (creep > 0) done += (creep - done) * 0.0025;
            shown += (done - shown) * 0.15;
            aim = edge = Rest - shown * (Rest - Full); tilt = tiltAim = -8 * shown;
            foreach (var number in percents) Percent(number, (int)Math.Round(shown * 100));
            lift.Y = SystemParameters.ClientAreaAnimation ? -4 + 4 * Math.Cos(Environment.TickCount / 382.0) : 0;
        }
        else
        {
            if (Math.Abs(edge - aim) < 0.1 && Math.Abs(tilt - tiltAim) < 0.05 && lift.Y == 0) return;
            if (!SystemParameters.ClientAreaAnimation) { Settle(); return; }
            edge += (aim - edge) * 0.14; tilt += (tiltAim - tilt) * 0.14; lift.Y = Math.Abs(lift.Y) < 0.1 ? 0 : lift.Y * 0.86;
        }
        Place();
    }
    static void Percent(TextBlock block, int number)
    {
        block.Inlines.Clear();
        block.Inlines.Add(number.ToString(CultureInfo.InvariantCulture));
        block.Inlines.Add(new System.Windows.Documents.Run("%") { FontSize = 56 });
    }
    void Settle() { edge = aim; tilt = tiltAim; lift.Y = 0; Place(); }
    void Place()
    {
        slab.Clip = Shape(new Point(edge + Cut, 0), new Point(Wide + 1, 0), new Point(Wide + 1, High + 1), new Point(edge - 0.2126, High + 1));
        turn.Angle = tilt;
        size.ScaleX = size.ScaleY = 1 + 0.06 * Math.Max(0, Math.Min(1, (Rest - edge) / (Rest - Full)));
    }

    // MARK: Parts

    /// An empty page with the name and a title. `full`: it is read on the slab, which covers the window (`goes`).
    Canvas Page(bool full, string title, Brush ground = null, bool goes = true)
    {
        var canvas = full ? over : under;
        if (goes)
        {
            under.Children.Clear(); over.Children.Clear(); percents.Clear();
            aim = full ? Full : Rest; tiltAim = full ? (ground == Alert ? 10 : -8) : 0;
            slab.Background = ground ?? Slab; shut.Visibility = Visibility.Visible; shut.Foreground = ground == Alert ? Navy : White;
        }
        var ink = !full ? this.ink : ground == Alert ? Navy : White;
        var word = Picture(dark ? "word-dark.png" : "word.png");
        FrameworkElement name = new Image { Source = word, Width = 150 };
        if (full) name = new Rectangle { Width = 150, Height = 150.0 * word.PixelHeight / word.PixelWidth, Fill = ink, OpacityMask = new ImageBrush(word) };
        RenderOptions.SetBitmapScalingMode(name, BitmapScalingMode.HighQuality);
        canvas.Children.Add(Put(name, 40, 40));
        canvas.Children.Add(Put(new TextBlock { Text = title, FontSize = 32, LineHeight = 40, FontWeight = FontWeights.SemiBold, Foreground = ink, Width = 335, TextWrapping = TextWrapping.Wrap }, 40, 134));
        return canvas;
    }
    /// Below the title, however many lines that has.
    void Say(Canvas page, string text)
    {
        var title = page.Children.OfType<TextBlock>().First();
        title.Measure(new Size(335, High));
        page.Children.Add(Put(new TextBlock { Text = text, Foreground = title.Foreground, Width = 325, TextWrapping = TextWrapping.Wrap, LineHeight = 25 }, 40, 134 + title.DesiredSize.Height + 8));
    }
    void Acts(Canvas page, bool full, string main, Action act, string other = null, Action otherwise = null)
    {
        primary = act; secondary = otherwise;
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        var first = Press(main, full ? MainOnSlab : dark ? MainInDark : MainOnPaper, () => primary());
        first.IsDefault = true;
        row.Children.Add(first);
        if (other != null)
        {
            var second = Press(other, Side, () => secondary());
            second.Foreground = page.Children.OfType<TextBlock>().First().Foreground; second.Margin = new Thickness(20, 0, 0, 0);
            row.Children.Add(second);
        }
        page.Children.Add(Put(row, 40, High - 40 - 48));
        Dispatcher.BeginInvoke(new Action(() => first.Focus()), System.Windows.Threading.DispatcherPriority.Input);
    }
    static FrameworkElement Words(string title, string text)
    {
        return new StackPanel { VerticalAlignment = VerticalAlignment.Center, Children = {
            new TextBlock { Text = title, FontWeight = FontWeights.SemiBold },
            new TextBlock { Text = text, FontSize = 13, Opacity = 0.72, TextWrapping = TextWrapping.Wrap } } };
    }
    FrameworkElement Row(string title, string text)
    {
        return new Border { Width = 310, Height = 53, BorderBrush = line, BorderThickness = new Thickness(0, 0, 0, 1), Child = Words(title, text) };
    }
    FrameworkElement Choice(string title, string text)
    {
        var words = Words(title, text); words.Width = 250; words.HorizontalAlignment = HorizontalAlignment.Left;
        var choice = new ToggleButton { Content = words, IsChecked = driver, Style = Look("ToggleButton", Switch), Width = 310, Height = 53, Foreground = ink, BorderBrush = line };
        AutomationProperties.SetName(choice, title); AutomationProperties.SetHelpText(choice, text);
        choice.Click += (sender, at) => driver = choice.IsChecked == true;
        return choice;
    }
    static Button Press(string text, string style, Action act)
    {
        var button = new Button { Content = text, Style = Look("Button", style), Cursor = Cursors.Hand };
        button.Click += (sender, at) => act();
        return button;
    }
    static UIElement Put(UIElement element, double left, double top) { Canvas.SetLeft(element, left); Canvas.SetTop(element, top); return element; }
    static Geometry Shape(params Point[] points)
    {
        var shape = new PathGeometry(new[] { new PathFigure(points[0], points.Skip(1).Select(point => (PathSegment)new LineSegment(point, false)), true) });
        shape.Freeze();
        return shape;
    }

    static Style Look(string type, string template)
    {
        return (Style)XamlReader.Parse("<Style xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml' TargetType='" + type
            + "'><Setter Property='FocusVisualStyle' Value='{x:Null}'/><Setter Property='Template'><Setter.Value><ControlTemplate TargetType='" + type + "'>" + template + "</ControlTemplate></Setter.Value></Setter></Style>");
    }
    // The one slanted button, with its hard shadow; focus is the acid colour (design.md §3.3, §3.17).
    const string Slant = "<Grid Height='48' Background='Transparent'><Rectangle Fill='{2}' Margin='9,4,1,-4' RenderTransformOrigin='0.5,0.5'><Rectangle.RenderTransform><SkewTransform AngleX='-12'/></Rectangle.RenderTransform></Rectangle><Grid x:Name='face'>"
        + "<Rectangle x:Name='fill' Fill='{0}' Margin='5,0' RenderTransformOrigin='0.5,0.5'><Rectangle.RenderTransform><SkewTransform AngleX='-12'/></Rectangle.RenderTransform></Rectangle><ContentPresenter x:Name='text' Margin='32,0' VerticalAlignment='Center' TextElement.FontSize='17' TextElement.FontWeight='SemiBold' TextElement.Foreground='{1}'/></Grid></Grid>"
        + "<ControlTemplate.Triggers><Trigger Property='IsPressed' Value='True'><Setter TargetName='face' Property='Margin' Value='2,2,-2,-2'/></Trigger>"
        + "<Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='fill' Property='Fill' Value='#d4ff2a'/><Setter TargetName='text' Property='TextElement.Foreground' Value='#0b1026'/></Trigger></ControlTemplate.Triggers>";
    static readonly string MainOnPaper = Slant.Replace("{0}", "#0062f2").Replace("{1}", "White").Replace("{2}", "#0b1026"), MainInDark = MainOnPaper.Replace("#0b1026' Margin", "#eef2ff' Margin"), MainOnSlab = Slant.Replace("{0}", "White").Replace("{1}", "#0b1026").Replace("{2}", "#0b1026");
    const string Ringed = "<ControlTemplate.Triggers><Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='ring' Property='BorderBrush' Value='#d4ff2a'/></Trigger></ControlTemplate.Triggers>";
    const string Side = "<Border x:Name='ring' BorderThickness='3' BorderBrush='Transparent' Background='Transparent'><Border Height='42' MinWidth='76' BorderThickness='1.5' BorderBrush='{TemplateBinding Foreground}' Padding='18,0'><ContentPresenter HorizontalAlignment='Center' VerticalAlignment='Center'/></Border></Border>" + Ringed;
    const string Quiet = "<Border x:Name='ring' BorderThickness='2' BorderBrush='Transparent' Background='Transparent'><ContentPresenter HorizontalAlignment='Center' VerticalAlignment='Center'/></Border>" + Ringed;
    const string Switch = "<Border x:Name='ring' BorderThickness='0,0,0,1' BorderBrush='{TemplateBinding BorderBrush}' Background='Transparent'><DockPanel LastChildFill='True'><Border x:Name='track' DockPanel.Dock='Right' Width='44' Height='24' CornerRadius='12' Background='#99a0b4'>"
        + "<Ellipse x:Name='knob' Width='18' Height='18' Fill='White' HorizontalAlignment='Left' Margin='3,0'/></Border><ContentPresenter VerticalAlignment='Center'/></DockPanel></Border>"
        + "<ControlTemplate.Triggers><Trigger Property='IsChecked' Value='True'><Setter TargetName='track' Property='Background' Value='#0062f2'/><Setter TargetName='knob' Property='HorizontalAlignment' Value='Right'/></Trigger>"
        + "<Trigger Property='IsKeyboardFocused' Value='True'><Setter TargetName='ring' Property='BorderBrush' Value='#0062f2'/><Setter TargetName='ring' Property='BorderThickness' Value='0,0,0,3'/></Trigger></ControlTemplate.Triggers>";

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
    static Stream Resource(string name) { return Assembly.GetExecutingAssembly().GetManifestResourceStream(name); }
    static BitmapSource Picture(string name)
    {
        var picture = new BitmapImage();
        picture.BeginInit(); picture.StreamSource = Resource(name); picture.CacheOption = BitmapCacheOption.OnLoad; picture.EndInit(); picture.Freeze();
        return picture;
    }

    // MARK: Pictures of every page, to look at

    void Draw(string folder)
    {
        var pages = new Dictionary<string, Action> {
            { "0-language", Ask }, { "1-new", () => { installed = null; hasDriver = false; setup.Chosen = language; Hello(); } }, { "1-update", () => { setup.Chosen = null; installed = "0.6.4"; hasDriver = true; Hello(); } }, { "2-working", () => { Work(T("app.installer.installing.title"), 0.42); working = true; Step(); } }, { "3-allow", () => { Work(T("app.installer.allow.title"), 0.75); Step(); } },
            { "4-restart", () => { Say(Page(true, T("app.installer.restart.title")), T("app.installer.restart.text") + Startup()); Acts(over, true, T("app.installer.restart.action"), null, T("app.installer.later.action"), null); } },
            { "5-done", () => { updating = false; Done(); } }, { "5-updated", () => { updating = true; Done(); } }, { "2-removing", () => { Work(T("app.installer.removing.title"), 0.6); Step(); } }, { "6-no-driver", NoDriver }, { "8-remove", Removing }, { "9-removed", Removed } };
        foreach (var key in problems.Keys) { var name = key; pages["7-" + name] = () => Wrong(name, null); }
        pages["7-filesHeld-by"] = () => { holders = new[] { "Google Chrome", "dsctl.exe" }; Wrong("filesHeld", null); holders = new string[0]; };
        setup.SwitchedOn = true;
        var root = (FrameworkElement)Content;
        foreach (var page in pages)
        {
            page.Value(); working = false; Settle();
            if (page.Key[0] == '2' || page.Key[0] == '3') { edge = aim = Rest - shown * (Rest - Full); Place(); }
            root.Measure(new Size(Wide, High)); root.Arrange(new Rect(0, 0, Wide, High)); root.UpdateLayout();
            var picture = new RenderTargetBitmap((int)Wide * 2, (int)High * 2, 192, 192, PixelFormats.Pbgra32);
            picture.Render(root);
            var png = new PngBitmapEncoder(); png.Frames.Add(BitmapFrame.Create(picture));
            using (var file = File.Create(Path.Combine(folder, language + (dark ? "-dark" : "") + "-" + page.Key + ".png"))) png.Save(file);
        }
    }

    // MARK: Starting

    [STAThread]
    static int Main(string[] arguments)
    {
        bool remove = arguments.Contains("--uninstall"), quiet = arguments.Contains("--quiet");
        string own = Assembly.GetExecutingAssembly().Location, version = FileVersionInfo.GetVersionInfo(own).ProductVersion;
        var setup = new Setup();
        Dictionary<string, Dictionary<string, string>> texts;
        using (var reader = new StreamReader(Resource("texts.json"), Encoding.UTF8)) texts = new JavaScriptSerializer().Deserialize<Dictionary<string, Dictionary<string, string>>>(reader.ReadToEnd());

        var draw = Array.IndexOf(arguments, "--draw");
        if (draw >= 0)
        {
            foreach (var language in texts.Keys) foreach (var night in new[] { false, true }) new SetupWindow(setup, texts, version, false, night, language).Draw(arguments[draw + 1]);
            return 0;
        }
        // The one DS Control was set to, else Windows'.
        var chinese = (setup.Language ?? CultureInfo.CurrentUICulture.TwoLetterISOLanguageName).StartsWith("zh");
        if (remove)
        {
            // Windows does not move a folder while a program in it runs: a copy outside does the work.
            if (string.Equals(own, setup.Remover, StringComparison.OrdinalIgnoreCase))
            {
                var copy = Path.Combine(Path.GetTempPath(), "ds-control-uninstall-" + Process.GetCurrentProcess().Id + ".exe");
                File.Copy(own, copy, true);
                Process.Start(new ProcessStartInfo(copy, "--uninstall --after " + Process.GetCurrentProcess().Id + (quiet ? " --quiet" : "")) { UseShellExecute = false, WorkingDirectory = Path.GetTempPath() });
                return 0;
            }
            var after = Array.IndexOf(arguments, "--after");
            if (after >= 0) try { using (var before = Process.GetProcessById(int.Parse(arguments[after + 1]))) before.WaitForExit(10000); } catch (ArgumentException) { }
            foreach (var left in Directory.GetFiles(Path.GetTempPath(), "ds-control-uninstall-*.exe")) try { File.Delete(left); } catch (Exception) { }
        }
        Environment.CurrentDirectory = Environment.SystemDirectory;
        // One at a time.
        bool first;
        using (new Mutex(true, "DSControl.Setup", out first))
        {
            if (!first) return 2;
            if (quiet)
            {
                // `--reopen`: DS Control updates itself and quits for it. Whatever comes of this, it is there again afterwards: when it did not
                // work, the old one, which then says so (UpdateFlow).
                try { if (remove) setup.Uninstall(); else using (var package = Resource("package.zip")) setup.Install(package, now => { }); return 0; }
                catch (Exception problem) { Log(problem); return 1; }
                finally { if (!remove && arguments.Contains("--reopen") && setup.Installed != null) setup.Open(); }
            }
            var light = Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1);
            new Application().Run(new SetupWindow(setup, texts, version, remove, light is int && (int)light == 0, chinese ? "zh" : "en"));
            return 0;
        }
    }
}

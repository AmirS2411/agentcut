using System.Reflection;
using System.Windows;
using System.Windows.Interop;
using AgentCut.Core;
using Forms = System.Windows.Forms;

namespace AgentCut.App;

/// <summary>Selections on the Record pane, shared with the tray, HUD and hotkeys.</summary>
public static class UiState
{
    public static SourceKind Kind = SourceKind.Display;
    public static string SourceId = "";
    public static string Template = "onboarding";
    public static RecordMode Mode = RecordMode.Both;
    public static string Title = "";
    public static bool SystemAudio;
    public static bool Microphone;
    public static bool Countdown = true;
}

public partial class App : Application
{
    public static Engine Engine = null!;
    public static WindowsPlatform Platform = null!;
    public static string Version = "dev";

    Mutex? _single;
    EventWaitHandle? _showSignal;
    Forms.NotifyIcon? _tray;
    HwndSource? _hotkeys;
    HudWindow? _hud;
    MainWindow? _main;
    ControlServer? _server;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        var background = e.Args.Contains("--background");
        _single = new Mutex(true, @"Local\AgentCut.SingleInstance", out var first);
        _showSignal = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\AgentCut.Show");
        if (!first)
        {
            if (!background) _showSignal.Set();
            Shutdown();
            return;
        }

        Version = Assembly.GetExecutingAssembly().GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion.Split('+')[0] ?? "dev";
        Platform = new WindowsPlatform();
        Engine = new Engine(Platform, Version);
        Platform.CaptureActive += active => Dispatcher.Invoke(() => HideFromCapture(active));
        Engine.Changed += () => Dispatcher.BeginInvoke(OnEngineChanged);
        Engine.Banner += (msg, err) => Dispatcher.BeginInvoke(() => ShowBanner(msg, err));

        _server = new ControlServer(new ApiRouter(Engine));
        var apiOk = _server.Start();

        SetupTray();
        SetupHotkeys();
        _hud = new HudWindow();

        // Second launches ask this instance to show its window.
        var wait = _showSignal;
        new Thread(() =>
        {
            while (wait.WaitOne()) Dispatcher.BeginInvoke(ShowMain);
        }) { IsBackground = true }.Start();

        if (!background) ShowMain();
        if (!apiOk) ShowBanner($"Port {ControlServer.Port} is busy, so AI agents cannot reach AgentCut. Close the other program using it (or set AGENTCUT_PORT) and restart AgentCut.", true);
        _ = Engine.RefreshSourcesAsync();
    }

    public void ShowMain()
    {
        _main ??= new MainWindow();
        _main.Show();
        if (_main.WindowState == WindowState.Minimized) _main.WindowState = WindowState.Normal;
        _main.Activate();
    }

    /// <summary>AgentCut's own windows never appear in its recordings (Windows 10 2004+).</summary>
    void HideFromCapture(bool active)
    {
        foreach (Window w in Windows)
        {
            if (w is HudWindow) continue;
            var h = new WindowInteropHelper(w).Handle;
            if (h != IntPtr.Zero) Native.SetWindowDisplayAffinity(h, active ? Native.WDA_EXCLUDEFROMCAPTURE : Native.WDA_NONE);
        }
    }

    void OnEngineChanged()
    {
        if (Engine.IsRecording || Engine.Countdown > 0) _hud?.ShowHud(); else _hud?.Hide();
        _hud?.Refresh();
        _main?.Refresh();
        if (_tray != null) _tray.Text = Engine.IsRecording ? "AgentCut: recording" : "AgentCut";
    }

    void ShowBanner(string msg, bool error)
    {
        if (_main is { IsVisible: true }) _main.ShowBanner(msg, error);
        else _tray?.ShowBalloonTip(4000, "AgentCut", msg, error ? Forms.ToolTipIcon.Error : Forms.ToolTipIcon.Info);
    }

    void SetupTray()
    {
        var icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? System.Drawing.SystemIcons.Application;
        _tray = new Forms.NotifyIcon { Icon = icon, Text = "AgentCut", Visible = true, ContextMenuStrip = new Forms.ContextMenuStrip() };
        _tray.ContextMenuStrip.Opening += (_, _) =>
        {
            var m = _tray.ContextMenuStrip!;
            m.Items.Clear();
            if (Engine.IsRecording)
            {
                m.Items.Add("Stop Recording (Ctrl+Alt+Shift+R)", null, (_, _) => ToggleRecording());
                m.Items.Add("Add Step (Ctrl+Alt+Shift+S)", null, (_, _) => Engine.QuickStep());
            }
            else m.Items.Add("Start Recording (Ctrl+Alt+Shift+R)", null, (_, _) => ToggleRecording());
            m.Items.Add(new Forms.ToolStripSeparator());
            m.Items.Add("Open AgentCut", null, (_, _) => ShowMain());
            m.Items.Add("Open Recordings Folder", null, (_, _) => Platform.Open(ProjectStore.Root));
            m.Items.Add("Check for Updates…", null, (_, _) => { ShowMain(); _main?.ShowUpdates(); });
            m.Items.Add(new Forms.ToolStripSeparator());
            m.Items.Add("Quit AgentCut", null, (_, _) => Quit());
        };
        _tray.DoubleClick += (_, _) => ShowMain();
    }

    const int HotkeyRecord = 1, HotkeyStep = 2;

    void SetupHotkeys()
    {
        _hotkeys = new HwndSource(new HwndSourceParameters("AgentCutHotkeys") { Width = 0, Height = 0, WindowStyle = 0 });
        _hotkeys.AddHook((IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled) =>
        {
            if (msg == Native.WM_HOTKEY)
            {
                if (wParam.ToInt32() == HotkeyRecord) ToggleRecording();
                else if (wParam.ToInt32() == HotkeyStep) Engine.QuickStep();
                handled = true;
            }
            return IntPtr.Zero;
        });
        const uint mods = Native.MOD_CONTROL | Native.MOD_ALT | Native.MOD_SHIFT | Native.MOD_NOREPEAT;
        Native.RegisterHotKey(_hotkeys.Handle, HotkeyRecord, mods, 'R');
        Native.RegisterHotKey(_hotkeys.Handle, HotkeyStep, mods, 'S');
    }

    /// <summary>Tray / hotkey / button entry point, using the Record pane selections.</summary>
    public static void ToggleRecording()
    {
        var e = Engine;
        if (e.IsRecording)
        {
            _ = Task.Run(async () =>
            {
                try { await e.StopAsync(); } catch (Exception ex) { e.Show(ex.Message, true); }
            });
            return;
        }
        if (e.Countdown > 0 || e.IsFinishing) return;
        var spec = new SourceSpec { Kind = UiState.Kind, Id = UiState.SourceId.Length == 0 ? null : UiState.SourceId };
        var req = new StartRequest
        {
            Source = spec, Template = UiState.Template, Mode = UiState.Mode, Title = UiState.Title,
            SystemAudio = UiState.SystemAudio, Microphone = UiState.Microphone, AutoRender = true,
            Countdown = UiState.Countdown ? 3 : 0,
        };
        _ = Task.Run(async () =>
        {
            try { await e.StartAsync(req); } catch (Exception ex) { e.Show(ex.Message, true); }
        });
    }

    public void Quit()
    {
        if (Engine.IsRecording)
        {
            var r = MessageBox.Show("A recording is in progress. Stop and save it before quitting?", "AgentCut",
                MessageBoxButton.YesNoCancel, MessageBoxImage.Question);
            if (r == MessageBoxResult.Cancel) return;
            if (r == MessageBoxResult.Yes)
            {
                try { Task.Run(() => Engine.StopAsync()).Wait(TimeSpan.FromSeconds(60)); } catch { }
            }
        }
        _server?.Stop();
        if (_tray != null) { _tray.Visible = false; _tray.Dispose(); }
        _hotkeys?.Dispose();
        Shutdown();
    }
}

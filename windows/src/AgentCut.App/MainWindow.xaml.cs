using System.ComponentModel;
using System.IO;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using AgentCut.Core;
using Microsoft.Win32;

namespace AgentCut.App;

public partial class MainWindow : Window
{
    sealed record ProjectRow(ProjectMeta Meta)
    {
        public string Title => Meta.Title;
        public string Subtitle => $"{Meta.CreatedAt.ToLocalTime():MMM d, HH:mm} · {Fmt.Duration(Meta.Duration)} · {Meta.Template}";
    }

    readonly DispatcherTimer _bannerTimer = new() { Interval = TimeSpan.FromSeconds(6) };
    bool _loading;
    string? _selectedProject;
    string? _renderedFor;

    static readonly (SourceKind Kind, string Label)[] Kinds =
        [(SourceKind.Display, "Full Screen"), (SourceKind.Window, "Window"), (SourceKind.App, "App")];

    public MainWindow()
    {
        InitializeComponent();
        _bannerTimer.Tick += (_, _) => { BannerBox.Visibility = Visibility.Collapsed; _bannerTimer.Stop(); };
        try
        {
            var dec = new IconBitmapDecoder(new Uri("pack://application:,,,/AgentCut.ico"), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
            Logo.Source = dec.Frames.OrderByDescending(f => f.PixelWidth).First();
            Icon = Logo.Source;
        }
        catch { }
        VersionText.Text = $"Version {App.Version} · Windows";

        _loading = true;
        foreach (var k in Kinds) KindBox.Items.Add(k.Label);
        KindBox.SelectedIndex = Array.FindIndex(Kinds, k => k.Kind == UiState.Kind);
        foreach (var m in Enum.GetValues<RecordMode>()) ModeBox.Items.Add(m.Label());
        ModeBox.SelectedIndex = (int)UiState.Mode;
        foreach (var f in new[] { "Automatic", "30 fps", "60 fps" }) FpsBox.Items.Add(f);
        FpsBox.SelectedIndex = Settings.Current.CaptureFps switch { 30 => 1, 60 => 2, _ => 0 };
        WebOnlyBox.IsChecked = Settings.Current.WebContentOnly;
        SystemAudioBox.IsChecked = UiState.SystemAudio;
        MicBox.IsChecked = UiState.Microphone;
        CountdownBox.IsChecked = UiState.Countdown;
        TitleBox.Text = UiState.Title;
        _loading = false;

        FillTemplates();
        FillSources();
        FolderBox.Text = ProjectStore.Root;
        FillAgents();
        Refresh();
        InitUpdates();
    }

    // Settings: updates

    AppRelease? _latest;
    bool _checking;
    readonly DispatcherTimer _updateTimer = new() { Interval = TimeSpan.FromHours(6) };

    void InitUpdates()
    {
        UpdateVersionText.Text = $"Version {App.Version}";
        AutoUpdateBox.IsChecked = Settings.Current.AutoCheckUpdates;
        if (Settings.Current.LastUpdateCheck is { } last)
            UpdateStatusText.Text = $"Last checked {last.ToLocalTime():MMM d, HH:mm}";
        _updateTimer.Tick += (_, _) => CheckIfDue();
        _updateTimer.Start();
        Dispatcher.BeginInvoke(CheckIfDue, DispatcherPriority.ApplicationIdle);
    }

    void CheckIfDue()
    {
        if (UpdateChecker.IsDue(Settings.Current)) _ = CheckForUpdatesAsync(announce: true);
    }

    /// <summary>Checks GitHub. announce: offer the download in a dialog when a newer version exists (never during a recording).</summary>
    public async Task CheckForUpdatesAsync(bool announce, bool reportUpToDate = false)
    {
        if (_checking) return;
        _checking = true;
        CheckUpdatesButton.IsEnabled = false;
        UpdateStatusText.Text = "Checking…";
        try
        {
            _latest = await UpdateChecker.FetchLatestAsync();
            var s = Settings.Current;
            s.LastUpdateCheck = DateTime.UtcNow;
            s.Save();
            if (_latest != null && UpdateChecker.IsNewer(_latest.Version, App.Version))
            {
                UpdateStatusText.Text = $"AgentCut {_latest.Version} is available.";
                DownloadUpdateButton.Content = $"Download AgentCut {_latest.Version}";
                UpdateActions.Visibility = Visibility.Visible;
                if (announce && !App.Engine.IsRecording && !App.Engine.IsFinishing)
                {
                    var r = MessageBox.Show(this,
                        $"AgentCut {_latest.Version} is available. You have {App.Version}.\n\nDownload the installer now? Run it to update; your recordings and settings are kept.",
                        "Update available", MessageBoxButton.YesNo, MessageBoxImage.Information);
                    if (r == MessageBoxResult.Yes) DownloadUpdate_Click(this, new RoutedEventArgs());
                }
            }
            else
            {
                UpdateStatusText.Text = "AgentCut is up to date.";
                UpdateActions.Visibility = Visibility.Collapsed;
                if (reportUpToDate) MessageBox.Show(this, $"You have the latest version, {App.Version}.", "AgentCut is up to date");
            }
        }
        catch (Exception ex)
        {
            UpdateStatusText.Text = ex is AgentCutException ? ex.Message : "Could not reach GitHub. Check your connection and try again.";
            if (reportUpToDate) MessageBox.Show(this, UpdateStatusText.Text, "Could not check for updates");
        }
        finally
        {
            _checking = false;
            CheckUpdatesButton.IsEnabled = true;
        }
    }

    /// <summary>Tray menu entry: show Settings and check now.</summary>
    public void ShowUpdates()
    {
        Nav.SelectedIndex = 4;
        _ = CheckForUpdatesAsync(announce: true, reportUpToDate: true);
    }

    void AutoUpdate_Click(object sender, RoutedEventArgs e)
    {
        var s = Settings.Current;
        s.AutoCheckUpdates = AutoUpdateBox.IsChecked == true;
        s.Save();
    }

    void CheckUpdates_Click(object sender, RoutedEventArgs e) => _ = CheckForUpdatesAsync(announce: false);

    void DownloadUpdate_Click(object sender, RoutedEventArgs e) =>
        App.Platform.Open(_latest?.DownloadUrl ?? _latest?.PageUrl ?? UpdateChecker.ReleasesPage);

    void ReleaseNotes_Click(object sender, RoutedEventArgs e) =>
        App.Platform.Open(_latest?.PageUrl ?? UpdateChecker.ReleasesPage);

    protected override void OnClosing(CancelEventArgs e)
    {
        // Closing hides to the tray: the API keeps serving AI agents.
        e.Cancel = true;
        Hide();
    }

    public void ShowBanner(string msg, bool error)
    {
        BannerText.Text = msg;
        BannerBox.Background = new SolidColorBrush(error ? Color.FromRgb(0xFE, 0xE2, 0xE2) : Color.FromRgb(0xDB, 0xEA, 0xFE));
        BannerBox.Visibility = Visibility.Visible;
        _bannerTimer.Stop();
        _bannerTimer.Start();
    }

    void CloseBanner_Click(object sender, RoutedEventArgs e) => BannerBox.Visibility = Visibility.Collapsed;

    /// <summary>Called on any engine change (UI thread).</summary>
    public void Refresh()
    {
        var e = App.Engine;
        RecordButton.Content = e.IsFinishing ? "Saving…" : e.Countdown > 0 ? $"Starting in {e.Countdown}…" : e.IsRecording ? "Stop recording" : "Start recording";
        RecordButton.IsEnabled = !e.IsFinishing && e.Countdown == 0;
        if (SourceBox.Items.Count == 0 && e.Sources.Count > 0) FillSources();
        if (RecordingsPane.Visibility == Visibility.Visible) RefreshProjects();
    }

    // Navigation

    void Nav_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (RecordPane == null) return;
        var i = Nav.SelectedIndex;
        RecordPane.Visibility = i == 0 ? Visibility.Visible : Visibility.Collapsed;
        RecordingsPane.Visibility = i == 1 ? Visibility.Visible : Visibility.Collapsed;
        TemplatesPane.Visibility = i == 2 ? Visibility.Visible : Visibility.Collapsed;
        AgentsPane.Visibility = i == 3 ? Visibility.Visible : Visibility.Collapsed;
        SettingsPane.Visibility = i == 4 ? Visibility.Visible : Visibility.Collapsed;
        if (i == 1) { App.Engine.RefreshProjects(); RefreshProjects(); }
        if (i == 2) FillTemplateList();
    }

    // Record pane

    void FillSources()
    {
        _loading = true;
        SourceBox.Items.Clear();
        foreach (var s in App.Engine.Sources.Where(s => s.Kind == UiState.Kind))
            SourceBox.Items.Add(new ComboBoxItem { Content = s.Kind == SourceKind.Window ? $"{s.Name}  ·  {s.Detail}" : $"{s.Name}  ·  {s.Detail}", Tag = s.Id });
        var idx = -1;
        for (var i = 0; i < SourceBox.Items.Count; i++)
            if ((string)((ComboBoxItem)SourceBox.Items[i]).Tag == UiState.SourceId) idx = i;
        if (idx < 0 && SourceBox.Items.Count > 0) idx = 0;
        SourceBox.SelectedIndex = idx;
        UiState.SourceId = idx >= 0 ? (string)((ComboBoxItem)SourceBox.Items[idx]).Tag : "";
        _loading = false;
    }

    void FillTemplates()
    {
        _loading = true;
        TemplateBox.Items.Clear();
        foreach (var t in App.Engine.Templates) TemplateBox.Items.Add(new ComboBoxItem { Content = $"{t.Name}  ({t.UseCase})", Tag = t.Id });
        var idx = App.Engine.Templates.FindIndex(t => t.Id == UiState.Template);
        TemplateBox.SelectedIndex = Math.Max(0, idx);
        _loading = false;
        TemplateSummary.Text = App.Engine.Template(UiState.Template).Summary;
    }

    async void RefreshSources_Click(object sender, RoutedEventArgs e)
    {
        await App.Engine.RefreshSourcesAsync();
        FillSources();
    }

    void KindBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || KindBox.SelectedIndex < 0) return;
        UiState.Kind = Kinds[KindBox.SelectedIndex].Kind;
        UiState.SourceId = "";
        FillSources();
    }

    void SourceBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || SourceBox.SelectedItem is not ComboBoxItem item) return;
        UiState.SourceId = (string)item.Tag;
    }

    void ModeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || ModeBox.SelectedIndex < 0) return;
        UiState.Mode = (RecordMode)ModeBox.SelectedIndex;
    }

    void TemplateBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || TemplateBox.SelectedItem is not ComboBoxItem item) return;
        UiState.Template = (string)item.Tag;
        TemplateSummary.Text = App.Engine.Template(UiState.Template).Summary;
    }

    void TitleBox_TextChanged(object sender, TextChangedEventArgs e) => UiState.Title = TitleBox.Text;

    void Audio_Click(object sender, RoutedEventArgs e)
    {
        UiState.SystemAudio = SystemAudioBox.IsChecked == true;
        UiState.Microphone = MicBox.IsChecked == true;
        UiState.Countdown = CountdownBox.IsChecked == true;
    }

    void WebOnly_Click(object sender, RoutedEventArgs e)
    {
        var s = Settings.Current;
        s.WebContentOnly = WebOnlyBox.IsChecked == true;
        s.Save();
    }

    void FpsBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        var s = Settings.Current;
        s.CaptureFps = FpsBox.SelectedIndex switch { 1 => 30, 2 => 60, _ => 0 };
        s.Save();
    }

    void ChooseFolder_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new OpenFolderDialog { Title = "Save recordings to", InitialDirectory = ProjectStore.Root };
        if (dlg.ShowDialog(this) != true) return;
        SetFolder(dlg.FolderName);
    }

    void DefaultFolder_Click(object sender, RoutedEventArgs e) => SetFolder("");

    void SetFolder(string folder)
    {
        var s = Settings.Current;
        s.RecordingsFolder = folder;
        s.Save();
        FolderBox.Text = ProjectStore.Root;
        App.Engine.RefreshProjects();
        App.Engine.ReloadTemplates();
        FillTemplates();
    }

    void Record_Click(object sender, RoutedEventArgs e) => App.ToggleRecording();

    // Recordings pane

    void RefreshProjects()
    {
        var rows = App.Engine.Projects.Select(p => new ProjectRow(p)).ToList();
        var keep = _selectedProject;
        _loading = true;
        ProjectList.ItemsSource = rows;
        var sel = rows.FindIndex(r => r.Meta.Id == keep);
        ProjectList.SelectedIndex = sel >= 0 ? sel : rows.Count > 0 ? 0 : -1;
        _loading = false;
        var cur = (ProjectList.SelectedItem as ProjectRow)?.Meta;
        if (cur == null)
        {
            ProjectDetail.Children.Clear();
            ProjectDetail.Children.Add(new TextBlock { Text = $"No recordings yet. Recordings are saved in {ProjectStore.Root}", Foreground = Brushes.Gray, TextWrapping = TextWrapping.Wrap });
            _selectedProject = null;
            return;
        }
        // Avoid rebuilding (and resetting the render pickers) for progress ticks of the same project.
        if (_selectedProject == cur.Id && _renderedFor == StateKey(cur)) { UpdateRenderStatus(cur.Id); return; }
        _selectedProject = cur.Id;
        BuildDetail(cur);
    }

    string StateKey(ProjectMeta m) => $"{m.Id}|{m.Renders.Count}|{m.GuideHTML}";

    void ProjectList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || ProjectList.SelectedItem is not ProjectRow row) return;
        _selectedProject = row.Meta.Id;
        BuildDetail(row.Meta);
    }

    TextBlock? _renderStatus;
    ProgressBar? _renderBar;

    static Border Section(string title, UIElement content)
    {
        var sp = new StackPanel();
        sp.Children.Add(new TextBlock { Text = title, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 8) });
        sp.Children.Add(content);
        return new Border
        {
            Background = Brushes.White, BorderBrush = new SolidColorBrush(Color.FromRgb(0xE5, 0xE7, 0xEB)), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10), Padding = new Thickness(16), Margin = new Thickness(0, 0, 0, 12), Child = sp,
        };
    }

    static Button Btn(string text, Action a)
    {
        var b = new Button { Content = text };
        b.Click += (_, _) => a();
        return b;
    }

    void BuildDetail(ProjectMeta p)
    {
        _renderedFor = StateKey(p);
        var e = App.Engine;
        var dir = ProjectStore.Dir(p.Id);
        var steps = ProjectStore.TryLoad<List<Step>>(p.Id, "steps.json") ?? [];
        var d = ProjectDetail;
        d.Children.Clear();
        d.Children.Add(new TextBlock { Text = p.Title, FontSize = 24, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap });
        d.Children.Add(new TextBlock
        {
            Text = $"{p.SourceDescription} · {Fmt.Duration(p.Duration)} · {p.CaptureWidth:0}×{p.CaptureHeight:0} · {steps.Count} steps",
            Foreground = Brushes.Gray, Margin = new Thickness(0, 2, 0, 14),
        });

        // Render
        var tplBox = new ComboBox { Width = 200 };
        foreach (var t in e.Templates) tplBox.Items.Add(new ComboBoxItem { Content = t.Name, Tag = t.Id });
        tplBox.SelectedIndex = Math.Max(0, e.Templates.FindIndex(t => t.Id == p.Template));
        var mockBox = new ComboBox { Width = 150 };
        mockBox.Items.Add(new ComboBoxItem { Content = "Template frame", Tag = "" });
        foreach (var m in MockupKinds.All) mockBox.Items.Add(new ComboBoxItem { Content = m.Label(), Tag = m.Raw() });
        mockBox.SelectedIndex = 0;
        var aspBox = new ComboBox { Width = 150 };
        aspBox.Items.Add(new ComboBoxItem { Content = "Template aspect", Tag = "" });
        foreach (var a in AspectRatios.All) aspBox.Items.Add(new ComboBoxItem { Content = a.Raw(), Tag = a.Raw() });
        aspBox.SelectedIndex = 0;
        var row = new WrapPanel();
        row.Children.Add(tplBox);
        row.Children.Add(mockBox);
        row.Children.Add(aspBox);
        var renderBtn = Btn("Render", () =>
        {
            try
            {
                var mk = (string)((ComboBoxItem)mockBox.SelectedItem).Tag;
                var ak = (string)((ComboBoxItem)aspBox.SelectedItem).Tag;
                e.StartRender(p.Id, (string)((ComboBoxItem)tplBox.SelectedItem).Tag,
                    mk.Length > 0 ? MockupKinds.Parse(mk) : null, ak.Length > 0 ? AspectRatios.Parse(ak) : null);
            }
            catch (Exception ex) { ShowBanner(ex.Message, true); }
        });
        renderBtn.Style = (Style)FindResource("Primary");
        row.Children.Add(renderBtn);
        var renderBox = new StackPanel();
        renderBox.Children.Add(row);
        _renderBar = new ProgressBar { Height = 6, Margin = new Thickness(0, 10, 0, 0), Maximum = 1, Visibility = Visibility.Collapsed };
        _renderStatus = new TextBlock { Foreground = Brushes.Gray, Margin = new Thickness(0, 6, 0, 0), TextWrapping = TextWrapping.Wrap };
        renderBox.Children.Add(_renderBar);
        renderBox.Children.Add(_renderStatus);
        d.Children.Add(Section("Render video", renderBox));
        UpdateRenderStatus(p.Id);

        // Files
        var files = new StackPanel();
        var fr = new WrapPanel();
        fr.Children.Add(Btn("Open folder", () => App.Platform.Open(dir)));
        fr.Children.Add(Btn("Play raw recording", () => App.Platform.Open(ProjectStore.RawVideo(p.Id))));
        fr.Children.Add(Btn("Export guide", () =>
        {
            try { e.ExportGuide(p.Id); ShowBanner("Guide exported", false); BuildDetail(e.Project(p.Id) ?? p); }
            catch (Exception ex) { ShowBanner(ex.Message, true); }
        }));
        if (p.GuideHTML != null) fr.Children.Add(Btn("Open guide", () => App.Platform.Open(Path.Combine(dir, p.GuideHTML))));
        files.Children.Add(fr);
        foreach (var r in Enumerable.Reverse(p.Renders))
        {
            var path = Path.Combine(dir, r.Replace('/', '\\'));
            var line = new DockPanel { Margin = new Thickness(0, 8, 0, 0) };
            var btns = new StackPanel { Orientation = Orientation.Horizontal };
            btns.Children.Add(Btn("Play", () => App.Platform.Open(path)));
            btns.Children.Add(Btn("Show in folder", () => System.Diagnostics.Process.Start("explorer.exe", $"/select,\"{path}\"")));
            DockPanel.SetDock(btns, Dock.Right);
            line.Children.Add(btns);
            line.Children.Add(new TextBlock { Text = Path.GetFileName(path), VerticalAlignment = VerticalAlignment.Center });
            files.Children.Add(line);
        }
        d.Children.Add(Section("Files", files));

        // Steps
        if (steps.Count > 0)
        {
            var list = new StackPanel();
            foreach (var s in steps)
            {
                var line = new DockPanel { Margin = new Thickness(0, 0, 0, 10) };
                var num = new Border
                {
                    Width = 24, Height = 24, CornerRadius = new CornerRadius(12), Background = (Brush)FindResource("Accent"),
                    VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 0, 10, 0),
                    Child = new TextBlock { Text = s.Id.ToString(), Foreground = Brushes.White, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, FontSize = 11 },
                };
                DockPanel.SetDock(num, Dock.Left);
                line.Children.Add(num);
                var body = new StackPanel();
                body.Children.Add(new TextBlock { Text = s.Title, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap });
                body.Children.Add(new TextBlock { Text = $"{s.T:0.0}s · {s.Origin}" + (s.Detail != null ? $" · {s.Detail}" : ""), Foreground = Brushes.Gray, FontSize = 11 });
                if (s.Screenshot != null && File.Exists(Path.Combine(dir, s.Screenshot)))
                {
                    try
                    {
                        var bmp = new BitmapImage();
                        bmp.BeginInit();
                        bmp.CacheOption = BitmapCacheOption.OnLoad;
                        bmp.DecodePixelWidth = 520;
                        bmp.UriSource = new Uri(Path.Combine(dir, s.Screenshot));
                        bmp.EndInit();
                        body.Children.Add(new Image { Source = bmp, MaxWidth = 520, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 6, 0, 0) });
                    }
                    catch { }
                }
                line.Children.Add(body);
                list.Children.Add(line);
            }
            d.Children.Add(Section("Steps", list));
        }
    }

    void UpdateRenderStatus(string id)
    {
        if (_renderStatus == null || _renderBar == null) return;
        App.Engine.RenderStates.TryGetValue(id, out var st);
        switch (st)
        {
            case RenderState.Running r:
                _renderBar.Visibility = Visibility.Visible;
                _renderBar.Value = r.Progress;
                _renderStatus.Text = $"Rendering… {r.Progress * 100:0}%";
                break;
            case RenderState.Done done:
                _renderBar.Visibility = Visibility.Collapsed;
                _renderStatus.Text = $"Done: {Path.GetFileName(done.Path)}";
                break;
            case RenderState.Failed f:
                _renderBar.Visibility = Visibility.Collapsed;
                _renderStatus.Text = $"Render failed: {f.Error}";
                break;
            default:
                _renderBar.Visibility = Visibility.Collapsed;
                _renderStatus.Text = "Re-render the same take with any template, frame or aspect ratio.";
                break;
        }
    }

    // Templates pane

    void FillTemplateList()
    {
        TemplateList.Items.Clear();
        foreach (var t in App.Engine.Templates) TemplateList.Items.Add(new ListBoxItem { Content = $"{t.Name}  ·  {t.UseCase}", Tag = t.Id, Padding = new Thickness(6, 5, 6, 5) });
        if (TemplateList.Items.Count > 0) TemplateList.SelectedIndex = 0;
    }

    void TemplateList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (TemplateList.SelectedItem is not ListBoxItem item) return;
        var t = App.Engine.Template((string)item.Tag);
        TemplateDetail.Text = t.Summary + "\n\n" + Json.Pretty(t, Json.Files);
    }

    void ReloadTemplates_Click(object sender, RoutedEventArgs e)
    {
        App.Engine.ReloadTemplates();
        FillTemplateList();
        FillTemplates();
    }

    void OpenTemplates_Click(object sender, RoutedEventArgs e) => App.Platform.Open(TemplateLibrary.CustomFolder);

    void NewTemplate_Click(object sender, RoutedEventArgs e)
    {
        if (TemplateList.SelectedItem is not ListBoxItem item) return;
        var baseId = (string)item.Tag;
        var id = $"{baseId}-custom";
        var n = 2;
        while (File.Exists(Path.Combine(TemplateLibrary.CustomFolder, id + ".json"))) id = $"{baseId}-custom-{n++}";
        var t = App.Engine.Template(baseId);
        var json = new JsonObject
        {
            ["base"] = TemplateLibrary.BuiltIn.Any(b => b.Id == baseId) ? baseId : "onboarding",
            ["id"] = id, ["name"] = $"{t.Name} (custom)", ["accent"] = t.Accent,
            ["background"] = new JsonArray(t.Background.Select(b => (JsonNode)b).ToArray()),
        };
        var path = Path.Combine(TemplateLibrary.CustomFolder, id + ".json");
        File.WriteAllText(path, Json.Pretty(json));
        App.Engine.ReloadTemplates();
        FillTemplateList();
        FillTemplates();
        App.Platform.Open(path);
    }

    // AI agents pane

    void FillAgents()
    {
        var mcp = Path.Combine(AppContext.BaseDirectory, "agentcut-mcp.exe");
        ClaudeCodeCmd.Text = $"claude mcp add agentcut -s user -- \"{mcp}\"";
        var cfg = new JsonObject
        {
            ["mcpServers"] = new JsonObject { ["agentcut"] = new JsonObject { ["command"] = mcp } },
        };
        DesktopJson.Text = Json.Pretty(cfg);
        ApiText.Text = $"http://127.0.0.1:{ControlServer.Port} (local only). Send the token from {ApiToken.FilePath} in the X-AgentCut-Token header. " +
                       "GET /health needs no token. Routes: /status, /sources, /templates, /record/start, /record/stop, /step, /marker, /focus, /projects, /render, /guide, /open.";
    }

    void Copy_Click(object sender, RoutedEventArgs e)
    {
        var box = (TextBox)FindName((string)((Button)sender).Tag);
        try { Clipboard.SetText(box.Text); ShowBanner("Copied", false); } catch { }
    }
}

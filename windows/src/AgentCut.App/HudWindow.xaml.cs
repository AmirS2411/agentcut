using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using AgentCut.Core;

namespace AgentCut.App;

/// <summary>Floating recording HUD. Always excluded from screen capture.</summary>
public partial class HudWindow : Window
{
    readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromMilliseconds(250) };

    public HudWindow()
    {
        InitializeComponent();
        _timer.Tick += (_, _) => Refresh();
        SourceInitialized += (_, _) =>
        {
            var h = new WindowInteropHelper(this).Handle;
            Native.SetWindowDisplayAffinity(h, Native.WDA_EXCLUDEFROMCAPTURE);
        };
    }

    public void ShowHud()
    {
        if (!IsVisible)
        {
            Show();
            var wa = SystemParameters.WorkArea;
            UpdateLayout();
            Left = wa.Left + (wa.Width - ActualWidth) / 2;
            Top = wa.Bottom - ActualHeight - 24;
        }
        _timer.Start();
    }

    public new void Hide()
    {
        _timer.Stop();
        base.Hide();
    }

    public void Refresh()
    {
        var e = App.Engine;
        if (e.Countdown > 0)
        {
            Status.Text = $"Starting in {e.Countdown}…";
            StepButton.IsEnabled = false;
        }
        else if (e.IsFinishing)
        {
            Status.Text = "Saving…";
            StepButton.IsEnabled = StopButton.IsEnabled = false;
        }
        else
        {
            var n = e.LiveSteps;
            Status.Text = $"REC {Fmt.Duration(e.Elapsed)} · {n} step{(n == 1 ? "" : "s")}";
            StepButton.IsEnabled = StopButton.IsEnabled = e.IsRecording;
        }
        Dot.Opacity = e.IsRecording && DateTime.Now.Millisecond < 600 ? 1 : 0.35;
    }

    void Step_Click(object sender, RoutedEventArgs e) => App.Engine.QuickStep();
    void Stop_Click(object sender, RoutedEventArgs e) => App.ToggleRecording();
}

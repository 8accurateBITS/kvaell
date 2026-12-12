using System.Diagnostics;
using System.Reflection;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Kvaell;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();
        Application.Run(new MainForm());
    }
}

internal sealed class MainForm : Form
{
    private readonly WebView2 _webView = new() { Dock = DockStyle.Fill };
    private readonly NotifyIcon _trayIcon = new()
    {
        Icon = SystemIcons.Application,
        Visible = true,
        Text = "Kväll",
    };

    public MainForm()
    {
        Text = "Kväll";
        Width = 1100;
        Height = 750;
        MinimumSize = new Size(800, 550);
        BackColor = Color.FromArgb(244, 243, 239);
        Controls.Add(_webView);
        Load += async (_, _) => await InitializeAsync();
    }

    private async Task InitializeAsync()
    {
        await _webView.EnsureCoreWebView2Async();
        var core = _webView.CoreWebView2;

        await core.AddScriptToExecuteOnDocumentCreatedAsync(NotificationShim);
        core.WebMessageReceived += OnWebMessageReceived;
        core.NavigationStarting += (_, args) =>
        {
            if (args.Uri.StartsWith("http://", StringComparison.OrdinalIgnoreCase) ||
                args.Uri.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            {
                args.Cancel = true;
                Process.Start(new ProcessStartInfo(args.Uri) { UseShellExecute = true });
            }
        };
        core.NewWindowRequested += (_, args) =>
        {
            args.Handled = true;
            Process.Start(new ProcessStartInfo(args.Uri) { UseShellExecute = true });
        };

        var indexPath = Path.Combine(AppContext.BaseDirectory, "index.html");
        _webView.Source = new Uri(indexPath);

        await UpdateChecker.CheckOnFirstLaunchOfDayAsync(this);
    }

    private void OnWebMessageReceived(object? sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        try
        {
            using var message = JsonDocument.Parse(args.WebMessageAsJson);
            var type = message.RootElement.GetProperty("type").GetString();
            if (type == "notify")
            {
                var title = message.RootElement.GetProperty("title").GetString() ?? "Kväll";
                var body = message.RootElement.GetProperty("body").GetString() ?? "";
                _trayIcon.ShowBalloonTip(5000, title, body, ToolTipIcon.Info);
            }
            else if (type == "requestPermission")
            {
                _ = _webView.CoreWebView2.ExecuteScriptAsync(
                    "window.__kvaellSetNotificationPermission && " +
                    "window.__kvaellSetNotificationPermission('granted')");
            }
        }
        catch (JsonException)
        {
            // Ignore malformed messages from the page.
        }
    }

    private const string NotificationShim = """
        (() => {
          if ('Notification' in window) return;
          let permission = 'default';
          let resolvePermission = null;
          window.__kvaellSetNotificationPermission = (value) => {
            permission = value;
            if (resolvePermission) { resolvePermission(value); resolvePermission = null; }
          };
          class KvaellNotification {
            constructor(title, options = {}) {
              window.chrome.webview.postMessage({
                type: 'notify', title: String(title), body: String(options.body || '')
              });
            }
            static get permission() { return permission; }
            static requestPermission() {
              return new Promise((resolve) => {
                resolvePermission = resolve;
                window.chrome.webview.postMessage({ type: 'requestPermission' });
              });
            }
          }
          window.Notification = KvaellNotification;
        })();
        """;
}


/// <summary>
/// Small Discord-style splash with the logo and three bouncing dots,
/// shown while checking for and installing updates.
/// </summary>
internal sealed class UpdateSplash : Form
{
    private readonly Label _status = new()
    {
        Text = "Checking for Updates…",
        TextAlign = ContentAlignment.MiddleCenter,
        Font = new Font("Segoe UI", 10),
        ForeColor = Color.FromArgb(107, 107, 102),
        Dock = DockStyle.Bottom,
        Height = 44,
    };
    private readonly System.Windows.Forms.Timer _timer = new() { Interval = 50 };
    private double _phase;

    public UpdateSplash()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(260, 210);
        BackColor = Color.FromArgb(251, 251, 249);
        TopMost = true;
        ShowInTaskbar = false;
        DoubleBuffered = true;

        var logo = new Label
        {
            Text = "K",
            Font = new Font("Georgia", 64, FontStyle.Italic),
            ForeColor = Color.FromArgb(30, 58, 47),
            TextAlign = ContentAlignment.MiddleCenter,
            Dock = DockStyle.Top,
            Height = 110,
        };
        Controls.Add(logo);
        Controls.Add(_status);
        _timer.Tick += (_, _) =>
        {
            _phase += 0.35;
            Invalidate();
        };
        _timer.Start();
    }

    public void SetStatus(string status) => _status.Text = status;

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        using var brush = new SolidBrush(Color.FromArgb(30, 58, 47));
        for (var i = 0; i < 3; i++)
        {
            var bounce = Math.Max(0, Math.Sin(_phase - i * 0.9)) * 8;
            e.Graphics.FillEllipse(brush, 105 + i * 20, (float)(128 - bounce), 10, 10);
        }
        using var pen = new Pen(Color.FromArgb(230, 228, 223));
        e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        _timer.Stop();
        base.OnFormClosed(e);
    }
}

/// <summary>
/// Checks GitHub Releases for a newer build on the first launch of each day,
/// downloads it and swaps the executable, then restarts the app.
/// </summary>
internal static class UpdateChecker
{
    private const string LatestReleaseUrl =
        "https://api.github.com/repos/8accurateBITS/kvaell/releases/latest";

    private static string CurrentVersion =>
        Assembly.GetExecutingAssembly()
            .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
            ?.Split('+')[0] ?? "";

    private static string SettingsPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "Kvaell", "last-update-check.txt");

    public static async Task CheckOnFirstLaunchOfDayAsync(Form owner)
    {
        var today = DateTime.Now.ToString("yyyy-MM-dd");
        try
        {
            if (File.Exists(SettingsPath) &&
                (await File.ReadAllTextAsync(SettingsPath)).Trim() == today)
            {
                return;
            }

            using var splash = new UpdateSplash();
            splash.Show(owner);
            try
            {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("Kvaell");
            http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
            var json = await http.GetStringAsync(LatestReleaseUrl);
            using var release = JsonDocument.Parse(json);
            var root = release.RootElement;
            var tag = root.GetProperty("tag_name").GetString() ?? "";
            var publishedAt = root.GetProperty("published_at").GetDateTimeOffset();

            string? downloadUrl = null;
            foreach (var asset in root.GetProperty("assets").EnumerateArray())
            {
                var name = asset.GetProperty("name").GetString() ?? "";
                if (name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                {
                    downloadUrl = asset.GetProperty("browser_download_url").GetString();
                }
            }
            if (downloadUrl is null) return;

            Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
            await File.WriteAllTextAsync(SettingsPath, today);

            if (!IsNewer(tag, publishedAt)) return;

            splash.TopMost = false;
            var answer = MessageBox.Show(owner,
                $"Kväll {tag} ist verfügbar (installiert: {CurrentVersion}). " +
                "Das Update wird heruntergeladen, installiert und die App startet danach neu.",
                "Update verfügbar",
                MessageBoxButtons.OKCancel,
                MessageBoxIcon.Information);
            if (answer != DialogResult.OK) return;

            splash.SetStatus("Installing Update…");
            splash.TopMost = true;
            splash.Show(owner);
            await DownloadAndInstallAsync(http, downloadUrl);
            }
            finally
            {
                splash.Close();
            }
        }
        catch (Exception)
        {
            // Offline or API error: retry on the next launch.
        }
    }

    private static bool IsNewer(string tag, DateTimeOffset publishedAt)
    {
        if (tag == CurrentVersion) return false;
        var buildDateText = Assembly.GetExecutingAssembly()
            .GetCustomAttributes<AssemblyMetadataAttribute>()
            .FirstOrDefault(a => a.Key == "KvaellBuildDate")?.Value;
        return DateTimeOffset.TryParse(buildDateText, out var buildDate)
            ? publishedAt > buildDate
            : string.CompareOrdinal(tag, CurrentVersion) > 0;
    }

    private static async Task DownloadAndInstallAsync(HttpClient http, string downloadUrl)
    {
        var currentExe = Environment.ProcessPath
            ?? throw new InvalidOperationException("Executable path unknown.");
        var tempExe = Path.Combine(Path.GetTempPath(), "Kvaell-update.exe");
        var bytes = await http.GetByteArrayAsync(downloadUrl);
        await File.WriteAllBytesAsync(tempExe, bytes);

        // A helper batch file waits for this process to exit, swaps the
        // executable and relaunches the app.
        var scriptPath = Path.Combine(Path.GetTempPath(), "kvaell-install-update.bat");
        var script = $"""
            @echo off
            :wait
            tasklist /FI "PID eq {Environment.ProcessId}" | find "{Environment.ProcessId}" >nul
            if not errorlevel 1 (
                timeout /t 1 /nobreak >nul
                goto wait
            )
            copy /Y "{tempExe}" "{currentExe}" >nul
            start "" "{currentExe}"
            """;
        await File.WriteAllTextAsync(scriptPath, script);
        Process.Start(new ProcessStartInfo("cmd.exe", $"/c \"{scriptPath}\"")
        {
            CreateNoWindow = true,
            UseShellExecute = false,
        });
        Application.Exit();
    }
}

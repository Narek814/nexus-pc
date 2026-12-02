using System.Runtime.Versioning;
using NetworkInfo = Nexus.Setup.SetupPlan.Network;

namespace Nexus.Setup;

/// <summary>
/// The installation wizard (docs/design/windows.md, 8.1): Welcome → Licenses → What will be installed → [installation] →
/// Home network (only with public networks) → Done; or the error page. The installation itself is the same Installer as
/// with --quiet, on its own thread; once it has started the window cannot be closed until it ends (committed or rolled back).
/// </summary>
[SupportedOSPlatform("windows")]
internal sealed class WizardForm : Form
{
    private enum Page
    {
        Welcome,
        Licenses,
        Contents,
        Installing,
        Network,
        Done,
        Error,
    }

    private const int Steps = 5;

    private readonly SetupOptions _options;
    private readonly TextWriter _log;
    private readonly WizardUi _ui;
    private readonly Installer _installer;
    private readonly string? _installedVersion;
    private readonly string _packagedVersion;
    private readonly Label _step;
    private readonly FlowLayoutPanel _body;
    private readonly Button _back;
    private readonly Button _next;
    private readonly Button _cancel;
    private readonly Button _openLog;
    private Page _page;
    private bool _accepted;
    private bool _busy;
    private bool _closing;
    private int _code = WizardControls.ExitCancelled;
    private Label? _stageText;
    private ProgressBar? _progress;
    private CheckBox? _launch;
    private List<CheckBox>? _networkChecks;
    private Action<IReadOnlyList<NetworkInfo>>? _networkAnswer;
    private bool _trayDone;

    public WizardForm(SetupOptions options, TextWriter log)
    {
        _options = options;
        _log = log;
        _ui = new WizardUi(this);
        // The wizard starts the tray from its last page (check box), so the installation skips its own tray step.
        _installer = new Installer(options with { DeferTray = true }, log, _ui, typeof(Program).Assembly);
        try
        {
            (_installedVersion, _packagedVersion) = Installer.Versions(typeof(Program).Assembly);
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            Program.LogSafely(log, "Versions not read: " + ex.Message); // the installation reports a damaged package itself
            _packagedVersion = "?";
        }

        Text = SetupText.Get("SetupTitle");
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = true;
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(640, 460);
        using (var stream = typeof(WizardForm).Assembly.GetManifestResourceStream(Theme.LogoResource))
        {
            if (stream is not null)
            {
                Icon = new Icon(stream);
            }
        }

        Controls.Add(WizardControls.Logo(24, 22));
        var title = WizardControls.Text(SetupText.Get("SetupTitle"), 15f, bold: true);
        title.Location = new Point(84, 20);
        Controls.Add(title);
        _step = WizardControls.Text("", 10f, muted: true);
        _step.Location = new Point(86, 52);
        Controls.Add(_step);
        _body = WizardControls.Body(24, 96, 290);
        Controls.Add(_body);
        _openLog = WizardControls.Button(SetupText.Get("SetupOpenLog"), 24, 404);
        _openLog.Width = 160;
        _back = WizardControls.Button(SetupText.Get("SetupBack"), 270, 404);
        _next = WizardControls.Button(SetupText.Get("SetupNext"), 390, 404);
        _cancel = WizardControls.Button(SetupText.Get("SetupCancel"), 510, 404);
        Controls.AddRange([_openLog, _back, _next, _cancel]);
        Theme.Apply(this);
        Theme.MakePrimary(_next);

        _back.Click += (_, _) => Show(_page == Page.Contents ? Page.Licenses : Page.Welcome);
        _next.Click += (_, _) => Next();
        _cancel.Click += (_, _) => Close();
        _openLog.Click += (_, _) => WizardControls.OpenLog(this, _log);
        _ui.StageChanged += ShowStage;
        _ui.AskNetworks = AskNetworks;
        Show(Page.Welcome);
    }

    /// <summary>Exit code of the run: as the console's (docs/SETUP.md), or <see cref="WizardControls.ExitCancelled"/>.</summary>
    public int ExitCode => _code;

    private void Next()
    {
        switch (_page)
        {
            case Page.Welcome:
                Show(Page.Licenses);
                break;
            case Page.Licenses when _accepted:
                Show(Page.Contents);
                break;
            case Page.Contents:
                StartInstallation();
                break;
            case Page.Network:
                AnswerNetworks();
                break;
            case Page.Done:
            case Page.Error:
                Close();
                break;
        }
    }

    private void Show(Page page)
    {
        _page = page;
        _body.SuspendLayout();
        _body.Controls.Clear();
        _back.Visible = page is Page.Licenses or Page.Contents;
        _cancel.Visible = page is Page.Welcome or Page.Licenses or Page.Contents;
        _next.Visible = page != Page.Installing;
        _next.Enabled = true;
        _next.Text = SetupText.Get("SetupNext");
        _openLog.Visible = page == Page.Error;
        switch (page)
        {
            case Page.Welcome:
                StepTitle(1, "SetupWelcomeStep");
                _body.Controls.Add(WizardControls.Text(_installedVersion is null
                    ? SetupText.Get("SetupWelcome")
                    : SetupText.Format("SetupWelcomeUpdate", _installedVersion, _packagedVersion), 11f));
                break;
            case Page.Licenses:
                StepTitle(2, "SetupLicensesStep");
                var text = new TextBox
                {
                    Multiline = true,
                    ReadOnly = true,
                    ScrollBars = ScrollBars.Vertical,
                    Size = new Size(WizardControls.BodyWidth - 4, 230),
                    Text = LicenseText(),
                    BorderStyle = BorderStyle.FixedSingle,
                };
                if (!SystemInformation.HighContrast)
                {
                    text.BackColor = Theme.Surface;
                    text.ForeColor = Theme.Text;
                }
                var accept = WizardControls.Check(SetupText.Get("SetupLicenseAccept"), _accepted);
                accept.CheckedChanged += (_, _) =>
                {
                    _accepted = accept.Checked;
                    _next.Enabled = _accepted;
                };
                _body.Controls.Add(text);
                _body.Controls.Add(accept);
                _next.Enabled = _accepted;
                break;
            case Page.Contents:
                StepTitle(3, "SetupContentsStep");
                foreach (var item in new[] { "SetupItemApp", "SetupItemFirewall", "SetupItemOpenRgb", "SetupItemPawnIoCheck", "SetupItemStartMenu" })
                {
                    _body.Controls.Add(WizardControls.Text("•  " + SetupText.Get(item)));
                }
                var root = SetupPlan.InstallRoot(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles));
                _body.Controls.Add(WizardControls.Text(SetupText.Format("SetupFolder", root), muted: true));
                _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupAdminNote"), muted: true));
                _next.Text = SetupText.Get("SetupInstall");
                break;
            case Page.Installing:
                StepTitle(3, "SetupInstalling");
                _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupInstalling"), 11f));
                _progress = new ProgressBar { Size = new Size(WizardControls.BodyWidth - 4, 18), Style = ProgressBarStyle.Continuous, Maximum = 100, Value = 5 };
                _body.Controls.Add(_progress);
                _stageText = WizardControls.Text(SetupText.Get("SetupStageFiles"), muted: true);
                _body.Controls.Add(_stageText);
                break;
            case Page.Done:
                StepTitle(5, "SetupDoneStep");
                _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupDone"), 11f, bold: true));
                _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupDoneNext")));
                AddPawnIoBlock(_ui.PawnIoInstalled);
                if (_code != 0)
                {
                    _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupNetworkFailed"), muted: true));
                }
                _launch = WizardControls.Check(SetupText.Get("SetupLaunch"), !_options.NoTray);
                _body.Controls.Add(_launch);
                _next.Text = SetupText.Get("SetupFinish");
                break;
            case Page.Error:
                _step.Text = "";
                _body.Controls.Add(WizardControls.Text(SetupText.Get(SetupPlan.FailureTextKey(_ui.Failure ?? SetupFailure.Generic, uninstall: false)), 11f));
                _next.Text = SetupText.Get("SetupClose");
                break;
        }
        _body.ResumeLayout();
        if (_next.Visible && _next.Enabled)
        {
            _next.Focus();
        }
    }

    /// <summary>
    /// Done page: the PawnIO driver is installed by the user (not shipped). Missing → "Install PawnIO" with the address and
    /// "Check again" (reads the registry key again; nothing is started). Not an error and no change to the exit code.
    /// </summary>
    private void AddPawnIoBlock(bool? installed)
    {
        if (installed is null)
        {
            return; // not checked (the installation stopped before the check)
        }
        if (installed.Value)
        {
            _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupPawnIoFound"), muted: true));
            return;
        }
        var heading = WizardControls.Text(SetupText.Get("SetupPawnIoInstallTitle"), bold: true);
        var body = WizardControls.Text(SetupText.Get("SetupPawnIoInstallBody"), muted: true);
        // SETUP-SEC2 N-2: the elevated installer starts no outside program (a browser started from here would run elevated),
        // so the fixed address is shown and copied to the clipboard instead of being opened.
        var link = WizardControls.Button(SetupText.Get("SetupPawnIoCopyLink"), 0, 0);
        link.Margin = new Padding(3, 6, 3, 3);
        link.Click += (_, _) =>
        {
            try
            {
                Clipboard.SetText(SetupPlan.PawnIoDownloadUrl);
                link.Text = SetupText.Get("SetupPawnIoLinkCopied");
            }
            catch (System.Runtime.InteropServices.ExternalException ex)
            {
                Program.LogSafely(_log, "clipboard busy: " + ex.Message); // the address stays visible on the button
            }
        };
        var recheck = WizardControls.Button(SetupText.Get("SetupPawnIoCheckAgain"), 0, 0);
        recheck.Margin = new Padding(3, 6, 3, 3);
        Label? result = null;
        recheck.Click += (_, _) =>
        {
            bool now;
            try
            {
                now = SetupPlan.IsPawnIoInstalled();
            }
            catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException)
            {
                now = false;
            }
            if (now)
            {
                _body.SuspendLayout();
                foreach (var control in new Control[] { heading, body, link, recheck })
                {
                    _body.Controls.Remove(control);
                    control.Dispose();
                }
                if (result is not null)
                {
                    _body.Controls.Remove(result);
                    result.Dispose();
                }
                var found = WizardControls.Text(SetupText.Get("SetupPawnIoFound"), muted: true);
                _body.Controls.Add(found);
                _body.Controls.SetChildIndex(found, 2);
                _body.ResumeLayout();
                return;
            }
            if (result is null)
            {
                result = WizardControls.Text(SetupText.Get("SetupPawnIoStillMissing"), muted: true);
                _body.Controls.Add(result);
                _body.Controls.SetChildIndex(result, _body.Controls.GetChildIndex(recheck) + 1);
            }
        };
        _body.Controls.Add(heading);
        _body.Controls.Add(body);
        _body.Controls.Add(link);
        _body.Controls.Add(recheck);
    }

    private void StepTitle(int number, string key) =>
        _step.Text = SetupText.Format("SetupStepOf", number, Steps, SetupText.Get(key));

    private static string LicenseText()
    {
        using var stream = typeof(WizardForm).Assembly.GetManifestResourceStream("License.txt");
        if (stream is null)
        {
            return "";
        }
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd().ReplaceLineEndings("\r\n");
    }

    private void StartInstallation()
    {
        _busy = true;
        Show(Page.Installing);
        var worker = new Thread(RunInstaller) { IsBackground = false, Name = "Installer" };
        worker.Start();
    }

    private void RunInstaller()
    {
        int code;
        try
        {
            code = _installer.Run();
        }
#pragma warning disable CA1031 // Whatever the engine throws ends the run with code 5 and the error page; the window stays usable.
        catch (Exception ex)
#pragma warning restore CA1031
        {
            Program.LogSafely(_log, ex.ToString());
            code = 5;
        }
        if (!IsDisposed)
        {
            BeginInvoke(() => Finished(code));
        }
    }

    private void Finished(int code)
    {
        _busy = false;
        _code = code;
        // An error after the network question: the installation itself is complete; only the network type was not changed.
        Show(code == 0 || (_ui.NetworksAsked && _ui.Failure is null) ? Page.Done : Page.Error);
    }

    private void ShowStage(SetupStage stage)
    {
        if (_stageText is null || _progress is null || _page != Page.Installing)
        {
            return;
        }
        (_stageText.Text, _progress.Value) = stage switch
        {
            SetupStage.Files => (SetupText.Get("SetupStageFiles"), 15),
            SetupStage.Service => (SetupText.Get("SetupStageService"), 45),
            SetupStage.DriverCheck => (SetupText.Get("SetupStageDriverCheck"), 75),
            _ => (SetupText.Get("SetupStageTray"), 90),
        };
    }

    private void AskNetworks(IReadOnlyList<NetworkInfo> networks, Action<IReadOnlyList<NetworkInfo>> answer)
    {
        _networkAnswer = answer;
        Show(Page.Network);
        StepTitle(4, "SetupNetworkStep");
        _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupNetworkBody"), 11f));
        _networkChecks = [];
        foreach (var network in networks)
        {
            // Unchecked by default: only the person decides that a network is their home network.
            var check = WizardControls.Check(SetupText.Format("SetupNetworkItem", network.Name), on: false);
            check.Tag = network;
            _networkChecks.Add(check);
            _body.Controls.Add(check);
        }
        _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupNetworkHint"), muted: true));
    }

    private void AnswerNetworks()
    {
        var chosen = _networkChecks?.Where(c => c.Checked).Select(c => (NetworkInfo)c.Tag!).ToList() ?? [];
        var answer = _networkAnswer;
        _networkAnswer = null;
        Show(Page.Installing);
        answer?.Invoke(chosen);
    }

    /// <summary>Done page closed (Finish or the window's close button): autostart and the tray, as the check box says.</summary>
    private void FinishTray()
    {
        if (_trayDone || _launch is null)
        {
            return;
        }
        _trayDone = true;
        if (_options.NoTray && !_launch.Checked)
        {
            return; // --no-tray and left unchecked: no autostart, as with the console
        }
        try
        {
            _installer.FinishTray(start: _launch.Checked);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception or System.Security.SecurityException)
        {
            Program.LogSafely(_log, "Tray not started: " + ex.Message);
        }
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (_busy)
        {
            // The installation (or its rollback) is running: closing is refused until it ends.
            e.Cancel = true;
            return;
        }
        if (_page is (Page.Welcome or Page.Licenses or Page.Contents) && !_closing)
        {
            if (MessageBox.Show(this, SetupText.Get("SetupCancelConfirm"), SetupText.Get("SetupTitle"), MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
            {
                e.Cancel = true;
                return;
            }
            _closing = true;
            _code = WizardControls.ExitCancelled; // nothing was changed
        }
        if (_page == Page.Done)
        {
            FinishTray();
        }
        base.OnFormClosing(e);
    }
}

using System.Runtime.Versioning;

namespace Nexus.Setup;

/// <summary>
/// Removal from Settings → Apps (--uninstall / --purge without --quiet): confirmation with "also delete the data"
/// (→ purge), then progress and the result. The removal is the same Installer as with --quiet, on its own thread;
/// the window cannot be closed while it runs.
/// </summary>
[SupportedOSPlatform("windows")]
internal sealed class UninstallForm : Form
{
    private readonly SetupOptions _options;
    private readonly TextWriter _log;
    private readonly WizardUi _ui;
    private readonly FlowLayoutPanel _body;
    private readonly Button _remove;
    private readonly Button _cancel;
    private readonly Button _openLog;
    private CheckBox? _purge;
    private bool _busy;
    private bool _finished;
    private int _code = WizardControls.ExitCancelled;

    public UninstallForm(SetupOptions options, TextWriter log)
    {
        _options = options;
        _log = log;
        _ui = new WizardUi(this);
        Text = SetupText.Get("SetupUninstallTitle");
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(640, 300);
        using (var stream = typeof(UninstallForm).Assembly.GetManifestResourceStream(Theme.LogoResource))
        {
            if (stream is not null)
            {
                Icon = new Icon(stream);
            }
        }
        Controls.Add(WizardControls.Logo(24, 22));
        var title = WizardControls.Text(SetupText.Get("SetupUninstallTitle"), 15f, bold: true);
        title.Location = new Point(84, 30);
        Controls.Add(title);
        _body = WizardControls.Body(24, 90, 150);
        Controls.Add(_body);
        _openLog = WizardControls.Button(SetupText.Get("SetupOpenLog"), 24, 248);
        _openLog.Width = 160;
        _remove = WizardControls.Button(SetupText.Get("SetupRemove"), 390, 248);
        _cancel = WizardControls.Button(SetupText.Get("SetupCancel"), 510, 248);
        Controls.AddRange([_openLog, _remove, _cancel]);
        Theme.Apply(this);
        Theme.MakePrimary(_remove);
        _remove.Click += (_, _) =>
        {
            if (_finished)
            {
                Close();
            }
            else
            {
                Start();
            }
        };
        _cancel.Click += (_, _) => Close();
        _openLog.Click += (_, _) => WizardControls.OpenLog(this, _log);

        _openLog.Visible = false;
        _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupUninstallConfirm"), 11f));
        _purge = WizardControls.Check(SetupText.Get("SetupUninstallPurge"), options.Purge);
        _body.Controls.Add(_purge);
    }

    /// <summary>Exit code of the run: as the console's (docs/SETUP.md), or <see cref="WizardControls.ExitCancelled"/>.</summary>
    public int ExitCode => _code;

    private void Start()
    {
        var purge = _purge?.Checked ?? _options.Purge;
        var installer = new Installer(_options with { Uninstall = true, Purge = purge }, _log, _ui, typeof(Program).Assembly);
        _busy = true;
        _remove.Visible = false;
        _cancel.Visible = false;
        _body.Controls.Clear();
        _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupUninstalling"), 11f));
        _body.Controls.Add(new ProgressBar { Size = new Size(WizardControls.BodyWidth - 4, 18), Style = ProgressBarStyle.Marquee, MarqueeAnimationSpeed = 30 });
        var worker = new Thread(() =>
        {
            int code;
            try
            {
                code = installer.Run();
            }
#pragma warning disable CA1031 // Whatever the engine throws ends the run with code 5 and the error text; the window stays usable.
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
        }) { IsBackground = false, Name = "Uninstaller" };
        worker.Start();
    }

    private void Finished(int code)
    {
        _busy = false;
        _finished = true;
        _code = code;
        _body.Controls.Clear();
        if (code == 0)
        {
            _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupUninstallDone"), 11f, bold: true));
            var root = SetupPlan.InstallRoot(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles));
            if (Environment.ProcessPath is { } self && SetupPlan.IsInside(self, root))
            {
                _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupUninstallAfterRestart"), muted: true));
            }
            _body.Controls.Add(WizardControls.Text(SetupText.Get("SetupUninstallPawnIoKept"), muted: true));
        }
        else
        {
            _body.Controls.Add(WizardControls.Text(SetupText.Get(SetupPlan.FailureTextKey(_ui.Failure ?? SetupFailure.Generic, uninstall: true)), 11f));
            _openLog.Visible = true;
        }
        _remove.Text = SetupText.Get("SetupClose");
        _remove.Visible = true;
        _remove.Focus();
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (_busy)
        {
            e.Cancel = true; // the removal is running
            return;
        }
        base.OnFormClosing(e);
    }
}

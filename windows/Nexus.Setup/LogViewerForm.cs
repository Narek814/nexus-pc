using System.Runtime.Versioning;

namespace Nexus.Setup;

/// <summary>
/// SETUP-SEC2 N-2: the setup log shown inside the installer, read only. The elevated installer starts no outside program
/// for it (no Explorer, no Notepad, no ShellExecute): the text is read by SetupLogFile.ReadBack from the very file this
/// process writes (opened without following links, same file id as the open log). Shows the path and can copy it.
/// </summary>
[SupportedOSPlatform("windows")]
internal sealed class LogViewerForm : Form
{
    public LogViewerForm(string path, string text)
    {
        Text = SetupText.Get("SetupLogTitle");
        FormBorderStyle = FormBorderStyle.Sizable;
        MinimizeBox = false;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.CenterParent;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(760, 520);
        MinimumSize = new Size(480, 320);
        using (var stream = typeof(LogViewerForm).Assembly.GetManifestResourceStream(Theme.LogoResource))
        {
            if (stream is not null)
            {
                Icon = new Icon(stream);
            }
        }
        var location = WizardControls.Text(SetupText.Format("SetupLogLocation", path), muted: true);
        location.Location = new Point(16, 14);
        location.MaximumSize = new Size(728, 0);
        location.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
        var view = new TextBox
        {
            Multiline = true,
            ReadOnly = true,
            WordWrap = false,
            ScrollBars = ScrollBars.Both,
            Font = new Font("Consolas", 9.5f),
            Location = new Point(16, 50),
            Size = new Size(728, 410),
            Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right,
            Text = text,
        };
        var copy = WizardControls.Button(SetupText.Get("SetupCopyPath"), 16, 472);
        copy.Width = 170;
        copy.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        var close = WizardControls.Button(SetupText.Get("SetupClose"), 634, 472);
        close.Anchor = AnchorStyles.Bottom | AnchorStyles.Right;
        Controls.AddRange([location, view, copy, close]);
        Theme.Apply(this);
        Theme.MakePrimary(close);
        if (!SystemInformation.HighContrast)
        {
            view.BackColor = Theme.Surface;
            view.ForeColor = Theme.Text;
            view.BorderStyle = BorderStyle.FixedSingle;
        }
        copy.Click += (_, _) => Clipboard.SetText(path);
        close.Click += (_, _) => Close();
        CancelButton = close;
        Shown += (_, _) =>
        {
            view.SelectionStart = view.TextLength;
            view.ScrollToCaret();
        };
    }
}

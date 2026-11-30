using System.Runtime.Versioning;

namespace Nexus.Setup;

/// <summary>Controls and actions shared by the wizard and the removal window.</summary>
[SupportedOSPlatform("windows")]
internal static class WizardControls
{
    /// <summary>Exit code when the person closes a window before anything was changed (as Windows Installer: cancelled by the user).</summary>
    public const int ExitCancelled = 1602;

    public const int BodyWidth = 592;

    public static Label Text(string text, float size = 10f, bool bold = false, bool muted = false) => new()
    {
        AutoSize = true,
        MaximumSize = new Size(BodyWidth, 0),
        Margin = new Padding(0, 0, 0, 10),
        Text = text,
        Font = new Font("Segoe UI", size, bold ? FontStyle.Bold : FontStyle.Regular),
        ForeColor = muted && !SystemInformation.HighContrast ? Theme.Muted : SystemInformation.HighContrast ? SystemColors.ControlText : Theme.Text,
        UseMnemonic = false,
    };

    public static CheckBox Check(string text, bool on) => new()
    {
        AutoSize = true,
        MaximumSize = new Size(BodyWidth, 0),
        Margin = new Padding(0, 4, 0, 8),
        Text = text,
        Checked = on,
        UseMnemonic = false,
    };

    public static Button Button(string text, int x, int y) => new()
    {
        Text = text,
        Location = new Point(x, y),
        Size = new Size(110, 36),
        UseMnemonic = false,
    };

    /// <summary>
    /// SETUP-SEC2 N-2: the setup log in the installer's own read-only window (<see cref="LogViewerForm"/>). The elevated
    /// installer starts no outside program for it. The text comes from the very file this process writes, opened without
    /// following links (<see cref="SetupLogFile.ReadBack"/>); if that fails, the window shows the path and why not.
    /// </summary>
    public static void OpenLog(IWin32Window owner, TextWriter log)
    {
        var path = Program.LogPath;
        string text;
        try
        {
            text = Program.LogStream is { } written ? SetupLogFile.ReadBack(path, written) : SetupText.Get("SetupLogUnavailable");
        }
        catch (Exception ex) when (ex is UnsafeInstallObjectException or IOException or UnauthorizedAccessException or ObjectDisposedException)
        {
            Program.LogSafely(log, "Log not shown: " + ex.Message);
            text = SetupText.Get("SetupLogUnavailable");
        }
        using var viewer = new LogViewerForm(path, text);
        viewer.ShowDialog(owner);
    }

    /// <summary>The logo from the embedded NexusPC.ico (same file as the exe icon).</summary>
    public static PictureBox Logo(int x, int y)
    {
        using var stream = typeof(WizardControls).Assembly.GetManifestResourceStream(Theme.LogoResource);
        Image? image = null;
        if (stream is not null)
        {
            using var icon = new Icon(stream, new Size(64, 64));
            image = icon.ToBitmap();
        }
        return new PictureBox { Location = new Point(x, y), Size = new Size(48, 48), SizeMode = PictureBoxSizeMode.Zoom, Image = image, BackColor = Color.Transparent };
    }

    /// <summary>The page area: controls stacked top to bottom.</summary>
    public static FlowLayoutPanel Body(int x, int y, int height) => new()
    {
        Location = new Point(x, y),
        Size = new Size(BodyWidth, height),
        FlowDirection = FlowDirection.TopDown,
        WrapContents = false,
        AutoScroll = true,
        BackColor = Color.Transparent,
    };
}

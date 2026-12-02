using System.Xml.Linq;
using Nexus.Setup;
using Xunit;

namespace Nexus.Tests;

/// <summary>SETUP-W2: which window or console each command line gets, the window texts, and the Settings → Apps entry.</summary>
public sealed class SetupWizardTests
{
    private static string WindowsFolder() =>
        Path.GetFullPath(Path.Combine(AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar), "..", "..", "..", ".."));

    private static string SetupFile(string name) => Path.Combine(WindowsFolder(), "Nexus.Setup", name);

    private static Dictionary<string, string> Resx(string name) =>
        XDocument.Load(SetupFile(name)).Root!.Elements("data")
            .ToDictionary(d => (string)d.Attribute("name")!, d => (string?)d.Element("value") ?? "", StringComparer.Ordinal);

    /// <summary>docs/design/windows.md 8.2, 8.4, 8.5, plus the removal window texts (architect's note to SETUP-W2).</summary>
    public static readonly TheoryData<string> RequiredKeys = new(
    [
        "SetupTitle", "SetupStepOf", "SetupWelcome", "SetupWelcomeUpdate", "SetupLicensesStep", "SetupLicenseAccept", "SetupThirdParty",
        "SetupContentsStep", "SetupFolder", "SetupAdminNote", "SetupInstall", "SetupInstalling", "SetupStageFiles", "SetupStageService",
        "SetupStageDriverCheck", "SetupStageTray", "SetupNetworkStep", "SetupNetworkBody", "SetupNetworkItem", "SetupNetworkHint",
        "SetupNetworkFailed", "SetupDoneStep", "SetupDone", "SetupDoneNext", "SetupLaunch", "SetupBack", "SetupNext", "SetupCancel",
        "SetupFinish", "SetupClose", "SetupOpenLog", "SetupCancelConfirm", "SetupUninstallConfirm", "SetupUninstallPurge", "SetupWindowsOnly",
        "SetupFailedRolledBack", "SetupFailedRolledBackUpdate", "SetupFailedFileBusy", "SetupFailedDataFolder", "SetupFailedRecovery",
        "SetupFailedUnsafePath", "SetupFailedPackage", "SetupFailedGeneric", "SetupPawnIoInstallTitle", "SetupPawnIoInstallBody",
        "SetupPawnIoCheckAgain", "SetupPawnIoFound", "SetupPawnIoCopyLink", "SetupPawnIoLinkCopied", "SetupPawnIoStillMissing",
        "SetupItemApp", "SetupItemFirewall", "SetupItemOpenRgb", "SetupItemPawnIoCheck", "SetupItemStartMenu",
        "SetupUninstallTitle", "SetupRemove", "SetupUninstalling", "SetupUninstallDone", "SetupUninstallAfterRestart",
        "SetupUninstallPawnIoKept", "SetupUninstallFailed", "SetupUninstallBlocked", "SetupWelcomeStep",
        "SetupLogTitle", "SetupLogLocation", "SetupCopyPath", "SetupLogUnavailable", "SetupSelfCheckFailed",
    ]);

    [Theory]
    [InlineData(new string[0], "Wizard")]
    [InlineData(new[] { "--no-tray" }, "Wizard")]
    [InlineData(new[] { "--quiet" }, "Console")]
    [InlineData(new[] { "--quiet", "--no-tray" }, "Console")]
    [InlineData(new[] { "--uninstall" }, "UninstallWindow")]
    [InlineData(new[] { "--purge" }, "UninstallWindow")]
    [InlineData(new[] { "--uninstall", "--quiet" }, "Console")]
    [InlineData(new[] { "--purge", "--quiet" }, "Console")]
    [InlineData(new[] { "--datadir-check" }, "Console")]
    [InlineData(new[] { "--datadir-repair" }, "Console")]
    [InlineData(new[] { "--datadir-repair", "--quiet" }, "Console")]
    [InlineData(new[] { "--datadir-finalize", "C:\\Backup" }, "Console")]
    [InlineData(new[] { "--bogus" }, "InvalidArguments")]
    [InlineData(new[] { "--datadir-check", "--bogus" }, "InvalidArguments")]
    public void Each_command_line_gets_the_right_window_or_console(string[] args, string expected) =>
        Assert.Equal(Enum.Parse<SetupLaunch>(expected), SetupPlan.LaunchFor(SetupOptions.Parse(args)));

    [Fact]
    public void Arguments_not_understood_get_the_usage() =>
        Assert.Equal(SetupLaunch.InvalidArguments, SetupPlan.LaunchFor(null));

    [Theory]
    [InlineData("RolledBack", "SetupFailedRolledBack")]
    [InlineData("RolledBackUpdate", "SetupFailedRolledBackUpdate")]
    [InlineData("FileBusy", "SetupFailedFileBusy")]
    [InlineData("DataFolder", "SetupFailedDataFolder")]
    [InlineData("Recovery", "SetupFailedRecovery")]
    [InlineData("UnsafePath", "SetupFailedUnsafePath")]
    [InlineData("Package", "SetupFailedPackage")]
    [InlineData("Generic", "SetupFailedGeneric")]
    public void Every_installation_failure_has_its_own_text(string failure, string key) =>
        Assert.Equal(key, SetupPlan.FailureTextKey(Enum.Parse<SetupFailure>(failure), uninstall: false));

    [Fact]
    public void Removal_failures_say_whether_anything_was_changed()
    {
        Assert.Equal("SetupUninstallBlocked", SetupPlan.FailureTextKey(SetupFailure.DataFolder, uninstall: true));
        foreach (var failure in Enum.GetValues<SetupFailure>().Where(f => f != SetupFailure.DataFolder))
        {
            Assert.Equal("SetupUninstallFailed", SetupPlan.FailureTextKey(failure, uninstall: true));
        }
    }

    [Fact]
    public void Every_failure_text_exists_in_both_languages()
    {
        var en = Resx("Strings.resx");
        var ru = Resx("Strings.ru.resx");
        foreach (var failure in Enum.GetValues<SetupFailure>())
        {
            foreach (var uninstall in new[] { false, true })
            {
                var key = SetupPlan.FailureTextKey(failure, uninstall);
                Assert.True(en.ContainsKey(key), key + " missing in Strings.resx");
                Assert.True(ru.ContainsKey(key), key + " missing in Strings.ru.resx");
            }
        }
    }

    [Theory]
    [MemberData(nameof(RequiredKeys))]
    public void Required_key_is_translated(string key)
    {
        var en = Resx("Strings.resx");
        var ru = Resx("Strings.ru.resx");
        Assert.False(string.IsNullOrWhiteSpace(en.GetValueOrDefault(key)), key + " missing or empty in Strings.resx");
        Assert.False(string.IsNullOrWhiteSpace(ru.GetValueOrDefault(key)), key + " missing or empty in Strings.ru.resx");
        Assert.NotEqual(en[key], ru[key]);
    }

    [Fact]
    public void Both_languages_have_the_same_keys_and_placeholders()
    {
        var en = Resx("Strings.resx");
        var ru = Resx("Strings.ru.resx");
        Assert.Equal(en.Keys.Order(StringComparer.Ordinal), ru.Keys.Order(StringComparer.Ordinal));
        var placeholder = new System.Text.RegularExpressions.Regex(@"\{[0-9A-Z_]+\}");
        foreach (var (key, text) in en)
        {
            Assert.Equal(placeholder.Matches(text).Select(m => m.Value).Order(StringComparer.Ordinal),
                placeholder.Matches(ru[key]).Select(m => m.Value).Order(StringComparer.Ordinal));
        }
    }

    [Fact]
    public void Window_texts_contain_no_commands_or_internal_names()
    {
        // S9: the windows never tell the person to type commands; those stay in docs/SETUP.md.
        string[] forbidden = ["PowerShell", "--", "datadir", "cmd", "sc.exe", "netsh", "%TEMP%", "Nexus.Agent", "NexusPC-Setup"];
        foreach (var file in new[] { "Strings.resx", "Strings.ru.resx" })
        {
            foreach (var (key, text) in Resx(file))
            {
                foreach (var word in forbidden)
                {
                    Assert.False(text.Contains(word, StringComparison.OrdinalIgnoreCase), $"{file}/{key} contains \"{word}\"");
                }
            }
        }
    }

    [Fact]
    public void Admin_note_does_not_announce_a_permission_request_already_granted()
    {
        // UAC is asked when the exe starts (requireAdministrator), before the wizard shows anything.
        Assert.DoesNotContain("administrator", Resx("Strings.resx")["SetupAdminNote"], StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("администратор", Resx("Strings.ru.resx")["SetupAdminNote"], StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void License_is_a_marked_preview_in_both_languages_with_the_third_party_list()
    {
        var text = File.ReadAllText(SetupFile("License.txt"));
        Assert.Contains("Окончательные условия лицензии будут опубликованы до выпуска.", text, StringComparison.Ordinal);
        Assert.Contains("«как есть», без гарантий", text, StringComparison.Ordinal);
        Assert.Contains("final license terms will be published before release", text, StringComparison.Ordinal);
        foreach (var component in new[] { "OpenRGB 1.1", "PawnIOLib.dll", "aef64eb", "PawnIO.Modules 0.2.11", "LGPL-2.1-or-later", "include/pawnio.inc: 0BSD",
                     "LibreHardwareMonitorLib 0.9.6", "HidSharp", "GPL-2.0", "MPL-2.0",
                     "The PawnIO driver is not included; install it from https://pawnio.eu",
                     "Драйвер PawnIO не входит в состав; установите его с https://pawnio.eu" })
        {
            Assert.Contains(component, text, StringComparison.Ordinal);
        }
        Assert.DoesNotContain("PawnIO setup", text, StringComparison.Ordinal);
        Assert.DoesNotContain("PawnIO_setup", text, StringComparison.Ordinal);
        Assert.Contains("{THIRD_PARTY_SOURCES_URL}", text, StringComparison.Ordinal);
    }

    /// <summary>W-NOTICES: header of OpenRGB\THIRD-PARTY-NOTICES.txt (CI appends LGPL-2.1, LGPL-3.0, GPL-3.0) and the
    /// license texts it relies on; removal deletes the whole install root, so the file goes with the OpenRGB folder.</summary>
    [Fact]
    public void Third_party_notices_list_openrgb_archive_components_and_sources()
    {
        var text = File.ReadAllText(Path.Combine(WindowsFolder(), "ThirdParty", "OpenRGB", "THIRD-PARTY-NOTICES.header.txt"));
        foreach (var item in new[] { "OpenRGB.exe 1.1", "GPL-2.0", "Qt 6.8.3", "Qt6Core5Compat", "qmodernwindowsstyle", "LGPL-3.0", "GPL-3.0",
                     "libusb-1.0.dll 1.0.27", "LGPL-2.1", "hidapi-hotplug.dll", "PawnIOLib.dll", "SmbusIntelSkylakeIMC", "SmbusPIIX4",
                     "dxcompiler.dll", "NCSA/MIT", "dxil.dll",
                     "PawnIOLib.dll (namazso/PawnIOLib, commit aef64eb) - LGPL-2.1-or-later", "PawnIO.Modules 0.2.11", "include/pawnio.inc: 0BSD",
                     "PawnIO driver is not included; install it from https://pawnio.eu",
                     "https://narek814.github.io/nexus-pc/downloads/third-party-sources/" })
        {
            Assert.Contains(item, text, StringComparison.Ordinal);
        }
        Assert.DoesNotContain("PawnIO_setup", text, StringComparison.Ordinal);
        Assert.DoesNotContain("installed by its own installer", text, StringComparison.Ordinal);
        var licenses = Path.Combine(WindowsFolder(), "..", "tools", "pages", "third-party-sources", "licenses");
        foreach (var name in new[] { "LGPL-2.1.txt", "LGPL-3.0.txt", "GPL-3.0.txt" })
        {
            Assert.True(new FileInfo(Path.Combine(licenses, name)).Length > 1000, name);
        }
        Assert.Contains("OpenRGB", SetupPlan.Parts);
    }

    [Fact]
    public void Setup_project_is_a_windows_app_without_new_packages_and_keeps_its_protections()
    {
        var project = XDocument.Load(SetupFile("Nexus.Setup.csproj"));
        string? Property(string name) => project.Descendants(name).FirstOrDefault()?.Value;
        Assert.Equal("WinExe", Property("OutputType"));
        Assert.Equal("net10.0-windows", Property("TargetFramework"));
        Assert.Equal("true", Property("UseWindowsForms"));
        Assert.Equal("NexusPC-Setup", Property("AssemblyName"));
        Assert.Equal("app.manifest", Property("ApplicationManifest"));
        Assert.Equal("false", Property("StartupHookSupport"));
        Assert.Empty(project.Descendants("PackageReference"));
        Assert.Contains("requireAdministrator", File.ReadAllText(SetupFile("app.manifest")), StringComparison.Ordinal);
        Assert.Contains(project.Descendants("EmbeddedResource"), e => (string?)e.Attribute("LogicalName") == "payload.zip");
        Assert.Contains(project.Descendants("EmbeddedResource"), e => (string?)e.Attribute("LogicalName") == "License.txt");
    }

    [Fact]
    public void Log_is_shown_in_a_built_in_viewer_without_starting_any_process()
    {
        // SETUP-SEC2 N-2: the elevated installer starts no outside program for the log (no ShellExecute, no Explorer, no
        // Notepad); the log is shown in its own read-only window, read from the very file it writes.
        var sources = Directory.GetFiles(Path.Combine(WindowsFolder(), "Nexus.Setup"), "*.cs").Select(File.ReadAllText).ToList();
        Assert.DoesNotContain(sources, s => s.Contains("UseShellExecute", StringComparison.Ordinal));
        Assert.DoesNotContain(sources, s => s.Contains("notepad.exe", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(sources, s => s.Contains("explorer.exe", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(sources, s => s.Contains("Process.Start", StringComparison.Ordinal));
        Assert.DoesNotContain(sources, s => s.Contains("ProcessStartInfo", StringComparison.Ordinal));
        var controls = File.ReadAllText(Path.Combine(WindowsFolder(), "Nexus.Setup", "WizardControls.cs"));
        Assert.Contains("new LogViewerForm(path, text)", controls, StringComparison.Ordinal);
        Assert.Contains("SetupLogFile.ReadBack(path, written)", controls, StringComparison.Ordinal);
        var viewer = File.ReadAllText(Path.Combine(WindowsFolder(), "Nexus.Setup", "LogViewerForm.cs"));
        Assert.Contains("ReadOnly = true", viewer, StringComparison.Ordinal);
        Assert.Contains("Consolas", viewer, StringComparison.Ordinal);
        Assert.Contains("Theme.Apply(this)", viewer, StringComparison.Ordinal);
        Assert.Contains("Clipboard.SetText(path)", viewer, StringComparison.Ordinal);
        var engine = File.ReadAllText(Path.Combine(WindowsFolder(), "Nexus.Setup.Engine", "SetupLogFile.cs"));
        Assert.Contains("OpenForReadNoFollow(path)", engine, StringComparison.Ordinal);
    }

    [Fact]
    public void Setup_log_is_not_written_to_the_user_temp_folder()
    {
        // SETUP-SEC1 S-1: the log is opened only through SetupLogFile (protected ProgramData folder), never by a path in %TEMP%.
        var program = File.ReadAllText(Path.Combine(WindowsFolder(), "Nexus.Setup", "Program.cs"));
        Assert.DoesNotContain("GetTempPath", program, StringComparison.Ordinal);
        Assert.Contains("SetupLogFile.Open(", program, StringComparison.Ordinal);
        Assert.Contains("SelfImage.OpenCurrent()", program, StringComparison.Ordinal);
        var installer = File.ReadAllText(Path.Combine(WindowsFolder(), "Nexus.Setup.Engine", "Installer.cs"));
        Assert.DoesNotContain("File.Copy(self", installer, StringComparison.Ordinal);
    }

    [Fact]
    public void Uninstall_entry_points_at_the_quoted_installer_copy_in_program_files()
    {
        var root = SetupPlan.InstallRoot(@"C:\Program Files");
        var copy = SetupPlan.InstalledSetupExe(root);
        Assert.Equal(Path.Combine(@"C:\Program Files", "NexusPC", "NexusPC-Setup.exe"), copy);
        var values = SetupPlan.UninstallEntry(root, "0.2.7").ToDictionary(v => v.Name, v => v.Value, StringComparer.Ordinal);
        Assert.Equal("Nexus PC", values["DisplayName"]);
        Assert.Equal("0.2.7", values["DisplayVersion"]);
        Assert.Equal("Nexus PC", values["Publisher"]);
        Assert.Equal("\"" + copy + "\",0", values["DisplayIcon"]);
        Assert.Equal("\"" + copy + "\" --uninstall", values["UninstallString"]);
        Assert.Equal("\"" + copy + "\" --uninstall --quiet", values["QuietUninstallString"]);
        Assert.Equal(1, values["NoModify"]);
        Assert.Equal(1, values["NoRepair"]);
        Assert.Equal(root, values["InstallLocation"]);
        Assert.All(values.Values, v => Assert.True(v is string or int));
        Assert.Equal(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NexusPC", SetupPlan.UninstallKey);
        // The uninstall command it stores is understood by the installer itself, and opens the removal window.
        Assert.Equal(SetupLaunch.UninstallWindow, SetupPlan.LaunchFor(SetupOptions.Parse(["--uninstall"])));
        Assert.Equal(SetupLaunch.Console, SetupPlan.LaunchFor(SetupOptions.Parse(["--uninstall", "--quiet"])));
    }

    [Theory]
    [InlineData(@"C:\Program Files\NexusPC\NexusPC-Setup.exe", true)]
    [InlineData(@"c:\program files\nexuspc\NexusPC-Setup.exe", true)]
    [InlineData(@"C:\Program Files\NexusPC2\NexusPC-Setup.exe", false)]
    [InlineData(@"C:\Users\me\Downloads\NexusPC-Setup.exe", false)]
    [InlineData(@"C:\Program Files\NexusPC", false)]
    public void Installer_copy_is_recognised_inside_the_install_folder(string path, bool inside) =>
        Assert.Equal(inside, SetupPlan.IsInside(path, @"C:\Program Files\NexusPC"));

    [Fact]
    public void Wizard_skips_the_engine_tray_step_only_when_asked()
    {
        var options = SetupOptions.Parse([])!;
        Assert.False(options.DeferTray);
        Assert.True((options with { DeferTray = true }).DeferTray);
        Assert.False(SetupOptions.Parse(["--quiet"])!.DeferTray); // the console and CI keep the tray step as before
    }
}

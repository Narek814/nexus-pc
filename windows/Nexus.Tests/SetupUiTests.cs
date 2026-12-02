using System.IO.Compression;
using Nexus.Setup;
using NetworkInfo = Nexus.Setup.SetupPlan.Network;

namespace Nexus.Tests;

/// <summary>Records every call the installer engine makes to its interface.</summary>
internal sealed class FakeSetupUi : ISetupUi
{
    public List<(SetupFailure Failure, string Detail)> Failures { get; } = [];
    public List<string> Infos { get; } = [];
    public List<IReadOnlyList<NetworkInfo>> Asked { get; } = [];
    public Func<IReadOnlyList<NetworkInfo>, IReadOnlyList<NetworkInfo>> Answer { get; set; } = networks => networks;
    public bool CanCancel { get; set; } = true;

    public void Title(string text, bool banner) => Infos.Add(text);
    public void Welcome(string? oldVersion, string newVersion) => Infos.Add(InstallSteps.WelcomeText(oldVersion, newVersion));
    public void Stage(SetupStage stage) { }
    public void StepStarted(string title, bool sameLine) { }
    public void StepDone() { }
    public void StepNote(string text, bool important) { }
    public void StepAborted() { }
    public void Info(string text) => Infos.Add(text);
    public void Success(string text) => Infos.Add(text);
    public void Warn(SetupWarning warning) { }
    public void Fail(SetupFailure failure, string logDetail) => Failures.Add((failure, logDetail));
    public void PawnIoChecked(bool installed) { }
    public string? ReadLine() => null;

    public IReadOnlyList<NetworkInfo> ChooseNetworksToMakePrivate(IReadOnlyList<NetworkInfo> networks)
    {
        Asked.Add(networks);
        return Answer(networks);
    }
}

public sealed class SetupUiTests
{
    private static readonly NetworkInfo Cafe = new(7, "Public", "Cafe", "Wi-Fi");
    private static readonly NetworkInfo Home = new(12, "Public", "Home", "Ethernet");

    private static ZipArchive Zip(params string[] names)
    {
        var stream = new MemoryStream();
        using (var write = new ZipArchive(stream, ZipArchiveMode.Create, leaveOpen: true))
        {
            foreach (var name in names)
            {
                write.CreateEntry(name);
            }
        }
        stream.Position = 0;
        return new ZipArchive(stream, ZipArchiveMode.Read);
    }

    [Fact]
    public void Broken_payload_fails_as_package_with_exit_code_3()
    {
        var ui = new FakeSetupUi();
        using var log = new StringWriter();
        using var zip = Zip("Agent/Nexus.Agent.exe"); // no tray

        Assert.Equal(3, InstallSteps.CheckPayload(zip, ui, log));
        var (failure, detail) = Assert.Single(ui.Failures);
        Assert.Equal(SetupFailure.Package, failure);
        Assert.Contains("Nexus.Tray.exe", detail, StringComparison.Ordinal);
        Assert.Contains(detail, log.ToString(), StringComparison.Ordinal); // the text also goes to the setup log
    }

    [Fact]
    public void Missing_payload_fails_as_package_with_exit_code_3()
    {
        var ui = new FakeSetupUi();
        Assert.Equal(3, InstallSteps.CheckPayload(null, ui, TextWriter.Null));
        Assert.Equal(SetupFailure.Package, Assert.Single(ui.Failures).Failure);
        Assert.Equal(InstallSteps.NoPayloadText, ui.Failures[0].Detail);
    }

    [Fact]
    public void Complete_payload_passes_without_calling_the_interface()
    {
        var ui = new FakeSetupUi();
        using var zip = Zip("Agent/Nexus.Agent.exe", "Tray/Nexus.Tray.exe", "version.txt");
        Assert.Null(InstallSteps.CheckPayload(zip, ui, TextWriter.Null));
        Assert.Empty(ui.Failures);
    }

    [Fact]
    public void Quiet_changes_no_network_even_if_the_interface_chooses_all()
    {
        var ui = new FakeSetupUi(); // answers "all of them"
        var changed = new List<NetworkInfo>();

        var result = InstallSteps.MakeChosenPrivate(ui, [Cafe, Home], quiet: true, changed.Add);

        Assert.Empty(result);
        Assert.Empty(changed);
        Assert.Single(ui.Asked); // still shown (the console lists them in quiet mode as before)
    }

    [Fact]
    public void Quiet_console_lists_networks_without_asking_and_chooses_none()
    {
        using var output = new StringWriter();
        var ui = new ConsoleUi(quiet: true, new StringReader("д\nд\n"), output);
        var changed = new List<NetworkInfo>();

        var result = InstallSteps.MakeChosenPrivate(ui, [Cafe, Home], quiet: true, changed.Add);

        Assert.Empty(result);
        Assert.Empty(changed);
        Assert.Contains("  • Cafe (Wi-Fi)", output.ToString(), StringComparison.Ordinal);
        Assert.DoesNotContain("[д/Н]", output.ToString(), StringComparison.Ordinal);
    }

    [Fact]
    public void Interactive_console_changes_only_the_networks_answered_yes()
    {
        using var output = new StringWriter();
        var ui = new ConsoleUi(quiet: false, new StringReader("нет\nДа\n"), output);
        var changed = new List<NetworkInfo>();

        InstallSteps.MakeChosenPrivate(ui, [Cafe, Home], quiet: false, changed.Add);

        Assert.Equal([Home], changed);
        Assert.Contains("    Это ваша домашняя сеть? Сделать её частной? [д/Н]: ", output.ToString(), StringComparison.Ordinal);
    }

    [Fact]
    public void Networks_the_interface_invents_are_never_changed()
    {
        var ui = new FakeSetupUi { Answer = _ => [new NetworkInfo(99, "Public", "Other", "x")] };
        var changed = new List<NetworkInfo>();
        InstallSteps.MakeChosenPrivate(ui, [Cafe], quiet: false, changed.Add);
        Assert.Empty(changed);
    }

    [Fact]
    public void Rollback_failure_kind_depends_on_update_and_cause()
    {
        Assert.Equal(SetupFailure.RolledBack, InstallSteps.RollbackFailure(update: false, new InvalidOperationException("x")));
        Assert.Equal(SetupFailure.RolledBackUpdate, InstallSteps.RollbackFailure(update: true, new InvalidOperationException("x")));
        Assert.Equal(SetupFailure.RolledBackUpdate, InstallSteps.RollbackFailure(update: true, null));

        var sharing = new IOException("busy", unchecked((int)0x80070020));
        var locked = new IOException("locked", unchecked((int)0x80070021));
        Assert.Equal(SetupFailure.FileBusy, InstallSteps.RollbackFailure(update: false, sharing));
        Assert.Equal(SetupFailure.FileBusy, InstallSteps.RollbackFailure(update: true, locked));
        Assert.Equal(SetupFailure.RolledBack, InstallSteps.RollbackFailure(update: false, new IOException("disk full", unchecked((int)0x80070070))));
    }

    [Fact]
    public void Fail_logs_and_reports_the_same_text_and_returns_the_code()
    {
        var ui = new FakeSetupUi();
        using var log = new StringWriter();
        Assert.Equal(SetupPlan.ExitUnsafeInstallPath, InstallSteps.Fail(ui, log, SetupFailure.UnsafePath, "text", SetupPlan.ExitUnsafeInstallPath));
        Assert.Equal((SetupFailure.UnsafePath, "text"), Assert.Single(ui.Failures));
        Assert.Equal("text" + Environment.NewLine, log.ToString());
    }
}

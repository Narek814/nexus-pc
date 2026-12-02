using NetworkInfo = Nexus.Setup.SetupPlan.Network;

namespace Nexus.Setup;

/// <summary>Coarse progress of an installation, for an interface that shows stages rather than text lines.</summary>
internal enum SetupStage
{
    Files,
    Service,
    /// <summary>Checking (registry only) whether the separately installed PawnIO driver is there.</summary>
    DriverCheck,
    Tray,
}

/// <summary>Warnings that do not stop the installation.</summary>
internal enum SetupWarning
{
    /// <summary>A separately installed OpenRGB is running and holds the lighting devices.</summary>
    StandaloneOpenRgb,
}

/// <summary>Why the installer stopped. Exit codes stay as in docs/SETUP.md; this only picks the message kind.</summary>
internal enum SetupFailure
{
    /// <summary>First installation rolled back: nothing of Nexus PC is left.</summary>
    RolledBack,
    /// <summary>Update rolled back: the previous version works as before.</summary>
    RolledBackUpdate,
    /// <summary>Rolled back because a file was held open by another program.</summary>
    FileBusy,
    /// <summary>The data folder is not trusted or a repair is unfinished.</summary>
    DataFolder,
    /// <summary>An interrupted earlier run could not be finished or undone.</summary>
    Recovery,
    /// <summary>The install folder failed the path checks.</summary>
    UnsafePath,
    /// <summary>The installer file itself is incomplete or damaged.</summary>
    Package,
    Generic,
}

/// <summary>
/// Everything the installer shows or asks. The engine never touches the console or windows itself; every text it passes
/// is also written to the setup log by the engine (the interface does not need to log).
/// </summary>
internal interface ISetupUi
{
    /// <summary>Heading of the run; <paramref name="banner"/> asks for the large logo (installation, not quiet).</summary>
    void Title(string text, bool banner);

    /// <summary>Versions are known: <paramref name="oldVersion"/> is null for a first installation.</summary>
    void Welcome(string? oldVersion, string newVersion);

    void Stage(SetupStage stage);

    /// <summary>A step starts; <paramref name="sameLine"/>: its result (<see cref="StepDone"/>) follows on the same line.</summary>
    void StepStarted(string title, bool sameLine);

    void StepDone();

    /// <summary>Short remark on the running same-line step, before its result ("уже установлен — "); important = shown as a warning.</summary>
    void StepNote(string text, bool important);

    /// <summary>A same-line step ended with an error (the line is closed before the failure text).</summary>
    void StepAborted();

    void Info(string text);

    /// <summary>The run finished successfully.</summary>
    void Success(string text);

    void Warn(SetupWarning warning);

    /// <param name="logDetail">The full text (the same text goes to the setup log).</param>
    void Fail(SetupFailure failure, string logDetail);

    /// <summary>Networks Windows treats as public; returns those the user wants made private. Without questions (quiet): empty.</summary>
    IReadOnlyList<NetworkInfo> ChooseNetworksToMakePrivate(IReadOnlyList<NetworkInfo> networks);

    /// <summary>Answer line for the data-folder commands (after a question shown with <see cref="Info"/>); null = no answer.</summary>
    string? ReadLine();

    /// <summary>Result of the PawnIO check after a successful installation (missing = not an error, exit code unchanged).</summary>
    void PawnIoChecked(bool installed);

    /// <summary>False while files are being replaced: cancelling then is not offered.</summary>
    bool CanCancel { set; }
}

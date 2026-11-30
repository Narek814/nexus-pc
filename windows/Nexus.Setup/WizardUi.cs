using System.Runtime.Versioning;
using NetworkInfo = Nexus.Setup.SetupPlan.Network;

namespace Nexus.Setup;

/// <summary>
/// The engine's interface for the windows. The engine runs on its own thread; everything shown goes to the window
/// through BeginInvoke, the network question waits for the person's answer. The engine writes every text to the log
/// itself, so the step lines are not shown (the window shows stages and its own texts instead, S9).
/// </summary>
[SupportedOSPlatform("windows")]
internal sealed class WizardUi(Control window) : ISetupUi
{
    private SetupStage? _stage;

    /// <summary>The stage the window shows (UI thread).</summary>
    public event Action<SetupStage>? StageChanged;

    /// <summary>Shows the public networks and calls back with the chosen ones (UI thread).</summary>
    public Action<IReadOnlyList<NetworkInfo>, Action<IReadOnlyList<NetworkInfo>>>? AskNetworks { get; set; }

    /// <summary>Kind of the last failure the engine reported (null: none).</summary>
    public SetupFailure? Failure { get; private set; }

    /// <summary>The PawnIO driver was not installed (not fatal: the done page says what is unavailable).</summary>
    public bool PawnIoSkipped { get; private set; }

    /// <summary>The network question was answered (a later error is then about the network, not the installation).</summary>
    public bool NetworksAsked { get; private set; }

    /// <summary>
    /// The windows already hide "Cancel" and refuse closing from the moment the installation starts, which is earlier
    /// than the engine's own point (files being replaced); nothing more to do here.
    /// </summary>
    public bool CanCancel
    {
        set { }
    }

    public void Title(string text, bool banner)
    {
    }

    public void Welcome(string? oldVersion, string newVersion)
    {
    }

    public void Stage(SetupStage stage)
    {
        _stage = stage;
        Post(() => StageChanged?.Invoke(stage));
    }

    public void StepStarted(string title, bool sameLine)
    {
    }

    public void StepDone()
    {
    }

    public void StepNote(string text, bool important)
    {
        // During the PawnIO stage an important note means the driver was not installed or not verified; the revocation
        // warning alone does not stop its installation.
        if (important && _stage == SetupStage.PawnIo && text != SetupPlan.PawnIoRevocationUnknownText)
        {
            PawnIoSkipped = true;
        }
    }

    public void StepAborted()
    {
    }

    public void Info(string text)
    {
    }

    public void Success(string text)
    {
    }

    public void Warn(SetupWarning warning)
    {
    }

    public void Fail(SetupFailure failure, string logDetail) => Failure = failure;

    public IReadOnlyList<NetworkInfo> ChooseNetworksToMakePrivate(IReadOnlyList<NetworkInfo> networks)
    {
        if (AskNetworks is not { } ask || networks.Count == 0)
        {
            return [];
        }
        var answer = new TaskCompletionSource<IReadOnlyList<NetworkInfo>>(TaskCreationOptions.RunContinuationsAsynchronously);
        Post(() => ask(networks, chosen => answer.TrySetResult(chosen)));
        var chosen = answer.Task.GetAwaiter().GetResult();
        NetworksAsked = true;
        return chosen;
    }

    public string? ReadLine() => null;

    private void Post(Action action)
    {
        if (window.IsDisposed)
        {
            return;
        }
        window.BeginInvoke(action);
    }
}

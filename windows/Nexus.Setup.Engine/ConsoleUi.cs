using NetworkInfo = Nexus.Setup.SetupPlan.Network;

namespace Nexus.Setup;

/// <summary>The console window of NexusPC-Setup.exe: the same texts and colours as before the engine was split out.</summary>
internal sealed class ConsoleUi(bool quiet, TextReader input, TextWriter output) : ISetupUi
{
    public ConsoleUi(bool quiet) : this(quiet, Console.In, Console.Out)
    {
    }

    /// <summary>The console offers no cancel button; Ctrl+C stays as before.</summary>
    public bool CanCancel { get; set; } = true;

    public void Title(string text, bool banner)
    {
        if (banner)
        {
            output.WriteLine();
            Write("  ███╗   ██╗███████╗██╗  ██╗██╗   ██╗███████╗\n", ConsoleColor.Magenta);
            Write("  ████╗  ██║██╔════╝╚██╗██╔╝██║   ██║██╔════╝\n", ConsoleColor.Magenta);
            Write("  ██╔██╗ ██║█████╗   ╚███╔╝ ██║   ██║███████╗\n", ConsoleColor.DarkMagenta);
            Write("  ██║╚██╗██║██╔══╝   ██╔██╗ ██║   ██║╚════██║\n", ConsoleColor.Cyan);
            Write("  ██║ ╚████║███████╗██╔╝ ██╗╚██████╔╝███████║\n", ConsoleColor.Cyan);
            Write("  ╚═╝  ╚═══╝╚══════╝╚═╝  ╚═╝ ╚═════╝ ╚══════╝  PC\n", ConsoleColor.DarkCyan);
            output.WriteLine();
        }
        output.WriteLine(text);
    }

    public void Welcome(string? oldVersion, string newVersion) => output.WriteLine(InstallSteps.WelcomeText(oldVersion, newVersion));

    public void Stage(SetupStage stage)
    {
        // The console shows each step's own line instead.
    }

    public void StepStarted(string title, bool sameLine)
    {
        Write("  ▸ ", ConsoleColor.Magenta);
        if (sameLine)
        {
            output.Write($"{title}… ");
        }
        else
        {
            output.WriteLine($"{title}…");
        }
    }

    public void StepDone()
    {
        Write("готово", ConsoleColor.Green);
        output.WriteLine();
    }

    public void StepNote(string text, bool important) => Write(text, important ? ConsoleColor.Yellow : ConsoleColor.DarkGray);

    public void StepAborted() => output.WriteLine();

    public void Info(string text) => output.WriteLine(text);

    public void Success(string text)
    {
        Write("  ✔ ", ConsoleColor.Green);
        output.WriteLine(text);
    }

    public void Warn(SetupWarning warning)
    {
        if (warning == SetupWarning.StandaloneOpenRgb)
        {
            foreach (var line in InstallSteps.StandaloneOpenRgbLines)
            {
                output.WriteLine(line);
            }
        }
    }

    public void Fail(SetupFailure failure, string logDetail) => output.WriteLine(logDetail);

    public void PawnIoChecked(bool installed)
    {
        // The engine already printed the "install PawnIO from pawnio.eu" text through Info when it is missing.
    }

    public IReadOnlyList<NetworkInfo> ChooseNetworksToMakePrivate(IReadOnlyList<NetworkInfo> networks)
    {
        var chosen = new List<NetworkInfo>();
        foreach (var network in networks)
        {
            output.WriteLine(InstallSteps.NetworkLine(network));
            if (quiet)
            {
                continue;
            }
            output.Write(InstallSteps.MakePrivateQuestion);
            if (InstallSteps.IsYes(input.ReadLine()))
            {
                chosen.Add(network);
            }
        }
        return chosen;
    }

    public string? ReadLine() => input.ReadLine();

    private void Write(string text, ConsoleColor color)
    {
        if (!ReferenceEquals(output, Console.Out))
        {
            output.Write(text);
            return;
        }
        var previous = Console.ForegroundColor;
        Console.ForegroundColor = color;
        Console.Write(text);
        Console.ForegroundColor = previous;
    }
}

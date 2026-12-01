using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Text;

namespace Nexus.Setup;

[SupportedOSPlatform("windows")]
internal static partial class Program
{
    private const string Usage = """
        NexusPC-Setup.exe                установить или обновить Nexus PC
        NexusPC-Setup.exe --uninstall    удалить (сопряжения и настройки сохраняются)
        NexusPC-Setup.exe --purge        удалить вместе с данными и сертификатом (резервные копии папки данных остаются)
        Дополнительно: --quiet (без вопросов), --no-tray (не запускать трей)

        Папка данных (командная строка от имени администратора):
        NexusPC-Setup.exe --datadir-check                         проверить, ничего не меняет
        NexusPC-Setup.exe --datadir-repair                        резервная копия, затем исправление прав
        NexusPC-Setup.exe --datadir-repair --continue "<копия>"   продолжить прерванное исправление
        NexusPC-Setup.exe --datadir-restore-acl "<копия>"         вернуть права, сохранённые в копии (восстановление остаётся незавершённым)
        NexusPC-Setup.exe --datadir-finalize "<копия>"            завершить восстановление после всех проверок
        Дополнительно: --data-dir "<...\NexusPC>"
        Коды выхода: docs/SETUP.md, «Коды выхода установщика».
        """;

    private const uint LoadLibrarySearchSystem32 = 0x800;
    private const int AttachParentProcess = -1;

    private static string ProgramData => Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);

    /// <summary>S-1: %ProgramData%\NexusPC-Setup\NexusPC-Setup.log (or the fallback folder SetupLogFile had to use).</summary>
    internal static string LogPath { get; private set; } = SetupLogPolicy.LogPath(ProgramData);

    [STAThread]
    public static int Main(string[] args)
    {
        // T6: every DLL this process loads by name comes from System32 only (not the Downloads folder next to the exe).
        _ = SetDefaultDllDirectories(LoadLibrarySearchSystem32);
        // S-2: hold the own exe (no delete/write sharing) for the whole run; the uninstaller copy is read from this handle.
        // N-1: refused (fail closed) when the held file is not the very file Windows started.
        SelfImage self;
        try
        {
            self = SelfImage.OpenCurrent();
        }
        catch (Exception ex) when (ex is InvalidOperationException or IOException or UnauthorizedAccessException)
        {
            var text = SetupText.Get("SetupSelfCheckFailed");
            if (AttachToParentConsole())
            {
                Console.WriteLine();
                Console.WriteLine(text + " (" + ex.Message + ")");
            }
            else if (!args.Contains("--quiet", StringComparer.OrdinalIgnoreCase))
            {
                MessageBox.Show(text, "NexusPC-Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            return 5;
        }
        using var held = self;
        SelfImage.Current = self;
        var options = SetupOptions.Parse(args);
        var launch = SetupPlan.LaunchFor(options);
        if (launch == SetupLaunch.InvalidArguments || options is null)
        {
            if (AttachToParentConsole())
            {
                Console.WriteLine();
                Console.WriteLine(Usage);
            }
            else
            {
                MessageBox.Show(Usage, "NexusPC-Setup", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            return 1;
        }

        // S-1: protected folder, no reparse point followed (SetupLogFile); not the user's %TEMP%.
        var logStream = SetupLogFile.Open(ProgramData, out var logPath);
        using var log = new StreamWriter(logStream, Encoding.UTF8) { AutoFlush = true };
        LogPath = logPath;
        LogStream = logStream;
        var code = Run(launch, options, log);
        if (code == 0)
        {
            // N-3: fallback log folders of earlier runs, only Administrators' own and checked; this run's folder stays.
            SetupLogFile.RemoveOldFallbacks(ProgramData, Path.GetDirectoryName(logPath)!, log);
        }
        return code;
    }

    /// <summary>N-2: the open log, so the built-in viewer reads exactly this file (SetupLogFile.ReadBack).</summary>
    internal static FileStream? LogStream { get; private set; }

    private static int Run(SetupLaunch launch, SetupOptions options, StreamWriter log)
    {
        if (launch == SetupLaunch.Console)
        {
            return RunInConsole(options, log);
        }

        // The engine thread and the window thread both write to the log.
        var shared = TextWriter.Synchronized(log);
        Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
        // A window error is written to the log; the installer thread and its transaction go on (and roll back by themselves).
        Application.ThreadException += (_, e) => LogSafely(shared, "Window error: " + e.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, e) => LogSafely(shared, "Unhandled: " + e.ExceptionObject);
        ApplicationConfiguration.Initialize();
        if (launch == SetupLaunch.UninstallWindow)
        {
            using var removal = new UninstallForm(options, shared);
            Application.Run(removal);
            return removal.ExitCode;
        }
        using var wizard = new WizardForm(options, shared);
        Application.Run(wizard);
        return wizard.ExitCode;
    }

    /// <summary>
    /// --quiet and --datadir-*: no window. Texts go to the console the exe was started from (CI, an administrator command
    /// prompt); started without one, only to the log. The exit code is the return value.
    /// </summary>
    private static int RunInConsole(SetupOptions options, StreamWriter log)
    {
        var attached = AttachToParentConsole();
        TextWriter output = attached ? Console.Out : TextWriter.Null;
        TextReader input = attached ? Console.In : TextReader.Null;
        if (attached)
        {
            output.WriteLine();
        }
        int code;
        try
        {
            code = new Installer(options, log, new ConsoleUi(options.Quiet, input, output), typeof(Program).Assembly).Run();
        }
        catch (Exception ex) when (ex is InvalidOperationException or IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception)
        {
            output.WriteLine();
            output.WriteLine("Ошибка: " + ex.Message);
            output.WriteLine("Подробности: " + LogPath + " — пришлите этот файл, если не получается.");
            log.WriteLine(ex.ToString());
            code = 5;
        }
        return code;
    }

    private static bool AttachToParentConsole()
    {
        if (!AttachConsole(AttachParentProcess))
        {
            return false;
        }
        try
        {
            Console.OutputEncoding = Encoding.UTF8;
            Console.InputEncoding = Encoding.UTF8;
        }
        catch (IOException)
        {
            // Redirected or an old console: the default encoding stays.
        }
        return true;
    }

    internal static void LogSafely(TextWriter log, string text)
    {
        try
        {
            log.WriteLine(text);
        }
        catch (Exception ex) when (ex is IOException or ObjectDisposedException)
        {
            // nowhere else to write it
        }
    }

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetDefaultDllDirectories(uint directoryFlags);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool AttachConsole(int processId);
}

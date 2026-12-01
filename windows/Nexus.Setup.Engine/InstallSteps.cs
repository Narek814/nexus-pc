using System.IO.Compression;
using NetworkInfo = Nexus.Setup.SetupPlan.Network;

namespace Nexus.Setup;

/// <summary>Installer decisions that need no Windows calls (tested on Linux); <see cref="Installer"/> uses them.</summary>
internal static class InstallSteps
{
    internal const string NoPayloadText =
        "В этом файле нет программ для установки (собран без payload.zip). Скачайте NexusPC-Setup.exe со страницы сборки на GitHub.";

    internal static string WelcomeText(string? oldVersion, string newVersion) => oldVersion is null
        ? $"Устанавливаю версию {newVersion}."
        : $"Обновляю {oldVersion} → {newVersion}. Сопряжённые устройства, автоматизации и настройки сохраняются.";

    internal static readonly IReadOnlyList<string> StandaloneOpenRgbLines =
    [
        "",
        "Запущен отдельно установленный OpenRGB. Теперь OpenRGB входит в Nexus PC и запускается сам,",
        "поэтому закройте свой OpenRGB, уберите его из автозапуска или удалите (Параметры → Приложения).",
        "Пока он работает, Nexus PC пользуется им.",
        "",
    ];

    internal static string NetworkLine(NetworkInfo network) => $"  • {network.Name} ({network.Alias})";

    internal const string MakePrivateQuestion = "    Это ваша домашняя сеть? Сделать её частной? [д/Н]: ";

    internal static bool IsYes(string? answer) => answer?.Trim().ToLowerInvariant() is "д" or "да" or "y" or "yes";

    /// <summary>Payload present and complete; otherwise <see cref="SetupFailure.Package"/> and exit code 3.</summary>
    internal static int? CheckPayload(ZipArchive? payload, ISetupUi ui, TextWriter log)
    {
        var problem = payload is null ? NoPayloadText : SetupPlan.CheckPayload(payload);
        if (problem is null)
        {
            return null;
        }
        return Fail(ui, log, SetupFailure.Package, problem, 3);
    }

    internal static int Fail(ISetupUi ui, TextWriter log, SetupFailure failure, string text, int code)
    {
        log.WriteLine(text);
        ui.Fail(failure, text);
        return code;
    }

    /// <summary>Message kind for a rolled-back transaction.</summary>
    internal static SetupFailure RollbackFailure(bool update, Exception? error) => error switch
    {
        DataDirectoryRecheckException => SetupFailure.DataFolder,
        IOException io when IsSharingViolation(io) => SetupFailure.FileBusy,
        _ => update ? SetupFailure.RolledBackUpdate : SetupFailure.RolledBack,
    };

    /// <summary>ERROR_SHARING_VIOLATION (32) or ERROR_LOCK_VIOLATION (33) as an HRESULT.</summary>
    private static bool IsSharingViolation(IOException io) => io.HResult is unchecked((int)0x80070020) or unchecked((int)0x80070021);

    /// <summary>
    /// Asks which public networks to make private and changes only those. With <paramref name="quiet"/> nothing is changed,
    /// whatever the interface answers.
    /// </summary>
    internal static IReadOnlyList<NetworkInfo> MakeChosenPrivate(ISetupUi ui, IReadOnlyList<NetworkInfo> publicNetworks, bool quiet, Action<NetworkInfo> makePrivate)
    {
        var chosen = ui.ChooseNetworksToMakePrivate(publicNetworks);
        if (quiet)
        {
            return [];
        }
        var changed = new List<NetworkInfo>();
        foreach (var network in chosen.Where(publicNetworks.Contains))
        {
            makePrivate(network);
            changed.Add(network);
        }
        return changed;
    }
}

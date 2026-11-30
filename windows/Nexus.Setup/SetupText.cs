using System.Globalization;
using System.Resources;
using System.Runtime.InteropServices;

namespace Nexus.Setup;

/// <summary>
/// Window strings of the installer from Strings.resx (English, neutral) and Strings.ru.resx. The language follows the
/// Windows display language (GetUserDefaultUILanguage), as in TrayText: the process runs with invariant globalization,
/// so CurrentUICulture would always be the invariant one. Russian → ru, anything else → English.
/// </summary>
internal static partial class SetupText
{
    private const int LangRussian = 0x19;
    private static readonly ResourceManager Resources = new("Nexus.Setup.Strings", typeof(SetupText).Assembly);
    private static readonly CultureInfo Language =
        (GetUserDefaultUILanguage() & 0x3FF) == LangRussian ? CultureInfo.GetCultureInfo("ru") : CultureInfo.InvariantCulture;

    /// <summary>A string by its key in Strings.resx (the key itself when missing).</summary>
    public static string Get(string name) => Resources.GetString(name, Language) ?? name;

    /// <summary>A string with its {0}, {1}… filled in.</summary>
    public static string Format(string name, params object?[] args) => string.Format(CultureInfo.InvariantCulture, Get(name), args);

    [LibraryImport("kernel32.dll")]
    private static partial ushort GetUserDefaultUILanguage();
}

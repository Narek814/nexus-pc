using Nexus.Core.Storage;

namespace Nexus.Setup;

/// <summary>
/// SETUP-SEC1 S-1: where the setup log lives and which folder and file states are safe to write it to. The log used to
/// be %TEMP%\NexusPC-Setup.log: a known name in a folder the non-elevated user controls, written by an elevated process,
/// so a junction plus an object manager link could redirect the write to any file. Now it is
/// %ProgramData%\NexusPC-Setup\NexusPC-Setup.log: the folder is created with its security descriptor in place
/// (owner Administrators; SYSTEM and Administrators full control, Users read only, not inherited from ProgramData), and
/// reused only if it still looks exactly like that. Not inside the data folder C:\ProgramData\NexusPC: that folder is
/// SYSTEM and Administrators only, and the person must be able to read the log without elevation (S-3).
/// No Windows calls here: decisions are tested on any OS; SetupLogFile does the opening.
/// </summary>
internal static class SetupLogPolicy
{
    public const string FolderName = "NexusPC-Setup";
    public const string FileName = "NexusPC-Setup.log";

    /// <summary>Owner Administrators, protected DACL: SYSTEM and Administrators full control, Users read and execute (folders and files inherit it).</summary>
    public const string FolderSddl = "O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)";

    /// <summary>The same for the log file itself (given at creation, not left to inheritance).</summary>
    public const string FileSddl = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1200a9;;;BU)";

    /// <summary>Rights a non-trusted SID may hold: read data, read attributes, read EA, list, traverse, read control, synchronize, generic read/execute.</summary>
    public const uint ReadOnlyMask = 0x001200A9 | 0x80000000 | 0x20000000;

    public static string Folder(string programData) => Path.Join(programData, FolderName);

    public static string LogPath(string programData) => Path.Join(Folder(programData), FileName);

    /// <summary>
    /// Fallback when the fixed folder fails <see cref="CheckFolder"/> (for example, someone pre-created it): a new folder with
    /// an unpredictable name, created atomically with the protected descriptor (creation fails if the name exists).
    /// </summary>
    public static string FallbackFolder(string programData, Guid id) => Path.Join(programData, FolderName + "-" + id.ToString("N"));

    /// <summary>Null when the existing folder may hold the log; otherwise why not.</summary>
    public static string? CheckFolder(DataObjectState state, string expectedPath)
    {
        ArgumentNullException.ThrowIfNull(state);
        if (state.Kind == DataObjectKind.ReparsePoint || (state.Attributes & 0x400) != 0)
        {
            return "reparse point: " + expectedPath;
        }
        if (state.Kind != DataObjectKind.Directory)
        {
            return "not a folder: " + expectedPath;
        }
        return CheckCommon(state, expectedPath, requireProtected: true);
    }

    /// <summary>Null when the file just created (or found) is the plain file it should be; otherwise why not.</summary>
    public static string? CheckFile(DataObjectState state, string expectedPath)
    {
        ArgumentNullException.ThrowIfNull(state);
        if (state.Kind == DataObjectKind.ReparsePoint || (state.Attributes & 0x400) != 0)
        {
            return "reparse point: " + expectedPath;
        }
        if (state.Kind != DataObjectKind.File)
        {
            return "not a plain file: " + expectedPath;
        }
        if (state.LinkCount != 1)
        {
            return "hard links: " + expectedPath;
        }
        return CheckCommon(state, expectedPath, requireProtected: false);
    }

    /// <summary>SETUP-SEC2 N-3: exactly a name <see cref="FallbackFolder"/> makes (NexusPC-Setup-&lt;32 lowercase hex&gt;).</summary>
    public static bool IsFallbackFolderName(string? name) =>
        name is not null && name.Length == FolderName.Length + 1 + 32
        && name.StartsWith(FolderName + "-", StringComparison.Ordinal)
        && name[(FolderName.Length + 1)..].All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');

    /// <summary>SETUP-SEC2 N-3: an old fallback folder may be removed only if it passes <see cref="CheckFolder"/> and is owned by Administrators.</summary>
    public static string? CheckFallbackForRemoval(DataObjectState state, string expectedPath) =>
        CheckFolder(state, expectedPath) ?? OwnedByAdministrators(state, expectedPath);

    /// <summary>SETUP-SEC2 N-3: what may be deleted inside it: only a plain log file (one link, Administrators' own).</summary>
    public static string? CheckFallbackFileForRemoval(DataObjectState state, string expectedPath)
    {
        ArgumentNullException.ThrowIfNull(state);
        if (!string.Equals(Path.GetFileName(Strip(expectedPath)), FileName, StringComparison.OrdinalIgnoreCase))
        {
            return "unexpected entry: " + expectedPath;
        }
        return CheckFile(state, expectedPath) ?? OwnedByAdministrators(state, expectedPath);
    }

    /// <summary>SETUP-SEC2 N-2: log text for the read-only viewer: control characters other than tab and line breaks replaced.</summary>
    public static string ForViewer(string text, bool truncated)
    {
        ArgumentNullException.ThrowIfNull(text);
        var clean = new System.Text.StringBuilder(text.Length + 8);
        if (truncated)
        {
            clean.Append("…\r\n");
        }
        foreach (var c in text.ReplaceLineEndings("\r\n"))
        {
            clean.Append(char.IsControl(c) && c is not '\t' and not '\r' and not '\n' ? '�' : c);
        }
        return clean.ToString();
    }

    private static string? OwnedByAdministrators(DataObjectState state, string expectedPath) =>
        state.OwnerSid == DataDirectoryPolicy.Administrators ? null : $"not owned by Administrators ({state.OwnerSid ?? "(none)"}): {expectedPath}";

    private static string? CheckCommon(DataObjectState state, string expectedPath, bool requireProtected)
    {
        if (state.FinalPath is null || !SamePath(state.FinalPath, expectedPath))
        {
            return $"resolves elsewhere ({state.FinalPath ?? "unknown"}): {expectedPath}";
        }
        if (state.OwnerSid is null || !DataDirectoryPolicy.TrustedSids.Contains(state.OwnerSid))
        {
            return $"untrusted owner {state.OwnerSid ?? "(none)"}: {expectedPath}";
        }
        if (!state.DaclPresent)
        {
            return "no access list: " + expectedPath;
        }
        if (requireProtected && !state.DaclProtected)
        {
            return "inherits access: " + expectedPath;
        }
        foreach (var ace in state.Dacl)
        {
            if (ace.Allow && !DataDirectoryPolicy.TrustedSids.Contains(ace.Sid) && (ace.Mask & ~ReadOnlyMask) != 0)
            {
                return $"write access for {ace.Sid}: {expectedPath}";
            }
        }
        return null;
    }

    private static bool SamePath(string a, string b) =>
        string.Equals(Path.TrimEndingDirectorySeparator(Strip(a)), Path.TrimEndingDirectorySeparator(Strip(b)), StringComparison.OrdinalIgnoreCase);

    private static string Strip(string path) => path.StartsWith(@"\\?\", StringComparison.Ordinal) ? path[4..] : path;
}

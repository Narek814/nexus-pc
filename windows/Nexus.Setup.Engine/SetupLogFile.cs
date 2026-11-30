using System.Runtime.Versioning;
using Microsoft.Win32.SafeHandles;
using Nexus.Core.Storage;
using Nexus.Windows;

namespace Nexus.Setup;

/// <summary>
/// SETUP-SEC1 S-1: opens the setup log in %ProgramData%\NexusPC-Setup (<see cref="SetupLogPolicy"/>). The folder is created
/// with its protected descriptor from the first moment, and (new or old) used only after its handle (opened with
/// FILE_FLAG_OPEN_REPARSE_POINT) shows a plain folder with a trusted owner and no write access for anyone else. An existing
/// log that is a reparse point or otherwise wrong is refused, never followed or removed; a plain old log is deleted and
/// the new one created with CREATE_NEW | FILE_FLAG_OPEN_REPARSE_POINT (fails if anything, even a dangling link, has the
/// name), then its handle is checked again (plain file, one link, final path as expected).
/// </summary>
[SupportedOSPlatform("windows")]
internal static class SetupLogFile
{
    /// <summary>The log stream at the fixed path, or (if that folder is not safe) in a new folder with an unpredictable name.</summary>
    public static FileStream Open(string programData, out string path)
    {
        try
        {
            return OpenIn(SetupLogPolicy.Folder(programData), mayExist: true, out path);
        }
        catch (UnsafeInstallObjectException)
        {
            return OpenIn(SetupLogPolicy.FallbackFolder(programData, Guid.NewGuid()), mayExist: false, out path);
        }
    }

    /// <summary>The log stream in <paramref name="folder"/>; <see cref="UnsafeInstallObjectException"/> when folder or file is not safe.</summary>
    internal static FileStream OpenIn(string folder, bool mayExist, out string path)
    {
        var error = ProtectedFileCreation.TryCreateDirectory(folder, SetupLogPolicy.FolderSddl);
        if (error == ProtectedFileCreation.ErrorAlreadyExists && !mayExist)
        {
            throw new UnsafeInstallObjectException("already exists: " + folder);
        }
        if (error != 0 && error != ProtectedFileCreation.ErrorAlreadyExists)
        {
            throw new IOException($"cannot create {folder} (error {error})");
        }
        // ProgramData itself is resolved normally (the system may redirect it); the folder and the log must not be links.
        string expectedFolder;
        try
        {
            expectedFolder = new DataDirectoryFileSystem().ExpectedRootFinalPath(folder);
        }
        catch (DataAccessException e)
        {
            throw new UnsafeInstallObjectException(e.Message);
        }
        Check(folder, expectedFolder, SetupLogPolicy.CheckFolder); // also right after creating it
        path = Path.Join(folder, SetupLogPolicy.FileName);
        var expectedFile = Path.Join(expectedFolder, SetupLogPolicy.FileName);
        if (Path.Exists(path) || IsLink(path))
        {
            Check(path, expectedFile, SetupLogPolicy.CheckFile); // a reparse point here is refused, not followed and not removed
            File.Delete(path);
        }
        var handle = ProtectedFileCreation.TryCreateNewFile(path, SetupLogPolicy.FileSddl, out error);
        if (handle is null)
        {
            throw error is ProtectedFileCreation.ErrorFileExists or ProtectedFileCreation.ErrorAlreadyExists
                ? new UnsafeInstallObjectException($"cannot create {path}: name taken")
                : new IOException($"cannot create {path} (error {error})");
        }
        try
        {
            CheckHandle(handle, path, expectedFile);
            return new FileStream(handle, FileAccess.Write, 4096);
        }
        catch
        {
            handle.Dispose();
            throw;
        }
    }

    private static void Check(string path, string expected, Func<DataObjectState, string, string?> policy)
    {
        try
        {
            using var open = new DataDirectoryFileSystem().Open(path, DataAccess.Inspect);
            if (policy(open.State, expected) is { } wrong)
            {
                throw new UnsafeInstallObjectException(wrong);
            }
        }
        catch (DataAccessException e)
        {
            throw new UnsafeInstallObjectException(e.Message);
        }
    }

    private static bool IsLink(string path)
    {
        try
        {
            return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    /// <summary>The new handle is a plain file with one link at exactly the expected place.</summary>
    private static void CheckHandle(SafeFileHandle handle, string path, string expected)
    {
        var (attributes, links, final) = ProtectedFileCreation.Describe(handle);
        var state = new DataObjectState
        {
            FullPath = path,
            Kind = (attributes & 0x400) != 0 ? DataObjectKind.ReparsePoint : (attributes & 0x10) != 0 ? DataObjectKind.Directory : DataObjectKind.File,
            Attributes = attributes,
            LinkCount = links,
            FinalPath = final,
            OwnerSid = DataDirectoryPolicy.Administrators, // created just now by this process with that owner (FileSddl)
        };
        if (SetupLogPolicy.CheckFile(state, expected) is { } wrong)
        {
            throw new UnsafeInstallObjectException(wrong);
        }
    }
}

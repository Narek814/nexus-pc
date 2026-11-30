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

    /// <summary>
    /// SETUP-SEC2 N-2: the text of the log this process writes, for the built-in viewer (no outside program is started).
    /// The file is opened by <paramref name="path"/> without following links and must be the very file behind
    /// <paramref name="written"/> (same volume and file id); otherwise <see cref="UnsafeInstallObjectException"/>.
    /// At most the last <paramref name="maxBytes"/> bytes are read.
    /// </summary>
    public static string ReadBack(string path, FileStream written, int maxBytes = 4 * 1024 * 1024)
    {
        ArgumentNullException.ThrowIfNull(written);
        written.Flush();
        using var handle = ProtectedFileCreation.OpenForReadNoFollow(path)
            ?? throw new UnsafeInstallObjectException("cannot open " + path);
        if (!ImageIdentity.Same(ProtectedFileCreation.FileIdOf(handle), ProtectedFileCreation.FileIdOf(written.SafeFileHandle)))
        {
            throw new UnsafeInstallObjectException("not the log this installer writes: " + path);
        }
        using var read = new FileStream(handle, FileAccess.Read, 4096);
        var start = Math.Max(0, read.Length - maxBytes);
        read.Position = start;
        using var reader = new StreamReader(read, System.Text.Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
        return SetupLogPolicy.ForViewer(reader.ReadToEnd(), truncated: start > 0);
    }

    /// <summary>
    /// SETUP-SEC2 N-3: after a successful run, removes fallback log folders (%ProgramData%\NexusPC-Setup-&lt;32 hex&gt;) left by
    /// earlier runs. Only a folder that is owned by Administrators and passes <see cref="SetupLogPolicy.CheckFolder"/> (opened
    /// without following links) and holds nothing but plain log files is removed; anything else is left alone and logged.
    /// <paramref name="currentFolder"/> (where this run writes) is never touched.
    /// </summary>
    public static void RemoveOldFallbacks(string programData, string currentFolder, TextWriter log)
    {
        IEnumerable<string> folders;
        try
        {
            folders = Directory.EnumerateDirectories(programData, SetupLogPolicy.FolderName + "-*", new EnumerationOptions { AttributesToSkip = 0, RecurseSubdirectories = false }).ToList();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return;
        }
        foreach (var folder in folders)
        {
            if (!SetupLogPolicy.IsFallbackFolderName(Path.GetFileName(folder))
                || string.Equals(Path.TrimEndingDirectorySeparator(folder), Path.TrimEndingDirectorySeparator(currentFolder), StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }
            try
            {
                var expected = new DataDirectoryFileSystem().ExpectedRootFinalPath(folder);
                Check(folder, expected, SetupLogPolicy.CheckFallbackForRemoval);
                // The folder is Administrators' and nobody else may write in it: its contents can no longer change under us.
                var entries = Directory.EnumerateFileSystemEntries(folder, "*", new EnumerationOptions { AttributesToSkip = 0, RecurseSubdirectories = false }).ToList();
                foreach (var entry in entries)
                {
                    Check(entry, Path.Join(expected, Path.GetFileName(entry)), SetupLogPolicy.CheckFallbackFileForRemoval);
                }
                foreach (var entry in entries)
                {
                    File.Delete(entry);
                }
                Directory.Delete(folder, recursive: false);
                log.WriteLine("Old setup log folder removed: " + folder);
            }
            catch (Exception e) when (e is UnsafeInstallObjectException or DataAccessException or IOException or UnauthorizedAccessException)
            {
                log.WriteLine($"Old setup log folder left as is ({e.Message}): {folder}");
            }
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

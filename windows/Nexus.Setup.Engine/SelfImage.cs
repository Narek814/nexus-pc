using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Security.Cryptography;
using Nexus.Windows;

namespace Nexus.Setup;

/// <summary>
/// SETUP-SEC1 S-2: the installer's own exe, opened once at the start of Main with FileShare.Read only (no
/// FILE_SHARE_DELETE, no write sharing) and held until the process exits. While it is held nobody can rename, delete or
/// overwrite the exe (in Downloads, writable by the non-elevated user), so the copy put in Program Files as the
/// Settings → Apps uninstaller is read from this handle, never again by path. Opening it checks that the file behind the
/// handle is the image Windows loaded: the same file (volume serial and file id, SETUP-SEC2 N-1), and, as an extra check,
/// the PE headers of the loaded module (not relocated) equal the file's first bytes.
/// </summary>
[SupportedOSPlatform("windows")]
internal sealed class SelfImage : IDisposable
{
    private readonly FileStream _stream;

    private SelfImage(string path, FileStream stream)
    {
        Path = path;
        _stream = stream;
    }

    /// <summary>Set by NexusPC-Setup.exe at the start of Main; null in tests and when the engine is used without it.</summary>
    public static SelfImage? Current { get; set; }

    public string Path { get; }

    /// <summary>The running exe, held; <see cref="InvalidOperationException"/> if it cannot be held or is not the loaded image.</summary>
    public static SelfImage OpenCurrent()
    {
        var path = Environment.ProcessPath ?? throw new InvalidOperationException("installer path unknown");
        var image = Open(path);
        try
        {
            image.CheckLoadedModule(ProtectedFileCreation.MainModuleBase());
            return image;
        }
        catch
        {
            image.Dispose();
            throw;
        }
    }

    /// <summary>Any file held the same way (the Windows tests use a copy of an exe).</summary>
    internal static SelfImage Open(string path) =>
        new(path, new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 81920, FileOptions.SequentialScan));

    /// <summary>The whole file, from the held handle, into <paramref name="destination"/>; returns the SHA-256 of what was written.</summary>
    public byte[] CopyTo(Stream destination)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buffer = new byte[81920];
        lock (_stream)
        {
            _stream.Position = 0;
            int read;
            while ((read = _stream.Read(buffer, 0, buffer.Length)) > 0)
            {
                hash.AppendData(buffer, 0, read);
                destination.Write(buffer, 0, read);
            }
        }
        return hash.GetHashAndReset();
    }

    /// <summary>The module at <paramref name="moduleBase"/> was mapped from the held file, and its PE headers equal the file's first bytes.</summary>
    internal void CheckLoadedModule(IntPtr moduleBase)
    {
        if (moduleBase == IntPtr.Zero)
        {
            throw new InvalidOperationException("loaded image not found");
        }
        CheckSameFile(moduleBase);
        var headerSize = SizeOfHeaders(moduleBase);
        var loaded = new byte[headerSize];
        Marshal.Copy(moduleBase, loaded, 0, headerSize);
        CheckLoadedModule(loaded);
    }

    /// <summary>
    /// <paramref name="loadedHeaders"/> (the header block as mapped) equal the first bytes of the held file, except
    /// OptionalHeader.ImageBase: when the image is relocated (ASLR) the loader writes the actual base there. No other header
    /// field is changed by the loader (the headers page is otherwise mapped from the file read-only), so everything else —
    /// Machine, NumberOfSections, TimeDateStamp, entry point, SizeOfImage, CheckSum, data directories, section table — must match.
    /// </summary>
    internal void CheckLoadedModule(ReadOnlySpan<byte> loadedHeaders)
    {
        var file = new byte[loadedHeaders.Length];
        lock (_stream)
        {
            _stream.Position = 0;
            _stream.ReadExactly(file);
        }
        if (!PeHeaderMatch.SameHeaders(loadedHeaders, file))
        {
            throw new InvalidOperationException("the installer file was replaced after it started");
        }
    }

    /// <summary>
    /// SETUP-SEC2 N-1: the held file is the very file Windows mapped as the image at <paramref name="moduleBase"/>: same
    /// volume serial and 128-bit file id (FILE_ID_INFO). The mapped file is found by its NT name (K32GetMappedFileNameW) and
    /// opened without following links. A file with the same headers (or the same contents) is not enough. Fails closed: if
    /// the name or either id cannot be read, the installer refuses to run.
    /// </summary>
    private void CheckSameFile(IntPtr moduleBase)
    {
        var mapped = ProtectedFileCreation.MappedFileName(moduleBase);
        if (!ImageIdentity.IsNtDevicePath(mapped))
        {
            throw new InvalidOperationException("cannot identify the installer file Windows started (mapped file name unknown)");
        }
        using var mappedHandle = ProtectedFileCreation.OpenNtPathForQuery(mapped!)
            ?? throw new InvalidOperationException("cannot open the installer file Windows started");
        var loaded = ProtectedFileCreation.FileIdOf(mappedHandle);
        var held = ProtectedFileCreation.FileIdOf(_stream.SafeFileHandle);
        if (!ImageIdentity.Same(held, loaded))
        {
            throw new InvalidOperationException("the installer file is not the one Windows started (file id differs)");
        }
    }

    private static int SizeOfHeaders(IntPtr moduleBase)
    {
        if (Marshal.ReadInt16(moduleBase) != 0x5A4D) // MZ
        {
            throw new InvalidOperationException("loaded image is not a PE file");
        }
        var pe = Marshal.ReadInt32(moduleBase, 0x3C);
        if (pe <= 0 || pe > 4096 || Marshal.ReadInt32(moduleBase, pe) != 0x00004550) // PE\0\0
        {
            throw new InvalidOperationException("loaded image is not a PE file");
        }
        var size = Marshal.ReadInt32(moduleBase, pe + 24 + 60); // optional header, SizeOfHeaders (same offset in PE32 and PE32+)
        if (size <= 0 || size > 64 * 1024)
        {
            throw new InvalidOperationException("loaded image has an unexpected header size");
        }
        return size;
    }

    public void Dispose() => _stream.Dispose();
}

/// <summary>SETUP-SEC2 N-1: file identity decisions without Windows calls (tested on any OS).</summary>
internal static class ImageIdentity
{
    /// <summary>An NT device name as K32GetMappedFileNameW returns it (\Device\...), with no relative parts.</summary>
    internal static bool IsNtDevicePath(string? path) =>
        path is not null && path.StartsWith(@"\Device\", StringComparison.OrdinalIgnoreCase) && path.Length > 8
        && !path.Contains('\0', StringComparison.Ordinal) && !path.Split('\\').Any(part => part is "." or "..");

    /// <summary>Both known, same volume, same non-zero file id.</summary>
    internal static bool Same((ulong Volume, byte[] FileId)? held, (ulong Volume, byte[] FileId)? loaded) =>
        held is { } a && loaded is { } b && a.FileId is { Length: 16 } && b.FileId is { Length: 16 }
        && a.Volume == b.Volume && a.FileId.AsSpan().SequenceEqual(b.FileId) && a.FileId.Any(x => x != 0);
}

/// <summary>SETUP-SEC1b: header comparison without Windows calls (tested on any OS).</summary>
internal static class PeHeaderMatch
{
    /// <summary>Byte equality with the ImageBase field of both buffers ignored (PE32: 4 bytes at +28, PE32+: 8 bytes at +24 of the optional header).</summary>
    internal static bool SameHeaders(ReadOnlySpan<byte> loaded, ReadOnlySpan<byte> file)
    {
        if (loaded.Length != file.Length || loaded.Length < 0x40)
        {
            return false;
        }
        var pe = BitConverter.ToInt32(file[0x3C..]);
        var optional = pe + 24;
        if (pe <= 0 || optional + 32 > file.Length || BitConverter.ToInt32(loaded[0x3C..]) != pe)
        {
            return false;
        }
        var magic = BitConverter.ToUInt16(file[optional..]);
        var (offset, size) = magic switch
        {
            0x20B => (optional + 24, 8), // PE32+
            0x10B => (optional + 28, 4), // PE32
            _ => (-1, 0),
        };
        if (offset < 0 || BitConverter.ToUInt16(loaded[optional..]) != magic)
        {
            return false;
        }
        return loaded[..offset].SequenceEqual(file[..offset]) && loaded[(offset + size)..].SequenceEqual(file[(offset + size)..]);
    }
}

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
/// handle is the image Windows loaded: the PE headers of the loaded module (not relocated) must equal the file's first bytes.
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

    /// <summary>The PE headers of the module at <paramref name="moduleBase"/> equal the first bytes of the held file.</summary>
    internal void CheckLoadedModule(IntPtr moduleBase)
    {
        if (moduleBase == IntPtr.Zero)
        {
            throw new InvalidOperationException("loaded image not found");
        }
        var headerSize = SizeOfHeaders(moduleBase);
        var loaded = new byte[headerSize];
        Marshal.Copy(moduleBase, loaded, 0, headerSize);
        var file = new byte[headerSize];
        lock (_stream)
        {
            _stream.Position = 0;
            _stream.ReadExactly(file);
        }
        if (!loaded.AsSpan().SequenceEqual(file))
        {
            throw new InvalidOperationException("the installer file was replaced after it started");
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

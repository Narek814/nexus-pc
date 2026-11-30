using System.Buffers.Binary;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Security.AccessControl;
using Microsoft.Win32.SafeHandles;

namespace Nexus.Windows;

/// <summary>
/// Creating folders and files with a security descriptor in place from the first moment, without following links
/// (used by the installer for its log, SETUP-SEC1 S-1), and reading what a handle refers to.
/// </summary>
[SupportedOSPlatform("windows")]
public static partial class ProtectedFileCreation
{
    private const uint GenericWrite = 0x40000000;
    private const uint ReadControl = 0x00020000;
    private const uint FileReadAttributes = 0x80;
    private const uint ShareRead = 0x1;
    private const uint CreateNew = 1;
    private const uint FlagOpenReparsePoint = 0x00200000;
    private const uint SqosIdentification = 0x00100000; // SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION

    public const int ErrorFileExists = 80;
    public const int ErrorAlreadyExists = 183;

    /// <summary>CreateDirectory with <paramref name="sddl"/> as its descriptor. 0 on success, otherwise the Win32 error.</summary>
    public static int TryCreateDirectory(string path, string sddl)
    {
        ArgumentNullException.ThrowIfNull(path);
        var descriptor = Binary(sddl);
        unsafe
        {
            fixed (byte* sd = descriptor)
            {
                var attributes = new SecurityAttributes { Length = (uint)sizeof(SecurityAttributes), Descriptor = (IntPtr)sd, InheritHandle = 0 };
                return CreateDirectoryW(path, ref attributes) ? 0 : Marshal.GetLastPInvokeError();
            }
        }
    }

    /// <summary>
    /// A new file opened for writing (others may only read) with CREATE_NEW | FILE_FLAG_OPEN_REPARSE_POINT: fails with
    /// <paramref name="error"/> = ERROR_FILE_EXISTS if anything, even a dangling link, has the name. Null on failure.
    /// </summary>
    public static SafeFileHandle? TryCreateNewFile(string path, string sddl, out int error)
    {
        ArgumentNullException.ThrowIfNull(path);
        var descriptor = Binary(sddl);
        SafeFileHandle handle;
        unsafe
        {
            fixed (byte* sd = descriptor)
            {
                var attributes = new SecurityAttributes { Length = (uint)sizeof(SecurityAttributes), Descriptor = (IntPtr)sd, InheritHandle = 0 };
                handle = CreateFileW(path, GenericWrite | ReadControl | FileReadAttributes, ShareRead, ref attributes, CreateNew,
                    FlagOpenReparsePoint | SqosIdentification, IntPtr.Zero);
            }
        }
        if (handle.IsInvalid)
        {
            error = Marshal.GetLastPInvokeError();
            handle.Dispose();
            return null;
        }
        error = 0;
        return handle;
    }

    /// <summary>Attributes, link count and final path (without \\?\) of the object behind the handle.</summary>
    public static (uint Attributes, uint Links, string? FinalPath) Describe(SafeFileHandle handle)
    {
        ArgumentNullException.ThrowIfNull(handle);
        var info = new byte[52]; // BY_HANDLE_FILE_INFORMATION
        if (!GetFileInformationByHandle(handle, info))
        {
            throw new IOException($"cannot read the file information (error {Marshal.GetLastPInvokeError()})");
        }
        var buffer = new char[32768];
        var length = GetFinalPathNameByHandleW(handle, buffer, (uint)buffer.Length, 0);
        string? final = null;
        if (length != 0 && length < buffer.Length)
        {
            final = new string(buffer, 0, (int)length);
            final = final.StartsWith(@"\\?\UNC\", StringComparison.Ordinal) ? @"\\" + final[8..]
                : final.StartsWith(@"\\?\", StringComparison.Ordinal) ? final[4..]
                : final;
        }
        return (BinaryPrimitives.ReadUInt32LittleEndian(info), BinaryPrimitives.ReadUInt32LittleEndian(info.AsSpan(40)), final);
    }

    /// <summary>Base address of the process's exe image (GetModuleHandle(NULL)).</summary>
    public static IntPtr MainModuleBase() => GetModuleHandleW(IntPtr.Zero);

    private static byte[] Binary(string sddl)
    {
        var raw = new RawSecurityDescriptor(sddl);
        var bytes = new byte[raw.BinaryLength];
        raw.GetBinaryForm(bytes, 0);
        return bytes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct SecurityAttributes
    {
        public uint Length;
        public IntPtr Descriptor;
        public int InheritHandle;
    }

    [LibraryImport("kernel32.dll", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool CreateDirectoryW(string path, ref SecurityAttributes attributes);

    [LibraryImport("kernel32.dll", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    private static partial SafeFileHandle CreateFileW(string path, uint access, uint share, ref SecurityAttributes attributes, uint disposition, uint flags, IntPtr template);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetFileInformationByHandle(SafeFileHandle file, [Out] byte[] info);

    [LibraryImport("kernel32.dll", SetLastError = true, StringMarshalling = StringMarshalling.Utf16)]
    private static partial uint GetFinalPathNameByHandleW(SafeFileHandle file, [Out] char[] path, uint length, uint flags);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    private static partial IntPtr GetModuleHandleW(IntPtr moduleName);
}

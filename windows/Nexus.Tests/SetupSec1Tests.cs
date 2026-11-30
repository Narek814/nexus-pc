using System.Diagnostics;
using System.Reflection.PortableExecutable;
using System.Runtime.Versioning;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using Nexus.Core.Storage;
using Nexus.Setup;
using Nexus.Windows;
using Xunit;
using Xunit.Abstractions;

namespace Nexus.Tests;

/// <summary>
/// SETUP-SEC1: setup log in a protected folder without following reparse points (S-1), uninstaller copy from the held own
/// image (S-2), log opened without elevation (S-3, source test in SetupWizardTests), static imports of NexusPC-Setup.exe
/// only from KnownDLLs (S-4). Policy and PE parsing run on any OS; the rest on CI windows-latest (elevated).
/// </summary>
[Collection(nameof(DataDirectoryWindowsSerial))]
public sealed class SetupSec1Tests(ITestOutputHelper output) : IDisposable
{
    private const string Users = "S-1-5-32-545";
    private static readonly string Expected = Path.Join(@"C:\ProgramData", "NexusPC-Setup");
    private readonly List<string> _cleanup = [];

    // ---------------------------------------------------------------- S-1 policy (any OS)

    [Fact]
    public void Log_path_is_in_program_data_not_temp()
    {
        Assert.Equal(Path.Join("PD", "NexusPC-Setup", "NexusPC-Setup.log"), SetupLogPolicy.LogPath("PD"));
        Assert.DoesNotContain(Path.GetTempPath().TrimEnd(Path.DirectorySeparatorChar), SetupLogPolicy.LogPath("PD"), StringComparison.OrdinalIgnoreCase);
        var a = SetupLogPolicy.FallbackFolder("PD", Guid.NewGuid());
        var b = SetupLogPolicy.FallbackFolder("PD", Guid.NewGuid());
        Assert.NotEqual(a, b);
        Assert.StartsWith(Path.Join("PD", "NexusPC-Setup-"), a, StringComparison.Ordinal);
    }

    [Fact]
    public void Log_descriptors_are_protected_admin_owned_and_users_read_only()
    {
        foreach (var sddl in new[] { SetupLogPolicy.FolderSddl, SetupLogPolicy.FileSddl })
        {
            Assert.StartsWith("O:BA", sddl, StringComparison.Ordinal);
            Assert.Contains("D:P(", sddl, StringComparison.Ordinal);
            Assert.Contains(";FA;;;SY)", sddl, StringComparison.Ordinal);
            Assert.Contains(";FA;;;BA)", sddl, StringComparison.Ordinal);
            Assert.Contains(";0x1200a9;;;BU)", sddl, StringComparison.Ordinal);
            Assert.DoesNotContain(";;;WD)", sddl, StringComparison.Ordinal);
            Assert.DoesNotContain(";;;AU)", sddl, StringComparison.Ordinal);
            Assert.Equal(3, sddl.Split("(A;").Length - 1);
        }
        Assert.Equal(0u, 0x1200A9u & ~SetupLogPolicy.ReadOnlyMask);
        Assert.NotEqual(0u, 0x2u & ~SetupLogPolicy.ReadOnlyMask); // FILE_WRITE_DATA / add file
    }

    private static DataObjectState Folder(Action<List<DataAce>>? acl = null, DataObjectKind kind = DataObjectKind.Directory, string? owner = DataDirectoryPolicy.Administrators,
        bool isProtected = true, string? final = null, uint attributes = 0x10, uint links = 1)
    {
        var aces = new List<DataAce>
        {
            new(DataDirectoryPolicy.LocalSystem, true, DataDirectoryPolicy.FullControl, 3),
            new(DataDirectoryPolicy.Administrators, true, DataDirectoryPolicy.FullControl, 3),
            new(Users, true, 0x1200A9, 3),
        };
        acl?.Invoke(aces);
        return new DataObjectState
        {
            FullPath = Expected,
            Kind = kind,
            Attributes = attributes,
            LinkCount = links,
            FinalPath = final ?? Expected,
            OwnerSid = owner,
            DaclProtected = isProtected,
            Dacl = aces,
        };
    }

    [Fact]
    public void Folder_check_accepts_only_the_folder_as_created()
    {
        Assert.Null(SetupLogPolicy.CheckFolder(Folder(), Expected));
        Assert.Null(SetupLogPolicy.CheckFolder(Folder(final: @"\\?\" + Expected), Expected));
        Assert.Contains("reparse", SetupLogPolicy.CheckFolder(Folder(kind: DataObjectKind.ReparsePoint), Expected), StringComparison.Ordinal);
        Assert.Contains("reparse", SetupLogPolicy.CheckFolder(Folder(attributes: 0x410), Expected), StringComparison.Ordinal);
        Assert.NotNull(SetupLogPolicy.CheckFolder(Folder(kind: DataObjectKind.File), Expected));
        Assert.Contains("untrusted owner", SetupLogPolicy.CheckFolder(Folder(owner: "S-1-5-21-1-2-3-1001"), Expected), StringComparison.Ordinal);
        Assert.Contains("untrusted owner", SetupLogPolicy.CheckFolder(Folder(owner: null), Expected), StringComparison.Ordinal);
        Assert.Contains("inherits", SetupLogPolicy.CheckFolder(Folder(isProtected: false), Expected), StringComparison.Ordinal);
        Assert.Contains("elsewhere", SetupLogPolicy.CheckFolder(Folder(final: @"C:\Windows\System32"), Expected), StringComparison.Ordinal);
        Assert.Contains("write access", SetupLogPolicy.CheckFolder(Folder(a => a.Add(new(Users, true, 0x2, 3))), Expected), StringComparison.Ordinal);
        Assert.Contains("write access", SetupLogPolicy.CheckFolder(Folder(a => a.Add(new("S-1-5-11", true, 0x1301BF, 3))), Expected), StringComparison.Ordinal);
        Assert.Contains("write access", SetupLogPolicy.CheckFolder(Folder(a => a.Add(new("S-1-3-0", true, DataDirectoryPolicy.FullControl, 3))), Expected), StringComparison.Ordinal);
        Assert.Null(SetupLogPolicy.CheckFolder(Folder(a => a.Add(new(Users, false, DataDirectoryPolicy.FullControl, 0))), Expected)); // deny entries are fine
        Assert.Null(SetupLogPolicy.CheckFolder(Folder() with { DaclPresent = true, OwnerSid = DataDirectoryPolicy.LocalSystem }, Expected));
        Assert.Contains("no access list", SetupLogPolicy.CheckFolder(Folder() with { DaclPresent = false }, Expected), StringComparison.Ordinal);
    }

    [Fact]
    public void File_check_refuses_links_hard_links_and_other_objects()
    {
        Assert.Null(SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.File, attributes: 0x20, isProtected: false), Expected));
        Assert.Contains("reparse", SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.ReparsePoint, attributes: 0x420), Expected), StringComparison.Ordinal);
        Assert.Contains("reparse", SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.File, attributes: 0x420), Expected), StringComparison.Ordinal);
        Assert.Contains("hard links", SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.File, attributes: 0x20, links: 2), Expected), StringComparison.Ordinal);
        Assert.NotNull(SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.Directory), Expected));
        Assert.NotNull(SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.Other, attributes: 0x40), Expected));
        Assert.Contains("elsewhere", SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.File, attributes: 0x20, final: @"C:\Windows\win.ini"), Expected), StringComparison.Ordinal);
        Assert.Contains("untrusted owner", SetupLogPolicy.CheckFile(Folder(kind: DataObjectKind.File, attributes: 0x20, owner: "S-1-5-21-1-2-3-1001"), Expected), StringComparison.Ordinal);
    }

    // ---------------------------------------------------------------- S-2 header comparison (any OS), SETUP-SEC1b

    private static byte[] Headers()
    {
        var bytes = File.ReadAllBytes(typeof(DataDirectoryPolicy).Assembly.Location);
        var pe = BitConverter.ToInt32(bytes, 0x3C);
        return bytes[..BitConverter.ToInt32(bytes, pe + 24 + 60)];
    }

    private static int ImageBaseOffset(byte[] h)
    {
        var optional = BitConverter.ToInt32(h, 0x3C) + 24;
        return BitConverter.ToUInt16(h, optional) == 0x20B ? optional + 24 : optional + 28;
    }

    [Fact]
    public void Relocated_image_base_alone_still_matches()
    {
        var file = Headers();
        Assert.True(PeHeaderMatch.SameHeaders(file, file));
        var loaded = (byte[])file.Clone();
        var at = ImageBaseOffset(loaded);
        loaded[at + 2] ^= 0x5A; // what ASLR relocation writes: the actual base
        loaded[at + 3] ^= 0x01;
        Assert.True(PeHeaderMatch.SameHeaders(loaded, file));
    }

    [Fact]
    public void Changed_timestamp_or_section_table_does_not_match()
    {
        var file = Headers();
        var pe = BitConverter.ToInt32(file, 0x3C);
        var stamp = (byte[])file.Clone();
        stamp[pe + 8] ^= 0x01; // FileHeader.TimeDateStamp
        Assert.False(PeHeaderMatch.SameHeaders(stamp, file));

        var sections = (byte[])file.Clone();
        var table = pe + 24 + BitConverter.ToUInt16(file, pe + 20); // after the optional header
        sections[table + 12] ^= 0x01; // first section's VirtualAddress
        Assert.False(PeHeaderMatch.SameHeaders(sections, file));

        var entry = (byte[])file.Clone();
        entry[pe + 24 + 16] ^= 0x01; // AddressOfEntryPoint
        Assert.False(PeHeaderMatch.SameHeaders(entry, file));

        var both = (byte[])stamp.Clone();
        both[ImageBaseOffset(both)] ^= 0x10; // ImageBase change does not hide another difference
        Assert.False(PeHeaderMatch.SameHeaders(both, file));
        Assert.False(PeHeaderMatch.SameHeaders(file.AsSpan(0, file.Length - 1), file));
    }

    [Fact]
    public void Held_file_check_uses_the_header_comparison()
    {
        var file = Headers();
        var path = Path.Combine(Path.GetTempPath(), "nexus-sec1b-" + Guid.NewGuid().ToString("N") + ".bin");
        File.WriteAllBytes(path, File.ReadAllBytes(typeof(DataDirectoryPolicy).Assembly.Location));
        try
        {
#pragma warning disable CA1416 // SelfImage.Open and the span overload are plain FileStream code; only OpenCurrent calls Windows
            using var image = SelfImage.Open(path);
            var relocated = (byte[])file.Clone();
            relocated[ImageBaseOffset(relocated) + 2] ^= 0x33;
            image.CheckLoadedModule(relocated);
            var stamped = (byte[])file.Clone();
            stamped[BitConverter.ToInt32(file, 0x3C) + 8] ^= 0x01;
            Assert.Throws<InvalidOperationException>(() => image.CheckLoadedModule(stamped));
#pragma warning restore CA1416
        }
        finally
        {
            File.Delete(path);
        }
    }

    // ---------------------------------------------------------------- S-4 PE import parsing (any OS)

    [Fact]
    public void Import_reader_finds_mscoree_in_a_managed_dll()
    {
        var imports = PeImports.Read(typeof(DataDirectoryPolicy).Assembly.Location);
        Assert.Contains("mscoree.dll", imports, StringComparer.OrdinalIgnoreCase);
    }

    [Fact]
    public void Import_policy_allows_only_known_dlls_and_api_sets()
    {
        string[] known = ["kernel32.dll", "advapi32.dll", "user32.dll"];
        Assert.Empty(PeImports.Unsafe(["KERNEL32.dll", "api-ms-win-crt-runtime-l1-1-0.dll", "ext-ms-win-foo-l1-1-0.dll", "ntdll.dll", "ADVAPI32.dll"], known));
        Assert.Equal(["VERSION.dll", "dbghelp.dll"], PeImports.Unsafe(["kernel32.dll", "VERSION.dll", "dbghelp.dll"], known));
    }

    // ---------------------------------------------------------------- Windows

    private bool Elevated()
    {
        if (!OperatingSystem.IsWindows())
        {
            output.WriteLine("Not Windows: checked by CI windows-latest.");
            return false;
        }
        using var identity = WindowsIdentity.GetCurrent();
        if (!new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator))
        {
            Assert.False(Environment.GetEnvironmentVariable("GITHUB_ACTIONS") == "true", "CI must run these tests elevated.");
            output.WriteLine("Not elevated: skipped locally.");
            return false;
        }
        return true;
    }

    [SupportedOSPlatform("windows")]
    private string TempFolder()
    {
        var folder = Path.Combine(Path.GetTempPath(), "nexus-sec1-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        _cleanup.Add(folder);
        using var open = new DataDirectoryFileSystem().Open(folder, DataAccess.Inspect);
        return open.State.FinalPath ?? folder;
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Log_folder_is_created_protected_readable_by_users_and_reused()
    {
        if (!Elevated() || !OperatingSystem.IsWindows())
        {
            return;
        }
        var folder = Path.Combine(TempFolder(), "NexusPC-Setup");
        using (var stream = SetupLogFile.OpenIn(folder, mayExist: true, out var path))
        {
            stream.Write("first"u8);
            Assert.Equal(Path.Join(folder, "NexusPC-Setup.log"), path);
            using var reader = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite); // a viewer can read while it is written
        }
        var security = new DirectoryInfo(folder).GetAccessControl();
        Assert.True(security.AreAccessRulesProtected);
        Assert.Equal(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null), security.GetOwner(typeof(SecurityIdentifier)));
        var rules = security.GetAccessRules(true, true, typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>().ToList();
        var users = Assert.Single(rules, r => r.IdentityReference.Value == Users);
        Assert.Equal(AccessControlType.Allow, users.AccessControlType);
        Assert.Equal(FileSystemRights.ReadAndExecute | FileSystemRights.Synchronize, users.FileSystemRights);
        Assert.All(rules, r => Assert.Contains(r.IdentityReference.Value, new[] { Users, DataDirectoryPolicy.LocalSystem, DataDirectoryPolicy.Administrators }));
        var fileRules = new FileInfo(Path.Join(folder, "NexusPC-Setup.log")).GetAccessControl().GetAccessRules(true, true, typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>();
        Assert.All(fileRules, r => Assert.True(r.IdentityReference.Value != Users || (r.FileSystemRights & (FileSystemRights.WriteData | FileSystemRights.AppendData | FileSystemRights.Delete)) == 0));

        using (var again = SetupLogFile.OpenIn(folder, mayExist: true, out var path2))
        {
            again.Write("second"u8);
        }
        Assert.Equal("second", File.ReadAllText(Path.Join(folder, "NexusPC-Setup.log")));
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Log_file_replaced_by_a_symbolic_link_is_refused_and_not_followed()
    {
        if (!Elevated() || !OperatingSystem.IsWindows())
        {
            return;
        }
        var parent = TempFolder();
        var folder = Path.Combine(parent, "NexusPC-Setup");
        SetupLogFile.OpenIn(folder, mayExist: true, out var path).Dispose();
        var victim = Path.Combine(parent, "victim.txt");
        File.WriteAllText(victim, "keep");
        File.Delete(path);
        File.CreateSymbolicLink(path, victim);

        Assert.Throws<UnsafeInstallObjectException>(() => SetupLogFile.OpenIn(folder, mayExist: true, out _));
        Assert.Equal("keep", File.ReadAllText(victim));
        Assert.True((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0, "the link is left, not removed or followed");

        File.Delete(path);
        File.CreateSymbolicLink(path, Path.Combine(parent, "missing.txt")); // dangling link
        Assert.Throws<UnsafeInstallObjectException>(() => SetupLogFile.OpenIn(folder, mayExist: true, out _));
        Assert.False(File.Exists(Path.Combine(parent, "missing.txt")));
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Log_folder_that_is_a_junction_or_was_precreated_is_refused()
    {
        if (!Elevated() || !OperatingSystem.IsWindows())
        {
            return;
        }
        var parent = TempFolder();
        var target = Path.Combine(parent, "target");
        Directory.CreateDirectory(target);
        var junction = Path.Combine(parent, "NexusPC-Setup");
        Directory.CreateSymbolicLink(junction, target);
        Assert.Throws<UnsafeInstallObjectException>(() => SetupLogFile.OpenIn(junction, mayExist: true, out _));
        Assert.Empty(Directory.GetFileSystemEntries(target));

        var precreated = Path.Combine(parent, "precreated");
        Directory.CreateDirectory(precreated); // inherits %TEMP% access: not protected
        Assert.Throws<UnsafeInstallObjectException>(() => SetupLogFile.OpenIn(precreated, mayExist: true, out _));
        Assert.Throws<UnsafeInstallObjectException>(() => SetupLogFile.OpenIn(precreated, mayExist: false, out _));
        Assert.Empty(Directory.GetFileSystemEntries(precreated));
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Held_image_cannot_be_renamed_or_deleted_and_its_copy_matches()
    {
        if (!OperatingSystem.IsWindows())
        {
            output.WriteLine("Not Windows: checked by CI windows-latest.");
            return;
        }
        var folder = TempFolder();
        var exe = Path.Combine(folder, "NexusPC-Setup.exe");
        File.Copy(Path.Combine(Environment.SystemDirectory, "PING.EXE"), exe);
        using (var image = SelfImage.Open(exe))
        {
            Assert.Throws<IOException>(() => File.Move(exe, exe + ".old"));
            Assert.ThrowsAny<Exception>(() => File.Delete(exe));
            Assert.Throws<IOException>(() => File.WriteAllText(exe, "planted"));
            using var copy = new MemoryStream();
            var hash = image.CopyTo(copy);
            Assert.Equal(SHA256.HashData(File.ReadAllBytes(exe)), hash);
            Assert.Equal(SHA256.HashData(copy.ToArray()), hash);
            Assert.Equal(image.CopyTo(Stream.Null), hash); // repeatable: position reset each time
        }
        File.Move(exe, exe + ".old"); // released at dispose
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Held_image_must_match_the_loaded_module()
    {
        if (!OperatingSystem.IsWindows())
        {
            output.WriteLine("Not Windows: checked by CI windows-latest.");
            return;
        }
        using var process = Process.GetCurrentProcess();
        var module = process.MainModule!;
        using (var same = SelfImage.Open(module.FileName))
        {
            same.CheckLoadedModule(module.BaseAddress);
        }
        var other = Path.Combine(TempFolder(), "other.exe");
        File.Copy(Path.Combine(Environment.SystemDirectory, "PING.EXE"), other);
        using var wrong = SelfImage.Open(other);
        Assert.Throws<InvalidOperationException>(() => wrong.CheckLoadedModule(module.BaseAddress));
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Uninstaller_copy_is_written_from_the_held_image()
    {
        if (!Elevated() || !OperatingSystem.IsWindows())
        {
            return;
        }
        var keyPath = @"Software\NexusPC-sec1test-" + Guid.NewGuid().ToString("N");
        var root = TempFolder();
        var source = Path.Combine(TempFolder(), "NexusPC-Setup.exe");
        File.Copy(Path.Combine(Environment.SystemDirectory, "PING.EXE"), source);
        var original = SHA256.HashData(File.ReadAllBytes(source));
        try
        {
            using var image = SelfImage.Open(source);
            Assert.Throws<IOException>(() => File.Move(source, source + ".renamed")); // cannot be swapped during the run
            UninstallRegistration.Write(Microsoft.Win32.Registry.CurrentUser, keyPath, root, "1.0", image, TextWriter.Null);
            Assert.Equal(original, SHA256.HashData(File.ReadAllBytes(SetupPlan.InstalledSetupExe(root))));
            Assert.False(File.Exists(SetupPlan.InstalledSetupExe(root) + ".new"));
        }
        finally
        {
            Microsoft.Win32.Registry.CurrentUser.DeleteSubKeyTree(keyPath, throwOnMissingSubKey: false);
        }
    }

    /// <summary>
    /// S-4: the apphost's static imports are resolved by the loader before Main (and before SetDefaultDllDirectories), with
    /// the exe's folder (Downloads) first; only KnownDLLs and API sets are safe from planting there. Checks the published
    /// single-file exe when NEXUS_SETUP_EXE points at it (CI installer job), otherwise the apphost the build produced.
    /// </summary>
    [Fact]
    [SupportedOSPlatform("windows")]
    public void Setup_exe_imports_only_known_dlls()
    {
        if (!OperatingSystem.IsWindows())
        {
            output.WriteLine("Not Windows: checked by CI windows-latest.");
            return;
        }
        var exe = Environment.GetEnvironmentVariable("NEXUS_SETUP_EXE");
        if (string.IsNullOrEmpty(exe))
        {
            var bin = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "Nexus.Setup", "bin"));
            exe = Directory.Exists(bin) ? Directory.EnumerateFiles(bin, "NexusPC-Setup.exe", SearchOption.AllDirectories).FirstOrDefault() : null;
        }
        if (exe is null || !File.Exists(exe))
        {
            Assert.False(Environment.GetEnvironmentVariable("GITHUB_ACTIONS") == "true" && Environment.GetEnvironmentVariable("NEXUS_SETUP_EXE") is not null,
                "NEXUS_SETUP_EXE is set but the file is missing");
            output.WriteLine("NexusPC-Setup.exe not built here: set NEXUS_SETUP_EXE.");
            return;
        }
        using var key = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Session Manager\KnownDLLs");
        Assert.NotNull(key);
        var known = key.GetValueNames().Select(n => key.GetValue(n) as string).OfType<string>().ToList();
        var imports = PeImports.Read(exe);
        output.WriteLine($"{exe}: {string.Join(", ", imports)}");
        var unsafeImports = PeImports.Unsafe(imports, known);
        Assert.True(unsafeImports.Count == 0, "imported DLLs outside KnownDLLs (planting in the exe folder): " + string.Join(", ", unsafeImports));
    }

    public void Dispose()
    {
        foreach (var path in _cleanup)
        {
            try
            {
                if (Directory.Exists(path))
                {
                    Directory.Delete(path, recursive: true);
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                // %TEMP% is cleaned by the runner
            }
        }
    }
}

/// <summary>Names in the import directory of a PE file (static imports only: delay-loaded DLLs are not loaded before Main).</summary>
internal static class PeImports
{
    public static IReadOnlyList<string> Read(string path)
    {
        using var stream = File.OpenRead(path);
        using var pe = new PEReader(stream);
        var headers = pe.PEHeaders;
        var directory = headers.PEHeader!.ImportTableDirectory;
        var names = new List<string>();
        if (directory.Size == 0)
        {
            return names;
        }
        var image = File.ReadAllBytes(path);
        int Offset(int rva)
        {
            foreach (var s in headers.SectionHeaders)
            {
                if (rva >= s.VirtualAddress && rva < s.VirtualAddress + Math.Max(s.VirtualSize, s.SizeOfRawData))
                {
                    return rva - s.VirtualAddress + s.PointerToRawData;
                }
            }
            throw new BadImageFormatException("RVA outside sections: " + rva);
        }
        for (var at = Offset(directory.RelativeVirtualAddress); ; at += 20)
        {
            var nameRva = BitConverter.ToInt32(image.AsSpan(at + 12, 4));
            if (nameRva == 0 && BitConverter.ToInt32(image.AsSpan(at, 4)) == 0)
            {
                break;
            }
            var start = Offset(nameRva);
            var end = Array.IndexOf(image, (byte)0, start);
            names.Add(Encoding.ASCII.GetString(image, start, end - start));
        }
        return names;
    }

    /// <summary>Imports that the loader could take from the exe's folder: not in KnownDLLs, not an API set, not ntdll.</summary>
    public static IReadOnlyList<string> Unsafe(IEnumerable<string> imports, IEnumerable<string> knownDlls)
    {
        var known = new HashSet<string>(knownDlls, StringComparer.OrdinalIgnoreCase) { "ntdll.dll", "kernelbase.dll" };
        return [.. imports.Where(i => !known.Contains(i)
            && !i.StartsWith("api-ms-win-", StringComparison.OrdinalIgnoreCase)
            && !i.StartsWith("ext-ms-win-", StringComparison.OrdinalIgnoreCase))];
    }
}

using System.Diagnostics;
using System.Runtime.Versioning;
using System.Security.Principal;
using Nexus.Core.Storage;
using Nexus.Setup;
using Nexus.Windows;
using Xunit;
using Xunit.Abstractions;

namespace Nexus.Tests;

/// <summary>
/// SETUP-SEC2: held installer file must be the very file Windows mapped (N-1), the log shown in the installer's own window
/// read from the file it writes (N-2, source test in SetupWizardTests), old fallback log folders removed only when trusted
/// (N-3). Decisions run on any OS; the rest on CI windows-latest (elevated).
/// </summary>
[Collection(nameof(DataDirectoryWindowsSerial))]
public sealed class SetupSec2Tests(ITestOutputHelper output) : IDisposable
{
    private const string Expected = @"C:\ProgramData\NexusPC-Setup-0123456789abcdef0123456789abcdef";
    private readonly List<string> _cleanup = [];

    // ---------------------------------------------------------------- N-1 identity decisions (any OS)

    private static (ulong, byte[])? Id(ulong volume, params byte[] tail)
    {
        var id = new byte[16];
        tail.CopyTo(id, 16 - tail.Length);
        return (volume, id);
    }

    [Fact]
    public void Same_file_needs_same_volume_and_same_non_zero_id()
    {
        Assert.True(ImageIdentity.Same(Id(7, 1, 2, 3), Id(7, 1, 2, 3)));
        Assert.False(ImageIdentity.Same(Id(7, 1, 2, 3), Id(8, 1, 2, 3)));
        Assert.False(ImageIdentity.Same(Id(7, 1, 2, 3), Id(7, 1, 2, 4)));
        Assert.False(ImageIdentity.Same(Id(7), Id(7))); // all-zero id: not known
        Assert.False(ImageIdentity.Same(null, Id(7, 1)));
        Assert.False(ImageIdentity.Same(Id(7, 1), null));
        Assert.False(ImageIdentity.Same(null, null));
        Assert.False(ImageIdentity.Same((7UL, new byte[] { 1 }), (7UL, new byte[] { 1 }))); // not a 128-bit id
    }

    [Theory]
    [InlineData(@"\Device\HarddiskVolume3\Users\me\Downloads\NexusPC-Setup.exe", true)]
    [InlineData(@"\device\harddiskvolume3\x.exe", true)]
    [InlineData(null, false)]
    [InlineData("", false)]
    [InlineData(@"\Device\", false)]
    [InlineData(@"C:\Users\me\Downloads\NexusPC-Setup.exe", false)]
    [InlineData(@"\??\C:\x.exe", false)]
    [InlineData(@"\Device\HarddiskVolume3\a\..\b.exe", false)]
    [InlineData(@"\Device\HarddiskVolume3\.\b.exe", false)]
    public void Only_an_nt_device_name_is_opened(string? path, bool ok) =>
        Assert.Equal(ok, ImageIdentity.IsNtDevicePath(path));

    // ---------------------------------------------------------------- N-2 viewer text (any OS)

    [Fact]
    public void Viewer_text_keeps_lines_and_masks_control_characters()
    {
        Assert.Equal("a\r\nb\tc\r\n", SetupLogPolicy.ForViewer("a\nb\tc\n", truncated: false));
        Assert.Equal("x\uFFFDy", SetupLogPolicy.ForViewer("x\u001by", truncated: false));
        Assert.StartsWith("…\r\n", SetupLogPolicy.ForViewer("tail", truncated: true), StringComparison.Ordinal);
    }

    // ---------------------------------------------------------------- N-3 cleanup decisions (any OS)

    [Theory]
    [InlineData("NexusPC-Setup-0123456789abcdef0123456789abcdef", true)]
    [InlineData("NexusPC-Setup", false)]
    [InlineData("NexusPC-Setup-0123456789ABCDEF0123456789ABCDEF", false)]
    [InlineData("NexusPC-Setup-0123456789abcdef0123456789abcde", false)]
    [InlineData("NexusPC-Setup-0123456789abcdef0123456789abcdef0", false)]
    [InlineData("NexusPC-Setup-0123456789abcdef0123456789abcdeg", false)]
    [InlineData("NexusPC-Setup-backup", false)]
    [InlineData(null, false)]
    public void Only_names_the_installer_makes_are_cleanup_candidates(string? name, bool ok) =>
        Assert.Equal(ok, SetupLogPolicy.IsFallbackFolderName(name));

    [Fact]
    public void Fallback_names_made_by_the_installer_are_recognized() =>
        Assert.True(SetupLogPolicy.IsFallbackFolderName(Path.GetFileName(SetupLogPolicy.FallbackFolder("PD", Guid.NewGuid()))));

    private static DataObjectState State(DataObjectKind kind = DataObjectKind.Directory, string? owner = DataDirectoryPolicy.Administrators,
        string path = Expected, uint attributes = 0x10, uint links = 1, bool isProtected = true, bool usersWrite = false) => new()
        {
            FullPath = path,
            Kind = kind,
            Attributes = attributes,
            LinkCount = links,
            FinalPath = path,
            OwnerSid = owner,
            DaclProtected = isProtected,
            Dacl =
            [
                new(DataDirectoryPolicy.LocalSystem, true, DataDirectoryPolicy.FullControl, 3),
                new(DataDirectoryPolicy.Administrators, true, DataDirectoryPolicy.FullControl, 3),
                new("S-1-5-32-545", true, usersWrite ? 0x1301BFu : 0x1200A9u, 3),
            ],
        };

    [Fact]
    public void Old_fallback_folder_is_removed_only_when_administrators_own_it_and_it_is_safe()
    {
        Assert.Null(SetupLogPolicy.CheckFallbackForRemoval(State(), Expected));
        Assert.Contains("not owned by Administrators", SetupLogPolicy.CheckFallbackForRemoval(State(owner: DataDirectoryPolicy.LocalSystem), Expected), StringComparison.Ordinal);
        Assert.Contains("untrusted owner", SetupLogPolicy.CheckFallbackForRemoval(State(owner: "S-1-5-21-1-2-3-1001"), Expected), StringComparison.Ordinal);
        Assert.Contains("reparse", SetupLogPolicy.CheckFallbackForRemoval(State(kind: DataObjectKind.ReparsePoint), Expected), StringComparison.Ordinal);
        Assert.Contains("reparse", SetupLogPolicy.CheckFallbackForRemoval(State(attributes: 0x410), Expected), StringComparison.Ordinal);
        Assert.Contains("inherits", SetupLogPolicy.CheckFallbackForRemoval(State(isProtected: false), Expected), StringComparison.Ordinal);
        Assert.Contains("write access", SetupLogPolicy.CheckFallbackForRemoval(State(usersWrite: true), Expected), StringComparison.Ordinal);
    }

    [Fact]
    public void Inside_an_old_fallback_folder_only_a_plain_log_file_is_deleted()
    {
        var log = Path.Join(Expected, SetupLogPolicy.FileName);
        Assert.Null(SetupLogPolicy.CheckFallbackFileForRemoval(State(DataObjectKind.File, path: log, attributes: 0x20, isProtected: false), log));
        var other = Path.Join(Expected, "other.txt");
        Assert.Contains("unexpected entry", SetupLogPolicy.CheckFallbackFileForRemoval(State(DataObjectKind.File, path: other, attributes: 0x20), other), StringComparison.Ordinal);
        Assert.Contains("hard links", SetupLogPolicy.CheckFallbackFileForRemoval(State(DataObjectKind.File, path: log, attributes: 0x20, links: 2), log), StringComparison.Ordinal);
        Assert.Contains("reparse", SetupLogPolicy.CheckFallbackFileForRemoval(State(DataObjectKind.ReparsePoint, path: log, attributes: 0x420), log), StringComparison.Ordinal);
        Assert.Contains("not a plain file", SetupLogPolicy.CheckFallbackFileForRemoval(State(DataObjectKind.Directory, path: log), log), StringComparison.Ordinal);
        Assert.Contains("not owned by Administrators", SetupLogPolicy.CheckFallbackFileForRemoval(State(DataObjectKind.File, path: log, attributes: 0x20, owner: DataDirectoryPolicy.LocalSystem), log), StringComparison.Ordinal);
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
        var folder = Path.Combine(Path.GetTempPath(), "nexus-sec2-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        _cleanup.Add(folder);
        using var open = new DataDirectoryFileSystem().Open(folder, DataAccess.Inspect);
        return open.State.FinalPath ?? folder;
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Running_exe_is_identified_by_its_file_id()
    {
        if (!OperatingSystem.IsWindows())
        {
            output.WriteLine("Not Windows: checked by CI windows-latest.");
            return;
        }
        using var process = Process.GetCurrentProcess();
        var module = process.MainModule!;
        var mapped = ProtectedFileCreation.MappedFileName(module.BaseAddress);
        Assert.True(ImageIdentity.IsNtDevicePath(mapped), mapped);
        using (var same = SelfImage.Open(module.FileName))
        {
            same.CheckLoadedModule(module.BaseAddress); // testhost matches itself
        }

        // A copy of the same exe: same headers, same contents, different file → refused by the file id.
        var copy = Path.Combine(TempFolder(), Path.GetFileName(module.FileName));
        File.Copy(module.FileName, copy);
        using var image = SelfImage.Open(copy);
        var error = Assert.Throws<InvalidOperationException>(() => image.CheckLoadedModule(module.BaseAddress));
        Assert.Contains("file id", error.Message, StringComparison.Ordinal);
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Viewer_reads_exactly_the_log_being_written_and_never_a_link()
    {
        if (!Elevated() || !OperatingSystem.IsWindows())
        {
            return;
        }
        var parent = TempFolder();
        var folder = Path.Combine(parent, "NexusPC-Setup");
        using (var stream = SetupLogFile.OpenIn(folder, mayExist: true, out var path))
        {
            stream.Write("line one\nline two\n"u8);
            Assert.Equal("line one\r\nline two\r\n", SetupLogFile.ReadBack(path, stream));
            var other = Path.Combine(parent, "other.log");
            File.WriteAllText(other, "planted");
            Assert.Throws<UnsafeInstallObjectException>(() => SetupLogFile.ReadBack(other, stream));
            var link = Path.Combine(parent, "link.log");
            File.CreateSymbolicLink(link, path); // points at the real log, but is not followed
            Assert.Throws<UnsafeInstallObjectException>(() => SetupLogFile.ReadBack(link, stream));
        }
    }

    [Fact]
    [SupportedOSPlatform("windows")]
    public void Cleanup_removes_only_trusted_old_fallback_folders()
    {
        if (!Elevated() || !OperatingSystem.IsWindows())
        {
            return;
        }
        var programData = TempFolder();
        string Fallback() => SetupLogPolicy.FallbackFolder(programData, Guid.NewGuid());

        var old = Fallback();
        SetupLogFile.OpenIn(old, mayExist: false, out _).Dispose();
        var current = Fallback();
        using var currentLog = SetupLogFile.OpenIn(current, mayExist: false, out _);
        var untrusted = Fallback();
        Directory.CreateDirectory(untrusted); // inherits %TEMP% access: not protected
        File.WriteAllText(Path.Join(untrusted, SetupLogPolicy.FileName), "someone else's");
        var target = Path.Combine(programData, "target");
        Directory.CreateDirectory(target);
        File.WriteAllText(Path.Combine(target, "keep.txt"), "keep");
        var junction = Fallback();
        Directory.CreateSymbolicLink(junction, target);
        var extra = Fallback();
        SetupLogFile.OpenIn(extra, mayExist: false, out _).Dispose();
        File.WriteAllText(Path.Join(extra, "other.txt"), "not a log");
        var otherName = Path.Combine(programData, "NexusPC-Setup-keep");
        SetupLogFile.OpenIn(otherName, mayExist: false, out _).Dispose();

        using var log = new StringWriter();
        SetupLogFile.RemoveOldFallbacks(programData, current, log);

        Assert.False(Directory.Exists(old), log.ToString());
        Assert.True(File.Exists(Path.Join(current, SetupLogPolicy.FileName)));
        Assert.True(File.Exists(Path.Join(untrusted, SetupLogPolicy.FileName)));
        Assert.True((File.GetAttributes(junction) & FileAttributes.ReparsePoint) != 0);
        Assert.Equal("keep", File.ReadAllText(Path.Combine(target, "keep.txt")));
        Assert.True(File.Exists(Path.Join(extra, "other.txt")));
        Assert.True(File.Exists(Path.Join(extra, SetupLogPolicy.FileName)));
        Assert.True(Directory.Exists(otherName));
        Assert.Contains("left as is", log.ToString(), StringComparison.Ordinal);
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

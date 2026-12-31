using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;
using Nexus.Core.Apps;
using Nexus.Core.Files;
using Nexus.Core.Protocol;
using Xunit;

namespace Nexus.Tests;

public sealed class FileNameTests
{
    [Theory]
    [InlineData("photo.jpg", "photo.jpg")]
    [InlineData("фото с отпуска.HEIC", "фото с отпуска.HEIC")]
    [InlineData("../../Windows/System32/evil.dll", "evil.dll")]
    [InlineData(@"C:\Users\Public\x.txt", "x.txt")]
    [InlineData("a<b>c:d\"e|f?g*.txt", "a_b_c_d_e_f_g_.txt")]
    [InlineData("report.txt:hidden", "report.txt_hidden")]
    [InlineData("con.txt", "_con.txt")]
    [InlineData("AUX", "_AUX")]
    [InlineData("COM1.tar.gz", "_COM1.tar.gz")]
    [InlineData("name.   ", "name")]
    [InlineData("...", "file")]
    [InlineData("", "file")]
    [InlineData("///", "file")]
    [InlineData("tab\there.txt", "tab_here.txt")]
    public void Sanitize(string input, string expected) => Assert.Equal(expected, FileNames.Sanitize(input));

    [Fact]
    public void Long_names_keep_their_extension()
    {
        var name = FileNames.Sanitize(new string('a', 300) + ".pdf");
        Assert.Equal(FileNames.MaxLength, name.Length);
        Assert.EndsWith(".pdf", name, StringComparison.Ordinal);
    }

    [Fact]
    public void Taken_names_get_a_number()
    {
        var taken = new HashSet<string> { "photo.jpg", "photo (2).jpg" };
        Assert.Equal("photo (3).jpg", FileNames.MakeUnique("photo.jpg", taken.Contains));
        Assert.Equal("notes", FileNames.MakeUnique("notes", taken.Contains));
    }
}

public sealed class SharedFolderTests : IDisposable
{
    private readonly string _root = Path.Combine(Path.GetTempPath(), "nexus-files-" + Guid.NewGuid().ToString("N"));
    private readonly FixedTimeProvider _time = new(new DateTimeOffset(2026, 11, 17, 12, 0, 0, TimeSpan.Zero));
    private long _free = long.MaxValue / 2;
    private readonly SharedFolder _folder;

    public SharedFolderTests() => _folder = new SharedFolder(Shared, Partial, _time, _ => _free);

    private string Shared => Path.Combine(_root, "shared");

    private string Partial => Path.Combine(_root, "partial");

    public void Dispose()
    {
        if (Directory.Exists(_root))
        {
            Directory.Delete(_root, recursive: true);
        }
    }

    private static string Sha(byte[] data) => Convert.ToHexStringLower(SHA256.HashData(data));

    private static byte[] Bytes(int length) => [.. Enumerable.Range(0, length).Select(i => (byte)(i * 7))];

    private SharedFileInfo Upload(string name, byte[] data, int chunk = 1000)
    {
        var (id, offset) = _folder.Begin(new FileUploadBeginPayload(name, data.Length, Sha(data)));
        while (offset < data.Length)
        {
            var part = data[(int)offset..(int)Math.Min(data.Length, offset + chunk)];
            offset = _folder.Chunk(new FileUploadChunkPayload(id, offset, part));
        }
        return _folder.Finish(id);
    }

    [Fact]
    public void Upload_in_chunks_arrives_intact_and_is_listed()
    {
        var data = Bytes(5500);
        string? received = null;
        _folder.Received += (_, path) => received = path;

        var info = Upload("photo.jpg", data);

        Assert.Equal("photo.jpg", info.Name);
        Assert.Equal(data, File.ReadAllBytes(Path.Combine(Shared, "photo.jpg")));
        Assert.Equal(Path.Combine(Shared, "photo.jpg"), received);
        Assert.Empty(Directory.GetFiles(Partial));
        Assert.Equal(["photo.jpg"], _folder.List().Select(f => f.Name));
    }

    [Fact]
    public void Same_name_twice_does_not_overwrite()
    {
        Upload("photo.jpg", Bytes(10));
        Assert.Equal("photo (2).jpg", Upload("photo.jpg", Bytes(20)).Name);
        Assert.Equal(10, new FileInfo(Path.Combine(Shared, "photo.jpg")).Length);
    }

    [Fact]
    public void Name_with_a_path_lands_in_the_shared_folder_only()
    {
        Assert.Equal("evil.exe", Upload(@"..\..\Startup\evil.exe", Bytes(10)).Name);
        Assert.True(File.Exists(Path.Combine(Shared, "evil.exe")));
        Assert.Single(Directory.GetFiles(_root, "*", SearchOption.AllDirectories));
    }

    [Fact]
    public void Interrupted_upload_resumes_where_it_stopped()
    {
        var data = Bytes(3000);
        var (first, _) = _folder.Begin(new FileUploadBeginPayload("video.mp4", data.Length, Sha(data)));
        _folder.Chunk(new FileUploadChunkPayload(first, 0, data[..1200]));

        // Connection lost; the phone starts again with the same file.
        var (second, offset) = _folder.Begin(new FileUploadBeginPayload("video.mp4", data.Length, Sha(data)));
        Assert.Equal(1200, offset);
        _folder.Chunk(new FileUploadChunkPayload(second, 1200, data[1200..]));
        _folder.Finish(second);
        Assert.Equal(data, File.ReadAllBytes(Path.Combine(Shared, "video.mp4")));
    }

    [Fact]
    public void Wrong_offset_and_too_much_data_are_refused()
    {
        var data = Bytes(100);
        var (id, _) = _folder.Begin(new FileUploadBeginPayload("a.bin", data.Length, Sha(data)));
        Assert.Equal(ErrorCodes.FilesOffsetMismatch, Assert.Throws<SharedFolderException>(() => _folder.Chunk(new FileUploadChunkPayload(id, 50, data[..10]))).Code);
        Assert.Equal(ErrorCodes.InvalidPayload, Assert.Throws<SharedFolderException>(() => _folder.Chunk(new FileUploadChunkPayload(id, 0, Bytes(101)))).Code);
        Assert.Equal(ErrorCodes.FilesOffsetMismatch, Assert.Throws<SharedFolderException>(() => _folder.Finish(id)).Code);
    }

    [Fact]
    public void Corrupted_upload_is_discarded()
    {
        var data = Bytes(100);
        var (id, _) = _folder.Begin(new FileUploadBeginPayload("a.bin", data.Length, Sha(Bytes(99).Append((byte)1).ToArray())));
        _folder.Chunk(new FileUploadChunkPayload(id, 0, data));
        Assert.Equal(ErrorCodes.FilesHashMismatch, Assert.Throws<SharedFolderException>(() => _folder.Finish(id)).Code);
        Assert.Empty(Directory.GetFiles(Shared));
        Assert.Empty(Directory.GetFiles(Partial));
    }

    [Fact]
    public void Cancel_removes_the_partial_file()
    {
        var data = Bytes(100);
        var (id, _) = _folder.Begin(new FileUploadBeginPayload("a.bin", data.Length, Sha(data)));
        _folder.Chunk(new FileUploadChunkPayload(id, 0, data[..10]));
        _folder.Cancel(id);
        Assert.Empty(Directory.GetFiles(Partial));
        Assert.Equal(ErrorCodes.FilesUploadNotFound, Assert.Throws<SharedFolderException>(() => _folder.Finish(id)).Code);
    }

    [Fact]
    public void Not_enough_disk_space_is_refused_up_front()
    {
        _free = SharedFolder.SpaceReserveBytes + 50;
        Assert.Equal(ErrorCodes.FilesNoSpace, Assert.Throws<SharedFolderException>(() => _folder.Begin(new FileUploadBeginPayload("big.iso", 100, new string('a', 64)))).Code);
    }

    [Fact]
    public void Download_reads_parts_and_hash_matches()
    {
        var data = Bytes(2500);
        File.WriteAllBytes(Path.Combine(Shared, "report.pdf"), data);
        var (first, size) = _folder.Read(new FileReadPayload("report.pdf", 0, 1000));
        var (last, _) = _folder.Read(new FileReadPayload("report.pdf", 2000, 1000));
        Assert.Equal(2500, size);
        Assert.Equal(data[..1000], first);
        Assert.Equal(data[2000..], last);
        Assert.Equal(Sha(data), _folder.Hash("report.pdf").Sha256);
    }

    [Fact]
    public void Deleted_shared_folder_is_made_again_and_listed_as_empty()
    {
        Upload("old.txt", Bytes(10));
        Directory.Delete(Shared, recursive: true);

        Assert.Empty(_folder.List());
        Assert.True(Directory.Exists(Shared));

        Directory.Delete(Shared);
        Assert.Equal(ErrorCodes.FilesNotFound, Assert.Throws<SharedFolderException>(() => _folder.Read(new FileReadPayload("old.txt", 0, 10))).Code);
        Directory.Delete(Shared);
        Assert.Equal(ErrorCodes.FilesNotFound, Assert.Throws<SharedFolderException>(() => _folder.Hash("old.txt")).Code);
    }

    [Fact]
    public void Upload_finishes_after_the_shared_folder_was_deleted()
    {
        var data = Bytes(100);
        var (id, _) = _folder.Begin(new FileUploadBeginPayload("a.bin", data.Length, Sha(data)));
        _folder.Chunk(new FileUploadChunkPayload(id, 0, data));
        Directory.Delete(Shared);

        Assert.Equal("a.bin", _folder.Finish(id).Name);
        Assert.Equal(data, File.ReadAllBytes(Path.Combine(Shared, "a.bin")));
    }

    [Fact]
    public void Shared_folder_that_cannot_be_made_again_is_a_disk_error()
    {
        Directory.Delete(Shared);
        File.WriteAllText(Shared, "in the way");

        Assert.ThrowsAny<IOException>(() => _folder.List());
    }

    [Fact]
    public void Only_plain_files_in_the_folder_can_be_read()
    {
        Directory.CreateDirectory(Path.Combine(Shared, "sub"));
        File.WriteAllText(Path.Combine(Shared, "sub", "inner.txt"), "x");
        File.WriteAllText(Path.Combine(_root, "outside.txt"), "secret");
        File.WriteAllText(Path.Combine(Shared, "visible.txt"), "ok");

        Assert.Equal(["visible.txt"], _folder.List().Select(f => f.Name));
        foreach (var name in new[] { "sub", "inner.txt", "../outside.txt", "missing.txt", "VISIBLE.TXT" })
        {
            Assert.Equal(ErrorCodes.FilesNotFound, Assert.Throws<SharedFolderException>(() => _folder.Read(new FileReadPayload(name, 0, 10))).Code);
        }
    }

    [Fact]
    public void Symbolic_links_are_never_followed()
    {
        File.WriteAllText(Path.Combine(_root, "outside.txt"), "secret");
        try
        {
            File.CreateSymbolicLink(Path.Combine(Shared, "link.txt"), Path.Combine(_root, "outside.txt"));
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return; // creating links needs a privilege on Windows
        }
        Assert.Empty(_folder.List());
        Assert.Throws<SharedFolderException>(() => _folder.Read(new FileReadPayload("link.txt", 0, 10)));
    }

    [Fact]
    public void Stale_partial_uploads_are_cleaned_on_start()
    {
        var old = Path.Combine(Partial, new string('b', 64) + ".part");
        File.WriteAllBytes(old, [1, 2, 3]);
        File.SetLastWriteTimeUtc(old, _time.Now.UtcDateTime - TimeSpan.FromDays(8));
        var fresh = Path.Combine(Partial, new string('c', 64) + ".part");
        File.WriteAllBytes(fresh, [1]);
        File.SetLastWriteTimeUtc(fresh, _time.Now.UtcDateTime - TimeSpan.FromDays(1));

        _ = new SharedFolder(Shared, Partial, _time, _ => _free);
        Assert.False(File.Exists(old));
        Assert.True(File.Exists(fresh));
    }
}

/// <summary>AUDIT-FULL-1: uploads never use the last 256 MB of the disk. The free space here falls with what is written.</summary>
public sealed class SharedFolderSpaceTests : IDisposable
{
    private const long Reserve = SharedFolder.SpaceReserveBytes;

    private readonly string _root = Path.Combine(Path.GetTempPath(), "nexus-space-" + Guid.NewGuid().ToString("N"));
    private readonly FixedTimeProvider _time = new(new DateTimeOffset(2026, 12, 22, 12, 0, 0, TimeSpan.Zero));
    private long _capacity; // what the disk could still take if the uploads were empty
    private long _lowest = long.MaxValue;

    public void Dispose() => Directory.Delete(_root, recursive: true);

    private string Shared => Path.Combine(_root, "shared");

    private string Partial => Path.Combine(_root, "partial");

    private long Free(string _)
    {
        var free = Interlocked.Read(ref _capacity) - new DirectoryInfo(_root).EnumerateFiles("*", SearchOption.AllDirectories).Sum(f => f.Length);
        return free;
    }

    private SharedFolder New() => new(Shared, Partial, _time, Free);

    private static byte[] Bytes(int length, int seed) => [.. Enumerable.Range(0, length).Select(i => (byte)((i * 7) + seed))];

    private static FileUploadBeginPayload Begin(string name, byte[] data) => new(name, data.Length, Convert.ToHexStringLower(SHA256.HashData(data)));

    private static string? Code(Action action) => Assert.Throws<SharedFolderException>(action).Code;

    [Fact]
    public void Upload_stops_at_the_reserve_and_goes_on_when_there_is_space_again()
    {
        var folder = New();
        var data = Bytes(5000, 1);
        _capacity = Reserve + 5000;
        var (id, _) = folder.Begin(Begin("a.bin", data));
        folder.Chunk(new FileUploadChunkPayload(id, 0, data[..1000]));
        _capacity -= 2500; // another program takes space between two parts
        long offset = 1000;
        Assert.Equal(ErrorCodes.FilesNoSpace, Code(() =>
        {
            while (offset < data.Length)
            {
                offset = folder.Chunk(new FileUploadChunkPayload(id, offset, data[(int)offset..(int)(offset + 1000)]));
            }
        }));
        Assert.Equal(2000, offset);
        Assert.True(Free("") >= Reserve);
        Assert.Equal(data[..2000], File.ReadAllBytes(Assert.Single(Directory.GetFiles(Partial))));

        _capacity += 2500;
        while (offset < data.Length)
        {
            offset = folder.Chunk(new FileUploadChunkPayload(id, offset, data[(int)offset..(int)(offset + 1000)]));
        }
        Assert.Equal("a.bin", folder.Finish(id).Name); // checks the SHA-256
        Assert.Equal(data, File.ReadAllBytes(Path.Combine(Shared, "a.bin")));
        Assert.Equal(Reserve, Free(""));
    }

    [Fact]
    public void Two_uploads_that_fit_only_one_at_a_time()
    {
        var folder = New();
        byte[] a = Bytes(3000, 1), b = Bytes(3000, 2);
        _capacity = Reserve + 5000;
        var (first, _) = folder.Begin(Begin("a.bin", a));
        folder.Begin(Begin("a.bin", a)); // the same file under a second id is counted once
        Assert.Equal(ErrorCodes.FilesNoSpace, Code(() => folder.Begin(Begin("b.bin", b))));
        Assert.Single(Directory.GetFiles(Partial));
        folder.Begin(Begin("small.bin", Bytes(2000, 3)));
        folder.Chunk(new FileUploadChunkPayload(first, 0, a[..1000])); // both the space and the rest shrink
        Assert.Equal(ErrorCodes.FilesNoSpace, Code(() => folder.Begin(Begin("b.bin", b))));

        _time.Now += SharedFolder.ActiveFor - TimeSpan.FromSeconds(1);
        Assert.Equal(ErrorCodes.FilesNoSpace, Code(() => folder.Begin(Begin("b.bin", b))));
        _time.Now += TimeSpan.FromSeconds(1);
        folder.Begin(Begin("b.bin", b));
    }

    [Fact]
    public void Resuming_needs_space_only_for_the_rest()
    {
        var data = Bytes(3000, 1);
        var folder = New();
        _capacity = Reserve + 3000;
        var (first, _) = folder.Begin(Begin("a.bin", data));
        folder.Chunk(new FileUploadChunkPayload(first, 0, data[..2000]));
        Assert.Equal(Reserve + 1000, Free(""));
        var again = New(); // the tray was restarted
        var (id, offset) = again.Begin(Begin("a.bin", data));
        Assert.Equal(2000, offset);
        again.Chunk(new FileUploadChunkPayload(id, 2000, data[2000..]));
        again.Finish(id);
    }

    [Fact]
    public async Task Parallel_parts_never_touch_the_reserve()
    {
        _capacity = long.MaxValue / 2;
        var folder = new SharedFolder(Shared, Partial, _time, path =>
        {
            var free = Free(path);
            _lowest = Math.Min(_lowest, free);
            return free;
        });
        var uploads = Enumerable.Range(0, 6).Select(i =>
        {
            var data = Bytes(50_000, i);
            return (Data: data, folder.Begin(Begin($"{i}.bin", data)).UploadId);
        }).ToList();
        Interlocked.Exchange(ref _capacity, Reserve + 100_500); // room for two of the six
        await Task.WhenAll(uploads.Select(u => Task.Run(() =>
        {
            try
            {
                for (var offset = 0; offset < u.Data.Length; offset += 1000)
                {
                    folder.Chunk(new FileUploadChunkPayload(u.UploadId, offset, u.Data[offset..(offset + 1000)]));
                }
            }
            catch (SharedFolderException ex) when (ex.Code == ErrorCodes.FilesNoSpace)
            {
            }
        })));
        Assert.InRange(Free(""), Reserve, Reserve + 999); // used up to the last part that fits, not further
        Assert.True(_lowest >= Reserve);
    }

    [Fact]
    public void A_write_that_runs_out_of_space_is_undone()
    {
        _capacity = long.MaxValue / 2;
        var full = false;
        var folder = new SharedFolder(Shared, Partial, _time, Free)
        {
            OpenPart = path => new FaultyStream(path, FileMode.Append, FileAccess.Write, (_, _, _) => full ? FaultyAuditFiles.NoSpace() : null),
        };
        var data = Bytes(3000, 1);
        var (id, _) = folder.Begin(Begin("a.bin", data));
        folder.Chunk(new FileUploadChunkPayload(id, 0, data[..1000]));
        full = true;
        Assert.Equal(ErrorCodes.FilesNoSpace, Code(() => folder.Chunk(new FileUploadChunkPayload(id, 1000, data[1000..]))));
        Assert.Equal(1000, new FileInfo(Assert.Single(Directory.GetFiles(Partial))).Length);
        full = false;
        folder.Chunk(new FileUploadChunkPayload(id, 1000, data[1000..]));
        folder.Finish(id);
        Assert.Equal(data, File.ReadAllBytes(Path.Combine(Shared, "a.bin")));
    }

    [Theory]
    [InlineData(@"D:\", true)]
    [InlineData(@"c:\", false)]
    [InlineData(@"\\server\share", false)]
    public void Another_target_disk_needs_space_for_the_copy(string targetRoot, bool checkedThere)
    {
        var targetFree = Reserve + 99;
        var folder = new SharedFolder(Shared, Partial, _time, path => path == Shared ? targetFree : long.MaxValue / 2)
        {
            VolumeRoot = path => path == Shared ? targetRoot : @"C:\",
        };
        var data = Bytes(100, 1);
        var (id, _) = folder.Begin(Begin("a.bin", data));
        folder.Chunk(new FileUploadChunkPayload(id, 0, data));
        if (checkedThere)
        {
            Assert.Equal(ErrorCodes.FilesNoSpace, Code(() => folder.Finish(id)));
            Assert.Single(Directory.GetFiles(Partial));
            targetFree++;
        }
        folder.Finish(id);
        Assert.Equal(data, File.ReadAllBytes(Path.Combine(Shared, "a.bin")));
    }
}

public sealed class FileParserTests
{
    private static string? Error(string type, string json)
    {
        Assert.True(CommandCatalog.V1.TryGet(type, out var spec));
        return spec.ParsePayload(JsonElement.Parse(json)).Error;
    }

    [Theory]
    [InlineData("files.upload.begin", """{"name":"a.jpg","size":-1,"sha256":"%"}""")]
    [InlineData("files.upload.begin", """{"name":"a.jpg","size":10,"sha256":"ABCDEF"}""")]
    [InlineData("files.upload.begin", """{"name":"","size":10,"sha256":"0000000000000000000000000000000000000000000000000000000000000000"}""")]
    [InlineData("files.upload.chunk", """{"uploadId":"x","offset":0,"data":"AAAA"}""")]
    [InlineData("files.upload.chunk", """{"uploadId":"6f3c3f0e-3d0e-4c4e-9a43-6f0f2b1c9d11","offset":-5,"data":"AAAA"}""")]
    [InlineData("files.upload.chunk", """{"uploadId":"6f3c3f0e-3d0e-4c4e-9a43-6f0f2b1c9d11","offset":0,"data":"***"}""")]
    [InlineData("files.read", """{"name":"../secret.txt","offset":0,"length":10}""")]
    [InlineData("files.read", """{"name":"C:secret.txt","offset":0,"length":10}""")]
    [InlineData("files.read", """{"name":"a.txt","offset":0,"length":524289}""")]
    [InlineData("files.hash", """{"name":".."}""")]
    [InlineData("clipboard.set", """{"text":""}""")]
    public void Rejects(string type, string json) => Assert.NotNull(Error(type, json));

    [Fact]
    public void A_full_size_chunk_is_accepted()
    {
        var json = JsonSerializer.Serialize(new { uploadId = Guid.NewGuid().ToString("D"), offset = 0, data = Convert.ToBase64String(new byte[SharedFolder.MaxChunkBytes]) });
        Assert.Null(Error("files.upload.chunk", json));
        var tooBig = JsonSerializer.Serialize(new { uploadId = Guid.NewGuid().ToString("D"), offset = 0, data = Convert.ToBase64String(new byte[SharedFolder.MaxChunkBytes + 1]) });
        Assert.NotNull(Error("files.upload.chunk", tooBig));
    }
}

public sealed class TrayClipboardTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "nexus-clip-" + Guid.NewGuid().ToString("N"));
    private readonly FakeDesktop _desktop = new();
    private readonly TrayCommandHandler _handler;
    private readonly List<string> _notices = [];

    public TrayClipboardTests()
    {
        _handler = new TrayCommandHandler(new UserAppStore(_dir), _desktop);
        _handler.ActionPerformed += (_, text) => _notices.Add(text);
    }

    public void Dispose()
    {
        if (Directory.Exists(_dir))
        {
            Directory.Delete(_dir, recursive: true);
        }
    }

    [Fact]
    public async Task Set_then_get_and_the_pc_owner_sees_both()
    {
        Assert.True((await _handler.HandleAsync("clipboard.set", new JsonObject { ["text"] = "Привет с iPhone" }, default)).Ok);
        Assert.Equal("Привет с iPhone", _desktop.Clipboard);
        var get = await _handler.HandleAsync("clipboard.get", [], default);
        Assert.Equal("Привет с iPhone", get.Result!["text"]!.GetValue<string>());
        Assert.Equal(2, _notices.Count);
    }

    [Fact]
    public async Task Clipboard_without_text_returns_null()
    {
        var get = await _handler.HandleAsync("clipboard.get", [], default);
        Assert.True(get.Ok);
        Assert.Null(get.Result!["text"]);
    }

    [Fact]
    public async Task Files_without_a_shared_folder_fail_cleanly()
    {
        var result = await _handler.HandleAsync("files.list", [], default);
        Assert.Equal(ErrorCodes.FilesFailed, result.ErrorCode);
    }
}

public sealed class FileProtocolTests : IAsyncLifetime
{
    private AgentTestHost _host = null!;

    public async Task InitializeAsync() => _host = await AgentTestHost.StartAsync();

    public async Task DisposeAsync()
    {
        await _host.DisposeAsync();
        AgentTestHost.DeleteDirectory(_host.DataDirectory);
    }

    [Fact]
    public async Task Phone_sends_a_file_and_downloads_it_back_through_the_agent()
    {
        await using var tray = await _host.ConnectTrayAsync();
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;

        Assert.Equal(ErrorCodes.PermissionDenied, (await client.RequestAsync("files.list")).ErrorCode());
        Assert.Equal(ErrorCodes.PermissionDenied, (await client.RequestAsync("clipboard.get")).ErrorCode());
        _host.Services.Devices.SetPermissions(deviceId, Nexus.Core.Security.Permissions.DefaultAfterPairing | Nexus.Core.Security.Permission.Files | Nexus.Core.Security.Permission.Clipboard);

        // 1.2 MB: three chunks, the first two full size (exercises the 1 MiB message limit).
        var data = new byte[1_200_000];
        new Random(7).NextBytes(data);
        var sha = Convert.ToHexStringLower(SHA256.HashData(data));
        var begin = await client.RequestAsync("files.upload.begin", new JsonObject { ["name"] = "video.mp4", ["size"] = data.Length, ["sha256"] = sha });
        Assert.True(begin.IsOk(), begin.ToJsonString());
        var id = begin["payload"]!["uploadId"]!.GetValue<string>();
        long offset = 0;
        while (offset < data.Length)
        {
            var part = data[(int)offset..(int)Math.Min(data.Length, offset + SharedFolder.MaxChunkBytes)];
            var chunk = await client.RequestAsync("files.upload.chunk", new JsonObject { ["uploadId"] = id, ["offset"] = offset, ["data"] = Convert.ToBase64String(part) });
            Assert.True(chunk.IsOk(), chunk.ToJsonString());
            offset = chunk["payload"]!["received"]!.GetValue<long>();
        }
        var finish = await client.RequestAsync("files.upload.finish", new JsonObject { ["uploadId"] = id });
        Assert.True(finish.IsOk(), finish.ToJsonString());
        Assert.Equal("video.mp4", finish["payload"]!["name"]!.GetValue<string>());

        var list = await client.RequestAsync("files.list");
        Assert.Equal("video.mp4", list["payload"]!["files"]![0]!["name"]!.GetValue<string>());

        var back = new List<byte>();
        var eof = false;
        while (!eof)
        {
            var read = await client.RequestAsync("files.read", new JsonObject { ["name"] = "video.mp4", ["offset"] = back.Count, ["length"] = SharedFolder.MaxChunkBytes });
            Assert.True(read.IsOk(), read.ToJsonString()[..Math.Min(300, read.ToJsonString().Length)]);
            back.AddRange(Convert.FromBase64String(read["payload"]!["data"]!.GetValue<string>()));
            eof = read["payload"]!["eof"]!.GetValue<bool>();
        }
        Assert.Equal(data, back.ToArray());
        var hash = await client.RequestAsync("files.hash", new JsonObject { ["name"] = "video.mp4" });
        Assert.Equal(sha, hash["payload"]!["sha256"]!.GetValue<string>());

        Assert.True((await client.RequestAsync("clipboard.set", new JsonObject { ["text"] = "ссылка" })).IsOk());
        Assert.Equal("ссылка", (await client.RequestAsync("clipboard.get"))["payload"]!["text"]!.GetValue<string>());
    }

    [Fact]
    public async Task Large_messages_are_refused_before_authentication()
    {
        await using var client = await _host.ConnectAsync();
        var response = await client.RequestAsync("system.hello", new JsonObject { ["padding"] = new string('x', 70_000) });
        Assert.Equal(ErrorCodes.TooLarge, response.ErrorCode());
    }
}

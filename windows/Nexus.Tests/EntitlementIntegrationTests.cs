using System.Text.Json.Nodes;
using Nexus.Core.Entitlements;
using Nexus.Core.Protocol;

namespace Nexus.Tests;

/// <summary>E7: plan checks on a real agent (TLS WebSocket), with the fixture's test keys injected through the host options.</summary>
public sealed class EntitlementIntegrationTests : IAsyncLifetime
{
    private AgentTestHost _host = null!;
    private System.Text.Json.JsonDocument _doc = null!;
    private FakeEntitlementClock _clock = null!;

    public async Task InitializeAsync()
    {
        _doc = EntitlementVerifierTests.Fixture();
        _clock = new FakeEntitlementClock(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        _host = await AgentTestHost.StartAsync(entitlementTrust: EntitlementVerifierTests.TestTrust(_doc), entitlementClock: _clock);
    }

    public async Task DisposeAsync()
    {
        await _host.DisposeAsync();
        AgentTestHost.DeleteDirectory(_host.DataDirectory);
        _doc.Dispose();
    }

    private string ProToken(long iat) =>
        EntitlementVerifierTests.Sign(_doc, EntitlementVerifierTests.Payload(_host.PcId, iat, iat + 86_400, iat + 86_400 + 604_800));

    private static JsonObject History(string range) => new() { ["range"] = range };

    [Fact]
    public async Task Hello_before_login_has_no_plan_fields_and_after_login_has_them()
    {
        await using (var anonymous = await _host.ConnectAsync())
        {
            var before = await anonymous.RequestAsync("system.hello");
            Assert.Null(before["payload"]!["plan"]);
            Assert.Null(before["payload"]!["features"]);
            Assert.Null(before["payload"]!["entitlementState"]);
            Assert.Contains("entitlements.v1", before["payload"]!["capabilities"]!.AsArray().Select(n => n!.GetValue<string>()));
            Assert.Equal(ErrorCodes.AuthRequired, (await anonymous.RequestAsync("account.refresh")).ErrorCode());
        }
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        var hello = (await client.RequestAsync("system.hello"))["payload"]!;
        Assert.Equal("free", hello["plan"]!.GetValue<string>());
        Assert.Equal("none", hello["entitlementState"]!.GetValue<string>());
        Assert.Empty(hello["features"]!.AsArray());
        Assert.Null(hello["validUntil"]);
        Assert.Null(hello["sub"]);
        Assert.Null(hello["email"]);
        Assert.Null(hello["accountId"]);
    }

    [Fact]
    public async Task Pro_command_follows_the_token_through_active_grace_and_expiry()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;

        var refused = await client.RequestAsync("metrics.history", History("1h"));
        Assert.Equal(ErrorCodes.PlanRequired, refused.ErrorCode());
        Assert.Equal(PlanPolicy.MonitoringExtended, refused["error"]!["details"]!["feature"]!.GetValue<string>());
        Assert.Equal("none", refused["error"]!["details"]!["state"]!.GetValue<string>());
        Assert.True((await client.RequestAsync("metrics.history", History("10m"))).IsOk()); // Free

        Assert.True(_host.Services.Entitlements.Accept(ProToken(_clock.Wall)).Ok);
        Assert.True((await client.RequestAsync("metrics.history", History("1h"))).IsOk());
        var hello = (await client.RequestAsync("system.hello"))["payload"]!;
        Assert.Equal("pro", hello["plan"]!.GetValue<string>());
        Assert.Equal("active", hello["entitlementState"]!.GetValue<string>());
        Assert.NotNull(hello["validUntil"]);

        _clock.Pass(86_400 + 60);
        Assert.True((await client.RequestAsync("metrics.history", History("24h"))).IsOk());
        Assert.Equal("grace", (await client.RequestAsync("system.hello"))["payload"]!["entitlementState"]!.GetValue<string>());

        _clock.Pass(604_800);
        var expired = await client.RequestAsync("metrics.history", History("1h"));
        Assert.Equal(ErrorCodes.PlanRequired, expired.ErrorCode());
        Assert.Equal("expired", expired["error"]!["details"]!["state"]!.GetValue<string>());
    }

    [Fact]
    public void Triggered_rules_need_pro_and_are_skipped_without_it()
    {
        var rule = new Nexus.Core.Automation.AutomationDefinition("r1", "Rule", true,
            new Nexus.Core.Automation.AutomationTrigger(Nexus.Core.Automation.TriggerKind.PcStarted), null,
            [new Nexus.Core.Automation.AutomationAction("rgbProfile", Id: "gaming")], null);
        Assert.Equal([PlanPolicy.Automations, PlanPolicy.RgbSync], PlanPolicy.RequiredFor(rule));
        var automations = _host.Services.Automations!;
        Assert.Equal(PlanPolicy.Automations, automations.MissingPlanFeature(rule));
        Assert.True(_host.Services.Entitlements.Accept(EntitlementVerifierTests.Sign(_doc, EntitlementVerifierTests.Payload(
            _host.PcId, _clock.Wall, _clock.Wall + 3600, _clock.Wall + 3600, features: "\"automations\""))).Ok);
        Assert.Equal(PlanPolicy.RgbSync, automations.MissingPlanFeature(rule));
        _clock.Pass(3601);
        Assert.Equal(PlanPolicy.Automations, automations.MissingPlanFeature(rule));    }

    [Fact]
    public async Task Manual_run_needs_the_plan_features_of_its_actions_but_upsert_still_saves()
    {
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        _host.Services.Devices.SetPermissions(deviceId, Nexus.Core.Security.Permissions.DefaultAfterPairing | Nexus.Core.Security.Permission.Automation);
        Assert.True(_host.Services.Entitlements.Accept(EntitlementVerifierTests.Sign(_doc, EntitlementVerifierTests.Payload(
            _host.PcId, _clock.Wall, _clock.Wall + 3600, _clock.Wall + 3600, features: "\"automations\""))).Ok);

        var upsert = new JsonObject
        {
            ["automation"] = JsonNode.Parse("""{"id":"play","name":"Play","trigger":{"type":"time","time":"20:00"},"actions":[{"type":"profile","profileId":"gaming"}]}"""),
        };
        var saved = await client.RequestAsync("automations.upsert", upsert);
        Assert.True(saved.IsOk(), saved.ToJsonString()); // saved; no warning field exists in the protocol (ENT-2b)
        Assert.Null(saved["payload"]!["warning"]);

        var refused = await client.RequestAsync("automations.run", new JsonObject { ["automationId"] = "play" });
        Assert.Equal(ErrorCodes.PlanRequired, refused.ErrorCode());
        Assert.Equal(PlanPolicy.Profiles, refused["error"]!["details"]!["feature"]!.GetValue<string>());
        Assert.Equal("active", refused["error"]!["details"]!["state"]!.GetValue<string>());
    }

    [Fact]
    public async Task Refund_revokes_pro_at_once_but_keeps_the_rule()
    {
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        _host.Services.Devices.SetPermissions(deviceId, Nexus.Core.Security.Permissions.DefaultAfterPairing | Nexus.Core.Security.Permission.Automation);
        Assert.True(_host.Services.Entitlements.Accept(ProToken(_clock.Wall)).Ok);
        Assert.True((await client.RequestAsync("metrics.history", History("1h"))).IsOk());

        var upsert = new JsonObject
        {
            ["automation"] = JsonNode.Parse("""{"id":"night","name":"Night","trigger":{"type":"time","time":"23:00"},"actions":[{"type":"rgbProfile","profileId":"gaming"}]}"""),
        };
        var saved = await client.RequestAsync("automations.upsert", upsert);
        Assert.True(saved.IsOk(), saved.ToJsonString());
        var automations = _host.Services.Automations!;
        var rule = Assert.Single(automations.Rules, r => r.Id == "night");
        Assert.Null(automations.MissingPlanFeature(rule));

        // Refund: the account server answers state "revoked"; the agent drops to Free at once, without grace.
        _host.Services.Entitlements.MarkRevoked();
        var refresh = await client.RequestAsync("account.refresh");
        Assert.True(refresh.IsOk(), refresh.ToJsonString());
        Assert.Equal("revoked", refresh["payload"]!["entitlementState"]!.GetValue<string>());

        var refused = await client.RequestAsync("metrics.history", History("1h"));
        Assert.Equal(ErrorCodes.PlanRequired, refused.ErrorCode());
        Assert.Equal("revoked", refused["error"]!["details"]!["state"]!.GetValue<string>());
        Assert.Equal(PlanPolicy.Automations, automations.MissingPlanFeature(rule)); // triggers skip the rule
        Assert.Contains(automations.Rules, r => r.Id == "night"); // the rule itself is kept
        Assert.True((await client.RequestAsync("metrics.history", History("10m"))).IsOk()); // Free still works
    }

    [Fact]
    public async Task Device_without_permission_gets_permission_denied_not_plan_required()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        // automation is never granted at pairing; plan is missing too.
        var response = await client.RequestAsync("automations.delete", new JsonObject { ["automationId"] = "x" });
        Assert.Equal(ErrorCodes.PermissionDenied, response.ErrorCode());
    }

    [Fact]
    public async Task Screen_video_needs_its_feature_but_jpeg_frames_stay_free()
    {
        var (client, deviceId, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        _host.Services.Devices.SetPermissions(deviceId, Nexus.Core.Security.Permissions.DefaultAfterPairing | Nexus.Core.Security.Permission.Screen);

        var refused = await client.RequestAsync("screen.video", new JsonObject { ["maxWidth"] = 960 });
        Assert.Equal(ErrorCodes.PlanRequired, refused.ErrorCode());
        Assert.Equal("screen.video", refused["error"]!["details"]!["feature"]!.GetValue<string>());
        foreach (var free in new[] { "screen.start", "screen.frame", "screen.stop" })
        {
            Assert.NotEqual(ErrorCodes.PlanRequired, (await client.RequestAsync(free)).ErrorCode());
        }

        Assert.True(_host.Services.Entitlements.Accept(EntitlementVerifierTests.Sign(_doc, EntitlementVerifierTests.Payload(
            _host.PcId, _clock.Wall, _clock.Wall + 3600, _clock.Wall + 3600, features: "\"screen.video\""))).Ok);
        Assert.NotEqual(ErrorCodes.PlanRequired, (await client.RequestAsync("screen.video", new JsonObject { ["maxWidth"] = 960 })).ErrorCode());
    }

    [Fact]
    public async Task Without_pinned_keys_screen_video_is_never_refused_by_plan()
    {
        await using var host = await AgentTestHost.StartAsync();
        try
        {
            var (client, deviceId, key) = await host.PairedClientAsync();
            await using var _ = client;
            using var __ = key;
            host.Services.Devices.SetPermissions(deviceId, Nexus.Core.Security.Permissions.DefaultAfterPairing | Nexus.Core.Security.Permission.Screen);
            Assert.False(host.Services.Entitlements.Enforced);
            Assert.NotEqual(ErrorCodes.PlanRequired, (await client.RequestAsync("screen.video", new JsonObject { ["maxWidth"] = 960 })).ErrorCode());
        }
        finally
        {
            AgentTestHost.DeleteDirectory(host.DataDirectory);
        }
    }

    [Fact]
    public async Task Free_commands_work_without_a_token()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        Assert.True((await client.RequestAsync("pc.status")).IsOk());
        Assert.True((await client.RequestAsync("metrics.snapshot")).IsOk());
        Assert.True((await client.RequestAsync("power.cancel")).IsOk());
        Assert.True((await client.RequestAsync("rgb.status")).IsOk());
    }

    [Fact]
    public async Task Account_refresh_answers_local_state_and_is_rate_limited_per_pc()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        var first = await client.RequestAsync("account.refresh");
        Assert.True(first.IsOk(), first.ToJsonString());
        Assert.Equal("none", first["payload"]!["entitlementState"]!.GetValue<string>());
        var second = await client.RequestAsync("account.refresh");
        Assert.Equal(ErrorCodes.RateLimited, second.ErrorCode());
        Assert.InRange(second["error"]!["details"]!["retryAfter"]!.GetValue<int>(), 1, 60);
    }

    [Fact]
    public async Task Entitlement_token_is_not_accepted_in_auth()
    {
        await using var client = await _host.ConnectAsync();
        var token = ProToken(_clock.Wall);
        var begin = await client.RequestAsync("auth.begin", new JsonObject { ["deviceId"] = Guid.NewGuid().ToString("D") });
        Assert.True(begin.IsOk());
        var prove = await client.RequestAsync("auth.prove", new JsonObject { ["signature"] = token });
        Assert.False(prove.IsOk());
        Assert.False((await client.RequestAsync("system.hello"))["payload"]!["authenticated"]!.GetValue<bool>());
        Assert.Equal(EntitlementState.None, _host.Services.Entitlements.Current.State);
    }

    [Fact]
    public async Task State_survives_a_restart_and_the_file_is_private()
    {
        Assert.True(_host.Services.Entitlements.Accept(ProToken(_clock.Wall)).Ok);
        var dir = _host.DataDirectory;
        var path = Path.Combine(dir, Nexus.Agent.Storage.EntitlementFileStore.FileName);
        Assert.True(File.Exists(path));
        Assert.True(Nexus.Agent.Storage.EntitlementFileStore.IsTrusted(path));
        await _host.DisposeAsync();
        _host = await AgentTestHost.StartAsync(dataDirectory: dir, entitlementTrust: EntitlementVerifierTests.TestTrust(_doc), entitlementClock: _clock);
        Assert.Equal(EntitlementState.Active, _host.Services.Entitlements.Current.State);
    }

    [Fact]
    public async Task Untrusted_state_file_is_deleted_and_counts_as_no_token()
    {
        Assert.True(_host.Services.Entitlements.Accept(ProToken(_clock.Wall)).Ok);
        var dir = _host.DataDirectory;
        await _host.DisposeAsync();
        var path = Path.Combine(dir, Nexus.Agent.Storage.EntitlementFileStore.FileName);
        if (OperatingSystem.IsWindows())
        {
            var info = new FileInfo(path);
            var security = System.IO.FileSystemAclExtensions.GetAccessControl(info);
            security.AddAccessRule(new System.Security.AccessControl.FileSystemAccessRule(
                new System.Security.Principal.SecurityIdentifier(System.Security.Principal.WellKnownSidType.BuiltinAdministratorsSid, null), // trusted by the folder check, but not SYSTEM-only
                System.Security.AccessControl.FileSystemRights.Write, System.Security.AccessControl.AccessControlType.Allow));
            System.IO.FileSystemAclExtensions.SetAccessControl(info, security);
        }
        else
        {
            File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.OtherWrite);
        }
        _host = await AgentTestHost.StartAsync(dataDirectory: dir, entitlementTrust: EntitlementVerifierTests.TestTrust(_doc), entitlementClock: _clock);
        Assert.Equal(EntitlementState.None, _host.Services.Entitlements.Current.State);
        Assert.False(File.Exists(path) && !Nexus.Agent.Storage.EntitlementFileStore.IsTrusted(path));
    }

    // ---- ENT-SAVE-1: entitlement.json cannot be written ----

    /// <summary>
    /// A folder in place of entitlement.json.tmp can be neither deleted nor written as a file, on any OS: every save of
    /// the real store fails until the folder is gone.
    /// </summary>
    private static DirectoryInfo BlockSaves(string dataDirectory) =>
        Directory.CreateDirectory(Path.Combine(dataDirectory, Nexus.Agent.Storage.EntitlementFileStore.FileName + ".tmp"));

    [Fact]
    public async Task Pro_works_while_the_state_cannot_be_saved_and_the_file_follows_later()
    {
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        var entitlements = _host.Services.Entitlements;
        var token = ProToken(_clock.Wall);
        Assert.True(entitlements.Accept(token).Ok);
        var blocker = BlockSaves(_host.DataDirectory);

        _clock.Pass(601); // the next use of the plan saves the state and fails
        var hello = await client.RequestAsync("system.hello");
        Assert.True(hello.IsOk(), hello.ToJsonString());
        Assert.Equal("pro", hello["payload"]!["plan"]!.GetValue<string>());
        Assert.NotNull(entitlements.SaveError);
        _clock.Pass(60);
        var history = await client.RequestAsync("metrics.history", History("1h"));
        Assert.True(history.IsOk(), history.ToJsonString());

        // The step the hosted loop makes every minute, on the agent's own tracker: an exception here would stop the agent.
        using var loop = new Nexus.Agent.Server.EntitlementLoop(entitlements,
            Microsoft.Extensions.Logging.Abstractions.NullLogger<Nexus.Agent.Server.EntitlementLoop>.Instance);
        _clock.Pass(60);
        loop.Tick();
        Assert.NotNull(entitlements.SaveError);
        await using (var another = await _host.ConnectAsync())
        {
            Assert.True((await another.RequestAsync("system.hello")).IsOk()); // the agent still takes connections
        }

        blocker.Delete();
        _clock.Pass(60);
        loop.Tick();
        Assert.Null(entitlements.SaveError);
        var saved = new Nexus.Agent.Storage.EntitlementFileStore(_host.DataDirectory).Load();
        Assert.Equal((token, _clock.Wall), (saved?.Token, saved?.LastSeen));
    }

    [Fact]
    public async Task Agent_stops_and_starts_with_the_saved_plan_when_the_temporary_file_cannot_be_deleted()
    {
        Assert.True(_host.Services.Entitlements.Accept(ProToken(_clock.Wall)).Ok);
        var dir = _host.DataDirectory;
        BlockSaves(dir);
        await _host.DisposeAsync(); // the hosted loop's last save fails: stopping must not throw
        _host = await AgentTestHost.StartAsync(dataDirectory: dir, entitlementTrust: EntitlementVerifierTests.TestTrust(_doc), entitlementClock: _clock);
        Assert.Equal((EntitlementState.Active, "pro"), (_host.Services.Entitlements.Current.State, _host.Services.Entitlements.Current.Plan));
        var (client, _, key) = await _host.PairedClientAsync();
        await using var _ = client;
        using var __ = key;
        var history = await client.RequestAsync("metrics.history", History("1h"));
        Assert.True(history.IsOk(), history.ToJsonString());
    }

    [Fact]
    public async Task Stopping_the_agent_saves_the_state_through_the_hosted_loop()
    {
        Assert.True(_host.Services.Entitlements.Accept(ProToken(_clock.Wall)).Ok);
        _clock.Pass(120); // less than SaveInterval: only the save on stop writes it
        var dir = _host.DataDirectory;
        await _host.DisposeAsync();
        var saved = new Nexus.Agent.Storage.EntitlementFileStore(dir).Load();
        _host = await AgentTestHost.StartAsync(dataDirectory: dir, entitlementTrust: EntitlementVerifierTests.TestTrust(_doc), entitlementClock: _clock);
        Assert.Equal((_clock.Wall, 120_000L), (saved?.LastSeen, saved?.UptimeMs));
    }

    [Fact]
    public void Untrusted_state_file_that_cannot_be_deleted_is_not_read_and_does_not_throw()
    {
        var dir = Directory.CreateTempSubdirectory("nexus-ent-").FullName;
        var path = Path.Combine(dir, Nexus.Agent.Storage.EntitlementFileStore.FileName);
        File.WriteAllText(path, """{"v":1,"maxIat":7}""");
        FileStream? held = null;
        try
        {
            if (OperatingSystem.IsWindows())
            {
                held = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read); // no FileShare.Delete: deleting fails
            }
            else
            {
                File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.OtherWrite);
                File.SetUnixFileMode(dir, UnixFileMode.UserRead | UnixFileMode.UserExecute); // deleting fails, except for root
            }
            var store = new Nexus.Agent.Storage.EntitlementFileStore(dir);
            Assert.Null(store.Load());
            Assert.True(store.DiscardedUntrusted);
            if (OperatingSystem.IsWindows() || !Environment.IsPrivilegedProcess)
            {
                Assert.True(File.Exists(path)); // the deletion really failed
            }
        }
        finally
        {
            held?.Dispose();
            if (!OperatingSystem.IsWindows())
            {
                File.SetUnixFileMode(dir, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
            }
            Directory.Delete(dir, recursive: true);
        }
    }
}

using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Nexus.Core.Entitlements;

namespace Nexus.Tests;

/// <summary>ENT-2: the agent-side token check against shared/protocol/fixtures/entitlements.v1.json.</summary>
public class EntitlementVerifierTests
{
    internal static JsonDocument Fixture() => Shared.Load("fixtures/entitlements.v1.json");

    internal static EntitlementTrust TestTrust(JsonDocument doc)
    {
        var keys = doc.RootElement.GetProperty("keys").EnumerateArray().Select(k => new EntitlementKey(
            k.GetProperty("kid").GetString()!,
            k.GetProperty("alg").GetString() == "ES256" ? EntitlementAlgorithm.Es256 : EntitlementAlgorithm.Unsupported,
            k.GetProperty("publicKey").ValueKind == JsonValueKind.String ? Convert.FromBase64String(k.GetProperty("publicKey").GetString()!) : null));
        var revoked = doc.RootElement.GetProperty("revokedKids").EnumerateArray().Select(r => r.GetString()!);
        return new EntitlementTrust(keys, revoked, doc.RootElement.GetProperty("context").GetProperty("issuer").GetString()!);
    }

    internal static Guid PcId(JsonDocument doc) => Guid.Parse(doc.RootElement.GetProperty("context").GetProperty("pcId").GetString()!);

    internal static long Now(JsonDocument doc) => doc.RootElement.GetProperty("context").GetProperty("now").GetInt64();

    internal static string Token(JsonDocument doc, string name) =>
        doc.RootElement.GetProperty("cases").EnumerateArray().Single(c => c.GetProperty("name").GetString() == name).GetProperty("token").GetString()!;

    /// <summary>Signs a payload with the fixture's test-only private key.</summary>
    internal static string Sign(JsonDocument doc, string payloadJson, string kid = "test-es256-a")
    {
        var key = doc.RootElement.GetProperty("keys").EnumerateArray().Single(k => k.GetProperty("kid").GetString() == "test-es256-a");
        using var ecdsa = ECDsa.Create();
        ecdsa.ImportPkcs8PrivateKey(Convert.FromBase64String(key.GetProperty("privateKeyTestOnly").GetString()!), out _);
        var segment = B64(Encoding.UTF8.GetBytes(payloadJson));
        var signature = ecdsa.SignData(Encoding.ASCII.GetBytes(kid + "." + segment), HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        return kid + "." + segment + "." + B64(signature);
    }

    internal static string Payload(Guid pcId, long iat, long exp, long grace, string plan = "pro", string features = "\"automations\",\"profiles\",\"rgb.sync\",\"monitoring.extended\"") =>
        $"{{\"v\":1,\"typ\":\"nexus-ent+v1\",\"iss\":\"nexus-test-issuer\",\"aud\":\"nexus-agent\",\"sub\":\"s-1\",\"pcId\":\"{pcId:D}\",\"plan\":\"{plan}\",\"features\":[{features}],\"iat\":{iat},\"exp\":{exp},\"graceUntil\":{grace},\"jti\":\"{Guid.NewGuid():D}\"}}";

    private static string B64(byte[] b) => Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    [Fact]
    public void Every_fixture_case_gives_its_expected_result()
    {
        using var doc = Fixture();
        var verifier = new EntitlementVerifier(TestTrust(doc));
        var cases = doc.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Assert.True(cases.Count >= 50);
        foreach (var c in cases)
        {
            var name = c.GetProperty("name").GetString();
            var result = verifier.Verify(c.GetProperty("token").GetString(), PcId(doc), Now(doc));
            var expect = c.GetProperty("expect");
            if (expect.GetProperty("ok").GetBoolean())
            {
                Assert.True(result.Ok, $"{name}: {result.Reason}");
            }
            else
            {
                Assert.Equal((name, expect.GetProperty("reason").GetString()), (name, result.Reason));
            }
        }
    }

    [Fact]
    public void Token_of_4097_characters_is_format_before_anything_else()
    {
        using var doc = Fixture();
        var verifier = new EntitlementVerifier(TestTrust(doc));
        var f1 = "test-es256-a." + new string('A', 3997) + "." + new string('A', 86);
        Assert.Equal(4097, f1.Length);
        Assert.Equal(EntitlementReason.Format, verifier.Verify(f1, PcId(doc), Now(doc)).Reason);
        // Even a revoked kid is not looked at: length is first.
        Assert.Equal(EntitlementReason.Format, verifier.Verify("test-es256-revoked." + new string('A', 3992) + "." + new string('A', 86), PcId(doc), Now(doc)).Reason);
    }

    [Fact]
    public void A_signed_token_of_exactly_4096_characters_is_accepted()
    {
        using var doc = Fixture();
        var now = Now(doc);
        var json = Payload(PcId(doc), now - 60, now + 3600, now + 7200);
        // 12 (kid) + 1 + 3996 (2997 payload bytes) + 1 + 86 = 4096. Whitespace is allowed by strict JSON.
        var padded = json.Insert(1, new string(' ', 2997 - Encoding.UTF8.GetByteCount(json)));
        var token = Sign(doc, padded);
        Assert.Equal(4096, token.Length);
        Assert.True(new EntitlementVerifier(TestTrust(doc)).Verify(token, PcId(doc), now).Ok);
        Assert.Equal(EntitlementReason.Format, new EntitlementVerifier(TestTrust(doc)).Verify(token + "A", PcId(doc), now).Reason);
    }

    [Fact]
    public void Kid_is_compared_ordinal_case_sensitive()
    {
        using var doc = Fixture();
        var verifier = new EntitlementVerifier(TestTrust(doc));
        var token = Token(doc, "valid pro token");
        Assert.True(verifier.Verify(token, PcId(doc), Now(doc)).Ok);
        Assert.Equal(EntitlementReason.UnknownKid, verifier.Verify("Test-ES256-A" + token["test-es256-a".Length..], PcId(doc), Now(doc)).Reason);
    }

    [Fact]
    public void Release_table_has_no_test_keys_and_refuses_every_token_as_unknown_kid()
    {
        using var doc = Fixture();
        var testKeys = doc.RootElement.GetProperty("keys").EnumerateArray()
            .Where(k => k.GetProperty("publicKey").ValueKind == JsonValueKind.String)
            .Select(k => k.GetProperty("publicKey").GetString()!).ToList();
        Assert.DoesNotContain(PinnedEntitlementKeys.Keys, k => k.Kid.StartsWith("test-", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(PinnedEntitlementKeys.Trust.Keys.Keys, k => k.StartsWith("test-", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(PinnedEntitlementKeys.Keys, k => k.SubjectPublicKeyInfo is { } spki && testKeys.Contains(Convert.ToBase64String(spki)));
        Assert.DoesNotContain(PinnedEntitlementKeys.RevokedKids, k => k.StartsWith("test-", StringComparison.OrdinalIgnoreCase));
        Assert.NotEqual("nexus-test-issuer", PinnedEntitlementKeys.Issuer);
        var verifier = new EntitlementVerifier(PinnedEntitlementKeys.Trust);
        Assert.Equal(EntitlementReason.UnknownKid, verifier.Verify(Token(doc, "valid pro token"), PcId(doc), Now(doc)).Reason);
        Assert.True(PinnedEntitlementKeys.Trust.IsConfigured);
    }

    [Fact]
    public void Plan_checks_are_on_only_with_a_usable_es256_p256_key_and_a_real_issuer()
    {
        using var p256 = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        using var p384 = ECDsa.Create(ECCurve.NamedCurves.nistP384);
        var good = new EntitlementKey("k1", EntitlementAlgorithm.Es256, p256.ExportSubjectPublicKeyInfo());
        const string issuer = "nexus-test-issuer";

        Assert.True(new EntitlementTrust([good], [], issuer).IsConfigured);
        using (var doc = Fixture())
        {
            Assert.True(TestTrust(doc).IsConfigured);
        }
        Assert.False(new EntitlementTrust([], [], issuer).IsConfigured);
        Assert.False(new EntitlementTrust([good], [], PinnedEntitlementKeys.UnsetIssuer).IsConfigured); // placeholder issuer
        Assert.False(new EntitlementTrust([good], ["k1"], issuer).IsConfigured); // only key revoked
        Assert.False(new EntitlementTrust([good with { Algorithm = EntitlementAlgorithm.Unsupported }], [], issuer).IsConfigured);
        Assert.False(new EntitlementTrust([good with { SubjectPublicKeyInfo = null }], [], issuer).IsConfigured);
        Assert.False(new EntitlementTrust([good with { SubjectPublicKeyInfo = [1, 2, 3] }], [], issuer).IsConfigured);
        Assert.False(new EntitlementTrust([good with { SubjectPublicKeyInfo = p384.ExportSubjectPublicKeyInfo() }], [], issuer).IsConfigured);
        // One usable key among unusable ones is enough.
        Assert.True(new EntitlementTrust([good with { Kid = "old" }, good with { Kid = "bad", SubjectPublicKeyInfo = null }, good with { Kid = "k2" }], ["old"], issuer).IsConfigured);
    }

    [Fact]
    public void Unset_trust_does_not_enforce_plans()
    {
        var trust = new EntitlementTrust([], [], PinnedEntitlementKeys.UnsetIssuer);
        Assert.False(trust.IsConfigured);
        Assert.False(new EntitlementTracker(new EntitlementVerifier(trust), Guid.NewGuid(), new MemoryEntitlementStore(), new FakeEntitlementClock(1_800_000_000)).Enforced);
    }

    [Fact]
    public void Pinned_trust_enforces_plans_in_every_build()
    {
        var trust = PinnedEntitlementKeys.Trust;
        Assert.True(trust.IsConfigured);
        var tracker = new EntitlementTracker(new EntitlementVerifier(trust), Guid.NewGuid(), new MemoryEntitlementStore(), new FakeEntitlementClock(1_800_000_000));
        Assert.True(tracker.Enforced);
        // No token: Free, not an error.
        Assert.Equal(EntitlementState.None, tracker.Current.State);
    }

    [Fact]
    public void Pinned_table_is_one_working_and_two_spare_es256_p256_keys_with_the_neutral_issuer()
    {
        Assert.Equal("nexus-pc-entitlements", PinnedEntitlementKeys.Issuer);
        Assert.Equal("nexus-pc-entitlements", PinnedEntitlementKeys.Trust.Issuer);
        Assert.NotEqual(PinnedEntitlementKeys.UnsetIssuer, PinnedEntitlementKeys.Issuer);
        Assert.Empty(PinnedEntitlementKeys.RevokedKids);
        Assert.Equal(["ent-2026-12", "ent-spare-a", "ent-spare-b"], PinnedEntitlementKeys.Keys.Select(k => k.Kid));
        Assert.Equal(3, PinnedEntitlementKeys.Trust.Keys.Count);
        Assert.Equal(3, PinnedEntitlementKeys.Keys.Select(k => k.Kid).Distinct(StringComparer.Ordinal).Count());
        Assert.Equal(3, PinnedEntitlementKeys.Keys.Select(k => Convert.ToBase64String(k.SubjectPublicKeyInfo!)).Distinct().Count());
        Assert.DoesNotContain(PinnedEntitlementKeys.Trust.Keys.Keys, k => k == "ent-2026-11");
        const string oldSpki = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE3n0RlJ9YbptSLR6c6DQcl9g1P9qEMtnlHIDHSoiIe5DYZXJPUGi5u78lQ67tNajkJc2xaSC6Xz8HStMqFP0aDA==";
        foreach (var key in PinnedEntitlementKeys.Keys)
        {
            Assert.False(key.Kid.StartsWith("test-", StringComparison.OrdinalIgnoreCase));
            Assert.Equal(EntitlementAlgorithm.Es256, key.Algorithm);
            Assert.NotEqual(oldSpki, Convert.ToBase64String(key.SubjectPublicKeyInfo!));
            using var ec = ECDsa.Create();
            ec.ImportSubjectPublicKeyInfo(key.SubjectPublicKeyInfo, out var read);
            Assert.Equal(key.SubjectPublicKeyInfo!.Length, read);
            Assert.Equal(256, ec.KeySize);
            Assert.Equal("1.2.840.10045.3.1.7", ec.ExportParameters(false).Curve.Oid.Value);
            Assert.Same(key, PinnedEntitlementKeys.Trust.Keys[key.Kid]);
        }
    }

    [Fact]
    public void Token_with_the_production_issuer_verifies_against_a_test_trust_with_that_issuer()
    {
        using var doc = Fixture();
        var now = Now(doc);
        var payload = Payload(PcId(doc), now - 60, now + 3600, now + 7200)
            .Replace("\"iss\":\"nexus-test-issuer\"", "\"iss\":\"nexus-pc-entitlements\"", StringComparison.Ordinal);
        var token = Sign(doc, payload);
        var test = TestTrust(doc);
        var prodIssuer = new EntitlementTrust(test.Keys.Values, test.RevokedKids, PinnedEntitlementKeys.Issuer);
        Assert.True(new EntitlementVerifier(prodIssuer).Verify(token, PcId(doc), now).Ok);
        Assert.Equal(EntitlementReason.Issuer, new EntitlementVerifier(test).Verify(token, PcId(doc), now).Reason);
        // Test keys are never in the pinned table.
        Assert.Equal(EntitlementReason.UnknownKid, new EntitlementVerifier(PinnedEntitlementKeys.Trust).Verify(token, PcId(doc), now).Reason);
    }

    [Theory]
    [InlineData("profiles.run", null, PlanPolicy.Profiles)]
    [InlineData("rgb.apply", null, PlanPolicy.RgbSync)]
    [InlineData("rgb.profiles.apply", null, PlanPolicy.RgbSync)]
    [InlineData("automations.upsert", null, PlanPolicy.Automations)]
    [InlineData("automations.run", null, PlanPolicy.Automations)]
    [InlineData("metrics.history", "1h", PlanPolicy.MonitoringExtended)]
    [InlineData("metrics.history", "24h", PlanPolicy.MonitoringExtended)]
    [InlineData("metrics.history", "10m", null)]
    [InlineData("automations.list", null, null)]
    [InlineData("rgb.status", null, null)]
    [InlineData("power.shutdown", null, null)]
    [InlineData("input.move", null, null)]
    [InlineData("screen.video", null, PlanPolicy.ScreenVideo)]
    [InlineData("screen.start", null, null)]
    [InlineData("screen.frame", null, null)]
    [InlineData("screen.stop", null, null)]
    [InlineData("clipboard.get", null, null)]
    [InlineData("clipboard.set", null, null)]
    [InlineData("power.restart", null, null)]
    [InlineData("power.sleep", null, null)]
    [InlineData("history.list", null, null)]
    [InlineData("files.read", null, null)]
    [InlineData("account.refresh", null, null)]
    [InlineData("auth.prove", null, null)]
    public void Command_to_feature_matrix(string type, string? range, string? feature) =>
        Assert.Equal(feature, PlanPolicy.RequiredFeature(type, range));

    [Fact]
    public void Feature_ids_match_the_protocol_pattern()
    {
        Assert.All(PlanPolicy.ProFeatures.Append(PlanPolicy.Files), f => Assert.True(PlanPolicy.IsFeatureId(f), f));
    }
}

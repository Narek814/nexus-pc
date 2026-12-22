using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.Extensions.Logging;
using Nexus.Agent.Account;
using Nexus.Agent.Admin;
using Nexus.Agent.Security;
using Nexus.Core.Entitlements;
using Nexus.Core.Protocol;

namespace Nexus.Tests;

/// <summary>Collects every formatted log line (to prove secrets never reach the log).</summary>
internal sealed class CapturingLogger : ILogger
{
    public List<string> Lines { get; } = [];

    public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;

    public bool IsEnabled(LogLevel logLevel) => true;

    public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
    {
        lock (Lines)
        {
            Lines.Add(formatter(state, exception) + (exception is null ? "" : " " + exception));
        }
    }
}

/// <summary>Test sealer: reversible XOR so the file on disk is not the plain token (DPAPI itself is Windows only).</summary>
internal sealed class XorProtector : IRefreshProtector
{
    public byte[] Protect(byte[] plain) => [.. plain.Select(b => (byte)(b ^ 0x5A))];

    public byte[] Unprotect(byte[] sealedBytes) => Protect(sealedBytes);
}

/// <summary>
/// Fake account server (Edge Functions pc-login-start/poll, pc-token): checks headers, the signed string and the
/// P1363 signature with the PC key, fresh nonce per request; rotation is derive(old) and idempotent.
/// </summary>
internal sealed class FakeAccountServer : HttpMessageHandler
{
    private readonly Func<long, string> _issue;
    private readonly HashSet<string> _nonces = new(StringComparer.Ordinal);
    private byte[]? _spki;

    public FakeAccountServer(Func<long, string> issue) => _issue = issue;

    public const string AnonKey = "anon-test-key";
    public string DeviceCode { get; } = B64u(RandomNumberGenerator.GetBytes(32));
    public string UserCode { get; } = "ABCD2345";
    public List<(string Function, JsonObject Body)> Requests { get; } = [];
    /// <summary>Polls answered pending before ok.</summary>
    public int PendingPolls { get; set; } = 1;
    public JsonNode? StartRebind { get; set; }
    /// <summary>Sends "rebind": null (a JsonNode cannot hold a JSON null itself).</summary>
    public bool StartRebindNull { get; set; }
    /// <summary>Refresh tokens the server still accepts: old → new.</summary>
    public Dictionary<string, string> Rotations { get; } = new(StringComparer.Ordinal);
    public string? CurrentRefresh { get; private set; }
    /// <summary>Next pc-token answers are lost this many times (processed, then the connection drops).</summary>
    public int LoseTokenAnswers { get; set; }
    /// <summary>pc-token requests never reach the server (the host name is not resolved): nothing is rotated.</summary>
    public bool NoNetwork { get; set; }
    public string? TokenError { get; set; }
    /// <summary>HTTP status for <see cref="TokenError"/> (default: 429 for rate.limited, else 401).</summary>
    public HttpStatusCode? TokenStatus { get; set; }
    public string? PollError { get; set; }
    public int TokenRetryAfter { get; set; } = 3600;
    public string EntitlementState { get; set; } = "active";
    public List<string> Issued { get; } = [];
    /// <summary>Runs after pc-token rotated the refresh token and before its answer leaves: holds or breaks the answer.</summary>
    public Func<Task>? BeforeTokenAnswer { get; set; }
    /// <summary>Like <see cref="TokenError"/>, but answered after <see cref="BeforeTokenAnswer"/>.</summary>
    public string? TokenErrorAfterHold { get; set; }

    /// <summary>As after a finished sign-in; returns the refresh token the PC would have on disk.</summary>
    public string SignedInAs(byte[] spki)
    {
        _spki = spki;
        return CurrentRefresh = B64u(RandomNumberGenerator.GetBytes(32));
    }

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        Assert.Equal(HttpMethod.Post, request.Method);
        Assert.Equal(AnonKey, request.Headers.GetValues("apikey").Single());
        Assert.Equal("Bearer " + AnonKey, request.Headers.Authorization!.ToString());
        Assert.Equal("application/json", request.Content!.Headers.ContentType!.MediaType);
        var function = request.RequestUri!.AbsolutePath.Split('/')[^1];
        Assert.StartsWith("/functions/v1/", request.RequestUri.AbsolutePath, StringComparison.Ordinal);
        var body = JsonNode.Parse(await request.Content.ReadAsStringAsync(cancellationToken))!.AsObject();
        lock (Requests)
        {
            Requests.Add((function, body));
        }
        var nonce = body["nonce"]!.GetValue<string>();
        Assert.InRange(FromB64u(nonce).Length, 16, 32);
        Assert.True(_nonces.Add(nonce), "nonce reused");
        var pcId = Guid.ParseExact(body["pcId"]!.GetValue<string>(), "D");
        Assert.Equal(body["pcId"]!.GetValue<string>(), body["pcId"]!.GetValue<string>().ToLowerInvariant());
        var ts = body["ts"]!.GetValue<long>();
        string signed;
        switch (function)
        {
            case "pc-login-start":
                Assert.Equal(["pcId", "spki", "name", "nonce", "ts", "sig"], body.Select(p => p.Key));
                _spki = FromB64u(body["spki"]!.GetValue<string>());
                Assert.Equal(pcId, Nexus.Core.Security.PcIdDerivation.FromSpki(_spki));
                signed = PcLoginStrings.Start(pcId, body["spki"]!.GetValue<string>(), body["name"]!.GetValue<string>(), nonce, ts);
                break;
            case "pc-login-poll":
                Assert.Equal(["pcId", "deviceCode", "nonce", "ts", "sig"], body.Select(p => p.Key));
                signed = PcLoginStrings.Consume(pcId, body["deviceCode"]!.GetValue<string>(), nonce, ts);
                break;
            case "pc-token":
                Assert.Equal(["pcId", "refreshToken", "nonce", "ts", "sig"], body.Select(p => p.Key));
                signed = PcLoginStrings.Refresh(pcId, body["refreshToken"]!.GetValue<string>(), nonce, ts);
                break;
            default:
                return Answer(HttpStatusCode.NotFound, new JsonObject { ["error"] = "bad.request" });
        }
        using (var key = ECDsa.Create())
        {
            key.ImportSubjectPublicKeyInfo(_spki!, out _);
            Assert.True(key.VerifyData(Encoding.ASCII.GetBytes(signed), FromB64u(body["sig"]!.GetValue<string>()),
                HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation), "bad signature for " + function);
        }
        switch (function)
        {
            case "pc-login-start":
                var started = new JsonObject { ["deviceCode"] = DeviceCode, ["userCode"] = UserCode, ["expiresIn"] = 300, ["interval"] = 5 };
                if (StartRebind is not null)
                {
                    started["rebind"] = StartRebind.DeepClone();
                }
                else if (StartRebindNull)
                {
                    started["rebind"] = null;
                }
                return Answer(HttpStatusCode.OK, started);
            case "pc-login-poll":
                Assert.Equal(DeviceCode, body["deviceCode"]!.GetValue<string>());
                if (PollError is { } pollError)
                {
                    var refusal = new JsonObject { ["error"] = pollError };
                    if (pollError is "slow_down" or "rate.limited")
                    {
                        refusal["retryAfter"] = 10;
                    }
                    return Answer(HttpStatusCode.TooManyRequests, refusal);
                }
                if (PendingPolls-- > 0)
                {
                    return Answer(HttpStatusCode.Accepted, new JsonObject { ["error"] = "pending" });
                }
                CurrentRefresh = B64u(RandomNumberGenerator.GetBytes(32));
                return Answer(HttpStatusCode.OK, Grant(CurrentRefresh));
            default:
                if (NoNetwork)
                {
                    throw new HttpRequestException(HttpRequestError.NameResolutionError, "no such host");
                }
                if (TokenError is { } error)
                {
                    var refused = new JsonObject { ["error"] = error };
                    if (error == "rate.limited")
                    {
                        refused["retryAfter"] = TokenRetryAfter;
                    }
                    return Answer(TokenStatus ?? (error == "rate.limited" ? HttpStatusCode.TooManyRequests : HttpStatusCode.Unauthorized), refused);
                }
                var old = body["refreshToken"]!.GetValue<string>();
                if (!Rotations.TryGetValue(old, out var fresh))
                {
                    if (old != CurrentRefresh)
                    {
                        return Answer(HttpStatusCode.Unauthorized, new JsonObject { ["error"] = "reuse.detected" });
                    }
                    fresh = B64u(SHA256.HashData(Encoding.ASCII.GetBytes("derive|" + old)));
                    Rotations[old] = fresh; // a repeat with the same old token gets the same new one
                    CurrentRefresh = fresh;
                }
                if (BeforeTokenAnswer is { } before)
                {
                    await before().WaitAsync(cancellationToken); // a cancelled request loses the answer, as on a real connection
                }
                if (TokenErrorAfterHold is { } late)
                {
                    return Answer(HttpStatusCode.Unauthorized, new JsonObject { ["error"] = late });
                }
                if (LoseTokenAnswers > 0)
                {
                    LoseTokenAnswers--;
                    throw new HttpRequestException("connection reset");
                }
                return Answer(HttpStatusCode.OK, Grant(fresh));
        }
    }

    private JsonObject Grant(string refresh)
    {
        var token = _issue(Issued.Count);
        Issued.Add(token);
        return new JsonObject { ["refreshToken"] = refresh, ["entitlement"] = token, ["entitlementState"] = EntitlementState };
    }

    private static HttpResponseMessage Answer(HttpStatusCode status, JsonObject body)
    {
        var response = new HttpResponseMessage(status) { Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json") };
        return response;
    }

    internal static string B64u(byte[] b) => Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    internal static byte[] FromB64u(string s)
    {
        var t = s.Replace('-', '+').Replace('_', '/');
        return Convert.FromBase64String(t + new string('=', (4 - t.Length % 4) % 4));
    }
}

/// <summary>E4-4: the service's client of the account server, with a fake HTTP server.</summary>
public sealed partial class AccountClientTests : IDisposable
{
    private static readonly AccountServerConfig Server = AccountServerConfig.ForTests(new Uri("https://accounts.test/"), FakeAccountServer.AnonKey);
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "nexus-account-" + Guid.NewGuid().ToString("N"));
    private readonly System.Text.Json.JsonDocument _doc = EntitlementVerifierTests.Fixture();
    private readonly FakeEntitlementClock _clock;
    private readonly FixedTimeProvider _time = new(DateTimeOffset.UtcNow);
    private readonly ECDsa _ecdsa = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    private readonly TestKey _key;
    private readonly Guid _pcId;
    private readonly EntitlementTracker _tracker;
    private readonly CapturingLogger _log = new();
    private readonly List<string> _audit = [];
    private readonly RefreshTokenStore _store;

    public AccountClientTests()
    {
        AgentTestHost.TrustTestAccount(); // account.dat is SYSTEM-only (E4-6); in tests the test account too
        Directory.CreateDirectory(_dir);
        _clock = new FakeEntitlementClock(_time.Now.ToUnixTimeSeconds());
        _key = new TestKey(_ecdsa);
        _pcId = Nexus.Core.Security.PcIdDerivation.FromSpki(_key.Spki);
        _tracker = new EntitlementTracker(new EntitlementVerifier(EntitlementVerifierTests.TestTrust(_doc)), _pcId, new MemoryEntitlementStore(), _clock);
        _store = new RefreshTokenStore(_dir, new XorProtector());
    }

    public void Dispose()
    {
        _ecdsa.Dispose();
        _doc.Dispose();
        Directory.Delete(_dir, recursive: true);
    }

    internal sealed class TestKey(ECDsa ecdsa) : IDeviceKey
    {
        public byte[] Spki { get; } = ecdsa.ExportSubjectPublicKeyInfo();
        public string Provider => "test";
        public bool Created => false;
        public byte[] SignP1363(ReadOnlySpan<byte> data) => ecdsa.SignData(data.ToArray(), HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        public void Dispose()
        {
        }
    }

    private string Issue(long n, string plan = "pro")
    {
        var iat = _clock.Wall + n;
        return EntitlementVerifierTests.Sign(_doc, plan == "pro"
            ? EntitlementVerifierTests.Payload(_pcId, iat, iat + 86_400, iat + 86_400 + 604_800)
            : EntitlementVerifierTests.Payload(_pcId, iat, iat + 86_400, iat + 86_400, plan: "free", features: ""));
    }

    private (AccountClient Client, FakeAccountServer Fake) Create(IReadOnlyList<TimeSpan>? pauses = null)
    {
        var fake = new FakeAccountServer(n => Issue(n));
        var client = new AccountClient(Server, fake, _key, _pcId, "Мой\u0007 ПК\u200B", _tracker, _store, _time, _log,
            pauses ?? [TimeSpan.Zero, TimeSpan.Zero], (action, ok, error) => _audit.Add($"{action} {ok} {error}"));
        return (client, fake);
    }

    private async Task<(AccountClient Client, FakeAccountServer Fake)> SignedInAsync()
    {
        var (client, fake) = Create();
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("pending", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("ok", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        return (client, fake);
    }

    [Fact]
    public void Signed_strings_match_the_backend_vectors()
    {
        // backend/tests/ts/pop.test.ts, "signed strings are exactly as in docs/BACKEND.md"
        var pc = Guid.Parse("86a77e46-afba-4ab0-8f08-68ff922e9cc2");
        Assert.Equal("nexus-pc-login-v1|start|86a77e46-afba-4ab0-8f08-68ff922e9cc2|SPKI|8c2c82aa1ea194b04c0f785e6bc6bdb54a0ff4744e46bba95b74b4db6303a15e|NONCE|1795348800",
            PcLoginStrings.Start(pc, "SPKI", "Мой ПК", "NONCE", 1795348800));
        Assert.Equal("nexus-pc-login-v1|consume|86a77e46-afba-4ab0-8f08-68ff922e9cc2|ecdba0e2f6615760b196edd49a2f1bf0d0d6dfccbf0ad8fe9ee55722dcca42a4|N|5",
            PcLoginStrings.Consume(pc, "DC", "N", 5));
        Assert.Equal("nexus-pc-login-v1|refresh|86a77e46-afba-4ab0-8f08-68ff922e9cc2|3165be96f5833ae07a93e8baa073df6bae2dc719814af10288f844d637d8721a|N|5",
            PcLoginStrings.Refresh(pc, "RT", "N", 5));
        Assert.Equal("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", PcLoginStrings.Sha256Hex("abc"));
        Assert.Equal(PcLoginStrings.Id(Guid.Parse("86A77E46-AFBA-4AB0-8F08-68FF922E9CC2")), PcLoginStrings.Id(pc));
    }

    [Fact]
    public void Nonce_is_fresh_b64u_of_16_to_32_bytes()
    {
        var a = PcLoginStrings.NewNonce();
        var b = PcLoginStrings.NewNonce();
        Assert.NotEqual(a, b);
        Assert.InRange(FakeAccountServer.FromB64u(a).Length, 16, 32);
        Assert.DoesNotContain('=', a);
        Assert.DoesNotContain('+', a);
        Assert.DoesNotContain('/', a);
    }

    [Fact]
    public void Pc_name_is_cleaned_for_the_server()
    {
        Assert.Equal("Мой ПК", AccountClient.SafeName("Мой\u0007 ПК\u200B"));
        Assert.Equal("PC", AccountClient.SafeName("\u0001\u2028"));
        Assert.Equal(64, AccountClient.SafeName(new string('x', 100)).Length);
    }

    [Fact]
    public void Server_config_is_off_without_url_or_key_and_https_only()
    {
        Assert.Null(AccountServerConfig.FromBuild()); // no domain yet: the build carries nothing
        Assert.Null(AccountServerConfig.TryCreate(null, "k"));
        Assert.Null(AccountServerConfig.TryCreate("https://x.supabase.co", ""));
        Assert.Null(AccountServerConfig.TryCreate("http://x.supabase.co", "k"));
        Assert.Null(AccountServerConfig.TryCreate("https://u:p@x.supabase.co", "k"));
        Assert.Null(AccountServerConfig.TryCreate("https://x.supabase.co/?a=1", "k"));
        Assert.Equal("https://x.supabase.co/functions/v1/pc-token", AccountServerConfig.TryCreate("https://x.supabase.co", "k")!.Function("pc-token").ToString());
    }

    [Fact]
    public async Task Full_cycle_start_poll_token_refresh_unlink()
    {
        var (client, fake) = Create();
        var started = await client.StartLoginAsync(CancellationToken.None);
        Assert.True(started.Ok);
        Assert.Equal("ABCD2345", started.Data!["userCode"]!.GetValue<string>());
        Assert.Null(started.Data["deviceCode"]);
        Assert.Equal("Мой ПК", fake.Requests[0].Body["name"]!.GetValue<string>());

        // Before the interval: no request; then 202 pending; then ok.
        Assert.Equal("pending", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Single(fake.Requests);
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("pending", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        _time.Now = _time.Now.AddSeconds(5);
        var done = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.Equal("ok", done["state"]!.GetValue<string>());
        Assert.True(done["linked"]!.GetValue<bool>());
        Assert.Equal("pro", done["plan"]!.GetValue<string>());
        Assert.Null(done["email"]);
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        Assert.DoesNotContain(fake.CurrentRefresh!, File.ReadAllText(_store.FilePath)); // sealed on disk

        var first = fake.CurrentRefresh!;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.NotEqual(first, _store.Load());
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        Assert.Equal(first, fake.Requests[^1].Body["refreshToken"]!.GetValue<string>());
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(fake.CurrentRefresh, _store.Load());

        var unlinked = await client.UnlinkAsync(CancellationToken.None);
        Assert.True(unlinked.Ok);
        Assert.False(unlinked.Data!["linked"]!.GetValue<bool>());
        Assert.Null(_store.Load());
        Assert.False(File.Exists(_store.FilePath));
        Assert.Equal("free", _tracker.Current.Plan);
        var requests = fake.Requests.Count;
        Assert.Equal(RefreshOutcome.NotSignedIn, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(requests, fake.Requests.Count);
        Assert.Equal("none", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        AssertNoSecrets(fake);
    }

    [Fact]
    public async Task Lost_answer_is_repeated_with_the_same_old_token_and_a_new_nonce()
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load()!;
        fake.LoseTokenAnswers = 1;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        var tokenRequests = fake.Requests.Where(r => r.Function == "pc-token").ToList();
        Assert.Equal(2, tokenRequests.Count);
        Assert.All(tokenRequests, r => Assert.Equal(old, r.Body["refreshToken"]!.GetValue<string>()));
        Assert.NotEqual(tokenRequests[0].Body["nonce"]!.GetValue<string>(), tokenRequests[1].Body["nonce"]!.GetValue<string>());
        Assert.NotEqual(tokenRequests[0].Body["sig"]!.GetValue<string>(), tokenRequests[1].Body["sig"]!.GetValue<string>());
        Assert.Equal(fake.Rotations[old], _store.Load());
    }

    [Fact]
    public async Task All_answers_lost_keeps_the_old_token_and_the_plan()
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load()!;
        fake.LoseTokenAnswers = 10;
        Assert.Equal(RefreshOutcome.Offline, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(3, fake.Requests.Count(r => r.Function == "pc-token"));
        Assert.Equal(old, _store.Load());
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        // Next time (the server rotated already): the same old token gives the same new one.
        fake.LoseTokenAnswers = 0;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(fake.Rotations[old], _store.Load());
    }

    [Fact]
    public async Task Retries_stop_at_the_60_second_window()
    {
        var (client, fake) = await SignedInAsync();
        var slow = new AccountClient(Server, fake, _key, _pcId, "PC", _tracker, _store, _time, _log, [TimeSpan.FromSeconds(61)]);
        fake.LoseTokenAnswers = 10;
        Assert.Equal(RefreshOutcome.Offline, (await slow.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(1, fake.Requests.Count(r => r.Function == "pc-token"));
        client.Dispose();
    }

    [Theory]
    [InlineData("auth.required")]
    [InlineData("pc.not_found")]
    [InlineData("revoked")]
    [InlineData("pc.key_required")]
    public async Task Refusal_erases_the_refresh_token_and_goes_free(string error)
    {
        var (client, fake) = await SignedInAsync();
        Assert.True(_tracker.Current.Has(PlanPolicy.RgbSync));
        fake.TokenError = error;
        Assert.Equal(RefreshOutcome.Revoked, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Null(_store.Load());
        Assert.Equal("free", _tracker.Current.Plan);
        Assert.Equal(EntitlementState.Revoked, _tracker.Current.State);
        Assert.Contains($"account.token False {error}", _audit);
    }

    [Fact]
    public async Task Login_status_is_not_ok_after_the_token_was_revoked()
    {
        var (client, fake) = await SignedInAsync();
        fake.TokenError = "revoked";
        Assert.Equal(RefreshOutcome.Revoked, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        var data = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.NotEqual("ok", data["state"]!.GetValue<string>());
        Assert.False(data["linked"]!.GetValue<bool>());
        Assert.Equal("free", _tracker.Current.Plan);
        Assert.Equal(EntitlementState.Revoked, _tracker.Current.State);
    }

    [Fact]
    public async Task Unpolled_login_never_changes_the_plan()
    {
        var (client, fake) = Create();
        var plan = _tracker.Current.Plan;
        var state = _tracker.Current.State;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddHours(2);
        Assert.Equal("expired", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Null(_store.Load());
        Assert.DoesNotContain(fake.Requests, r => r.Function == "pc-login-poll");
        Assert.Equal(plan, _tracker.Current.Plan);
        Assert.Equal(state, _tracker.Current.State);
    }

    [Theory]
    [InlineData("bad.request", 400)]
    [InlineData("some.future_code", 400)]
    [InlineData("some.future_code", 403)]
    public async Task Bad_request_keeps_the_token_and_the_plan_without_retries(string error, int status)
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load();
        fake.TokenError = error;
        fake.TokenStatus = (HttpStatusCode)status;
        Assert.Equal(RefreshOutcome.Rejected, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(old, _store.Load());
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        Assert.True(_tracker.Current.Has(PlanPolicy.RgbSync));
        Assert.Equal(1, fake.Requests.Count(r => r.Function == "pc-token"));
        Assert.Contains("account.token False bad.request", _audit);
        Assert.DoesNotContain(_log.Lines, l => l.Contains("some.future_code", StringComparison.Ordinal));
    }

    [Theory]
    [InlineData("slow_down", 400)]
    [InlineData("pending", 400)]
    [InlineData("pcs.limit", 403)]
    [InlineData("code.invalid", 400)]
    [InlineData("reauth.required", 401)]
    [InlineData("reauth.required", 403)]
    public async Task Known_code_not_expected_from_pc_token_keeps_the_token_and_the_plan(string error, int status)
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load();
        fake.TokenError = error;
        fake.TokenStatus = (HttpStatusCode)status;
        Assert.Equal(RefreshOutcome.Rejected, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(old, _store.Load());
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        Assert.True(_tracker.Current.Has(PlanPolicy.RgbSync));
        Assert.Equal(1, fake.Requests.Count(r => r.Function == "pc-token"));
        Assert.Contains(_audit, a => a.StartsWith("account.token False ", StringComparison.Ordinal));
    }

    [Fact]
    public async Task Unknown_5xx_error_is_logged_only_as_internal()
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load();
        fake.TokenError = "db.secret_detail_xyz";
        fake.TokenStatus = HttpStatusCode.InternalServerError;
        lock (_log.Lines)
        {
            _log.Lines.Clear();
        }
        Assert.Equal(RefreshOutcome.Offline, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(old, _store.Load());
        Assert.Contains(_log.Lines, l => l.Contains("internal", StringComparison.Ordinal));
        Assert.DoesNotContain(_log.Lines.Concat(_audit), l => l.Contains("db.secret_detail_xyz", StringComparison.Ordinal));
    }

    [Fact]
    public async Task Revoked_entitlement_state_goes_free_without_grace_but_keeps_the_token()
    {
        var (client, fake) = await SignedInAsync();
        fake.EntitlementState = "revoked";
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(EntitlementState.Revoked, _tracker.Current.State);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
    }

    [Fact]
    public async Task Rate_limited_keeps_everything_and_passes_retry_after()
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load();
        fake.TokenError = "rate.limited";
        fake.TokenRetryAfter = 120;
        var result = await client.RefreshAsync(CancellationToken.None);
        Assert.Equal(RefreshOutcome.RateLimited, result.Outcome);
        Assert.Equal(120, result.RetryAfter);
        Assert.Equal(old, _store.Load());
        Assert.Equal(EntitlementState.Active, _tracker.Current.State);
        Assert.Equal(1, fake.Requests.Count(r => r.Function == "pc-token"));
    }

    [Fact]
    public async Task Expired_code_is_expired_and_erases_nothing()
    {
        var (client, fake) = Create();
        _store.Save("old-refresh");
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddMinutes(6);
        Assert.Equal("expired", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Equal("old-refresh", _store.Load());
        Assert.DoesNotContain(fake.Requests, r => r.Function == "pc-login-poll"); // deviceCode forgotten, never sent again
        Assert.Equal("expired", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
    }

    [Theory]
    [InlineData("code.invalid", "expired", false)]
    [InlineData("pc.key_required", "failed", true)]
    [InlineData("pcs.limit", "failed", false)]
    public async Task Poll_refusals(string error, string state, bool erases)
    {
        var (client, fake) = Create();
        _store.Save("old-refresh");
        fake.PollError = error;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        var status = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.Equal(state, status["state"]!.GetValue<string>());
        Assert.Equal(erases ? null : "old-refresh", _store.Load());
        if (erases)
        {
            Assert.Equal("free", _tracker.Current.Plan);
        }
    }

    [Fact]
    public async Task Slow_down_waits_longer_and_rate_limited_poll_stays_pending()
    {
        var (client, fake) = Create();
        fake.PollError = "slow_down";
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("pending", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        var polls = fake.Requests.Count(r => r.Function == "pc-login-poll");
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("pending", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Equal(polls, fake.Requests.Count(r => r.Function == "pc-login-poll")); // interval grew to 10 s
        fake.PollError = "rate.limited";
        _time.Now = _time.Now.AddSeconds(6);
        Assert.Equal("pending", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Equal(polls + 1, fake.Requests.Count(r => r.Function == "pc-login-poll"));
    }

    [Fact]
    public void Refresh_file_is_replaced_atomically_and_unreadable_means_signed_out()
    {
        _store.Save("one");
        _store.Save("two");
        Assert.Equal("two", _store.Load());
        Assert.False(File.Exists(_store.FilePath + ".tmp"));
        File.WriteAllText(_store.FilePath + ".tmp", "half");
        Assert.Equal("two", _store.Load()); // a left-over temp file is discarded
        File.WriteAllBytes(_store.FilePath, [1, 2, 3]);
        Assert.Null(_store.Load());
    }

    [Fact]
    public async Task No_connection_is_offline_not_an_error()
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load();
        var down = new AccountClient(Server, new ThrowingHandler(), _key, _pcId, "PC", _tracker, _store, _time, _log, []);
        Assert.Equal(RefreshOutcome.Offline, (await down.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(old, _store.Load());
        Assert.False((await down.StartLoginAsync(CancellationToken.None)).Ok);
        client.Dispose();
        _ = fake;
    }

    private sealed class ThrowingHandler : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            throw new HttpRequestException("no route " + request.RequestUri);
    }

    private void AssertNoSecrets(FakeAccountServer fake) => AssertNoSecrets(fake, _log, _audit);

    internal static void AssertNoSecrets(FakeAccountServer fake, CapturingLogger log, IEnumerable<string> audit)
    {
        var secrets = new List<string> { fake.DeviceCode, FakeAccountServer.AnonKey };
        secrets.AddRange(fake.Rotations.Keys);
        secrets.AddRange(fake.Rotations.Values);
        secrets.AddRange(fake.Issued);
        Assert.NotEmpty(log.Lines);
        foreach (var line in log.Lines.Concat(audit))
        {
            foreach (var secret in secrets)
            {
                Assert.DoesNotContain(secret, line, StringComparison.Ordinal);
            }
        }
    }
}

/// <summary>E4-4 through the real agent: tray operations, account.refresh, disabled and key-unavailable modes.</summary>
public sealed class AccountAgentTests
{
    [Fact]
    public async Task Without_the_pc_key_tray_login_answers_key_unavailable()
    {
        var dir = Path.Combine(Path.GetTempPath(), "nexus-account-deg-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var time = new FixedTimeProvider(DateTimeOffset.UtcNow);
            var local = new Nexus.Agent.Server.LocalServices(new InMemoryDeviceStore(), new FakePowerController(), new Nexus.Agent.Storage.AuditLog(dir, time), time);
            var admin = new AdminService(local, new DeviceKeyUnavailable("CryptographicException/0x80090016", 4, time.GetUtcNow()), () => { });
            foreach (var op in new[] { "login.start", "login.status", "unlink" })
            {
                var reply = await admin.HandleAsync(new JsonObject { ["op"] = op }, new AdminConnectionState(), CancellationToken.None);
                Assert.Equal(AdminService.KeyUnavailable, reply["error"]!.GetValue<string>());
            }
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }

    [Fact]
    public async Task Without_server_config_tray_login_is_disabled_and_refresh_answers_local_state()
    {
        using var doc = EntitlementVerifierTests.Fixture();
        var host = await AgentTestHost.StartAsync(entitlementTrust: EntitlementVerifierTests.TestTrust(doc));
        try
        {
            Assert.Null(host.Services.Account);
            var admin = new AdminService(host.Services);
            foreach (var op in new[] { "login.start", "login.status", "unlink" })
            {
                var reply = await admin.HandleAsync(new JsonObject { ["op"] = op }, new AdminConnectionState(), CancellationToken.None);
                Assert.False(reply["ok"]!.GetValue<bool>());
                Assert.Equal(AccountClient.Disabled, reply["error"]!.GetValue<string>());
            }
            var (client, _, key) = await host.PairedClientAsync();
            await using var _ = client;
            using var __ = key;
            Assert.True((await client.RequestAsync("account.refresh")).IsOk());
        }
        finally
        {
            await host.DisposeAsync();
            AgentTestHost.DeleteDirectory(host.DataDirectory);
        }
    }

    [Fact]
    public async Task Tray_login_then_account_refresh_goes_through_pc_token()
    {
        using var doc = EntitlementVerifierTests.Fixture();
        var clock = new FakeEntitlementClock(DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        Guid pcId = default;
        var fake = new FakeAccountServer(n => EntitlementVerifierTests.Sign(doc,
            EntitlementVerifierTests.Payload(pcId, clock.Wall + n, clock.Wall + n + 86_400, clock.Wall + n + 86_400 + 604_800)));
        var host = await AgentTestHost.StartAsync(entitlementTrust: EntitlementVerifierTests.TestTrust(doc), entitlementClock: clock,
            accountServer: AccountServerConfig.ForTests(new Uri("https://accounts.test/"), FakeAccountServer.AnonKey), accountHandler: fake);
        try
        {
            pcId = host.PcId;
            var account = host.Services.Account;
            Assert.NotNull(account);
            // E4-6 (S2): login.status for everyone on the session pipe; login.start and unlink only via the admin pipe.
            Assert.Contains("login.status", Nexus.Core.Session.SessionOps.AllowedFromTray);
            Assert.DoesNotContain("login.start", Nexus.Core.Session.SessionOps.AllowedFromTray);
            Assert.DoesNotContain("unlink", Nexus.Core.Session.SessionOps.AllowedFromTray);
            Assert.Equal("admin.required", Nexus.Core.Session.SessionOps.SessionRefusal("login.start"));
            Assert.Equal("admin.required", Nexus.Core.Session.SessionOps.SessionRefusal("unlink"));
            fake.PendingPolls = 0;
            var admin = new AdminService(host.Services);
            var start = await admin.HandleAsync(new JsonObject { ["op"] = "login.start" }, new AdminConnectionState(), CancellationToken.None);
            Assert.True(start["ok"]!.GetValue<bool>(), start.ToJsonString());
            Assert.Equal(fake.UserCode, start["userCode"]!.GetValue<string>());
            Assert.Null(start["deviceCode"]);
            // The interval (5 s) has to pass before the poll: wait on real time briefly.
            JsonObject status;
            var until = DateTime.UtcNow.AddSeconds(20);
            do
            {
                await Task.Delay(500);
                status = await admin.HandleAsync(new JsonObject { ["op"] = "login.status" }, new AdminConnectionState(), CancellationToken.None);
            }
            while (status["state"]!.GetValue<string>() == "pending" && DateTime.UtcNow < until);
            Assert.Equal("ok", status["state"]!.GetValue<string>());
            Assert.Equal("pro", status["plan"]!.GetValue<string>());

            var (client, _, key) = await host.PairedClientAsync();
            await using var _ = client;
            using var __ = key;
            var before = fake.Requests.Count(r => r.Function == "pc-token");
            var refreshed = await client.RequestAsync("account.refresh");
            Assert.True(refreshed.IsOk(), refreshed.ToJsonString());
            Assert.Equal("pro", refreshed["payload"]!["plan"]!.GetValue<string>());
            Assert.Equal(before + 1, fake.Requests.Count(r => r.Function == "pc-token"));
            Assert.Equal(ErrorCodes.RateLimited, (await client.RequestAsync("account.refresh")).ErrorCode()); // 1 per minute stays
            Assert.Equal(before + 1, fake.Requests.Count(r => r.Function == "pc-token"));

            var unlink = await admin.HandleAsync(new JsonObject { ["op"] = "unlink" }, new AdminConnectionState(), CancellationToken.None);
            Assert.True(unlink["ok"]!.GetValue<bool>());
            Assert.Equal("free", host.Services.Entitlements.Current.Plan);

            var audit = File.ReadAllText(host.Services.Audit.FilePath);
            foreach (var secret in fake.Rotations.Keys.Concat(fake.Rotations.Values).Append(fake.DeviceCode).Concat(fake.Issued))
            {
                Assert.DoesNotContain(secret, audit, StringComparison.Ordinal);

            }
            Assert.Contains("account.login", audit, StringComparison.Ordinal);
        }
        finally
        {
            await host.DisposeAsync();
            AgentTestHost.DeleteDirectory(host.DataDirectory);
        }
    }
}

/// <summary>PRO-SYNC-1: a started pc-token exchange always ends with the new refresh token on disk.</summary>
public sealed partial class AccountClientTests
{
    private static readonly TimeSpan Patience = TimeSpan.FromSeconds(20);

    /// <summary>The next pc-token answer waits for <c>Release</c> after the server has rotated the refresh token.</summary>
    private static (Task Rotated, TaskCompletionSource Release) HoldTokenAnswer(FakeAccountServer fake)
    {
        var rotated = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        fake.BeforeTokenAnswer = () =>
        {
            fake.BeforeTokenAnswer = null;
            rotated.TrySetResult();
            return release.Task;
        };
        return (rotated.Task, release);
    }

    [Fact]
    public async Task Cancelled_caller_does_not_leave_the_old_refresh_token_on_disk()
    {
        var (client, fake) = await SignedInAsync();
        var old = _store.Load()!;
        var (rotated, release) = HoldTokenAnswer(fake);
        using var caller = new CancellationTokenSource();
        var refresh = client.RefreshAsync(caller.Token);
        await rotated.WaitAsync(Patience);
        await caller.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => refresh.WaitAsync(Patience)); // the caller is free at once
        Assert.Equal(old, _store.Load());

        release.SetResult();
        await client.LoginStatusAsync(CancellationToken.None).WaitAsync(Patience); // takes the gate: the exchange is over
        Assert.NotEqual(old, _store.Load());
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        Assert.Contains("account.token True ", _audit);
        Assert.Equal(1, fake.Requests.Count(r => r.Function == "pc-token"));
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        AssertNoSecrets(fake);
        client.Dispose();
    }

    [Fact]
    public async Task Caller_cancelled_while_waiting_for_the_gate_starts_nothing()
    {
        var (client, fake) = await SignedInAsync();
        var (rotated, release) = HoldTokenAnswer(fake);
        var running = client.RefreshAsync(CancellationToken.None);
        await rotated.WaitAsync(Patience);
        using var caller = new CancellationTokenSource();
        var waiting = client.RefreshAsync(caller.Token);
        await caller.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => waiting.WaitAsync(Patience));
        release.SetResult();
        Assert.Equal(RefreshOutcome.Updated, (await running.WaitAsync(Patience)).Outcome);
        Assert.Equal(1, fake.Requests.Count(r => r.Function == "pc-token"));
        client.Dispose();
    }

    [Fact]
    public async Task Failure_of_an_abandoned_exchange_is_logged_by_type_only_and_frees_the_gate()
    {
        var (client, fake) = await SignedInAsync();
        var (rotated, release) = HoldTokenAnswer(fake);
        using var caller = new CancellationTokenSource();
        var refresh = client.RefreshAsync(caller.Token);
        await rotated.WaitAsync(Patience);
        await caller.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => refresh.WaitAsync(Patience));
        release.SetException(new InvalidOperationException("detail " + fake.CurrentRefresh));
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None).WaitAsync(Patience)).Outcome);
        await AgentIntegrationTests.WaitUntil(() =>
        {
            lock (_log.Lines)
            {
                return _log.Lines.Any(l => l.Contains("after its caller left (InvalidOperationException)", StringComparison.Ordinal));
            }
        });
        AssertNoSecrets(fake);
        client.Dispose();
    }

    [Fact]
    public async Task Dispose_waits_for_a_running_exchange_to_save_the_new_token()
    {
        var (client, fake) = await SignedInAsync();
        var (rotated, release) = HoldTokenAnswer(fake);
        using var caller = new CancellationTokenSource();
        var refresh = client.RefreshAsync(caller.Token);
        await rotated.WaitAsync(Patience);
        await caller.CancelAsync(); // the service is stopping: the loop leaves, then the client is disposed
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => refresh.WaitAsync(Patience));
        var dispose = Task.Run(client.Dispose);
        await Task.Delay(200);
        Assert.False(dispose.IsCompleted);
        release.SetResult();
        await dispose.WaitAsync(Patience);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        client.Dispose(); // a second call does nothing
    }

    /// <summary>Protect fails the given number of times, as Save does while the file or the disk is busy.</summary>
    internal sealed class BusyProtector : IRefreshProtector
    {
        private readonly XorProtector _inner = new();
        public int Failures { get; set; }
        public Func<Exception> Error { get; set; } = () => new IOException("busy");
        public byte[] Protect(byte[] plain)
        {
            if (Failures > 0)
            {
                Failures--;
                throw Error();
            }
            return _inner.Protect(plain);
        }

        public byte[] Unprotect(byte[] sealedBytes) => _inner.Unprotect(sealedBytes);
    }

    private (AccountClient Client, FakeAccountServer Fake, BusyProtector Protector) SignedInWithBusyDisk()
    {
        var protector = new BusyProtector();
        var store = new RefreshTokenStore(_dir, protector);
        var fake = new FakeAccountServer(n => Issue(n));
        store.Save(fake.SignedInAs(_key.Spki));
        var client = new AccountClient(Server, fake, _key, _pcId, "PC", _tracker, store, _time, _log, [TimeSpan.Zero, TimeSpan.Zero],
            (action, ok, error) => _audit.Add($"{action} {ok} {error}"));
        return (client, fake, protector);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Failed_save_of_the_new_token_is_repeated(bool denied)
    {
        var (client, fake, protector) = SignedInWithBusyDisk();
        protector.Error = denied ? () => new UnauthorizedAccessException("busy") : () => new IOException("busy");
        protector.Failures = 1;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        Assert.Equal(1, fake.Requests.Count(r => r.Function == "pc-token")); // the save is repeated, not the request
        AssertNoSecrets(fake);
        client.Dispose();
    }

    public static TheoryData<string> SaveErrors => ["io", "denied", "crypto"];

    private static Func<Exception> SaveError(string kind) => kind switch
    {
        "io" => () => new IOException("busy"),
        "denied" => () => new UnauthorizedAccessException("busy"),
        _ => () => new CryptographicException("busy"),
    };

    [Theory]
    [MemberData(nameof(SaveErrors))]
    public async Task Save_that_keeps_failing_keeps_the_new_token_in_memory(string kind)
    {
        var (client, fake, protector) = SignedInWithBusyDisk();
        var onDisk = _store.Load();
        protector.Error = SaveError(kind);
        protector.Failures = 3;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(0, protector.Failures);
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.Equal(onDisk, _store.Load());
        Assert.True(client.SignedIn);
        Assert.True((await client.LoginStatusAsync(CancellationToken.None)).Data!["linked"]!.GetValue<bool>());

        var inMemory = fake.CurrentRefresh;
        protector.Failures = 3; // still busy: the next exchange uses the token from memory
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(inMemory, fake.Requests[^1].Body["refreshToken"]!.GetValue<string>());
        Assert.Equal(onDisk, _store.Load());

        protector.Failures = 1;
        var requests = fake.Requests.Count;
        await client.SettleFileAsync(CancellationToken.None);
        Assert.Equal(onDisk, _store.Load());
        await client.SettleFileAsync(CancellationToken.None);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        Assert.Equal(requests, fake.Requests.Count);
        AssertNoSecrets(fake);
        client.Dispose();
    }

    [Fact]
    public async Task Dispose_makes_the_last_attempt_to_save()
    {
        var (client, fake, protector) = SignedInWithBusyDisk();
        protector.Failures = 3;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.NotEqual(fake.CurrentRefresh, _store.Load());
        client.Dispose();
        Assert.Equal(fake.CurrentRefresh, _store.Load());
    }

    [Fact]
    public async Task Unsaved_token_is_forgotten_on_unlink_and_on_a_new_sign_in()
    {
        var (client, fake, protector) = SignedInWithBusyDisk();
        protector.Failures = 3;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.True((await client.UnlinkAsync(CancellationToken.None)).Ok);
        Assert.False(client.SignedIn);
        await client.SettleFileAsync(CancellationToken.None);
        Assert.Null(_store.Load());
        Assert.Equal("free", _tracker.Current.Plan);

        _store.Save(fake.SignedInAs(_key.Spki));
        protector.Failures = 3;
        await client.RefreshAsync(CancellationToken.None);
        fake.PendingPolls = 0;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("ok", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        await client.SettleFileAsync(CancellationToken.None);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        client.Dispose();
    }
}

/// <summary>PRO-SYNC-3B: a lost pc-token answer takes away neither Pro nor, if possible, the sign-in.</summary>
public sealed partial class AccountClientTests
{
    /// <summary>Every Task.Delay ends at once and moves the clock by its length.</summary>
    private sealed class DelayTime : TimeProvider
    {
        public DateTimeOffset Now { get; set; } = DateTimeOffset.UtcNow;
        public List<int> Delays { get; } = [];
        public Action<int>? OnDelay { get; set; }

        public override DateTimeOffset GetUtcNow() => Now;

        public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
        {
            if (dueTime > TimeSpan.Zero)
            {
                Now += dueTime;
                Delays.Add((int)dueTime.TotalSeconds);
                OnDelay?.Invoke(Delays.Count);
            }
            return System.CreateTimer(callback, state, TimeSpan.Zero, Timeout.InfiniteTimeSpan);
        }
    }

    private async Task<(AccountClient Client, FakeAccountServer Fake, DelayTime Time)> SignedInWithRealPausesAsync()
    {
        var (first, fake) = await SignedInAsync();
        first.Dispose();
        fake = new FakeAccountServer(n => Issue(n));
        _store.Save(fake.SignedInAs(_key.Spki));
        var time = new DelayTime();
        return (new AccountClient(Server, fake, _key, _pcId, "PC", _tracker, _store, time, _log), fake, time);
    }

    private static int TokenRequests(FakeAccountServer fake) => fake.Requests.Count(r => r.Function == "pc-token");

    [Fact]
    public async Task Unknown_outcome_is_repeated_after_1_4_10_and_20_seconds()
    {
        var (client, fake, time) = await SignedInWithRealPausesAsync();
        var old = _store.Load()!;
        fake.LoseTokenAnswers = 4;
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal([1, 4, 10, 20], time.Delays);
        Assert.Equal(fake.Rotations[old], _store.Load());
        Assert.Single(fake.Rotations);
        Assert.False(client.RepeatExpected);

        fake.TokenError = "internal";
        fake.TokenStatus = HttpStatusCode.InternalServerError;
        time.Delays.Clear();
        time.OnDelay = n => fake.TokenError = n == 4 ? null : "internal";
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal([1, 4, 10, 20], time.Delays);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        client.Dispose();
    }

    [Fact]
    public async Task No_request_starts_later_than_40_seconds_after_the_first()
    {
        var (client, fake, time) = await SignedInWithRealPausesAsync();
        fake.LoseTokenAnswers = int.MaxValue;
        fake.BeforeTokenAnswer = () =>
        {
            time.Now += TimeSpan.FromSeconds(15); // the request timeout
            return Task.CompletedTask;
        };
        var start = time.Now;
        Assert.Equal(RefreshOutcome.Offline, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal([1, 4], time.Delays); // requests at 0, 16 and 35 s; the next one would start at 60 s
        Assert.InRange((time.Now - start).TotalSeconds, 0, 55);
        Assert.True(client.RepeatExpected);
        client.Dispose();
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task Request_that_surely_did_nothing_has_two_pauses_and_no_repeat(bool noNetwork)
    {
        var (client, fake, time) = await SignedInWithRealPausesAsync();
        fake.NoNetwork = noNetwork;
        fake.TokenError = "request.stale";
        Assert.Equal(RefreshOutcome.Offline, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal([1, 4], time.Delays);
        Assert.False(client.RepeatExpected);
        client.Dispose();
    }

    [Theory]
    [InlineData("nonce.replay", 401)]
    [InlineData("internal", 500)]
    public async Task Answers_after_which_the_outcome_is_unknown(string error, int status)
    {
        var (client, fake, time) = await SignedInWithRealPausesAsync();
        fake.TokenError = error;
        fake.TokenStatus = (HttpStatusCode)status;
        Assert.Equal(RefreshOutcome.Offline, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.True(client.RepeatExpected);
        time.Now += TimeSpan.FromMinutes(15) - TimeSpan.FromSeconds(36);
        Assert.True(client.RepeatExpected);
        time.Now += TimeSpan.FromSeconds(1); // 15 minutes since the first request, not since the last one
        Assert.False(client.RepeatExpected);
        time.Now -= TimeSpan.FromHours(1); // the clock is set back before that request
        Assert.False(client.RepeatExpected);
        client.Dispose();
    }

    [Fact]
    public async Task Rate_limit_within_an_unknown_exchange_is_offline_and_not_repeated()
    {
        var (client, fake, time) = await SignedInWithRealPausesAsync();
        fake.LoseTokenAnswers = 1;
        time.OnDelay = _ => fake.TokenError = "rate.limited";
        Assert.Equal(RefreshOutcome.Offline, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(2, TokenRequests(fake));
        Assert.Equal(RefreshOutcome.Offline, (await client.RefreshAsync(CancellationToken.None)).Outcome); // the repeat is still due
        time.Now += TimeSpan.FromMinutes(15);
        Assert.Equal(new RefreshResult(RefreshOutcome.RateLimited, 3600), await client.RefreshAsync(CancellationToken.None));
        client.Dispose();
    }

    [Fact]
    public async Task Reuse_detected_erases_the_sign_in_but_the_plan_runs_its_term()
    {
        var (client, fake) = await SignedInAsync();
        fake.TokenError = "reuse.detected";
        Assert.Equal(RefreshOutcome.SignedOut, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.False(File.Exists(_store.FilePath));
        Assert.Contains("account.token False reuse.detected", _audit);
        var status = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.Equal("none", status["state"]!.GetValue<string>());
        Assert.False(status["linked"]!.GetValue<bool>());
        Assert.Equal("pro", status["plan"]!.GetValue<string>());

        _clock.Pass(25 * 3600);
        Assert.Equal((EntitlementState.Grace, "pro"), (_tracker.Current.State, _tracker.Current.Plan));
        _clock.Pass(7 * 86_400);
        Assert.Equal((EntitlementState.Expired, "free"), (_tracker.Current.State, _tracker.Current.Plan));
        Assert.Equal(RefreshOutcome.NotSignedIn, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(1, TokenRequests(fake));
        AssertNoSecrets(fake);
        client.Dispose();
    }

    [Theory]
    [InlineData("active", "pro")]
    [InlineData("revoked", "free")]
    public async Task New_sign_in_after_reuse_detected_takes_the_plan_of_the_server(string state, string plan)
    {
        var (client, fake) = await SignedInAsync();
        fake.TokenError = "reuse.detected";
        await client.RefreshAsync(CancellationToken.None);
        fake.EntitlementState = state;
        fake.PendingPolls = 0;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("ok", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Equal(plan, _tracker.Current.Plan);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        client.Dispose();
    }

    [Theory]
    [InlineData("revoked", "free")]
    [InlineData("reuse.detected", "pro")]
    public async Task File_that_cannot_be_deleted_still_means_signed_out(string error, string plan)
    {
        var (client, fake) = await SignedInAsync();
        var (rotated, release) = HoldTokenAnswer(fake);
        fake.TokenErrorAfterHold = error;
        var refresh = client.RefreshAsync(CancellationToken.None); // reads the file before it becomes busy
        await rotated.WaitAsync(Patience);
        var busy = new BusyFile(_store.FilePath);
        release.SetResult();
        await refresh.WaitAsync(Patience);
        fake.TokenErrorAfterHold = null;
        Assert.Contains(_log.Lines, l => l.Contains("Could not delete the account file (UnauthorizedAccessException)", StringComparison.Ordinal));
        Assert.Equal(plan, _tracker.Current.Plan);
        Assert.False(client.SignedIn);
        var status = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.False(status["linked"]!.GetValue<bool>());
        Assert.Equal("none", status["state"]!.GetValue<string>());
        Assert.Equal(RefreshOutcome.NotSignedIn, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        Assert.Equal(1, TokenRequests(fake));

        busy.Dispose();
        Assert.True(File.Exists(_store.FilePath));
        Assert.Equal(RefreshOutcome.NotSignedIn, (await client.RefreshAsync(CancellationToken.None)).Outcome); // deletes it now
        Assert.False(File.Exists(_store.FilePath));

        fake.PendingPolls = 0;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("ok", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.True(client.SignedIn);
        client.Dispose();
    }

    [Fact]
    public async Task New_sign_in_ends_the_undeleted_state_and_keeps_its_own_file()
    {
        var (client, fake) = await SignedInAsync();
        var busy = new BusyFile(_store.FilePath);
        await client.UnlinkAsync(CancellationToken.None);
        fake.PendingPolls = 0;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        busy.Dispose();
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("ok", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        await client.SettleFileAsync(CancellationToken.None); // the postponed deletion is over
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        Assert.Equal(RefreshOutcome.Updated, (await client.RefreshAsync(CancellationToken.None)).Outcome);
        client.Dispose();
        Assert.Equal(fake.CurrentRefresh, _store.Load());
    }
}

/// <summary>PRO-SYNC-3C: unlink and sign-in while account.dat is busy, a restart, and races over the state in memory.</summary>
public sealed partial class AccountClientTests
{
    /// <summary>
    /// account.dat can be neither read, replaced nor deleted: a directory stands in its place (opening, replacing and
    /// File.Delete fail on every OS). Dispose puts the file back, as when another program lets it go.
    /// </summary>
    internal sealed class BusyFile : IDisposable
    {
        private readonly string _path;

        public BusyFile(string path)
        {
            _path = path;
            File.Move(path, path + ".aside");
            Directory.CreateDirectory(path);
        }

        public void Dispose()
        {
            Directory.Delete(_path);
            File.Move(_path + ".aside", _path);
        }
    }

    [Fact]
    public async Task Unlink_with_a_busy_file_stays_after_a_restart()
    {
        var (client, _) = await SignedInAsync();
        var blocker = Directory.CreateDirectory(_store.FilePath + ".tmp");
        await client.UnlinkAsync(CancellationToken.None);
        blocker.Delete();
        client.Dispose();
        Assert.Null(_store.Load());
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Unlink_of_an_unreadable_file_is_free_and_deletes_it_when_it_can(bool byTheLoop)
    {
        var (client, fake) = await SignedInAsync();
        var busy = new BusyFile(_store.FilePath);
        Assert.Null(_store.Load()); // as if there were no sign-in
        var reply = await client.UnlinkAsync(CancellationToken.None);
        Assert.True(reply.Ok);
        Assert.Equal("free", reply.Data!["plan"]!.GetValue<string>());
        Assert.False(reply.Data["linked"]!.GetValue<bool>());
        await client.SettleFileAsync(CancellationToken.None); // still busy
        busy.Dispose();
        Assert.NotNull(_store.Load()); // readable again, yet the PC is not signed in
        Assert.False(client.SignedIn);
        if (byTheLoop)
        {
            await client.SettleFileAsync(CancellationToken.None);
            Assert.False(File.Exists(_store.FilePath));
        }
        client.Dispose();
        Assert.False(File.Exists(_store.FilePath));
        Assert.Equal("free", _tracker.Current.Plan);
        Assert.Equal(0, TokenRequests(fake));
        AssertNoSecrets(fake);
    }

    [Fact]
    public async Task Unlink_after_reuse_detected_is_free_at_once()
    {
        var (client, fake) = await SignedInAsync();
        fake.TokenError = "reuse.detected";
        await client.RefreshAsync(CancellationToken.None);
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.True((await client.UnlinkAsync(CancellationToken.None)).Ok);
        Assert.Equal("free", _tracker.Current.Plan);
        client.Dispose();
    }

    [Fact]
    public void Delete_removes_each_file_even_if_the_other_stays()
    {
        _store.Save("one");
        var temp = Directory.CreateDirectory(_store.FilePath + ".tmp");
        Assert.Throws<UnauthorizedAccessException>(_store.Delete);
        Assert.False(File.Exists(_store.FilePath));
        temp.Delete();

        _store.Save("two");
        File.WriteAllText(_store.FilePath + ".tmp", "half");
        using (new BusyFile(_store.FilePath))
        {
            Assert.Throws<UnauthorizedAccessException>(_store.Delete);
            Assert.False(File.Exists(_store.FilePath + ".tmp"));
        }
        _store.Delete();
        Assert.False(File.Exists(_store.FilePath));
    }

    private async Task<string> SignInAgainAsync(AccountClient client, FakeAccountServer fake)
    {
        fake.PendingPolls = 0;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        var status = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.True(status["state"]!.GetValue<string>() != "ok" || status["linked"]!.GetValue<bool>());
        return status["state"]!.GetValue<string>();
    }

    [Theory]
    [InlineData(1)]
    [InlineData(3)]
    [InlineData(4)]
    public async Task Sign_in_while_the_file_is_busy_keeps_the_new_token(int failures)
    {
        var (client, fake, protector) = SignedInWithBusyDisk();
        var old = _store.Load();
        protector.Failures = failures;
        Assert.Equal("ok", await SignInAgainAsync(client, fake));
        Assert.True(client.SignedIn);
        Assert.Equal("pro", _tracker.Current.Plan);
        Assert.NotEqual(old, _store.Load()); // the previous sign-in cannot come back after a crash
        await client.SettleFileAsync(CancellationToken.None);
        if (failures <= 3)
        {
            Assert.Equal(fake.CurrentRefresh, _store.Load());
        }
        await client.SettleFileAsync(CancellationToken.None);
        Assert.Equal(fake.CurrentRefresh, _store.Load());
        AssertNoSecrets(fake);
        client.Dispose();
    }

    /// <summary>All operations start together on their own threads.</summary>
    private static async Task RaceAsync(params Func<Task>[] operations)
    {
        using var start = new Barrier(operations.Length);
        await Task.WhenAll(operations.Select(operation => Task.Factory.StartNew(
            async () =>
            {
                start.SignalAndWait();
                Thread.SpinWait(Random.Shared.Next(0, 20_000));
                await operation();
            }, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default).Unwrap())).WaitAsync(TimeSpan.FromSeconds(30));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Race_a_new_sign_in_survives_what_was_left_of_the_old_one(bool undeleted)
    {
        var (client, fake, protector) = SignedInWithBusyDisk();
        var loop = new AccountRefreshLoop(() => client, _tracker, _time, _log, () => 0.5);
        for (var i = 0; i < 60; i++)
        {
            fake.PendingPolls = 0;
            var state = "";
            if (undeleted)
            {
                using (new BusyFile(_store.FilePath)) // free again only now, with the deletion still due
                {
                    await client.UnlinkAsync(CancellationToken.None);
                    Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
                }
            }
            else
            {
                protector.Failures = 3;
                await client.RefreshAsync(CancellationToken.None);
                Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
            }
            Assert.NotEqual(fake.CurrentRefresh, undeleted ? null : _store.Load());
            Assert.True(File.Exists(_store.FilePath));
            _time.Now = _time.Now.AddSeconds(5);
            await RaceAsync(
                async () => state = (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>(),
                () => loop.TickAsync(CancellationToken.None),
                () => client.SettleFileAsync(CancellationToken.None),
                () => client.RefreshAsync(CancellationToken.None));
            Assert.Equal("ok", state);
            Assert.True(client.SignedIn, "lost at " + i);
            Assert.Equal(fake.CurrentRefresh, _store.Load());
        }
        client.Dispose();
    }

    [Fact]
    public async Task Race_unlink_is_final()
    {
        var (client, fake, protector) = SignedInWithBusyDisk();
        var loop = new AccountRefreshLoop(() => client, _tracker, _time, _log, () => 0.5);
        for (var i = 0; i < 60; i++)
        {
            Assert.Equal("ok", await SignInAgainAsync(client, fake));
            protector.Failures = 3;
            await client.RefreshAsync(CancellationToken.None);
            await RaceAsync(
                () => client.UnlinkAsync(CancellationToken.None),
                () => loop.TickAsync(CancellationToken.None),
                () => client.SettleFileAsync(CancellationToken.None),
                () => client.RefreshAsync(CancellationToken.None),
                () => client.LoginStatusAsync(CancellationToken.None));
            Assert.False(client.SignedIn, "back at " + i);
            Assert.False(File.Exists(_store.FilePath));
            Assert.Equal("free", _tracker.Current.Plan);
        }
        client.Dispose();
    }
}

/// <summary>W-REBIND-WARN: optional "rebind" in pc-login-start.</summary>
public sealed partial class AccountClientTests
{
    [Fact]
    public async Task Start_with_rebind_true_reports_rebind_in_start_and_status()
    {
        var (client, fake) = Create();
        fake.StartRebind = true;
        var started = await client.StartLoginAsync(CancellationToken.None);
        Assert.True(started.Ok);
        Assert.True(started.Data!["rebind"]!.GetValue<bool>());
        var status = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.Equal("pending", status["state"]!.GetValue<string>());
        Assert.True(status["rebind"]!.GetValue<bool>());
        _time.Now = _time.Now.AddSeconds(5);
        Assert.True((await client.LoginStatusAsync(CancellationToken.None)).Data!["rebind"]!.GetValue<bool>()); // after a 202 poll
        Assert.DoesNotContain(_log.Lines, l => l.Contains("rebind", StringComparison.OrdinalIgnoreCase) || l.Contains(fake.UserCode, StringComparison.Ordinal));
        Assert.DoesNotContain(_audit, a => a.Contains("rebind", StringComparison.OrdinalIgnoreCase));
    }

    public static TheoryData<string?> NotABoolRebind => new() { null, "null", "\"true\"", "1", "false" };

    [Theory]
    [MemberData(nameof(NotABoolRebind))]
    public async Task Start_without_bool_rebind_is_false_and_not_an_error(string? json)
    {
        var (client, fake) = Create();
        // null: the field is not sent; "null": a JSON null is sent.
        fake.StartRebindNull = json == "null";
        fake.StartRebind = json is null or "null" ? null : JsonNode.Parse(json);
        var started = await client.StartLoginAsync(CancellationToken.None);
        Assert.True(started.Ok);
        Assert.Equal("pending", started.Data!["state"]!.GetValue<string>());
        Assert.False(started.Data["rebind"]!.GetValue<bool>());
        var status = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.Equal("pending", status["state"]!.GetValue<string>());
        Assert.False(status["rebind"]!.GetValue<bool>());
    }

    [Fact]
    public async Task Rebind_is_absent_after_the_attempt_ends()
    {
        var (client, fake) = Create();
        fake.StartRebind = true;
        Assert.True((await client.StartLoginAsync(CancellationToken.None)).Ok);
        _time.Now = _time.Now.AddSeconds(5);
        Assert.Equal("pending", (await client.LoginStatusAsync(CancellationToken.None)).Data!["state"]!.GetValue<string>());
        _time.Now = _time.Now.AddSeconds(5);
        var done = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.Equal("ok", done["state"]!.GetValue<string>());
        Assert.False(done.ContainsKey("rebind"));
        var later = (await client.LoginStatusAsync(CancellationToken.None)).Data!;
        Assert.False(later.ContainsKey("rebind"));
    }
}

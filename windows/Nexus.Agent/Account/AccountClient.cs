using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.Extensions.Logging;
using Nexus.Agent.Security;
using Nexus.Core.Entitlements;

namespace Nexus.Agent.Account;

/// <summary>What <see cref="AccountClient.RefreshAsync"/> did; the dispatcher turns it into the account.refresh answer.</summary>
internal enum RefreshOutcome
{
    /// <summary>A new token was taken (or rejected by the tracker: the old state stands).</summary>
    Updated,
    /// <summary>No refresh token on this PC: nothing to ask.</summary>
    NotSignedIn,
    /// <summary>
    /// No answer from the server (network, 5xx, stale clock), or its new refresh token could not be saved: the current
    /// state, no error; the next request goes with the refresh token on disk.
    /// </summary>
    Offline,
    /// <summary>The server asked to wait (<see cref="RefreshResult.RetryAfter"/>).</summary>
    RateLimited,
    /// <summary>Refused for good: the local refresh token was erased and the plan is Free.</summary>
    Revoked,
    /// <summary>
    /// The server did not accept this request (any refusal except revoked and reuse.detected): nothing is erased,
    /// the token and the plan stay, no retry in the same attempt; the next scheduled refresh tries again.
    /// </summary>
    Rejected,
}

internal readonly record struct RefreshResult(RefreshOutcome Outcome, int RetryAfter = 0);

/// <summary>Result of a tray operation: ok with data, or a stable error code (never a server text or a secret).</summary>
internal sealed record AccountReply(bool Ok, string? Error, JsonObject? Data)
{
    public static AccountReply Success(JsonObject data) => new(true, null, data);
    public static AccountReply Fail(string error) => new(false, error, null);
}

/// <summary>
/// The service's client of the account server (E4-4): sign-in with a code shown on the PC (pc-login-start, then
/// pc-login-poll), refresh rotation (pc-token) for account.refresh, and local unlink. Every request is signed by the
/// PC key with a fresh nonce and ts; the refresh token lives only in <see cref="RefreshTokenStore"/> (DPAPI
/// LocalMachine) and the deviceCode only in memory. Neither of them, nor the token of rights, is ever logged.
/// One operation at a time.
/// </summary>
internal sealed partial class AccountClient : IDisposable
{
    public const string Disabled = "disabled";
    /// <summary>
    /// Limit of one <see cref="RefreshAsync"/>: no repeat later than this after its first request. Not the server's rule:
    /// the server takes the old token until the new one is used (later than 60 s, for at most 3 tokens in 7 days).
    /// </summary>
    public static readonly TimeSpan IdempotentWindow = TimeSpan.FromSeconds(60);
    public static readonly TimeSpan[] DefaultRetryPauses = [TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(4)];
    private const int MaxResponseBytes = 64 * 1024;

    private readonly AccountServerConfig _config;
    private readonly HttpClient _http;
    private readonly IDeviceKey _key;
    private readonly Guid _pcId;
    private readonly string _pcName;
    private readonly EntitlementTracker _entitlements;
    private readonly RefreshTokenStore _store;
    private readonly TimeProvider _time;
    private readonly ILogger _log;
    private readonly IReadOnlyList<TimeSpan> _retryPauses;
    private readonly Action<string, bool, string?>? _audit;
    private readonly SemaphoreSlim _gate = new(1, 1);
    private LoginAttempt? _login;
    private string? _loginResult; // "ok", "expired" or an error code of the last finished attempt
    private string? _tokenFailure; // last recorded failure of account.token ("" = without a code); null after a success
    private bool _saveFailing; // a series of failed saves of account.dat is one Warning; under _gate
    private bool _tokenRejected; // the same for tokens of rights that were not accepted; under _gate
    private volatile bool _stopping;

    public AccountClient(AccountServerConfig config, HttpMessageHandler handler, IDeviceKey key, Guid pcId, string pcName,
        EntitlementTracker entitlements, RefreshTokenStore store, TimeProvider time, ILogger log,
        IReadOnlyList<TimeSpan>? retryPauses = null, Action<string, bool, string?>? audit = null)
    {
        _config = config;
        _http = new HttpClient(handler, disposeHandler: true) { Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = MaxResponseBytes };
        _key = key;
        _pcId = pcId;
        _pcName = SafeName(pcName);
        _entitlements = entitlements;
        _store = store;
        _time = time;
        _log = log;
        _retryPauses = retryPauses ?? DefaultRetryPauses;
        _audit = audit;
    }

    public bool SignedIn => _store.Load() is not null;

    /// <summary>A sign-in code is shown and still valid. An abandoned attempt stays in memory, so its term is checked.</summary>
    public bool LoginActive => _login is { } login && _time.GetUtcNow() < login.ExpiresAt;

    // ---- login.start / login.status ----

    public async Task<AccountReply> StartLoginAsync(CancellationToken cancellationToken)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            _login = null;
            _loginResult = null;
            var spki = PcLoginStrings.B64u(_key.Spki);
            var reply = await PostSignedAsync("pc-login-start", (nonce, ts) => new JsonObject
            {
                ["pcId"] = PcLoginStrings.Id(_pcId), ["spki"] = spki, ["name"] = _pcName, ["nonce"] = nonce, ["ts"] = ts,
                ["sig"] = Sign(PcLoginStrings.Start(_pcId, spki, _pcName, nonce, ts)),
            }, cancellationToken).ConfigureAwait(false);
            if (reply.Error is { } error)
            {
                Record("account.login.start", false, error);
                if (error == "pc.key_required")
                {
                    Wipe();
                }
                return AccountReply.Fail(error);
            }
            var body = reply.Body!;
            if (Str(body, "deviceCode") is not { Length: >= 22 and <= 256 } deviceCode || Str(body, "userCode") is not { Length: 8 } userCode
                || Int(body, "expiresIn") is not ({ } expiresIn and > 0 and <= 3600) || Int(body, "interval") is not ({ } interval and > 0 and <= 300))
            {
                Record("account.login.start", false, "internal");
                return AccountReply.Fail("internal");
            }
            // Optional "already linked to an account" (maybe the same one): anything but a JSON bool is false, never an error.
            var rebind = body["rebind"] is JsonValue rebindValue && rebindValue.TryGetValue<bool>(out var rebindFlag) && rebindFlag;
            var now = _time.GetUtcNow();
            _login = new LoginAttempt(deviceCode, userCode, now.AddSeconds(expiresIn), TimeSpan.FromSeconds(interval), rebind) { NextPollAt = now.AddSeconds(interval) };
            Record("account.login.start", true, null);
            return AccountReply.Success(LoginView("pending", _login));
        }
        finally
        {
            _gate.Release();
        }
    }

    /// <summary>pending (polls the server when the interval has passed), ok, expired or none; never the deviceCode.</summary>
    public async Task<AccountReply> LoginStatusAsync(CancellationToken cancellationToken)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_login is { } login)
            {
                await PollAsync(login, cancellationToken).ConfigureAwait(false);
            }
            if (_login is { } still)
            {
                return AccountReply.Success(LoginView("pending", still));
            }
            var state = _loginResult switch
            {
                // "ok" is derived from the token on disk, not only from the last attempt: after a Wipe (revoked,
                // pc.key_required, unlink) or an unreadable store the PC is not linked, so it must never read "ok"
                // next to linked:false. Wipe() also clears _loginResult; this check covers any other path.
                null or "ok" => _store.Load() is not null ? "ok" : "none",
                "expired" => _loginResult,
                _ => "failed",
            };
            var view = new JsonObject { ["state"] = state };
            if (state == "failed")
            {
                view["error"] = _loginResult;
            }
            return AccountReply.Success(WithAccount(view));
        }
        finally
        {
            _gate.Release();
        }
    }

    private async Task PollAsync(LoginAttempt login, CancellationToken cancellationToken)
    {
        var now = _time.GetUtcNow();
        if (now >= login.ExpiresAt)
        {
            Finish("expired");
            return;
        }
        if (now < login.NextPollAt)
        {
            return;
        }
        var reply = await PostSignedAsync("pc-login-poll", (nonce, ts) => new JsonObject
        {
            ["pcId"] = PcLoginStrings.Id(_pcId), ["deviceCode"] = login.DeviceCode, ["nonce"] = nonce, ["ts"] = ts,
            ["sig"] = Sign(PcLoginStrings.Consume(_pcId, login.DeviceCode, nonce, ts)),
        }, cancellationToken).ConfigureAwait(false);
        now = _time.GetUtcNow();
        switch (reply.Error)
        {
            case null:
                if (Str(reply.Body!, "refreshToken") is not { Length: > 0 and <= 256 } refresh || Str(reply.Body!, "entitlement") is not { } token)
                {
                    login.NextPollAt = now + login.Interval;
                    return;
                }
                var saved = TrySave(refresh);
                TakeEntitlement(token, Str(reply.Body!, "entitlementState"));
                Finish(saved ? "ok" : "internal"); // without the refresh token this PC is not linked
                return;
            case "pending" or Transient or "rate.limited" or "request.stale" or "nonce.replay":
                login.NextPollAt = now + login.Interval;
                return;
            case "slow_down":
                login.Interval += TimeSpan.FromSeconds(5);
                login.NextPollAt = now + TimeSpan.FromSeconds(Math.Max(reply.RetryAfter ?? 0, (int)login.Interval.TotalSeconds));
                return;
            case "code.invalid":
                Finish("expired");
                return;
            case "pc.key_required":
                Wipe();
                Finish("pc.key_required");
                return;
            default:
                Finish(reply.Error); // pcs.limit, bad.request
                return;
        }
    }

    private void Finish(string result)
    {
        _login = null; // the deviceCode is forgotten
        _loginResult = result;
        if (result == "ok")
        {
            _tokenFailure = null; // a new sign-in: the same failure after it is a new event
        }
        Record("account.login", result == "ok", result == "ok" ? null : result);
    }

    // ---- unlink ----

    /// <summary>
    /// Local unlink: erases the refresh token and moves the plan to Free. Releasing the PC on the server (pc-unlink)
    /// needs the owner's account session, so it is done from the app; the server then answers pc-token with revoked.
    /// A refresh token that could not be deleted is an error: the next scheduled refresh would use it and bring the
    /// account back.
    /// </summary>
    public async Task<AccountReply> UnlinkAsync(CancellationToken cancellationToken)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            _login = null;
            _loginResult = null;
            // Load first: it reports and deletes an untrusted file. A file it cannot read now (in use, access denied) is
            // still there and would be used later, so it counts as linked. Without a file and without any rights there
            // is nothing to erase, and the plain Free plan must not turn into "revoked".
            var linked = _store.Load() is not null || File.Exists(_store.FilePath) || _entitlements.Current.State != EntitlementState.None;
            if (linked && !Wipe())
            {
                Record("account.unlink", false, "internal");
                return AccountReply.Fail("internal");
            }
            Record("account.unlink", true, null);
            return AccountReply.Success(WithAccount(new JsonObject { ["state"] = "none" }));
        }
        finally
        {
            _gate.Release();
        }
    }

    // ---- account.refresh ----

    /// <summary>
    /// pc-token: rotates the refresh token and takes the new token of rights. The new refresh token is saved
    /// (atomically) before anything else; if that fails, the rights are taken all the same and the token on disk stays.
    /// A lost answer is repeated with the same old token and a new nonce, ts and signature; the server answers the same
    /// new token. One call repeats only within <see cref="IdempotentWindow"/>; a later call does the same, because the
    /// server takes the old token until the new one is used. <paramref name="cancellationToken"/> stops the waiting
    /// before a request and between requests, never a request already sent.
    /// </summary>
    public async Task<RefreshResult> RefreshAsync(CancellationToken cancellationToken)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_store.Load() is not { } old)
            {
                return new RefreshResult(RefreshOutcome.NotSignedIn);
            }
            var first = _time.GetUtcNow();
            for (var attempt = 0; ; attempt++)
            {
                if (_stopping)
                {
                    return new RefreshResult(RefreshOutcome.Offline);
                }
                // CancellationToken.None: once sent, the request is not cancelled (the phone left, the service stops).
                // The server has already replaced the refresh token, and the answer holds the only copy of the new one.
                // The wait is bounded by HttpClient.Timeout.
                var reply = await PostSignedAsync("pc-token", (nonce, ts) => new JsonObject
                {
                    ["pcId"] = PcLoginStrings.Id(_pcId), ["refreshToken"] = old, ["nonce"] = nonce, ["ts"] = ts,
                    ["sig"] = Sign(PcLoginStrings.Refresh(_pcId, old, nonce, ts)),
                }, CancellationToken.None).ConfigureAwait(false);
                switch (reply.Error)
                {
                    case null:
                        if (Str(reply.Body!, "refreshToken") is not { Length: > 0 and <= 256 } fresh || Str(reply.Body!, "entitlement") is not { } token)
                        {
                            break; // malformed answer: as if lost, repeat with the old token
                        }
                        var saved = TrySave(fresh);
                        TakeEntitlement(token, Str(reply.Body!, "entitlementState"));
                        if (!saved)
                        {
                            // The unsaved token is never used: the next request goes with the one on disk.
                            RecordTokenFailure("account.saveFailed");
                            return new RefreshResult(RefreshOutcome.Offline);
                        }
                        _tokenFailure = null;
                        Record("account.token", true, null);
                        return new RefreshResult(RefreshOutcome.Updated);
                    case "rate.limited":
                        RecordTokenFailure("rate.limited");
                        return new RefreshResult(RefreshOutcome.RateLimited, Math.Clamp(reply.RetryAfter ?? 60, 1, 86_400));
                    case Transient or "request.stale" or "nonce.replay":
                        break;
                    case "revoked" or "reuse.detected":
                        // Only these say the token is no longer valid: erase and wait for a new sign-in.
                        Wipe();
                        RecordTokenFailure(reply.Error);
                        return new RefreshResult(RefreshOutcome.Revoked);
                    default:
                        // bad.request (unknown codes are mapped to it) and known codes pc-token never sends: this says
                        // nothing about the token, so nothing is erased and there is no retry in this attempt.
                        RecordTokenFailure(reply.Error);
                        return new RefreshResult(RefreshOutcome.Rejected);
                }
                if (attempt >= _retryPauses.Count || _time.GetUtcNow() + _retryPauses[attempt] - first >= IdempotentWindow)
                {
                    RecordTokenFailure(reply.Error);
                    return new RefreshResult(RefreshOutcome.Offline);
                }
                await Task.Delay(_retryPauses[attempt], _time, cancellationToken).ConfigureAwait(false);
            }
        }
        finally
        {
            _gate.Release();
        }
    }

    /// <summary>For an exchange nobody waits for any more: it goes on, and its failure is logged instead of lost.</summary>
    public async Task ObserveAsync(Task exchange)
    {
        try
        {
            await exchange.ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // stopped before a request was sent or between requests
        }
#pragma warning disable CA1031 // The last observer of the task: there is nobody to pass the failure to.
        catch (Exception ex)
#pragma warning restore CA1031
        {
            LogExchangeFailed(_log, ex.GetType().Name);
        }
    }

    /// <summary>
    /// The service is stopping: no new pc-token request from now on; completes when the one already sent has its answer
    /// saved. Throws only when <paramref name="cancellationToken"/> is cancelled first.
    /// </summary>
    public async Task StopRefreshingAsync(CancellationToken cancellationToken)
    {
        _stopping = true;
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        _gate.Release();
    }

    // ---- common ----

    /// <summary>False: account.dat could not be written and keeps the previous token. The answer itself still counts.</summary>
    private bool TrySave(string refreshToken)
    {
        try
        {
            _store.Save(refreshToken);
            _saveFailing = false;
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.Cryptography.CryptographicException)
        {
            if (!_saveFailing)
            {
                _saveFailing = true;
                LogSaveFailed(_log, ex.GetType().Name);
            }
            return false;
        }
    }

    private void TakeEntitlement(string token, string? state)
    {
        var check = _entitlements.Accept(token);
        if (check.Ok)
        {
            _tokenRejected = false;
        }
        else if (!_tokenRejected)
        {
            _tokenRejected = true;
            LogTokenRejected(_log, check.Reason);
        }
        if (state == "revoked")
        {
            _entitlements.MarkRevoked();
        }
    }

    /// <summary>
    /// revoked / pc.key_required / unlink: plan Free at once, then no refresh token on disk. False: it could not be
    /// deleted (the plan is Free all the same).
    /// </summary>
    private bool Wipe()
    {
        _entitlements.MarkRevoked(); // first: a failing deletion must not keep the plan
        _loginResult = null; // an earlier "ok" no longer holds (PollAsync sets its own result after Wipe)
        try
        {
            _store.Delete();
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            LogDeleteFailed(_log, ex.GetType().Name);
            return false;
        }
    }

    private const string Transient = "transient";

    private sealed record Reply(JsonObject? Body, string? Error, int? RetryAfter);

    private async Task<Reply> PostSignedAsync(string function, Func<string, long, JsonObject> build, CancellationToken cancellationToken)
    {
        var body = build(PcLoginStrings.NewNonce(), _time.GetUtcNow().ToUnixTimeSeconds());
        using var request = new HttpRequestMessage(HttpMethod.Post, _config.Function(function))
        {
            Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json"),
        };
        request.Headers.TryAddWithoutValidation("apikey", _config.AnonKey);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _config.AnonKey);
        try
        {
            using var response = await _http.SendAsync(request, cancellationToken).ConfigureAwait(false);
            // 429 may come from a gateway or proxy in front of the functions, without the server's error code.
            var tooMany = response.StatusCode == HttpStatusCode.TooManyRequests;
            JsonObject? json = null;
            try
            {
                var text = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
                json = JsonNode.Parse(text, documentOptions: StrictJson) as JsonObject;
            }
            catch (Exception ex) when (ex is System.Text.Json.JsonException or InvalidOperationException)
            {
                // not JSON, a repeated key, or (InvalidOperationException) a charset that does not exist
            }
            if (json is null)
            {
                LogUnreadable(_log, function, (int)response.StatusCode);
                return tooMany ? new Reply(null, "rate.limited", RetryAfterHeader(response)) : new Reply(null, Transient, null);
            }
            if (response.StatusCode == HttpStatusCode.OK && json["error"] is null)
            {
                return new Reply(json, null, null);
            }
            var code = Str(json, "error") is { } e && KnownErrors.Contains(e) ? e
                : tooMany ? "rate.limited"
                : (int)response.StatusCode >= 500 ? "internal" : "bad.request";
            var retryAfter = Int(json, "retryAfter") ?? RetryAfterHeader(response);
            if (code != "pending")
            {
                LogServerError(_log, function, code);
            }
            return new Reply(null, code == "internal" ? Transient : code, retryAfter);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException && !cancellationToken.IsCancellationRequested)
        {
            var error = ex.GetType().Name;
            LogNoConnection(_log, function, error);
            return new Reply(null, Transient, null);
        }
    }

    /// <summary>Retry-After in seconds (both forms: a number or a date); null = no such header.</summary>
    private int? RetryAfterHeader(HttpResponseMessage response) =>
        (response.Headers.RetryAfter?.Delta ?? response.Headers.RetryAfter?.Date - _time.GetUtcNow()) is { } wait
            ? (int)Math.Clamp(Math.Ceiling(wait.TotalSeconds), 0, int.MaxValue)
            : null;

    /// <summary>A repeated key would otherwise throw only later, when a field is read.</summary>
    private static readonly System.Text.Json.JsonDocumentOptions StrictJson = new() { AllowDuplicateProperties = false };

    private static readonly HashSet<string> KnownErrors = new(StringComparer.Ordinal)
    {
        "bad.request", "auth.required", "reauth.required", "code.invalid", "pending", "slow_down", "rate.limited", "pcs.limit",
        "pc.key_required", "request.stale", "nonce.replay", "revoked", "reuse.detected", "pc.not_found", "internal",
    };

    private string Sign(string text) => PcLoginStrings.B64u(_key.SignP1363(Encoding.ASCII.GetBytes(text)));

    private JsonObject LoginView(string state, LoginAttempt login) => WithAccount(new JsonObject
    {
        ["state"] = state,
        ["userCode"] = login.UserCode,
        ["expiresAt"] = login.ExpiresAt.ToString("O", CultureInfo.InvariantCulture),
        ["rebind"] = login.Rebind,
    });

    /// <summary>The PC never learns the account's email (docs/API.md): "linked" and the plan only.</summary>
    private JsonObject WithAccount(JsonObject view)
    {
        var plan = _entitlements.Current;
        view["linked"] = _store.Load() is not null;
        view["plan"] = plan.Plan;
        view["entitlementState"] = plan.WireState;
        return view;
    }

    private void Record(string action, bool ok, string? error)
    {
        _audit?.Invoke(action, ok, error);
        LogAction(_log, action, ok ? "ok" : error ?? "failed");
    }

    /// <summary>The same failure several times in a row is one record; the next one comes after another result.</summary>
    private void RecordTokenFailure(string? error)
    {
        if (_tokenFailure == (error ?? ""))
        {
            return;
        }
        _tokenFailure = error ?? "";
        Record("account.token", false, error);
    }

    private static string? Str(JsonObject o, string name)
    {
        try
        {
            return o[name] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
        }
        catch (InvalidOperationException)
        {
            return null; // half of a surrogate pair: not a string the server sends
        }
    }

    private static int? Int(JsonObject o, string name) =>
        o[name] is JsonValue v && v.TryGetValue<int>(out var i) ? i : null;

    /// <summary>1..64 characters without control, format or separator characters (server rule); "PC" if nothing is left.</summary>
    internal static string SafeName(string name)
    {
        var builder = new StringBuilder();
        foreach (var rune in (name ?? "").EnumerateRunes())
        {
            var category = Rune.GetUnicodeCategory(rune);
            if (category is UnicodeCategory.Control or UnicodeCategory.Format or UnicodeCategory.LineSeparator
                or UnicodeCategory.ParagraphSeparator or UnicodeCategory.Surrogate || rune == Rune.ReplacementChar)
            {
                continue;
            }
            if (builder.Length + rune.Utf16SequenceLength > 64)
            {
                break;
            }
            builder.Append(rune.ToString());
        }
        var result = builder.ToString().Trim();
        return result.Length == 0 ? "PC" : result;
    }

    public void Dispose()
    {
        _http.Dispose();
        _gate.Dispose();
    }

    private sealed class LoginAttempt(string deviceCode, string userCode, DateTimeOffset expiresAt, TimeSpan interval, bool rebind)
    {
        public bool Rebind { get; } = rebind;
        public string DeviceCode { get; } = deviceCode;
        public string UserCode { get; } = userCode;
        public DateTimeOffset ExpiresAt { get; } = expiresAt;
        public TimeSpan Interval { get; set; } = interval;
        public DateTimeOffset NextPollAt { get; set; }
    }

    // Only codes, function names and exception type names: never tokens, codes, bodies or URLs with secrets.
    [LoggerMessage(Level = LogLevel.Warning, Message = "Account server sent a token of rights the agent did not accept ({Reason})")]
    private static partial void LogTokenRejected(ILogger logger, string? reason);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not delete the account file ({Error})")]
    private static partial void LogDeleteFailed(ILogger logger, string error);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not write the account file ({Error})")]
    private static partial void LogSaveFailed(ILogger logger, string error);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Plan refresh in the background failed ({Error})")]
    private static partial void LogExchangeFailed(ILogger logger, string error);

    // Information: a Warning goes to the Windows event log, and without network there is one with every try.
    [LoggerMessage(Level = LogLevel.Information, Message = "Account server {Function}: unreadable answer (HTTP {Status})")]
    private static partial void LogUnreadable(ILogger logger, string function, int status);

    [LoggerMessage(Level = LogLevel.Information, Message = "Account server {Function}: {Error}")]
    private static partial void LogServerError(ILogger logger, string function, string error);

    [LoggerMessage(Level = LogLevel.Information, Message = "Account server {Function}: no connection ({Error})")]
    private static partial void LogNoConnection(ILogger logger, string function, string error);

    [LoggerMessage(Level = LogLevel.Information, Message = "Account {Action}: {Result}")]
    private static partial void LogAction(ILogger logger, string action, string result);
}

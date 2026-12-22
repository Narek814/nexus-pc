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
    /// <summary>No answer from the server (network, 5xx, stale clock): the current state, no error.</summary>
    Offline,
    /// <summary>The server asked to wait (<see cref="RefreshResult.RetryAfter"/>).</summary>
    RateLimited,
    /// <summary>Refused for good: the local refresh token was erased and the plan is Free.</summary>
    Revoked,
    /// <summary>
    /// reuse.detected: the refresh token was erased, but the token of rights already issued stays until it ends. A lost
    /// answer leads here too, and that must not take away a paid plan at once.
    /// </summary>
    SignedOut,
    /// <summary>
    /// The server did not accept this request (bad.request, or an unknown 4xx code mapped to it): nothing is erased,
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
    /// <summary>A rotation whose answer was lost may be repeated with the same old token within this window (server rule).</summary>
    public static readonly TimeSpan RepeatWindow = TimeSpan.FromMinutes(15);
    /// <summary>
    /// No new request later than this after the first one of an exchange. With the 15 s request timeout an exchange ends
    /// within ~55 s, before the iPhone gives up on account.refresh (60 s).
    /// </summary>
    public static readonly TimeSpan ExchangeLimit = TimeSpan.FromSeconds(40);
    /// <summary>All of them after an unknown outcome, otherwise only the first <see cref="ShortPauses"/>.</summary>
    public static readonly TimeSpan[] DefaultRetryPauses =
        [TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(4), TimeSpan.FromSeconds(10), TimeSpan.FromSeconds(20)];
    private const int ShortPauses = 2;
    private static readonly TimeSpan DisposeWait = TimeSpan.FromSeconds(5);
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
    private volatile bool _disposed;
    private LoginAttempt? _login;
    private string? _loginResult; // "ok", "expired" or an error code of the last finished attempt

    // Changed only while the gate is held; the refresh loop also looks at them without it.
    /// <summary>The current refresh token while it could not be written to disk; the one in the file is outdated.</summary>
    private volatile string? _unsaved;
    /// <summary>The refresh token was erased, but its file could not be deleted: the PC counts as signed out.</summary>
    private volatile bool _undeleted;
    /// <summary>UTC ticks of the first pc-token request with an unknown outcome since the last known one; 0 = none.</summary>
    private long _unknownSince;
    private volatile bool _answered;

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

    public bool SignedIn => !_undeleted && (_unsaved is not null || _store.Load() is not null);

    /// <summary>
    /// Since the service started the server has answered about this PC's sign-in (a new sign-in, or a refresh by the
    /// loop or the phone; a rate limit is not an answer), so an answer lost before the start no longer matters.
    /// </summary>
    public bool Answered => _answered;

    /// <summary>
    /// The server may have replaced the refresh token without the PC learning it, and still accepts a repeat with the
    /// old one. A start in the future (the clock was set back) does not count.
    /// </summary>
    public bool RepeatExpected
    {
        get
        {
            var since = Interlocked.Read(ref _unknownSince);
            var passed = _time.GetUtcNow().UtcTicks - since;
            return since != 0 && passed >= 0 && passed < RepeatWindow.Ticks;
        }
    }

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
                null or "ok" => StoredRefresh() is not null ? "ok" : "none",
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
                ForgetOldRefresh(); // whatever was left of the previous sign-in; before saving, which may set _unsaved
                await SaveRefreshAsync(refresh).ConfigureAwait(false);
                if (_unsaved is not null)
                {
                    DeleteReplacedFile();
                }
                TakeEntitlement(token, Str(reply.Body!, "entitlementState"));
                _answered = true;
                Finish("ok");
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

    /// <summary>
    /// The new sign-in is only in memory: the file of the previous one must not come back after a restart (the server
    /// would answer revoked and Pro would end at once). If it cannot be deleted either, the next save replaces it.
    /// </summary>
    private void DeleteReplacedFile()
    {
        try
        {
            _store.Delete();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            LogDeleteFailed(_log, ex.GetType().Name);
        }
    }

    private void Finish(string result)
    {
        _login = null; // the deviceCode is forgotten
        _loginResult = result;
        Record("account.login", result == "ok", result == "ok" ? null : result);
    }

    // ---- unlink ----

    /// <summary>
    /// Local unlink: erases the refresh token and moves the plan to Free. Releasing the PC on the server (pc-unlink)
    /// needs the owner's account session, so it is done from the app; the server then answers pc-token with revoked.
    /// </summary>
    public async Task<AccountReply> UnlinkAsync(CancellationToken cancellationToken)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            _login = null;
            _loginResult = null;
            Wipe(); // also when the file cannot be read now, or the sign-in is lost and only the plan is left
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
    /// (atomically) before anything else. A lost answer is repeated with the same old token and a new nonce, ts and
    /// signature, at most <see cref="ExchangeLimit"/> after the first try; the server answers the same new token.
    /// <para>
    /// Cancelling stops the caller's wait, never a started exchange: by then the server may have replaced the refresh
    /// token already. It accepts the old one for <see cref="RepeatWindow"/> more (<see cref="RepeatExpected"/>: the
    /// loop repeats in time); after that an old token left on disk means reuse.detected, and the PC is signed out.
    /// </para>
    /// </summary>
    public async Task<RefreshResult> RefreshAsync(CancellationToken cancellationToken)
    {
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        var exchange = ExchangeAsync(); // releases the gate itself, also when nobody waits for it any more
        try
        {
            return await exchange.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            _ = ObserveAbandonedAsync(exchange);
            throw;
        }
    }

    /// <summary>Nobody waits for this exchange any more: its failure is only logged.</summary>
    private async Task ObserveAbandonedAsync(Task<RefreshResult> exchange)
    {
        try
        {
            await exchange.ConfigureAwait(false);
        }
        catch (ObjectDisposedException) when (_disposed)
        {
            // The service stopped before the server answered.
        }
#pragma warning disable CA1031 // There is no caller to pass the failure to.
        catch (Exception ex)
#pragma warning restore CA1031
        {
            LogAbandonedFailed(_log, ex.GetType().Name);
        }
    }

    /// <summary>The caller holds the gate; this method releases it. Not cancellable (see <see cref="RefreshAsync"/>).</summary>
    private async Task<RefreshResult> ExchangeAsync()
    {
        try
        {
            if (StoredRefresh() is not { } old)
            {
                return new RefreshResult(RefreshOutcome.NotSignedIn);
            }
            var first = _time.GetUtcNow();
            var unknown = false; // a request of this exchange may have rotated the token without the PC learning it
            for (var attempt = 0; ; attempt++)
            {
                var sent = _time.GetUtcNow();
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
                            unknown = true;
                            break; // malformed answer: as if lost, repeat with the old token
                        }
                        Interlocked.Exchange(ref _unknownSince, 0);
                        await SaveRefreshAsync(fresh).ConfigureAwait(false);
                        TakeEntitlement(token, Str(reply.Body!, "entitlementState"));
                        _answered = true;
                        Record("account.token", true, null);
                        return new RefreshResult(RefreshOutcome.Updated);
                    case "rate.limited":
                        Record("account.token", false, "rate.limited");
                        // With a repeat due, waiting as long as asked would miss the server's window: "no answer" instead.
                        return unknown || RepeatExpected
                            ? new RefreshResult(RefreshOutcome.Offline)
                            : new RefreshResult(RefreshOutcome.RateLimited, Math.Clamp(reply.RetryAfter ?? 60, 1, 86_400));
                    case Transient or "request.stale" or "nonce.replay":
                        unknown |= reply.MayHaveArrived || reply.Error == "nonce.replay";
                        break;
                    case "reuse.detected":
                        // Also what a lost answer ends with: signed out, but the plan already issued runs its term.
                        Wipe(keepPlan: true);
                        _answered = true;
                        Record("account.token", false, reply.Error);
                        return new RefreshResult(RefreshOutcome.SignedOut);
                    case "auth.required" or "pc.not_found" or "revoked" or "pc.key_required":
                        // Like the one above, these say the token is no longer valid: erase and wait for a new sign-in.
                        Wipe();
                        _answered = true;
                        Record("account.token", false, reply.Error);
                        return new RefreshResult(RefreshOutcome.Revoked);
                    default:
                        // bad.request (unknown codes are mapped to it) and known codes pc-token never sends: this says
                        // nothing about the token, so nothing is erased and there is no retry in this attempt.
                        _answered = true;
                        Record("account.token", false, reply.Error);
                        return new RefreshResult(RefreshOutcome.Rejected);
                }
                if (unknown)
                {
                    MarkUnknown(sent);
                }
                if (attempt >= (unknown ? _retryPauses.Count : ShortPauseCount) || _time.GetUtcNow() + _retryPauses[attempt] - first > ExchangeLimit)
                {
                    Record("account.token", false, reply.Error);
                    return new RefreshResult(RefreshOutcome.Offline);
                }
                await Task.Delay(_retryPauses[attempt], _time, CancellationToken.None).ConfigureAwait(false);
            }
        }
        finally
        {
            _gate.Release();
        }
    }

    private int ShortPauseCount => Math.Min(ShortPauses, _retryPauses.Count);

    /// <summary>Keeps the time of the first such request: the server's window may run since then.</summary>
    private void MarkUnknown(DateTimeOffset sent)
    {
        var since = Interlocked.Read(ref _unknownSince);
        if (since == 0 || since > sent.UtcTicks) // "later than now": the clock was set back
        {
            Interlocked.Exchange(ref _unknownSince, sent.UtcTicks);
        }
    }

    /// <summary>
    /// The server has already replaced the token on disk: a busy file or a short disk error is retried. If it lasts, the
    /// new token stays in memory (<see cref="SettleFileAsync"/> tries again), so neither it nor the plan is lost.
    /// </summary>
    private async Task SaveRefreshAsync(string fresh)
    {
        for (var attempt = 0; ; attempt++)
        {
            if (TrySave(fresh, out var error))
            {
                _unsaved = null;
                return;
            }
            LogSaveRetried(_log, error);
            if (attempt >= ShortPauseCount)
            {
                _unsaved = fresh;
                return;
            }
            await Task.Delay(_retryPauses[attempt], _time, CancellationToken.None).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// Finishes what could not be done with the file: deletes an erased token or writes one kept in memory. No request;
    /// the loop calls it every minute.
    /// </summary>
    public async Task SettleFileAsync(CancellationToken cancellationToken)
    {
        if (_unsaved is null && !_undeleted)
        {
            return;
        }
        await _gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            SettleFile();
        }
        finally
        {
            _gate.Release();
        }
    }

    /// <summary>
    /// The gate is held, so the state is looked at again: a new sign-in since then ended both and its file stays.
    /// A failure is not logged again: the first one was.
    /// </summary>
    private void SettleFile()
    {
        if (_undeleted)
        {
            DeleteFile();
        }
        else if (_unsaved is { } token && TrySave(token, out _))
        {
            _unsaved = null;
        }
    }

    private bool TrySave(string token, out string error)
    {
        try
        {
            _store.Save(token);
            error = "";
            return true;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Security.Cryptography.CryptographicException)
        {
            error = ex.GetType().Name;
            return false;
        }
    }

    /// <summary>The refresh token to use, or null when signed out. The gate is held.</summary>
    private string? StoredRefresh()
    {
        if (_undeleted)
        {
            DeleteFile();
            return null;
        }
        return _unsaved ?? _store.Load();
    }

    // ---- common ----

    private void TakeEntitlement(string token, string? state)
    {
        var check = _entitlements.Accept(token);
        if (!check.Ok)
        {
            LogTokenRejected(_log, check.Reason);
        }
        if (state == "revoked")
        {
            _entitlements.MarkRevoked();
        }
    }

    /// <summary>
    /// revoked / pc.key_required / unlink: no refresh token, plan Free at once, even if the file cannot be deleted.
    /// <paramref name="keepPlan"/> (reuse.detected): the token of rights already issued stays until it ends.
    /// </summary>
    private void Wipe(bool keepPlan = false)
    {
        ForgetOldRefresh();
        _loginResult = null; // an earlier "ok" no longer holds (PollAsync sets its own result after Wipe)
        DeleteFile();
        if (!keepPlan)
        {
            _entitlements.MarkRevoked();
        }
    }

    /// <summary>The previous refresh token no longer matters: it was erased or replaced by a new sign-in.</summary>
    private void ForgetOldRefresh()
    {
        _unsaved = null;
        _undeleted = false;
        Interlocked.Exchange(ref _unknownSince, 0);
    }

    /// <summary>Until the file is really gone the PC counts as signed out, and the next access tries again.</summary>
    private void DeleteFile()
    {
        var retry = _undeleted;
        _undeleted = true;
        try
        {
            _store.Delete();
            _undeleted = false;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            if (!retry)
            {
                LogDeleteFailed(_log, ex.GetType().Name);
            }
        }
    }

    private const string Transient = "transient";

    /// <param name="MayHaveArrived">With <see cref="Transient"/>: the server may have carried out the request.</param>
    private sealed record Reply(JsonObject? Body, string? Error, int? RetryAfter, bool MayHaveArrived = false);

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
            var text = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
            JsonObject? json = null;
            try
            {
                json = JsonNode.Parse(text) as JsonObject;
            }
            catch (System.Text.Json.JsonException)
            {
            }
            if (json is null)
            {
                LogUnreadable(_log, function, (int)response.StatusCode);
                return new Reply(null, Transient, null, MayHaveArrived: true);
            }
            if (response.StatusCode == HttpStatusCode.OK && json["error"] is null)
            {
                return new Reply(json, null, null);
            }
            var code = Str(json, "error") is { } e && KnownErrors.Contains(e) ? e : ((int)response.StatusCode >= 500 ? "internal" : "bad.request");
            int? retryAfter = Int(json, "retryAfter") ?? (response.Headers.RetryAfter?.Delta is { } d ? (int)d.TotalSeconds : null);
            if (code != "pending")
            {
                LogServerError(_log, function, code);
            }
            return code == "internal" ? new Reply(null, Transient, retryAfter, MayHaveArrived: true) : new Reply(null, code, retryAfter);
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException && !cancellationToken.IsCancellationRequested)
        {
            LogNoConnection(_log, function, ex.GetType().Name);
            var neverSent = ex is HttpRequestException
            {
                HttpRequestError: HttpRequestError.NameResolutionError or HttpRequestError.ConnectionError or HttpRequestError.SecureConnectionError,
            };
            return new Reply(null, Transient, null, MayHaveArrived: !neverSent);
        }
    }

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
        view["linked"] = StoredRefresh() is not null;
        view["plan"] = plan.Plan;
        view["entitlementState"] = plan.WireState;
        return view;
    }

    private void Record(string action, bool ok, string? error)
    {
        _audit?.Invoke(action, ok, error);
        LogAction(_log, action, ok ? "ok" : error ?? "failed");
    }

    private static string? Str(JsonObject o, string name) =>
        o[name] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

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

    /// <summary>
    /// First lets a running exchange save the new refresh token (at most <see cref="DisposeWait"/>), then makes the last
    /// attempt to write one that is still only in memory or to delete an erased one.
    /// </summary>
    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }
        if (_gate.Wait(DisposeWait))
        {
            SettleFile();
        }
        _disposed = true;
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

    [LoggerMessage(Level = LogLevel.Warning, Message = "Could not save the account file, will try again ({Error})")]
    private static partial void LogSaveRetried(ILogger logger, string error);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Account refresh failed after its caller left ({Error})")]
    private static partial void LogAbandonedFailed(ILogger logger, string error);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Account server {Function}: unreadable answer (HTTP {Status})")]
    private static partial void LogUnreadable(ILogger logger, string function, int status);

    [LoggerMessage(Level = LogLevel.Information, Message = "Account server {Function}: {Error}")]
    private static partial void LogServerError(ILogger logger, string function, string error);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Account server {Function}: no connection ({Error})")]
    private static partial void LogNoConnection(ILogger logger, string function, string error);

    [LoggerMessage(Level = LogLevel.Information, Message = "Account {Action}: {Result}")]
    private static partial void LogAction(ILogger logger, string action, string result);
}

using System.Collections.Frozen;

namespace Nexus.Core.Entitlements;

/// <summary>Signature algorithm pinned for a kid. Only ES256 is verified; any other pinned algorithm is refused (reason "algorithm").</summary>
public enum EntitlementAlgorithm
{
    Es256,
    /// <summary>Pinned for an algorithm this agent does not verify (for example a reserved Ed25519 slot).</summary>
    Unsupported,
}

/// <summary>A server public key pinned by kid. <see cref="SubjectPublicKeyInfo"/> is DER (P-256) for ES256.</summary>
public sealed record EntitlementKey(string Kid, EntitlementAlgorithm Algorithm, byte[]? SubjectPublicKeyInfo);

/// <summary>
/// What the agent trusts for entitlement tokens: pinned keys by kid (compared Ordinal), revoked kids and the
/// issuer. Production uses <see cref="PinnedEntitlementKeys.Trust"/>; tests construct their own with test keys.
/// </summary>
public sealed class EntitlementTrust
{
    public EntitlementTrust(IEnumerable<EntitlementKey> keys, IEnumerable<string> revokedKids, string issuer)
    {
        ArgumentNullException.ThrowIfNull(keys);
        ArgumentNullException.ThrowIfNull(revokedKids);
        ArgumentException.ThrowIfNullOrEmpty(issuer);
        Keys = keys.ToFrozenDictionary(k => k.Kid, StringComparer.Ordinal);
        RevokedKids = revokedKids.ToFrozenSet(StringComparer.Ordinal);
        Issuer = issuer;
    }

    public IReadOnlyDictionary<string, EntitlementKey> Keys { get; }
    public IReadOnlySet<string> RevokedKids { get; }
    public string Issuer { get; }

    /// <summary>
    /// True only when a token can actually be accepted: at least one ES256 key with a P-256 public key whose kid is
    /// not revoked, and a real issuer (not the <see cref="PinnedEntitlementKeys.UnsetIssuer"/> placeholder). Otherwise the
    /// agent keeps today's behaviour (no plan checks) instead of turning every Pro feature off; see the ENT-2 report.
    /// </summary>
    public bool IsConfigured =>
        !string.Equals(Issuer, PinnedEntitlementKeys.UnsetIssuer, StringComparison.Ordinal)
        && Keys.Values.Any(k => k.Algorithm == EntitlementAlgorithm.Es256 && !RevokedKids.Contains(k.Kid) && IsP256(k.SubjectPublicKeyInfo));

    private static bool IsP256(byte[]? spki)
    {
        if (spki is null || spki.Length == 0)
        {
            return false;
        }
        try
        {
            using var key = System.Security.Cryptography.ECDsa.Create();
            key.ImportSubjectPublicKeyInfo(spki, out var read);
            return read == spki.Length && key.KeySize == 256
                && key.ExportParameters(false).Curve.Oid.Value == "1.2.840.10045.3.1.7";
        }
        catch (System.Security.Cryptography.CryptographicException)
        {
            return false;
        }
    }
}

/// <summary>
/// Values built into the agent.
/// <para>Release builds: the table is empty and the issuer is the <see cref="UnsetIssuer"/> placeholder, so every
/// token is refused as "unknownKid" and plan checks stay off. This is release restriction ENT-2: plan checks must
/// not be switched on before the iOS release that includes E6-SCREENS-2 item 10.</para>
/// <para>Debug builds only (owner decision W-ENT-KEY): the ES256 key "ent-2026-11" and the issuer of the deployed
/// account server, so a debug agent can be tested end to end. When the server moves to its own domain, the issuer
/// changes too and ships only with a new agent build.</para>
/// At release the table gets one working and two spare ES256 keys (SECURITY.md, «Аккаунты и права»).
/// Never put fixture or test keys here: a test checks that no kid starts with "test-".
/// </summary>
public static class PinnedEntitlementKeys
{
    /// <summary>Placeholder issuer meaning "not configured": a trust with this issuer never enforces plans.</summary>
    public const string UnsetIssuer = "nexus-issuer-unset";

#if DEBUG
    /// <summary>Issuer of the deployed account server (Debug builds only, see the class remarks).</summary>
    public const string Issuer = "https://uiaqkoqpubbudjnuhkvk.supabase.co";

    /// <summary>DER SubjectPublicKeyInfo (P-256) of kid "ent-2026-11".</summary>
    private const string Ent202611Spki =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE3n0RlJ9YbptSLR6c6DQcl9g1P9qEMtnlHIDHSoiI" +
        "e5DYZXJPUGi5u78lQ67tNajkJc2xaSC6Xz8HStMqFP0aDA==";

    /// <summary>Working key (Debug builds only).</summary>
    public static readonly IReadOnlyList<EntitlementKey> Keys =
        [new EntitlementKey("ent-2026-11", EntitlementAlgorithm.Es256, Convert.FromBase64String(Ent202611Spki))];
#else
    /// <summary>Placeholder issuer until release (ENT-2).</summary>
    public const string Issuer = UnsetIssuer;

    /// <summary>Working key, then two spares. Empty until release (ENT-2).</summary>
    public static readonly IReadOnlyList<EntitlementKey> Keys = [];
#endif

    /// <summary>Kids revoked by an agent update (ordinal).</summary>
    public static readonly IReadOnlyList<string> RevokedKids = [];

    public static EntitlementTrust Trust { get; } = new(Keys, RevokedKids, Issuer);
}

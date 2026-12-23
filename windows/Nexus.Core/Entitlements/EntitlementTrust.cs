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
    /// agent does not enforce plans instead of turning every Pro feature off (only hand-built trusts can be unconfigured).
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
/// Values built into the agent. One table for Debug and Release builds (ENT-ON-1): issuer "nexus-pc-entitlements"
/// and three ES256 (P-256) keys: working kid "ent-2026-12", spares "ent-spare-a" and "ent-spare-b"
/// (SECURITY.md, «Аккаунты и права»). Plan checks are on in every build except a release below 0.4.0 made with -p:NexusPlanChecks=off.
/// The old Debug kid "ent-2026-11" is no longer trusted.
/// <para>Revoking a kid (adding it to <see cref="RevokedKids"/>) takes effect only on PCs that installed an agent
/// update containing that change; older agents keep trusting the kid.</para>
/// Never put fixture or test keys here: a test checks that no kid starts with "test-".
/// </summary>
public static class PinnedEntitlementKeys
{
    /// <summary>Placeholder issuer meaning "not configured": a trust with this issuer never enforces plans.</summary>
    public const string UnsetIssuer = "nexus-issuer-unset";

    /// <summary>Issuer of entitlement tokens: a neutral string that survives a move of the account server to another domain.</summary>
    public const string Issuer = "nexus-pc-entitlements";

    /// <summary>DER SubjectPublicKeyInfo (P-256) of the working kid "ent-2026-12".</summary>
    private const string Ent202612Spki =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE5hBMeg94zZjZnq8qfu5Gcj7UpdrFL8gMbsbfQnE5yFTAWJY6EgUulUqoeiWWdmIdq5YOrrYstq2WpPsoUEnInQ==";

    /// <summary>DER SubjectPublicKeyInfo (P-256) of the spare kid "ent-spare-a".</summary>
    private const string EntSpareASpki =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEELDVeRgbOx9Kg82DiQavzdroR8hJAzRJ5grZ657YgWPQtDyRF8fVs1er69GyKJMxiD5Sc2BIbAf6pIVcehrCxw==";

    /// <summary>DER SubjectPublicKeyInfo (P-256) of the spare kid "ent-spare-b".</summary>
    private const string EntSpareBSpki =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEI3O/AL84hnIKJh0UxTKYOcuiEqqHSRFyP8wxaf0WMPyaFXzck415v0l3n7ZOkjTMdLL6Apnx0UmMJ/Q8Iu0iCw==";

    /// <summary>Working key, then two spares.</summary>
    public static readonly IReadOnlyList<EntitlementKey> Keys =
    [
        new EntitlementKey("ent-2026-12", EntitlementAlgorithm.Es256, Convert.FromBase64String(Ent202612Spki)),
        new EntitlementKey("ent-spare-a", EntitlementAlgorithm.Es256, Convert.FromBase64String(EntSpareASpki)),
        new EntitlementKey("ent-spare-b", EntitlementAlgorithm.Es256, Convert.FromBase64String(EntSpareBSpki)),
    ];

    /// <summary>Kids revoked by an agent update (ordinal).</summary>
    public static readonly IReadOnlyList<string> RevokedKids = [];

    public static EntitlementTrust Trust { get; } = new(Keys, RevokedKids, BuildIssuer);

#if NEXUS_PLAN_CHECKS_OFF
    private const string BuildIssuer = UnsetIssuer; // release without the Pro check, see Nexus.Core.csproj
#else
    private const string BuildIssuer = Issuer;
#endif
}

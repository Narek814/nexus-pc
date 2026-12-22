using System.Collections.Frozen;
using Nexus.Core.Input;

namespace Nexus.Agent.Server;

/// <summary>
/// Which validated commands may run only after their audit line is written (AUDIT-FULL-1, owner decision):
/// every action and every read of content. The exceptions read state, sign in, or stop something, so a full
/// disk never leaves the phone without a way to see the PC and to cancel. Unknown types need the record.
/// </summary>
internal static class AuditPolicy
{
    private static readonly FrozenSet<string> Optional = new[]
    {
        "system.hello", "auth.begin", "auth.prove", "account.refresh",
        "pc.status", "metrics.snapshot", "metrics.history", "rgb.status", "apps.list", "profiles.list", "automations.list", "history.list",
        "power.cancel", "screen.stop", "files.upload.cancel", "automations.stop",
    }.ToFrozenSet(StringComparer.Ordinal);

    public static bool RequiresRecord(string type, object? payload) =>
        !Optional.Contains(type) && !(type == "input.button" && payload is InputButtonPayload { Action: ButtonAction.Up });
}

using System.Collections.Frozen;
using Nexus.Core.Input;
using Nexus.Core.Protocol;

namespace Nexus.Agent.Server;

/// <summary>
/// Which validated commands may run only after their audit line is written (AUDIT-FULL-1, owner decision):
/// every action and every read of content. The exceptions read state, sign in, or stop something, so a full
/// disk never leaves the phone without a way to see the PC and to cancel. Unknown types need the record.
/// Also which log a command belongs to (AUDIT-ROT-1): audit.log for actions, audit.requests.log for the rest.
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

    /// <summary>Known before the command runs: it goes to audit.log whatever its result.</summary>
    public static bool IsAction(ValidatedCommand command) =>
        command.Spec.Risk != RiskClass.Read || RequiresRecord(command.Spec.Type, command.Payload);

    /// <summary>True: the result goes to audit.log; false: to audit.requests.log. Of sign-ins only the successful ones are actions.</summary>
    public static bool GoesToAuditLog(ValidatedCommand command, bool ok) => IsAction(command) || (ok && command.Spec.Type == "auth.prove");
}

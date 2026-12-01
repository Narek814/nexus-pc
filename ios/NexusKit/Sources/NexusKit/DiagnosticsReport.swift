import Foundation

/// One agent error as it goes into the exported Diagnostics log. There is deliberately no field for the
/// PC's message: only white-listed fields can reach the report.
public struct DiagnosticsEntry: Equatable, Sendable {
    public let date: Date
    /// Section where it happened (`control`, `files`, …); `nil` if not known.
    public let section: String?
    public let code: String
    public let details: ServerErrorDetails?

    public init(date: Date, section: String?, code: String, details: ServerErrorDetails?) {
        self.date = date
        self.section = section
        self.code = code
        self.details = details
    }
}

/// Text of "Export Log" (Help → Diagnostics). A pure function: the caller passes only white-listed
/// values, so the report never contains the PC's messages, the PC name, pcId, addresses, ports,
/// deviceId, key or certificate fingerprints, tokens, command payloads or typed text.
public enum DiagnosticsReport {
    /// - Parameters:
    ///   - connectionState: a fixed word (`notPaired`, `connecting`, `online`, `offline`), never a text.
    ///   - plan, entitlementState: only from agents with the `entitlements.v1` marker; otherwise `nil`.
    ///   - entries: in any order; the report lists them newest first.
    public static func text(generatedAt: Date, appVersion: String, osVersion: String, connectionState: String,
                            plan: String?, entitlementState: String?, capabilities: Set<String>,
                            screenJpegMode: Bool, entries: [DiagnosticsEntry]) -> String {
        var lines: [String] = []
        lines.append("Nexus PC diagnostics")
        lines.append("generated: \(timestamp(generatedAt))")
        lines.append("app: \(clean(appVersion))")
        lines.append("os: \(clean(osVersion))")
        lines.append("connection: \(token(connectionState))")
        if let plan {
            lines.append("plan: \(token(plan))")
        }
        if let entitlementState {
            lines.append("entitlementState: \(token(entitlementState))")
        }
        lines.append("screen: \(screenJpegMode ? "jpeg" : "video")")
        lines.append("capabilities: \(capabilityList(capabilities))")
        lines.append("errors: \(entries.count)")
        for entry in entries.sorted(by: { $0.date > $1.date }) {
            var fields = [timestamp(entry.date), "section=\(entry.section.map(token) ?? "-")", "code=\(token(entry.code))"]
            if let details = entry.details {
                if let feature = details.feature {
                    fields.append("feature=\(knownFeatures.contains(feature) ? feature : "other")")
                }
                if let state = details.state {
                    fields.append("state=\(knownStates.contains(state) ? state : "other")")
                }
                if let limit = details.limit {
                    fields.append("limit=\(limit)")
                }
                if let retryAfter = details.retryAfter {
                    fields.append("retryAfter=\(retryAfter)")
                }
            }
            lines.append(fields.joined(separator: " "))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// At most this many capabilities are looked at; the rest of a larger list is ignored.
    static let capabilityInputLimit = 200

    /// Capabilities printed by name (S3-2): protocol v1 commands and markers. Any other name could
    /// carry free text from the PC, so it is only counted as `other=N`.
    static let knownCapabilities: Set<String> = [
        "system.hello", "auth.begin", "auth.prove", "pair.request", "account.refresh", "pc.status",
        "power.shutdown", "power.restart", "power.sleep", "power.lock", "power.cancel",
        "apps.list", "apps.launch", "apps.close",
        "profiles.list", "profiles.upsert", "profiles.delete", "profiles.run",
        "metrics.snapshot", "metrics.history", "alerts.get", "alerts.set", "alerts.test",
        "rgb.status", "rgb.apply", "rgb.profiles.apply", "rgb.profiles.upsert", "rgb.profiles.delete",
        "files.list", "files.read", "files.hash",
        "files.upload.begin", "files.upload.chunk", "files.upload.finish", "files.upload.cancel",
        "clipboard.get", "clipboard.set",
        "input.move", "input.moveTo", "input.button", "input.scroll", "input.key", "input.text", "input.media",
        "screen.start", "screen.stop", "screen.frame", "screen.video",
        "automations.list", "automations.upsert", "automations.delete", "automations.run", "automations.stop",
        "history.list", "devices.revoke",
        "entitlements.v1",
    ]

    /// Real `details.feature` ids sent by the agent (PlanPolicy.cs).
    static let knownFeatures: Set<String> = ["automations", "files", "files.unlimited", "monitoring.extended",
                                             "profiles", "rgb.sync", "screen.video"]

    /// `entitlementState` values from docs/API.md.
    static let knownStates: Set<String> = ["none", "active", "grace", "expired", "revoked"]

    /// Known names sorted, then `other=N` if the PC sent names outside the catalogue.
    static func capabilityList(_ capabilities: Set<String>) -> String {
        let considered = capabilities.sorted().prefix(capabilityInputLimit)
        var names = considered.filter { knownCapabilities.contains($0) }.sorted()
        let other = considered.count - names.count
        if other > 0 {
            names.append("other=\(other)")
        }
        return names.joined(separator: ", ")
    }

    /// ISO 8601, UTC ("2026-11-28T18:05:00Z").
    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Codes and ids from the PC are protocol words (`plan.limit`, `screen.video`): anything else is
    /// dropped, so a free-form text can never ride in a code field. At most 64 characters.
    static func token(_ value: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let kept = String(value.filter { allowed.contains($0) }.prefix(64))
        return kept.isEmpty ? "-" : kept
    }

    /// App and OS versions: one line, at most 64 characters.
    static func clean(_ value: String) -> String {
        String(value.filter { !$0.isNewline }.prefix(64))
    }
}

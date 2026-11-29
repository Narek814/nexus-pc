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
        lines.append("capabilities: \(capabilities.map(token).sorted().joined(separator: ", "))")
        lines.append("errors: \(entries.count)")
        for entry in entries.sorted(by: { $0.date > $1.date }) {
            var fields = [timestamp(entry.date), "section=\(entry.section.map(token) ?? "-")", "code=\(token(entry.code))"]
            if let details = entry.details {
                if let feature = details.feature {
                    fields.append("feature=\(token(feature))")
                }
                if let state = details.state {
                    fields.append("state=\(token(state))")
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

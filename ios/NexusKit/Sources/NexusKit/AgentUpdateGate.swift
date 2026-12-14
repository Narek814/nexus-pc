import Foundation

/// Soft "update the agent" hint (ENT-ON-5). Nothing is blocked; this only decides whether to show the hint.
public enum AgentUpdateGate {
    /// First agent version with the Pro entitlement check.
    public static let minimumVersion = "0.4.0"

    /// `nil` (old agents don't send `agentVersion`) → outdated. A malformed string → not outdated (don't scare).
    /// Compares numerically part by part, so "0.10.0" > "0.4.0" and "0.2.150" < "0.4.0".
    public static func isOutdated(agentVersion: String?, minimum: String = minimumVersion) -> Bool {
        guard let agentVersion else {
            return true
        }
        guard let have = parse(agentVersion), let need = parse(minimum) else {
            return false
        }
        return have.lexicographicallyPrecedes(need)
    }

    /// Key for remembering a dismissal: the same PC with the same agent version stays hidden.
    public static func dismissalKey(pcId: String, agentVersion: String?) -> String {
        "agentUpdateHint.dismissed.\(pcId).\(agentVersion ?? "none")"
    }

    static func parse(_ text: String) -> [Int]? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else {
            return nil
        }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else {
                return nil
            }
            numbers.append(value)
        }
        return numbers
    }
}

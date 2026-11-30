import Foundation

/// Display grouping for account code fields (no logic beyond inserting the separator).
/// TOTP: 6 digits in 3+3 with a space; PC sign-in code: 8 characters in 4+4 with "-" (XXXX-XXXX).
public enum AccountCodeFormat {
    public static func grouped(_ code: String, groupSize: Int, separator: String = " ") -> String {
        guard groupSize > 0 else { return code }
        var result = ""
        for (index, character) in code.enumerated() {
            if index > 0, index.isMultiple(of: groupSize) { result.append(separator) }
            result.append(character)
        }
        return result
    }
}

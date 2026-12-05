import Foundation

/// Parses human-readable sizes as printed by Docker and other CLIs ("1.2GB", "512kB", "3 GiB", "0B").
enum SizeParser {
    /// Docker (go-units) uses decimal units for "kB/MB/GB" and binary units for "KiB/MiB/GiB".
    static func parse(_ text: String) -> Int64? {
        var s = text.trimmingCharacters(in: .whitespaces)
        // "6.248GB (84%)" → "6.248GB"
        if let paren = s.firstIndex(of: "(") { s = String(s[..<paren]).trimmingCharacters(in: .whitespaces) }
        if s.isEmpty || s == "N/A" || s == "-" { return nil }

        let numberChars = CharacterSet(charactersIn: "0123456789.,")
        let numberPart = String(s.unicodeScalars.prefix { numberChars.contains($0) })
        let unitPart = s.dropFirst(numberPart.count).trimmingCharacters(in: .whitespaces)
        guard let value = Double(numberPart.replacingOccurrences(of: ",", with: "")), value >= 0 else { return nil }

        guard let multiplier = multiplier(for: unitPart) else { return nil }
        return Int64((value * multiplier).rounded())
    }

    private static func multiplier(for unit: String) -> Double? {
        switch unit.lowercased() {
        case "", "b", "byte", "bytes": return 1
        case "k", "kb": return 1e3
        case "m", "mb": return 1e6
        case "g", "gb": return 1e9
        case "t", "tb": return 1e12
        case "p", "pb": return 1e15
        case "kib": return 1024
        case "mib": return pow(1024, 2)
        case "gib": return pow(1024, 3)
        case "tib": return pow(1024, 4)
        case "pib": return pow(1024, 5)
        default: return nil
        }
    }
}

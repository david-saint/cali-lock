import Foundation

// MARK: - Watch Pairing Code

/// The short code a person reads off the Mac and types on the watch to pair them. Both sides normalise it the
/// same way (case, spaces and dashes don't matter) before deriving the TLS-PSK key, so `k7qf9-mx2hd` and
/// `K7QF9 MX2HD` pair.
public enum WatchPairingCode {
    /// No 0/O, 1/I/L or U: nothing that reads two ways on a watch keyboard.
    public static let alphabet = Array("23456789ABCDEFGHJKMNPQRSTVWXYZ")
    /// 10 symbols of a 30-symbol alphabet: about 49 bits, typed in two groups of five.
    public static let length = 10

    /// A fresh random code, grouped for reading: `K7QF9-MX2HD`.
    public static func generate<G: RandomNumberGenerator>(using generator: inout G) -> String {
        let symbols = (0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] }
        return format(String(symbols))
    }

    public static func generate() -> String {
        var generator = SystemRandomNumberGenerator()
        return generate(using: &generator)
    }

    /// Upper-cases and drops everything but letters and digits.
    public static func normalize(_ code: String) -> String {
        String(code.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII })
    }

    /// Groups a normalised code in fives for display.
    public static func format(_ code: String) -> String {
        let clean = normalize(code)
        return stride(from: 0, to: clean.count, by: 5).map { start in
            let lower = clean.index(clean.startIndex, offsetBy: start)
            let upper = clean.index(lower, offsetBy: min(5, clean.count - start))
            return String(clean[lower..<upper])
        }.joined(separator: "-")
    }
}

public extension WatchLANPairingCredential {
    /// Derives the credential from a typed pairing code, normalised so both devices agree.
    init(pairingCode: String) throws {
        try self.init(passcode: WatchPairingCode.normalize(pairingCode))
    }
}

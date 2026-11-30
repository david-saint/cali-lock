import Foundation

/// Numbers in the coach's prose (lock header, schedule messages, menu bar sentences): spelled out from one to
/// twenty, digits above that, so "a five-minute reset" reads and sounds the same everywhere.
public enum SpokenNumbers {
    private static let words = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"
    ]

    /// "one" ... "twenty" for 1...20; digits otherwise ("0", "25").
    public static func word(_ n: Int) -> String {
        (1...words.count).contains(n) ? words[n - 1] : "\(n)"
    }

    /// "five-minute" for 1...20 (spelled out), "25-minute" above that ("0-minute" at zero).
    public static func minuteAdjective(_ minutes: Int) -> String {
        "\(word(minutes))-minute"
    }

    /// "one minute", "three minutes", "25 minutes".
    public static func minutes(_ minutes: Int) -> String {
        minutes == 1 ? "one minute" : "\(word(minutes)) minutes"
    }

    /// `word(n)` with its first letter capitalised, for the start of a sentence ("Three re-entry days left.").
    public static func sentenceStartWord(_ n: Int) -> String {
        let w = word(n)
        return w.prefix(1).uppercased() + w.dropFirst()
    }
}

import Foundation

/// Text normalization shared by indexing and querying.
///
/// Index-time and query-time normalization *must* be the same function:
/// the classic search bug is folding diacritics on one side only, after
/// which "café" is indexed as "cafe" but queried as "café" and never
/// matches. One tokenizer, used by both paths, makes that class of bug
/// impossible.
public enum Tokenizer {
    /// Lowercases, folds diacritics, and splits on anything that is not a
    /// letter or digit. Arabic, CJK, and other scripts pass through as
    /// whole words (no stemming — see docs/adr/0002), except that Arabic
    /// vowel marks and tatweel are dropped.
    public static func tokenize(_ text: String) -> [String] {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var tokens: [String] = []
        var current = ""
        for scalar in folded.unicodeScalars where !isOptionalArabicMark(scalar) {
            if CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens.map(stripArabicDefiniteArticle)
    }

    /// Marks a writer may add to an Arabic word or leave out: tatweel, which
    /// only stretches it, and the vowel marks (tashkeel). Foundation's
    /// diacritic folding keeps both, and both count as alphanumerics.
    /// Hamza and madda are part of the letter and stay.
    private static func isOptionalArabicMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0640, 0x064B...0x0652, 0x0670: return true
        default: return false
        }
    }

    /// Arabic listings write "التركيز" where users search "تركيز".
    /// Stripping the definite article ال from longer tokens (both sides,
    /// same function) closes that gap without pretending to stem Arabic.
    /// Short tokens are left alone: in "الله" or "الى" the ال is the word.
    private static func stripArabicDefiniteArticle(_ token: String) -> String {
        guard token.count > 4, token.hasPrefix("ال") else { return token }
        return String(token.dropFirst(2))
    }
}

/// Bounded Levenshtein distance for typo tolerance.
///
/// Returns `nil` as soon as the distance provably exceeds `maxDistance`,
/// so candidate generation over the vocabulary stays cheap: most terms
/// are rejected by the length check or an early row minimum.
public enum EditDistance {
    public static func bounded(_ a: String, _ b: String, maxDistance: Int) -> Int? {
        let aChars = Array(a)
        let bChars = Array(b)
        if abs(aChars.count - bChars.count) > maxDistance { return nil }
        if aChars.isEmpty { return bChars.count <= maxDistance ? bChars.count : nil }
        if bChars.isEmpty { return aChars.count <= maxDistance ? aChars.count : nil }

        var previous = Array(0...bChars.count)
        var current = [Int](repeating: 0, count: bChars.count + 1)
        for i in 1...aChars.count {
            current[0] = i
            var rowMinimum = current[0]
            for j in 1...bChars.count {
                let substitution = previous[j - 1] + (aChars[i - 1] == bChars[j - 1] ? 0 : 1)
                current[j] = min(previous[j] + 1, current[j - 1] + 1, substitution)
                rowMinimum = min(rowMinimum, current[j])
            }
            if rowMinimum > maxDistance { return nil }
            swap(&previous, &current)
        }
        let distance = previous[bChars.count]
        return distance <= maxDistance ? distance : nil
    }

    /// Typo budget by term length: short terms get none (a 1-edit change to
    /// a 3-letter word is a different word), long terms get two.
    public static func allowedTypos(forTermLength length: Int) -> Int {
        switch length {
        case ..<4: return 0
        case 4...7: return 1
        default: return 2
        }
    }
}

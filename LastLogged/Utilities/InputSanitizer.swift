import Foundation

enum InputSanitizer {
    /// Maximum lengths for each field type
    static let maxTrackerNameLength = 100
    static let maxCategoryNameLength = 50
    static let maxNotesLength = 2000

    /// Sanitize user input text by stripping control characters,
    /// zero-width characters, normalizing whitespace, and enforcing length limits.
    static func sanitize(_ text: String, maxLength: Int) -> String {
        var result = visibleText(text)

        // Normalize internal whitespace (collapse multiple spaces to one)
        while result.contains("  ") {
            result = result.replacingOccurrences(of: "  ", with: " ")
        }

        // Trim leading/trailing whitespace
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)

        // Enforce max length
        if result.count > maxLength {
            result = String(result.prefix(maxLength))
        }
        // The server counts code points, and one emoji can be several. Going over
        // would get the whole row refused.
        while result.unicodeScalars.count > maxLength {
            result.removeLast()
        }

        return result
    }

    /// Drops characters nobody can see: control characters, zero-width spaces,
    /// bidi overrides. The two invisible characters that emoji are built from stay
    /// where they do that job, or a family would come out as four separate people.
    private static func visibleText(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var kept = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            let follows = kept.last.map(isEmojiPart) ?? false
            switch scalar {
            case "\n", "\t":
                kept.append(scalar)
            case "\u{FE0F}": // emoji variation selector
                if kept.last?.properties.isEmoji == true { kept.append(scalar) }
            case "\u{200D}": // joiner
                let next = scalars.indices.contains(index + 1) ? scalars[index + 1] : nil
                if follows, next.map(isEmojiPart) == true { kept.append(scalar) }
            default:
                if !scalar.properties.isDefaultIgnorableCodePoint, !CharacterSet.controlCharacters.contains(scalar) {
                    kept.append(scalar)
                }
            }
        }
        return String(kept)
    }

    /// Digits count as emoji in Unicode, hence the lower bound.
    private static func isEmojiPart(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\u{FE0F}" || (scalar.properties.isEmoji && scalar.value > 0x2000)
    }

    /// Sanitize a tracker name
    static func sanitizeTrackerName(_ text: String) -> String {
        sanitize(text, maxLength: maxTrackerNameLength)
    }

    /// Sanitize a category name
    static func sanitizeCategoryName(_ text: String) -> String {
        sanitize(text, maxLength: maxCategoryNameLength)
    }

    /// Sanitize notes text
    static func sanitizeNotes(_ text: String) -> String {
        sanitize(text, maxLength: maxNotesLength)
    }

    /// Returns remaining characters for display
    static func remainingCharacters(text: String, maxLength: Int) -> Int {
        max(0, maxLength - text.count)
    }
}

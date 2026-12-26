package com.pearsonmedia.lastlogged.util

/** Cleans typed text the way `InputSanitizer.swift` does, since both write the same rows. */
object InputSanitizer {

    const val MAX_TRACKER_NAME = 100
    const val MAX_CATEGORY_NAME = 50
    const val MAX_NOTES = 2000

    private const val JOINER = 0x200D
    private const val EMOJI_STYLE = 0xFE0F
    private const val KEYCAP_BASES = "0123456789#*\u00A9\u00AE"

    fun sanitize(text: String, maxLength: Int): String =
        limit(visibleText(text).replace(Regex("\\s+"), " ").trim(), maxLength).trim()

    fun sanitizeTrackerName(text: String): String = sanitize(text, MAX_TRACKER_NAME)

    fun sanitizeCategoryName(text: String): String = sanitize(text, MAX_CATEGORY_NAME)

    /** Notes keep their line breaks. */
    fun sanitizeNotes(text: String): String = limit(
        text.lines()
            .joinToString("\n") { sanitize(it, MAX_NOTES) }
            .replace(Regex("\n{3,}"), "\n\n")
            .trim(),
        MAX_NOTES
    ).trim()

    fun remainingCharacters(text: String, maxLength: Int): Int = maxLength - text.length

    /**
     * At most [maxLength] UTF-16 units, which is never more than the server's count of code
     * points. Drops a whole emoji rather than leaving half of one.
     */
    fun limit(text: String, maxLength: Int): String {
        if (text.length <= maxLength) return text
        var end = maxLength
        while (end > 0 && isInsideEmoji(text, end)) end--
        return text.substring(0, end)
    }

    private fun isInsideEmoji(text: String, index: Int): Boolean {
        val next = text[index]
        return next.isLowSurrogate() || next.code == JOINER || next.code == EMOJI_STYLE ||
            text[index - 1].code == JOINER || text.codePointAt(index) in SKIN_TONES
    }

    /**
     * Drops characters nobody can see: control characters, zero-width spaces, direction
     * overrides. The two invisible characters emoji are built from stay where they do that
     * job, or a family would come out as separate people.
     */
    private fun visibleText(text: String): String {
        val points = text.codePoints().toArray()
        val kept = StringBuilder(text.length)
        points.forEachIndexed { index, point ->
            val last = if (kept.isEmpty()) null else kept.codePointBefore(kept.length)
            val keep = when {
                point == EMOJI_STYLE -> last != null && (isEmojiPart(last) || last < 0x100 && last.toChar() in KEYCAP_BASES)
                point == JOINER ->
                    last != null && isEmojiPart(last) && points.getOrNull(index + 1)?.let(::isEmojiPart) == true
                else -> !isInvisible(point)
            }
            if (keep) kept.appendCodePoint(point)
        }
        return kept.toString()
    }

    private val SKIN_TONES = 0x1F3FB..0x1F3FF

    /** By block, because older Android versions don't know the newest emoji by name. */
    private fun isEmojiPart(point: Int): Boolean =
        point == EMOJI_STYLE || point in 0x1F000..0x1FAFF || point in 0x2190..0x2BFF ||
            point in intArrayOf(0x203C, 0x2049, 0x2122, 0x2139, 0x3030, 0x303D, 0x3297, 0x3299)

    /** Control characters except white space, and Unicode's default-ignorable ones. */
    private fun isInvisible(point: Int): Boolean = when (point) {
        '\n'.code, '\r'.code, '\t'.code -> false
        0x00AD, 0x034F, 0x061C, 0x3164, 0xFEFF, 0xFFA0 -> true
        in 0x115F..0x1160, in 0x17B4..0x17B5, in 0x180B..0x180F, in 0x200B..0x200F, in 0x2028..0x202E,
        in 0x2060..0x206F, in 0xFE00..0xFE0F, in 0xFFF0..0xFFFB, in 0x1BCA0..0x1BCA3,
        in 0x1D173..0x1D17A, in 0xE0000..0xE0FFF -> true
        else -> Character.getType(point) == Character.CONTROL.toInt() ||
            Character.getType(point) == Character.SURROGATE.toInt()
    }
}

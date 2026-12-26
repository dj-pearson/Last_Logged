package com.pearsonmedia.lastlogged.util

/** How many logs a tracker needs before the app says so. Few enough to stay a surprise. */
object StreakUtil {
    val MILESTONES: List<Int> = listOf(3, 7, 14, 30, 100)

    /** [logCount] if it has just reached a milestone. */
    fun milestoneFor(logCount: Int): Int? = logCount.takeIf { it in MILESTONES }
}

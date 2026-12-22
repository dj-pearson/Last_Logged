package com.pearsonmedia.lastlogged.data.repository

/** [averageIntervalDays] is null until there are two logs to measure between. */
data class LogStats(
    val total: Int = 0,
    val streak: Int = 0,
    val averageIntervalDays: Int? = null
)

package com.pearsonmedia.lastlogged.data.repository

/** Whether the current plan has room for one more active tracker. */
fun interface TrackerQuota {
    fun canCreateTracker(activeTrackers: Int): Boolean
}

/** The free plan is full. Nothing was written; the caller opens the paywall. */
class TrackerLimitException : Exception("The free plan has no room for another tracker")

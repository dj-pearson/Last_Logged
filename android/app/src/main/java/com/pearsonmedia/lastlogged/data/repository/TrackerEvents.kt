package com.pearsonmedia.lastlogged.data.repository

/** Told once for each tracker created and each completion logged, wherever in the app it happened. */
interface TrackerEvents {
    fun onItemCreated() = Unit
    fun onItemLogged() = Unit

    data object None : TrackerEvents
}

package com.pearsonmedia.lastlogged.data.repository

/** Told after every committed local write, so sync can be scheduled in one place. */
fun interface LocalChangeListener {
    fun onLocalChange()
}

package com.pearsonmedia.lastlogged.util

/** What the screens call "now". Tests that compare pictures or dates hold it still. */
object AppClock {
    @Volatile
    internal var source: () -> Long = System::currentTimeMillis

    fun now(): Long = source()
}

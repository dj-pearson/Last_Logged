package com.pearsonmedia.lastlogged.service

/** Where failures that shouldn't happen go. [context] is a fixed label, never user content. */
fun interface ErrorReporter {
    fun capture(throwable: Throwable, context: String)

    companion object {
        val None = ErrorReporter { _, _ -> }
    }
}

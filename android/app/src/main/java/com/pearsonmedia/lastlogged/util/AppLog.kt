package com.pearsonmedia.lastlogged.util

import android.util.Log
import com.pearsonmedia.lastlogged.BuildConfig

/**
 * The only place that calls [Log]. Exception messages from the auth, sync and billing
 * SDKs can quote the server's response, so a release build logs the exception's class
 * and nothing else about it. [what] must be written here, never built from a response.
 */
object AppLog {

    internal var verbose = BuildConfig.DEBUG

    fun d(tag: String, what: String) {
        if (verbose) Log.d(tag, what)
    }

    fun w(tag: String, what: String, cause: Throwable? = null) {
        Log.w(tag, line(what, cause))
    }

    fun e(tag: String, what: String, cause: Throwable? = null) {
        Log.e(tag, line(what, cause))
    }

    private fun line(what: String, cause: Throwable?): String = when {
        cause == null -> what
        verbose -> "$what: ${cause.javaClass.simpleName}: ${cause.message}"
        else -> "$what: ${cause.javaClass.simpleName}"
    }
}

package com.pearsonmedia.lastlogged

import java.io.File

/** A file of the repository, by its path from the root. Tests run in the module's directory. */
fun repoFile(path: String): File =
    generateSequence(File("").absoluteFile) { it.parentFile }.map { File(it, path) }.first { it.exists() }

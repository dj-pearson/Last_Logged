package com.pearsonmedia.lastlogged.sync

import java.io.File

data class Column(val name: String, val notNull: Boolean, val hasDefault: Boolean)

/**
 * Reads the columns of a table out of supabase/migrations, enough of the DDL to
 * check what the app sends against the schema that will receive it.
 */
object MigrationColumns {

    private val sql: String by lazy {
        val dir = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "supabase/migrations") }
            .first { it.isDirectory }
        dir.listFiles { f -> f.extension == "sql" }!!.sortedBy { it.name }
            .joinToString("\n") { it.readText() }
            .replace(Regex("--[^\n]*"), "")
    }

    fun of(table: String): Map<String, Column> {
        val columns = linkedMapOf<String, Column>()

        val create = Regex(
            "CREATE TABLE (?:IF NOT EXISTS )?(?:public\\.)?$table \\((.*?)\\n\\);",
            RegexOption.DOT_MATCHES_ALL
        ).find(sql) ?: error("No CREATE TABLE for $table")
        create.groupValues[1].lines().map { it.trim().trimEnd(',') }.forEach { line ->
            val name = line.substringBefore(' ')
            if (name.isNotEmpty() && name == name.lowercase()) columns[name] = parse(name, line)
        }

        Regex("ALTER TABLE (?:public\\.)?$table\\s(.*?);", RegexOption.DOT_MATCHES_ALL).findAll(sql)
            .flatMap { it.groupValues[1].split(',') }
            .map { it.trim() }
            .forEach { clause ->
                Regex("ADD COLUMN (?:IF NOT EXISTS )?(\\w+)(.*)", RegexOption.DOT_MATCHES_ALL).find(clause)?.let {
                    val name = it.groupValues[1]
                    columns.putIfAbsent(name, parse(name, clause))
                }
                Regex("ALTER COLUMN (\\w+) SET NOT NULL").find(clause)?.let {
                    val name = it.groupValues[1]
                    columns[name] = columns.getValue(name).copy(notNull = true)
                }
                Regex("ALTER COLUMN (\\w+) SET DEFAULT").find(clause)?.let {
                    val name = it.groupValues[1]
                    columns[name] = columns.getValue(name).copy(hasDefault = true)
                }
            }
        return columns
    }

    private fun parse(name: String, ddl: String) = Column(
        name = name,
        notNull = "NOT NULL" in ddl || "PRIMARY KEY" in ddl,
        hasDefault = Regex("\\bDEFAULT\\b").containsMatchIn(ddl)
    )
}

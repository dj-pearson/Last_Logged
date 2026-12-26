package com.pearsonmedia.lastlogged.util

import com.pearsonmedia.lastlogged.data.sync.formatTimestamp
import com.pearsonmedia.lastlogged.data.sync.parseTimestamp
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.time.DateTimeException
import java.util.UUID
import kotlin.experimental.and
import kotlin.experimental.or

/**
 * An export file as it's read back, version 1. docs/data-file.md describes it, and
 * `ExportDocument.swift` is its counterpart. [DataExporter] writes it here. Sections this app
 * doesn't know, such as the server's account details, are ignored.
 */
@Serializable
data class ExportDocument(
    val categories: List<Category>,
    val trackerItems: List<Tracker>,
    val completionLogs: List<Log>
) {
    @Serializable
    data class Category(
        @Serializable(IdText::class) val id: String,
        val name: String,
        val iconName: String,
        val colorHex: String,
        val sortOrder: Int,
        val isDefault: Boolean
    )

    @Serializable
    data class Tracker(
        @Serializable(IdText::class) val id: String,
        val name: String,
        @Serializable(IdText::class) val categoryId: String,
        val iconName: String,
        val sortOrder: Int,
        val isArchived: Boolean,
        @Serializable(TimeText::class) val createdAt: Long,
        /** Missing in files from before the format had a version. */
        @Serializable(TimeText::class) val updatedAt: Long? = null,
        val reminderIntervalDays: Int? = null
    )

    @Serializable
    data class Log(
        @Serializable(IdText::class) val id: String,
        @Serializable(IdText::class) val trackerItemId: String,
        @Serializable(TimeText::class) val completedAt: Long,
        val notes: String? = null
    )

    enum class Problem { NOT_AN_EXPORT, NEWER_VERSION }

    class ReadException(val problem: Problem, cause: Throwable? = null) : Exception(problem.name, cause)

    companion object {
        private val json = Json { ignoreUnknownKeys = true }

        /** @throws ReadException if this isn't an export this version can read. */
        fun read(text: String): ExportDocument = try {
            val root = json.parseToJsonElement(text.removePrefix("\uFEFF")) as? JsonObject
                ?: throw ReadException(Problem.NOT_AN_EXPORT)
            // Looked at first: a newer format may not decode at all, and deserves the
            // message that helps.
            val version = (root["schemaVersion"] as? JsonPrimitive)?.intOrNull
            if (version != null && version > DataExporter.SCHEMA_VERSION) throw ReadException(Problem.NEWER_VERSION)
            json.decodeFromJsonElement(serializer(), root)
        } catch (e: IllegalArgumentException) {
            // SerializationException is one of these, and so is a malformed id.
            throw ReadException(Problem.NOT_AN_EXPORT, e)
        }

        /**
         * The id an imported row gets in an account that doesn't have it yet. The file may come
         * from someone else's account, and the server refuses a row whose id belongs to another
         * user. Made from both ids, the same way as on iOS, so importing the same file twice, on
         * either phone, adds nothing the second time.
         */
        fun importedId(id: String, owner: String): String {
            val hash = MessageDigest.getInstance("SHA-256").digest((owner.lowercase() + id.lowercase()).toByteArray())
            // Version 8: made from something of our own.
            hash[6] = hash[6] and 0x0F or 0x80.toByte()
            hash[8] = hash[8] and 0x3F or 0x80.toByte()
            val bytes = ByteBuffer.wrap(hash)
            return UUID(bytes.getLong(), bytes.getLong()).toString()
        }
    }
}

/** Lower case, as Postgres and this app write ids. Older iOS versions wrote upper case. */
internal object IdText : KSerializer<String> {
    private val format = Regex("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}")
    override val descriptor = PrimitiveSerialDescriptor("id", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: String) = encoder.encodeString(value)
    override fun deserialize(decoder: Decoder): String =
        decoder.decodeString().lowercase().also { if (!format.matches(it)) throw SerializationException("Not an id") }
}

/** An ISO 8601 time as milliseconds. */
internal object TimeText : KSerializer<Long> {
    override val descriptor = PrimitiveSerialDescriptor("time", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Long) =
        encoder.encodeString(formatTimestamp(value))

    override fun deserialize(decoder: Decoder): Long = try {
        parseTimestamp(decoder.decodeString().replace(' ', 'T'))
    } catch (e: DateTimeException) {
        throw SerializationException("Not a time", e)
    }
}

package com.pearsonmedia.lastlogged.data.local

import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

/**
 * Adds what sync needs: tombstones, edit times and a sync status on every table,
 * a nullable reminder interval, and the `sync_state` row.
 *
 * Tables are rebuilt because SQLite can't relax NOT NULL in place, and adding
 * NOT NULL columns would leave defaults behind that the entities don't declare.
 * Room runs migrations with foreign keys off, so dropping `tracker_items` doesn't
 * cascade into the logs.
 *
 * Every row comes out PENDING: version 1 marked trackers as synced when the
 * server had refused them.
 */
val MIGRATION_1_2 = object : Migration(1, 2) {
    override fun migrate(db: SupportSQLiteDatabase) {
        val now = System.currentTimeMillis()

        db.execSQL(
            "CREATE TABLE `tracker_items_new` (`id` TEXT NOT NULL, `name` TEXT NOT NULL, `category_id` TEXT, " +
                "`reminder_interval_days` INTEGER, `last_completed_at` INTEGER, `created_at` INTEGER NOT NULL, " +
                "`sort_order` INTEGER NOT NULL, `icon_name` TEXT NOT NULL, `is_archived` INTEGER NOT NULL, " +
                "`sync_status` TEXT NOT NULL, `updated_at` INTEGER NOT NULL, `deleted_at` INTEGER, PRIMARY KEY(`id`))"
        )
        db.execSQL(
            "INSERT INTO tracker_items_new (id, name, category_id, reminder_interval_days, last_completed_at, " +
                "created_at, sort_order, icon_name, is_archived, sync_status, updated_at, deleted_at) " +
                "SELECT id, name, category_id, reminder_interval_days, last_completed_at, " +
                "created_at, sort_order, icon_name, is_archived, 'PENDING', updated_at, NULL FROM tracker_items"
        )
        db.execSQL("DROP TABLE tracker_items")
        db.execSQL("ALTER TABLE tracker_items_new RENAME TO tracker_items")

        db.execSQL(
            "CREATE TABLE `completion_logs_new` (`id` TEXT NOT NULL, `tracker_item_id` TEXT NOT NULL, " +
                "`completed_at` INTEGER NOT NULL, `notes` TEXT, `created_at` INTEGER NOT NULL, " +
                "`updated_at` INTEGER NOT NULL, `deleted_at` INTEGER, `sync_status` TEXT NOT NULL, PRIMARY KEY(`id`), " +
                "FOREIGN KEY(`tracker_item_id`) REFERENCES `tracker_items`(`id`) ON UPDATE NO ACTION ON DELETE CASCADE )"
        )
        db.execSQL(
            "INSERT INTO completion_logs_new (id, tracker_item_id, completed_at, notes, created_at, updated_at, " +
                "deleted_at, sync_status) SELECT id, tracker_item_id, completed_at, notes, completed_at, " +
                "completed_at, NULL, 'PENDING' FROM completion_logs"
        )
        db.execSQL("DROP TABLE completion_logs")
        db.execSQL("ALTER TABLE completion_logs_new RENAME TO completion_logs")
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS `index_completion_logs_tracker_item_id` ON `completion_logs` (`tracker_item_id`)"
        )

        db.execSQL(
            "CREATE TABLE `tracker_categories_new` (`id` TEXT NOT NULL, `name` TEXT NOT NULL, " +
                "`icon_name` TEXT NOT NULL, `color_hex` TEXT NOT NULL, `sort_order` INTEGER NOT NULL, " +
                "`is_default` INTEGER NOT NULL, `created_at` INTEGER NOT NULL, `updated_at` INTEGER NOT NULL, " +
                "`deleted_at` INTEGER, `sync_status` TEXT NOT NULL, PRIMARY KEY(`id`))"
        )
        db.execSQL(
            "INSERT INTO tracker_categories_new (id, name, icon_name, color_hex, sort_order, is_default, " +
                "created_at, updated_at, deleted_at, sync_status) SELECT id, name, icon_name, color_hex, " +
                "sort_order, is_default, $now, $now, NULL, 'PENDING' FROM tracker_categories"
        )
        db.execSQL("DROP TABLE tracker_categories")
        db.execSQL("ALTER TABLE tracker_categories_new RENAME TO tracker_categories")

        db.execSQL(
            "CREATE TABLE IF NOT EXISTS `sync_state` (`id` INTEGER NOT NULL, `owner_auth_id` TEXT, " +
                "`remote_user_id` TEXT, `cursor` TEXT, `last_synced_at` INTEGER, PRIMARY KEY(`id`))"
        )
    }
}

/** One index over both columns: a tracker's history, totals and streak are all read by time. */
val MIGRATION_2_3 = object : Migration(2, 3) {
    override fun migrate(db: SupportSQLiteDatabase) {
        db.execSQL("DROP INDEX IF EXISTS `index_completion_logs_tracker_item_id`")
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS `index_completion_logs_tracker_item_id_completed_at` " +
                "ON `completion_logs` (`tracker_item_id`, `completed_at`)"
        )
    }
}

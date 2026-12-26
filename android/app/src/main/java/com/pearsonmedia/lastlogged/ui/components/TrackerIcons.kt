package com.pearsonmedia.lastlogged.ui.components

import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.DirectionsRun
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.Alarm
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bed
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.Brush
import androidx.compose.material.icons.filled.BugReport
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.CardGiftcard
import androidx.compose.material.icons.filled.Celebration
import androidx.compose.material.icons.filled.ChatBubble
import androidx.compose.material.icons.filled.Checkroom
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Construction
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.CrueltyFree
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.DesktopWindows
import androidx.compose.material.icons.filled.DirectionsCar
import androidx.compose.material.icons.filled.Eco
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FitnessCenter
import androidx.compose.material.icons.filled.Flag
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.FormatPaint
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.Healing
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Hvac
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material.icons.filled.Key
import androidx.compose.material.icons.filled.Laptop
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.LocalCafe
import androidx.compose.material.icons.filled.LocalFireDepartment
import androidx.compose.material.icons.filled.LocalGasStation
import androidx.compose.material.icons.filled.LocalLaundryService
import androidx.compose.material.icons.filled.Map
import androidx.compose.material.icons.filled.MedicalInformation
import androidx.compose.material.icons.filled.MedicalServices
import androidx.compose.material.icons.filled.Medication
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.OilBarrel
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Pets
import androidx.compose.material.icons.filled.Phone
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material.icons.filled.Print
import androidx.compose.material.icons.filled.Public
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.Restaurant
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Sell
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.SetMeal
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Shower
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.TakeoutDining
import androidx.compose.material.icons.filled.TaskAlt
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.TireRepair
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.WaterDrop
import androidx.compose.material.icons.filled.WavingHand
import androidx.compose.material.icons.filled.WbSunny
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.ui.graphics.vector.ImageVector
import com.pearsonmedia.lastlogged.R

/**
 * One icon both apps can draw. [symbol] is the SF Symbol name iOS uses, and it's what gets
 * stored and synced. [oldNames] are the Material names early Android builds wrote.
 */
class TrackerIcon(
    val symbol: String,
    @param:StringRes val label: Int,
    vararg val oldNames: String,
    draw: () -> ImageVector
) {
    val vector: ImageVector by lazy(draw)
}

class IconGroup(@param:StringRes val title: Int, val icons: List<TrackerIcon>)

/** The icons of the iOS picker, in Material's drawing. */
object TrackerIcons {

    const val DEFAULT = "checkmark.circle"

    val groups: List<IconGroup> = listOf(
        IconGroup(R.string.icon_group_general, listOf(
            TrackerIcon("checkmark.circle", R.string.icon_checkmark_circle, "checklist", "category", "task_alt") { Icons.Filled.TaskAlt },
            TrackerIcon("star.fill", R.string.icon_star_fill) { Icons.Filled.Star },
            TrackerIcon("heart.fill", R.string.icon_heart_fill, "favorite") { Icons.Filled.Favorite },
            TrackerIcon("bell.fill", R.string.icon_bell_fill) { Icons.Filled.Notifications },
            TrackerIcon("flag.fill", R.string.icon_flag_fill) { Icons.Filled.Flag },
            TrackerIcon("bookmark.fill", R.string.icon_bookmark_fill) { Icons.Filled.Bookmark },
            TrackerIcon("tag.fill", R.string.icon_tag_fill) { Icons.Filled.Sell },
            TrackerIcon("pin.fill", R.string.icon_pin_fill) { Icons.Filled.PushPin },
            TrackerIcon("bolt.fill", R.string.icon_bolt_fill) { Icons.Filled.Bolt },
            TrackerIcon("calendar", R.string.icon_calendar) { Icons.Filled.CalendarMonth },
            TrackerIcon("clock.fill", R.string.icon_clock_fill) { Icons.Filled.Schedule },
            TrackerIcon("alarm.fill", R.string.icon_alarm_fill) { Icons.Filled.Alarm },
            TrackerIcon("stopwatch.fill", R.string.icon_stopwatch_fill) { Icons.Filled.Timer }
        )),
        IconGroup(R.string.icon_group_home, listOf(
            TrackerIcon("house.fill", R.string.icon_house_fill, "home", "roofing") { Icons.Filled.Home },
            TrackerIcon("lightbulb.fill", R.string.icon_lightbulb_fill) { Icons.Filled.Lightbulb },
            TrackerIcon("fan.fill", R.string.icon_fan_fill) { Icons.Filled.Hvac },
            TrackerIcon("wind", R.string.icon_wind, "air") { Icons.Filled.Air },
            TrackerIcon("flame.fill", R.string.icon_flame_fill) { Icons.Filled.LocalFireDepartment },
            TrackerIcon("drop.fill", R.string.icon_drop_fill, "water_drop") { Icons.Filled.WaterDrop },
            TrackerIcon("sensor.fill", R.string.icon_sensor_fill, "sensors") { Icons.Filled.Sensors },
            TrackerIcon("wrench.fill", R.string.icon_wrench_fill) { Icons.Filled.Build },
            TrackerIcon("hammer.fill", R.string.icon_hammer_fill, "hardware") { Icons.Filled.Construction },
            TrackerIcon("paintbrush.fill", R.string.icon_paintbrush_fill) { Icons.Filled.FormatPaint },
            TrackerIcon("leaf.fill", R.string.icon_leaf_fill) { Icons.Filled.Eco },
            TrackerIcon("trash.fill", R.string.icon_trash_fill) { Icons.Filled.Delete },
            TrackerIcon("key.fill", R.string.icon_key_fill) { Icons.Filled.Key },
            TrackerIcon("washer.fill", R.string.icon_washer_fill, "dry_cleaning") { Icons.Filled.LocalLaundryService },
            TrackerIcon("bed.double.fill", R.string.icon_bed_double_fill) { Icons.Filled.Bed },
            TrackerIcon("sparkles", R.string.icon_sparkles, "filter_alt") { Icons.Filled.AutoAwesome }
        )),
        IconGroup(R.string.icon_group_health, listOf(
            TrackerIcon("heart.text.square.fill", R.string.icon_heart_text_square_fill, "health_and_safety") { Icons.Filled.MonitorHeart },
            TrackerIcon("cross.case.fill", R.string.icon_cross_case_fill, "medical_services", "vaccines") { Icons.Filled.MedicalServices },
            TrackerIcon("stethoscope", R.string.icon_stethoscope) { Icons.Filled.MedicalInformation },
            TrackerIcon("pills.fill", R.string.icon_pills_fill) { Icons.Filled.Medication },
            TrackerIcon("bandage.fill", R.string.icon_bandage_fill) { Icons.Filled.Healing },
            TrackerIcon("eye.fill", R.string.icon_eye_fill, "visibility") { Icons.Filled.Visibility },
            TrackerIcon("figure.walk", R.string.icon_figure_walk) { Icons.AutoMirrored.Filled.DirectionsWalk },
            TrackerIcon("figure.run", R.string.icon_figure_run) { Icons.AutoMirrored.Filled.DirectionsRun },
            TrackerIcon("dumbbell.fill", R.string.icon_dumbbell_fill) { Icons.Filled.FitnessCenter }
        )),
        IconGroup(R.string.icon_group_car, listOf(
            TrackerIcon("car.fill", R.string.icon_car_fill, "directions_car") { Icons.Filled.DirectionsCar },
            TrackerIcon("fuelpump.fill", R.string.icon_fuelpump_fill) { Icons.Filled.LocalGasStation },
            TrackerIcon("gauge.open.with.lines.needle.33percent", R.string.icon_gauge_open_with_lines_needle_33percent, "speed") { Icons.Filled.Speed },
            TrackerIcon("engine.combustion.fill", R.string.icon_engine_combustion_fill) { Icons.Filled.Settings },
            TrackerIcon("oilcan.fill", R.string.icon_oilcan_fill, "oil_barrel") { Icons.Filled.OilBarrel },
            TrackerIcon("tire.fill", R.string.icon_tire_fill, "tire_repair") { Icons.Filled.TireRepair }
        )),
        IconGroup(R.string.icon_group_personal, listOf(
            TrackerIcon("person.fill", R.string.icon_person_fill, "person") { Icons.Filled.Person },
            TrackerIcon("scissors", R.string.icon_scissors, "content_cut") { Icons.Filled.ContentCut },
            TrackerIcon("tshirt.fill", R.string.icon_tshirt_fill) { Icons.Filled.Checkroom },
            TrackerIcon("comb.fill", R.string.icon_comb_fill, "brush") { Icons.Filled.Brush },
            TrackerIcon("shower.fill", R.string.icon_shower_fill) { Icons.Filled.Shower }
        )),
        IconGroup(R.string.icon_group_people, listOf(
            TrackerIcon("person.2.fill", R.string.icon_person_2_fill, "group") { Icons.Filled.Group },
            TrackerIcon("phone.fill", R.string.icon_phone_fill, "phone") { Icons.Filled.Phone },
            TrackerIcon("envelope.fill", R.string.icon_envelope_fill) { Icons.Filled.Email },
            TrackerIcon("gift.fill", R.string.icon_gift_fill) { Icons.Filled.CardGiftcard },
            TrackerIcon("party.popper.fill", R.string.icon_party_popper_fill) { Icons.Filled.Celebration },
            TrackerIcon("hand.wave.fill", R.string.icon_hand_wave_fill) { Icons.Filled.WavingHand },
            TrackerIcon("bubble.left.fill", R.string.icon_bubble_left_fill) { Icons.Filled.ChatBubble }
        )),
        IconGroup(R.string.icon_group_pets, listOf(
            TrackerIcon("pawprint.fill", R.string.icon_pawprint_fill, "pets") { Icons.Filled.Pets },
            TrackerIcon("hare.fill", R.string.icon_hare_fill) { Icons.Filled.CrueltyFree },
            TrackerIcon("fish.fill", R.string.icon_fish_fill) { Icons.Filled.SetMeal },
            TrackerIcon("ant.fill", R.string.icon_ant_fill, "bug_report") { Icons.Filled.BugReport }
        )),
        IconGroup(R.string.icon_group_food, listOf(
            TrackerIcon("fork.knife", R.string.icon_fork_knife, "restaurant") { Icons.Filled.Restaurant },
            TrackerIcon("cup.and.saucer.fill", R.string.icon_cup_and_saucer_fill) { Icons.Filled.LocalCafe },
            TrackerIcon("takeoutbag.and.cup.and.straw.fill", R.string.icon_takeoutbag_and_cup_and_straw_fill) { Icons.Filled.TakeoutDining }
        )),
        IconGroup(R.string.icon_group_outdoors, listOf(
            TrackerIcon("sun.max.fill", R.string.icon_sun_max_fill) { Icons.Filled.WbSunny },
            TrackerIcon("cloud.fill", R.string.icon_cloud_fill) { Icons.Filled.Cloud },
            TrackerIcon("snowflake", R.string.icon_snowflake) { Icons.Filled.AcUnit },
            TrackerIcon("map.fill", R.string.icon_map_fill) { Icons.Filled.Map },
            TrackerIcon("globe", R.string.icon_globe) { Icons.Filled.Public }
        )),
        IconGroup(R.string.icon_group_things, listOf(
            TrackerIcon("desktopcomputer", R.string.icon_desktopcomputer) { Icons.Filled.DesktopWindows },
            TrackerIcon("laptopcomputer", R.string.icon_laptopcomputer) { Icons.Filled.Laptop },
            TrackerIcon("iphone", R.string.icon_iphone) { Icons.Filled.Smartphone },
            TrackerIcon("printer.fill", R.string.icon_printer_fill) { Icons.Filled.Print },
            TrackerIcon("wifi", R.string.icon_wifi) { Icons.Filled.Wifi },
            TrackerIcon("doc.fill", R.string.icon_doc_fill) { Icons.Filled.Description },
            TrackerIcon("folder.fill", R.string.icon_folder_fill) { Icons.Filled.Folder },
            TrackerIcon("tray.fill", R.string.icon_tray_fill) { Icons.Filled.Inbox },
            TrackerIcon("archivebox.fill", R.string.icon_archivebox_fill) { Icons.Filled.Inventory2 },
            TrackerIcon("camera.fill", R.string.icon_camera_fill) { Icons.Filled.PhotoCamera }
        ))
    )

    val all: List<TrackerIcon> = groups.flatMap { it.icons }

    private val byName: Map<String, TrackerIcon> =
        all.flatMap { icon -> (icon.oldNames.toList() + icon.symbol).map { it to icon } }.toMap()

    fun find(name: String): TrackerIcon? = byName[name]

    /** A symbol chosen on iOS that isn't in the list still gets a picture here. */
    fun vector(name: String): ImageVector = (find(name) ?: byName.getValue(DEFAULT)).vector

    /** What to send to the server: iOS can't draw a Material name. Unknown names pass through. */
    fun symbolFor(name: String): String = find(name)?.symbol ?: name
}

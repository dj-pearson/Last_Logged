import Foundation

/// The symbols a tracker or category can have, with the names people read and VoiceOver
/// speaks. The symbol name is what gets stored and synced; Android draws the same list.
struct TrackerIcon: Identifiable, Equatable, Sendable {
    let symbol: String
    let name: String
    var id: String { symbol }

    struct Group: Identifiable, Sendable {
        let title: String
        let icons: [TrackerIcon]
        var id: String { title }
    }

    static let fallback = "checkmark.circle"

    /// Never the raw symbol name, which means nothing outside Xcode.
    static func name(for symbol: String) -> String {
        names[symbol] ?? String(localized: "Custom icon")
    }

    private static let names = Dictionary(
        groups.flatMap(\.icons).map { ($0.symbol, $0.name) }, uniquingKeysWith: { first, _ in first }
    )

    static let groups: [Group] = [
        Group(title: String(localized: "General"), icons: [
            TrackerIcon(symbol: "checkmark.circle", name: String(localized: "Check")),
            TrackerIcon(symbol: "star.fill", name: String(localized: "Star")),
            TrackerIcon(symbol: "heart.fill", name: String(localized: "Heart")),
            TrackerIcon(symbol: "bell.fill", name: String(localized: "Bell")),
            TrackerIcon(symbol: "flag.fill", name: String(localized: "Flag")),
            TrackerIcon(symbol: "bookmark.fill", name: String(localized: "Bookmark")),
            TrackerIcon(symbol: "tag.fill", name: String(localized: "Tag")),
            TrackerIcon(symbol: "pin.fill", name: String(localized: "Pin")),
            TrackerIcon(symbol: "bolt.fill", name: String(localized: "Bolt")),
            TrackerIcon(symbol: "calendar", name: String(localized: "Calendar")),
            TrackerIcon(symbol: "clock.fill", name: String(localized: "Clock")),
            TrackerIcon(symbol: "alarm.fill", name: String(localized: "Alarm clock")),
            TrackerIcon(symbol: "stopwatch.fill", name: String(localized: "Stopwatch")),
        ]),
        Group(title: String(localized: "Home"), icons: [
            TrackerIcon(symbol: "house.fill", name: String(localized: "House")),
            TrackerIcon(symbol: "lightbulb.fill", name: String(localized: "Light bulb")),
            TrackerIcon(symbol: "fan.fill", name: String(localized: "Fan")),
            TrackerIcon(symbol: "wind", name: String(localized: "Air")),
            TrackerIcon(symbol: "flame.fill", name: String(localized: "Flame")),
            TrackerIcon(symbol: "drop.fill", name: String(localized: "Water drop")),
            TrackerIcon(symbol: "sensor.fill", name: String(localized: "Sensor")),
            TrackerIcon(symbol: "wrench.fill", name: String(localized: "Wrench")),
            TrackerIcon(symbol: "hammer.fill", name: String(localized: "Hammer")),
            TrackerIcon(symbol: "paintbrush.fill", name: String(localized: "Paintbrush")),
            TrackerIcon(symbol: "leaf.fill", name: String(localized: "Leaf")),
            TrackerIcon(symbol: "trash.fill", name: String(localized: "Trash")),
            TrackerIcon(symbol: "key.fill", name: String(localized: "Key")),
            TrackerIcon(symbol: "washer.fill", name: String(localized: "Washing machine")),
            TrackerIcon(symbol: "bed.double.fill", name: String(localized: "Bed")),
            TrackerIcon(symbol: "sparkles", name: String(localized: "Cleaning")),
        ]),
        Group(title: String(localized: "Health"), icons: [
            TrackerIcon(symbol: "heart.text.square.fill", name: String(localized: "Health record")),
            TrackerIcon(symbol: "cross.case.fill", name: String(localized: "Medical kit")),
            TrackerIcon(symbol: "stethoscope", name: String(localized: "Checkup")),
            TrackerIcon(symbol: "pills.fill", name: String(localized: "Pills")),
            TrackerIcon(symbol: "bandage.fill", name: String(localized: "Bandage")),
            TrackerIcon(symbol: "eye.fill", name: String(localized: "Eye")),
            TrackerIcon(symbol: "figure.walk", name: String(localized: "Walk")),
            TrackerIcon(symbol: "figure.run", name: String(localized: "Run")),
            TrackerIcon(symbol: "dumbbell.fill", name: String(localized: "Weights")),
        ]),
        Group(title: String(localized: "Car"), icons: [
            TrackerIcon(symbol: "car.fill", name: String(localized: "Car")),
            TrackerIcon(symbol: "fuelpump.fill", name: String(localized: "Fuel")),
            TrackerIcon(symbol: "gauge.open.with.lines.needle.33percent", name: String(localized: "Gauge")),
            TrackerIcon(symbol: "engine.combustion.fill", name: String(localized: "Engine")),
            TrackerIcon(symbol: "oilcan.fill", name: String(localized: "Oil")),
            TrackerIcon(symbol: "tire.fill", name: String(localized: "Tire")),
        ]),
        Group(title: String(localized: "Personal"), icons: [
            TrackerIcon(symbol: "person.fill", name: String(localized: "Person")),
            TrackerIcon(symbol: "scissors", name: String(localized: "Scissors")),
            TrackerIcon(symbol: "tshirt.fill", name: String(localized: "Clothes")),
            TrackerIcon(symbol: "comb.fill", name: String(localized: "Brush")),
            TrackerIcon(symbol: "shower.fill", name: String(localized: "Shower")),
        ]),
        Group(title: String(localized: "People"), icons: [
            TrackerIcon(symbol: "person.2.fill", name: String(localized: "People")),
            TrackerIcon(symbol: "phone.fill", name: String(localized: "Phone")),
            TrackerIcon(symbol: "envelope.fill", name: String(localized: "Letter")),
            TrackerIcon(symbol: "gift.fill", name: String(localized: "Gift")),
            TrackerIcon(symbol: "party.popper.fill", name: String(localized: "Party")),
            TrackerIcon(symbol: "hand.wave.fill", name: String(localized: "Wave")),
            TrackerIcon(symbol: "bubble.left.fill", name: String(localized: "Message")),
        ]),
        Group(title: String(localized: "Pets"), icons: [
            TrackerIcon(symbol: "pawprint.fill", name: String(localized: "Paw")),
            TrackerIcon(symbol: "hare.fill", name: String(localized: "Rabbit")),
            TrackerIcon(symbol: "fish.fill", name: String(localized: "Fish")),
            TrackerIcon(symbol: "ant.fill", name: String(localized: "Bug")),
        ]),
        Group(title: String(localized: "Food"), icons: [
            TrackerIcon(symbol: "fork.knife", name: String(localized: "Meal")),
            TrackerIcon(symbol: "cup.and.saucer.fill", name: String(localized: "Coffee")),
            TrackerIcon(symbol: "takeoutbag.and.cup.and.straw.fill", name: String(localized: "Takeaway")),
        ]),
        Group(title: String(localized: "Outdoors"), icons: [
            TrackerIcon(symbol: "sun.max.fill", name: String(localized: "Sun")),
            TrackerIcon(symbol: "cloud.fill", name: String(localized: "Cloud")),
            TrackerIcon(symbol: "snowflake", name: String(localized: "Snowflake")),
            TrackerIcon(symbol: "map.fill", name: String(localized: "Map")),
            TrackerIcon(symbol: "globe", name: String(localized: "Globe")),
        ]),
        Group(title: String(localized: "Things"), icons: [
            TrackerIcon(symbol: "desktopcomputer", name: String(localized: "Computer")),
            TrackerIcon(symbol: "laptopcomputer", name: String(localized: "Laptop")),
            TrackerIcon(symbol: "iphone", name: String(localized: "Phone handset")),
            TrackerIcon(symbol: "printer.fill", name: String(localized: "Printer")),
            TrackerIcon(symbol: "wifi", name: String(localized: "Wi-Fi")),
            TrackerIcon(symbol: "doc.fill", name: String(localized: "Document")),
            TrackerIcon(symbol: "folder.fill", name: String(localized: "Folder")),
            TrackerIcon(symbol: "tray.fill", name: String(localized: "Tray")),
            TrackerIcon(symbol: "archivebox.fill", name: String(localized: "Archive box")),
            TrackerIcon(symbol: "camera.fill", name: String(localized: "Camera")),
        ]),
    ]
}

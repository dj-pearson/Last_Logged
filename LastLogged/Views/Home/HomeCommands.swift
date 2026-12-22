import SwiftUI

/// What the iPad menu bar and a hardware keyboard can ask of Home.
enum HomeCommand {
    case newTracker, search, settings, sync, log, logWithDetails, edit
}

struct HomeCommandTarget {
    let hasSelection: Bool
    let perform: (HomeCommand) -> Void
}

private struct HomeCommandKey: FocusedValueKey {
    typealias Value = HomeCommandTarget
}

extension FocusedValues {
    var homeCommands: HomeCommandTarget? {
        get { self[HomeCommandKey.self] }
        set { self[HomeCommandKey.self] = newValue }
    }
}

struct HomeCommands: Commands {
    @FocusedValue(\.homeCommands) private var home

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            button("New Tracker", .newTracker, "n")
        }
        CommandGroup(replacing: .appSettings) {
            button("Settings", .settings, ",")
        }
        CommandMenu("Tracker") {
            Group {
                button("Log Now", .log, "l")
                button("Log with Date and Notes", .logWithDetails, "l", [.command, .shift])
                button("Edit", .edit, "e")
            }
            .disabled(home?.hasSelection != true)
            Divider()
            button("Search", .search, "f")
            button("Sync Now", .sync, "r")
        }
    }

    private func button(
        _ title: LocalizedStringKey, _ command: HomeCommand, _ key: KeyEquivalent,
        _ modifiers: EventModifiers = .command
    ) -> some View {
        Button(title) { home?.perform(command) }
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(home == nil)
    }
}

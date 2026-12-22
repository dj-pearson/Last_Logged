import UIKit

/// The SF Symbol to draw for a stored icon name. The name itself is kept as it came:
/// other devices, and Android, have to recognize it.
enum SymbolName {
    static let fallback = "checkmark.circle"

    /// Names in use on every platform that this iOS doesn't have a symbol for.
    private static let substitutes = ["tire.fill": "steeringwheel"]

    /// Never an empty space, which is what SwiftUI draws for a name it doesn't know.
    static func drawable(_ name: String) -> String {
        for candidate in [name, substitutes[name]].compactMap({ $0 }) where UIImage(systemName: candidate) != nil {
            return candidate
        }
        return fallback
    }
}

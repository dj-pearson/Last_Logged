import SwiftUI
import WidgetKit

@main
struct LastLoggedWidgetBundle: WidgetBundle {
    var body: some Widget {
        LastLoggedWidget()
        LastLoggedLiveActivity()
    }
}

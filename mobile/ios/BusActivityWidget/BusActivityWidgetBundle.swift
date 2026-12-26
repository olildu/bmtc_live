import SwiftUI
import WidgetKit

@main
struct BusActivityWidgetBundle: WidgetBundle {
    var body: some Widget {
        BusLiveActivity()
        TripLiveActivity()
    }
}

import SwiftUI
import WidgetKit

@main
struct HookWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        OpportunityControl()
        PauseControl()
        ScratchControl()
        RitualActivityWidget()
    }
}

import AppIntents
import SwiftUI
import WidgetKit

@main
struct WideAwakeControlBundle: WidgetBundle {
    var body: some Widget {
        WideAwakeMenuControl()
    }
}

/// Opens the whole WideAwake menu, as a click on the menu bar icon does.
struct WideAwakeMenuControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.local.wideawake.app.controls.menu") {
            ControlWidgetButton(action: ShowMenuIntent()) {
                Label("WideAwake", systemImage: "eye.fill")
                    .controlWidgetActionHint("Open WideAwake")
            }
        }
        .displayName("WideAwake")
        .description("Open the WideAwake menu.")
    }
}

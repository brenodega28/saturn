import SaturnUI
import SwiftUI

struct NewChatButton<Label: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder let label: Label

    var body: some View {
        let target = model.soleNewChatTarget
        ActionButton(key: target?.key ?? "newChat", action: { model.requestNewChat() }) { label }
            .actionTracker(target?.workspace)
    }
}

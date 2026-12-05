import SwiftUI
import VikunjaCore

struct LabelsSection: View {
    let labels: [VikunjaCore.Label]
    let onEdit: () -> Void

    var body: some View {
        if !labels.isEmpty {
            SectionBlock(
                title: String(localized: "Labels", bundle: .module),
                trailing: AnyView(SectionHeaderButton(
                    title: String(localized: "Edit", bundle: .module),
                    systemImage: "pencil",
                    action: onEdit,
                )),
            ) {
                LabelsWrap(labels: labels)
            }
        }
    }
}

import SwiftUI
import VikunjaCore

/// The task's labels. The whole section opens the label picker.
struct LabelsSection: View {
    let labels: [VikunjaCore.Label]
    let onOpen: () -> Void

    var body: some View {
        if !labels.isEmpty {
            Button(action: onOpen) {
                SectionBlock(title: String(localized: "Labels", bundle: .module)) {
                    LabelsWrap(labels: labels)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Labels", bundle: .module))
            .accessibilityValue(Text(verbatim: labels.map(\.title).formatted(.list(type: .and))))
            .accessibilityIdentifier("taskDetail.labels")
        }
    }
}

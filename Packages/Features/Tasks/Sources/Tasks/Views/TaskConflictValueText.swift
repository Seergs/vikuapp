import SwiftUI
import VikuDesignSystem
import VikunjaCore

/// One version of a conflicting field's value. Text fields highlight what
/// that side changed from the original: added words in green, removed words
/// in red and struck through. A long description shows only the text around
/// its changes.
struct TaskConflictValueText: View {
    let field: TaskConflictField
    let values: TaskConflictValues
    let base: TaskConflictValues

    var body: some View {
        ConflictDiffText(
            text: TaskConflictFieldDisplay.value(field, in: values),
            diff: TaskConflictFieldDisplay.textDiff(field, in: values, base: base),
        )
    }
}

import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

struct RemindersSection: View {
    let reminders: [TaskReminder]
    let deliveryWarning: ReminderDeliveryWarning?
    let onOpen: () -> Void

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        SectionBlock(
            title: String(localized: "Reminders", bundle: .module),
            trailing: AnyView(
                Button(action: onOpen) {
                    Label {
                        Text(reminders.isEmpty ? "Add Reminder" : "Manage", bundle: .module)
                    } icon: {
                        Image(systemName: reminders.isEmpty ? "plus" : "chevron.right")
                            .font(VikuFont.caption)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.brand)
                .textCase(nil)
                .accessibilityIdentifier("taskDetail.reminders"),
            ),
        ) {
            if reminders.isEmpty {
                Text("No reminders set.", bundle: .module)
                    .font(VikuFont.subheadline)
                    .foregroundStyle(palette.textTertiary)
            } else {
                VStack(spacing: VikuSpacing.sm) {
                    ForEach(Array(reminders.enumerated()), id: \.offset) { _, reminder in
                        Button(action: onOpen) {
                            TaskReminderLabel(reminder: reminder)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
                                .padding(.vertical, VikuSpacing.sm)
                                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm))
                        }
                        .buttonStyle(.plain)
                    }
                    if let deliveryWarning {
                        ReminderDeliveryWarningBanner(warning: deliveryWarning)
                    }
                }
            }
        }
    }
}

private struct ReminderDeliveryWarningBanner: View {
    let warning: ReminderDeliveryWarning

    @Environment(\.vikuPalette) private var palette

    private var message: String {
        switch warning {
        case .pushDisabled:
            String(
                localized: "Won't ring on this iPhone: push notifications are off. Turn them on in Settings.",
                bundle: .module,
            )
        case .eventNotSubscribed:
            String(
                localized: "Won't ring on this iPhone: reminders are off for this project. Turn them on in Settings.",
                bundle: .module,
            )
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(palette.semanticDangerText)
            Text(verbatim: message)
                .font(VikuFont.footnote)
                .foregroundStyle(palette.semanticDangerText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, VikuSpacing.md - VikuSpacing.xxs)
        .padding(.vertical, VikuSpacing.sm)
        .background(
            palette.semanticDanger.opacity(0.12),
            in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous),
        )
    }
}

struct TaskReminderLabel: View {
    let reminder: TaskReminder

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(spacing: VikuSpacing.sm) {
            Image(systemName: "bell")
                .font(VikuFont.subheadline)
                .foregroundStyle(palette.brand)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                Text(verbatim: ReminderFormatter.label(for: reminder))
                    .font(VikuFont.subheadline.weight(.medium))
                    .foregroundStyle(palette.textPrimary)
                Text(verbatim: ReminderFormatter.preciseLabel(for: reminder))
                    .font(VikuFont.caption)
                    .foregroundStyle(palette.textSecondary)
            }
        }
    }
}

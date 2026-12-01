import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

struct RemindersRow: View {
    let reminders: [TaskReminder]
    let deliveryWarning: ReminderDeliveryWarning?
    let isUpdating: Bool
    let onOpen: () -> Void

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        let singleReminder = reminders.count == 1 ? reminders.first : nil
        let iconColor = VikuColor.AccentTint.amber.color

        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            Button(action: onOpen) {
                HStack(spacing: VikuSpacing.sm) {
                    if let singleReminder {
                        TaskReminderLabel(reminder: singleReminder, iconColor: iconColor)
                    } else {
                        HStack(spacing: VikuSpacing.sm) {
                            Image(systemName: "bell")
                                .foregroundStyle(iconColor)
                                .accessibilityHidden(true)
                            multipleRemindersLabel
                                .fontWeight(.medium)
                                .foregroundStyle(palette.textPrimary)
                        }
                        .font(VikuFont.subheadline)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(VikuFont.caption.weight(.semibold))
                        .foregroundStyle(palette.textTertiary)
                }
                .frame(minHeight: VikuSpacing.xxl)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isUpdating)
            .accessibilityIdentifier("taskDetail.reminders")
            .accessibilityLabel(Text("Reminders", bundle: .module))
            .accessibilityValue(singleReminder.map { Text(verbatim: ReminderFormatter.label(for: $0)) }
                ?? multipleRemindersLabel)
            if let deliveryWarning {
                ReminderDeliveryWarningBanner(warning: deliveryWarning)
            }
        }
        .padding(.horizontal, VikuSpacing.md)
        .padding(.vertical, VikuSpacing.sm)
    }

    private var multipleRemindersLabel: Text {
        Text("Multiple reminders", bundle: .module)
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
    var iconColor: Color?

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(spacing: VikuSpacing.sm) {
            Image(systemName: "bell")
                .font(VikuFont.subheadline)
                .foregroundStyle(iconColor ?? palette.brand)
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

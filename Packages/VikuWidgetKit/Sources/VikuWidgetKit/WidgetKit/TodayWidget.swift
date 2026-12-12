#if canImport(WidgetKit)
import SwiftUI
import WidgetKit

/// The "Today" home-screen widget: overdue / due-today / upcoming tasks from
/// the configured Vikunja account. Add `TodayWidget()` to the extension's
/// `WidgetBundle`.
public struct TodayWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: VikuWidgetConfig.todayWidgetKind,
            intent: WidgetConnectionIntent.self,
            provider: TodayTimelineProvider(),
        ) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("Today", bundle: .module))
        .description(Text("Tasks that are overdue, due today, or coming up.", bundle: .module))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        // We control the inset ourselves (`TodayWidgetView` adds its own
        // padding) so the content isn't double-margined.
        .contentMarginsDisabled()
    }
}

#Preview(as: .systemMedium) {
    TodayWidget()
} timeline: {
    TodayEntry(date: .now, state: .content(.placeholder))
    TodayEntry(date: .now, state: .notConnected)
}
#endif

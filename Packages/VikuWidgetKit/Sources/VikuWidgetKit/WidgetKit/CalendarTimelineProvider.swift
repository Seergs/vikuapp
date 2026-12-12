#if canImport(WidgetKit)
import Foundation
import WidgetKit

public struct CalendarEntry: TimelineEntry, Sendable {
    public let date: Date
    public let state: CalendarWidgetState

    public init(date: Date, state: CalendarWidgetState) {
        self.date = date
        self.state = state
    }
}

struct CalendarTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> CalendarEntry {
        CalendarEntry(date: .now, state: .content(.placeholder))
    }

    func snapshot(for configuration: WidgetConnectionIntent, in context: Context) async -> CalendarEntry {
        if context.isPreview {
            return placeholder(in: context)
        }
        let loader = VikuWidgetEnvironment.makeCalendarSnapshotLoader()
        let state = await loader.loadLocalState(accountID: configuration.connection?.id) ?? .unavailable
        return CalendarEntry(date: .now, state: state)
    }

    func timeline(for configuration: WidgetConnectionIntent, in _: Context) async -> Timeline<CalendarEntry> {
        let loader = VikuWidgetEnvironment.makeCalendarSnapshotLoader()
        let state = await loader.loadState(accountID: configuration.connection?.id)
        let entry = CalendarEntry(date: .now, state: state)
        let nextRefresh = entry.date.addingTimeInterval(VikuWidgetConfig.refreshInterval)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }
}
#endif

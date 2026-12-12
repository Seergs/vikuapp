#if canImport(WidgetKit)
import Foundation
import WidgetKit

public struct TodayEntry: TimelineEntry, Sendable {
    public let date: Date
    public let state: TodayWidgetState

    public init(date: Date, state: TodayWidgetState) {
        self.date = date
        self.state = state
    }
}

struct TodayTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> TodayEntry {
        TodayEntry(date: .now, state: .content(.placeholder))
    }

    func snapshot(for configuration: WidgetConnectionIntent, in context: Context) async -> TodayEntry {
        if context.isPreview {
            return placeholder(in: context)
        }
        let loader = VikuWidgetEnvironment.makeSnapshotLoader()
        let state = await loader.loadLocalState(accountID: configuration.connection?.id) ?? .unavailable
        return TodayEntry(date: .now, state: state)
    }

    func timeline(for configuration: WidgetConnectionIntent, in _: Context) async -> Timeline<TodayEntry> {
        let loader = VikuWidgetEnvironment.makeSnapshotLoader()
        let state = await loader.loadState(accountID: configuration.connection?.id)
        let entry = TodayEntry(date: .now, state: state)
        let nextRefresh = entry.date.addingTimeInterval(VikuWidgetConfig.refreshInterval)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }
}
#endif

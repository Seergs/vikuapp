#if os(iOS)
import SwiftUI
import WidgetKit

public struct ProjectWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: VikuWidgetConfig.projectWidgetKind,
            intent: ProjectWidgetIntent.self,
            provider: ProjectTimelineProvider(),
        ) { entry in
            ProjectWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("Project", bundle: .module))
        .description(Text("Pending tasks from a project you choose.", bundle: .module))
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct ProjectWidgetEntry: TimelineEntry {
    let date: Date
    let state: ProjectWidgetState
}

private struct ProjectTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> ProjectWidgetEntry {
        ProjectWidgetEntry(date: .now, state: .content(.placeholder))
    }

    func snapshot(for configuration: ProjectWidgetIntent, in context: Context) async -> ProjectWidgetEntry {
        if context.isPreview {
            return placeholder(in: context)
        }
        return await entry(for: configuration, allowSync: false)
    }

    func timeline(for configuration: ProjectWidgetIntent, in _: Context) async -> Timeline<ProjectWidgetEntry> {
        let entry = await entry(for: configuration, allowSync: true)
        let nextRefresh = entry.date.addingTimeInterval(VikuWidgetConfig.refreshInterval)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    private func entry(for configuration: ProjectWidgetIntent, allowSync: Bool) async -> ProjectWidgetEntry {
        let selection = configuration.project.flatMap { ProjectWidgetSelection(id: $0.id) }
        let loader = VikuWidgetEnvironment.makeProjectSnapshotLoader()
        let state = await loader.loadState(for: selection, allowSync: allowSync)
        return ProjectWidgetEntry(date: .now, state: state)
    }
}
#endif

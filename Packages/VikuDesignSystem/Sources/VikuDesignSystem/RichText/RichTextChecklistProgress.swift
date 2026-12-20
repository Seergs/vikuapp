import Foundation

struct RichTextChecklistProgress: Equatable {
    private(set) var completed = 0
    private(set) var total = 0

    var isComplete: Bool {
        completed == total
    }

    var fractionCompleted: Double {
        Double(completed) / Double(total)
    }

    fileprivate mutating func countItems(in blocks: [RichTextBlock]) {
        for block in blocks {
            switch block {
            case let .taskList(items):
                for item in items {
                    total += 1
                    if item.isChecked {
                        completed += 1
                    }
                    countItems(in: item.content)
                }
            case let .bulletList(items), let .orderedList(_, items):
                for item in items {
                    countItems(in: item.content)
                }
            case let .blockquote(children):
                countItems(in: children)
            case let .table(table):
                for cell in table.rows.joined() {
                    countItems(in: cell.content)
                }
            case .paragraph, .heading, .codeBlock, .thematicBreak, .image:
                break
            }
        }
    }
}

extension RichText {
    /// Count the same task items as the detail renderer, including nested lists.
    /// Cache by source so an edit invalidates the count even for the same task ID.
    @MainActor
    static func checklistProgress(in html: String?) -> RichTextChecklistProgress? {
        guard let html, html.contains("<") else { return nil }
        let key = html as NSString
        if let cached = checklistProgressCache.object(forKey: key) {
            return cached.progress
        }

        var summary = RichTextChecklistProgress()
        summary.countItems(in: parse(html))
        let progress = summary.total > 0 ? summary : nil
        checklistProgressCache.setObject(ChecklistProgressEntry(progress: progress), forKey: key, cost: html.utf8.count)
        return progress
    }

    @MainActor private static let checklistProgressCache: NSCache<NSString, ChecklistProgressEntry> = {
        let cache = NSCache<NSString, ChecklistProgressEntry>()
        cache.countLimit = 512
        cache.totalCostLimit = 2 * 1024 * 1024
        return cache
    }()
}

private final class ChecklistProgressEntry {
    let progress: RichTextChecklistProgress?

    init(progress: RichTextChecklistProgress?) {
        self.progress = progress
    }
}

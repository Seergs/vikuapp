import Foundation

/// A word-level comparison of one version of a text field against the text
/// it started from, for highlighting what that side changed.
struct TaskConflictTextDiff: Equatable {
    enum Kind: Equatable {
        case same
        case added
        case removed
        /// Stands in for unchanged text left out of an excerpt.
        case omitted
    }

    struct Segment: Equatable {
        let text: String
        let kind: Kind

        var isChange: Bool {
            kind == .added || kind == .removed
        }

        var isSpace: Bool {
            kind == .same && text.allSatisfy(\.isWhitespace)
        }
    }

    let segments: [Segment]

    var hasChanges: Bool {
        segments.contains { $0.kind == .added || $0.kind == .removed }
    }

    /// The words of `kind`, joined, for describing the change to VoiceOver.
    func words(_ kind: Kind) -> String {
        segments.filter { $0.kind == kind }.map(\.text)
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Compares `text` against `base` word by word. Removed words come
    /// before the words that replaced them, as in a classic diff.
    static func compare(_ text: String, to base: String) -> Self {
        let old = tokens(of: base)
        let new = tokens(of: text)
        let difference = new.difference(from: old)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case let .remove(offset, _, _): removed.insert(offset)
            case let .insert(offset, _, _): inserted.insert(offset)
            }
        }
        var segments: [Segment] = []
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < old.count || newIndex < new.count {
            if oldIndex < old.count, removed.contains(oldIndex) {
                append(old[oldIndex], .removed, to: &segments)
                oldIndex += 1
            } else if newIndex < new.count, inserted.contains(newIndex) {
                append(new[newIndex], .added, to: &segments)
                newIndex += 1
            } else {
                append(new[newIndex], .same, to: &segments)
                oldIndex += 1
                newIndex += 1
            }
        }
        return Self(segments: separated(segments))
    }

    /// Keeps `context` words of unchanged text around each change and
    /// replaces longer unchanged stretches with an omission, so a change deep
    /// in a long text stays visible.
    func excerpt(context: Int) -> Self {
        guard hasChanges else { return self }
        var result: [Segment] = []
        for (index, segment) in segments.enumerated() {
            guard segment.kind == .same else {
                result.append(segment)
                continue
            }
            let words = Self.tokens(of: segment.text)
            let wordCount = words.count { !$0.allSatisfy(\.isWhitespace) }
            let isFirst = index == 0
            let isLast = index == segments.count - 1
            let keep = (isFirst || isLast) ? context : context * 2
            guard wordCount > keep else {
                result.append(segment)
                continue
            }
            let head = isFirst ? "" : Self.prefix(of: words, words: context)
            let tail = isLast ? "" : Self.suffix(of: words, words: context)
            if !head.isEmpty {
                result.append(Segment(text: head, kind: .same))
            }
            result.append(Segment(text: "…", kind: .omitted))
            if !tail.isEmpty {
                result.append(Segment(text: tail, kind: .same))
            }
        }
        return Self(segments: result)
    }

    /// Words and the whitespace between them, so joining tokens restores the text.
    private static func tokens(of text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var isSpace: Bool?
        for character in text {
            let space = character.isWhitespace
            if space != isSpace, !current.isEmpty {
                tokens.append(current)
                current = ""
            }
            current.append(character)
            isSpace = space
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    /// Joins neighbouring changes separated only by spaces into one
    /// removed phrase followed by one added phrase, so a replaced phrase reads
    /// "old words new words" instead of alternating word by word.
    private static func separated(_ segments: [Segment]) -> [Segment] {
        var result: [Segment] = []
        var index = 0
        while index < segments.count {
            guard segments[index].isChange else {
                result.append(segments[index])
                index += 1
                continue
            }
            var end = index
            while end + 1 < segments.count {
                let next = segments[end + 1]
                if next.isChange {
                    end += 1
                } else if next.isSpace, end + 2 < segments.count, segments[end + 2].isChange {
                    end += 2
                } else {
                    break
                }
            }
            let run = segments[index ... end]
            let removed = run.filter { $0.kind == .removed }.flatMap { $0.text.split(whereSeparator: \.isWhitespace) }
            let added = run.filter { $0.kind == .added }.flatMap { $0.text.split(whereSeparator: \.isWhitespace) }
            if run.first?.text.first?.isWhitespace == true {
                append(" ", .same, to: &result)
            }
            if !removed.isEmpty {
                result.append(Segment(text: removed.joined(separator: " "), kind: .removed))
            }
            if !removed.isEmpty, !added.isEmpty {
                result.append(Segment(text: " ", kind: .same))
            }
            if !added.isEmpty {
                result.append(Segment(text: added.joined(separator: " "), kind: .added))
            }
            if run.last?.text.last?.isWhitespace == true {
                append(" ", .same, to: &result)
            }
            index = end + 1
        }
        return result.reduce(into: []) { merged, segment in append(segment.text, segment.kind, to: &merged) }
    }

    private static func append(_ token: String, _ kind: Kind, to segments: inout [Segment]) {
        // Whitespace between two changed words belongs to the change, so the
        // highlight reads as one phrase rather than separate words.
        if let last = segments.last, last.kind == kind {
            segments[segments.count - 1] = Segment(text: last.text + token, kind: kind)
        } else {
            segments.append(Segment(text: token, kind: kind))
        }
    }

    private static func prefix(of tokens: [String], words: Int) -> String {
        var count = 0
        var result = ""
        for token in tokens {
            if !token.allSatisfy(\.isWhitespace) {
                guard count < words else { break }
                count += 1
            }
            result += token
        }
        return String(result.reversed().drop(while: \.isWhitespace).reversed())
    }

    private static func suffix(of tokens: [String], words: Int) -> String {
        var count = 0
        var result = ""
        for token in tokens.reversed() {
            if !token.allSatisfy(\.isWhitespace) {
                guard count < words else { break }
                count += 1
            }
            result = token + result
        }
        return String(result.drop(while: \.isWhitespace))
    }
}

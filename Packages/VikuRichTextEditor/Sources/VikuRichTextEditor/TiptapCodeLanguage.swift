/// The languages a code block can declare. Raw values are stored in the HTML and
/// match the ones bundled by `tools/rich-text-editor/src/code-highlighter.js`.
enum TiptapCodeLanguage: String, CaseIterable {
    case bash
    case plainC = "c"
    case cpp
    case csharp
    case css
    case diff
    case dockerfile
    case go
    case xml
    case ini
    case java
    case javascript
    case json
    case kotlin
    case markdown
    case php
    case python
    case ruby
    case rust
    case shell
    case sql
    case swift
    case typescript
    case yaml

    /// Product names, so they aren't localized. Cases are sorted by them.
    var name: String {
        switch self {
        case .bash: "Bash"
        case .plainC: "C"
        case .cpp: "C++"
        case .csharp: "C#"
        case .css: "CSS"
        case .diff: "Diff"
        case .dockerfile: "Dockerfile"
        case .go: "Go"
        case .xml: "HTML / XML"
        case .ini: "INI / TOML"
        case .java: "Java"
        case .javascript: "JavaScript"
        case .json: "JSON"
        case .kotlin: "Kotlin"
        case .markdown: "Markdown"
        case .php: "PHP"
        case .python: "Python"
        case .ruby: "Ruby"
        case .rust: "Rust"
        case .shell: "Shell"
        case .sql: "SQL"
        case .swift: "Swift"
        case .typescript: "TypeScript"
        case .yaml: "YAML"
        }
    }

    static let names = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0.name) })
}

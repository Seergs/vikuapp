import Foundation
import Testing
import VikunjaCore

struct TaskLinkParserTests {
    private func parser(_ bases: String...) -> TaskLinkParser {
        TaskLinkParser(baseURLs: bases.compactMap(URL.init(string:)))
    }

    @Test(arguments: [
        "https://tasks.example.com/tasks/123",
        " https://tasks.example.com/tasks/123\n",
        "HTTPS://Tasks.Example.com:443/tasks/123",
        "https://tasks.example.com/tasks/123?from=mail",
        "https://tasks.example.com/tasks/123#comment-4",
    ])
    func `recognizes a task link on the instance`(href: String) {
        #expect(parser("https://tasks.example.com").taskID(in: href) == 123)
    }

    @Test(arguments: [
        "",
        "/tasks/123",
        "https://other.example.com/tasks/123",
        "http://tasks.example.com/tasks/123",
        "https://tasks.example.com:8443/tasks/123",
        "https://tasks.example.com/tasks/",
        "https://tasks.example.com/tasks/0",
        "https://tasks.example.com/tasks/abc",
        "https://tasks.example.com/tasks/123/attachments/4",
        "https://tasks.example.com/api/v1/tasks/123",
        "https://tasks.example.com/projects/123",
        "https://tasks.example.com/tasks/99999999999999999999",
        "mailto:tasks/123",
    ])
    func `leaves every other link alone`(href: String) {
        #expect(parser("https://tasks.example.com").taskID(in: href) == nil)
    }

    @Test
    func `matches links below an instance's subdirectory`() {
        let parser = parser("https://example.com/vikunja")
        #expect(parser.taskID(in: "https://example.com/vikunja/tasks/7") == 7)
        #expect(parser.taskID(in: "https://example.com/tasks/7") == nil)
    }

    @Test
    func `accepts any of the instance's addresses`() {
        let parser = parser("http://192.168.1.4:3456", "https://tasks.example.com/")
        #expect(parser.taskID(in: "http://192.168.1.4:3456/tasks/7") == 7)
        #expect(parser.taskID(in: "https://tasks.example.com/tasks/8") == 8)
    }

    @Test
    func `tells a task link on an unknown server from other links`() {
        #expect(TaskLinkParser.looksLikeTaskLink("https://unknown.example.com/tasks/7"))
        #expect(!TaskLinkParser.looksLikeTaskLink("https://unknown.example.com/projects/7"))
    }
}

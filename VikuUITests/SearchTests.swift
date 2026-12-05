import XCTest

@MainActor
final class SearchTests: XCTestCase {
    func testSearchByTitleOpensMatchingTaskDetailsAndKeepsResultsOnReturn() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let page = AppPage(app: application.app)
        let search = page.showSearch()
        let query = "Plan today"
        let title = "UI Test: Plan today"

        search.search(for: query)
        search.assertSingleResult(title)
        page.assertChecklistProgress("1 of 2")
        let detail = search.openResult(title)
        detail.assertNavigationMetadata(priority: "High")
        detail.checkDescriptionItem("Send agenda")

        let returnedSearch = detail.backToSearch()
        returnedSearch.assertQuery(query)
        returnedSearch.assertSingleResult(title)
        page.assertChecklistProgress("1 of 2")
    }
}

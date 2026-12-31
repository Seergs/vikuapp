import XCTest

@MainActor
final class TaskDetailNavigationTests: XCTestCase {
    func testTaskDetailsMatchTodayBackgroundInVikuDark() throws {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()

        let app = application.app
        let navigation = AppPage(app: app)
        navigation.showSettings().openAppearance().select(.dark)
        let today = navigation.showToday()
        today.assertFixtureVisible()
        let todayBackground = try pageBackgroundBrightness(in: app)

        today.openTask("UI Test: Plan today").assertTaskTitle("UI Test: Plan today")
        let detailBackground = try pageBackgroundBrightness(in: app)

        XCTAssertLessThan(todayBackground, 0.1)
        XCTAssertEqual(detailBackground, todayBackground, accuracy: 0.02)
    }

    private func pageBackgroundBrightness(in app: XCUIApplication) throws -> Double {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        // The leading page gutter stays outside list rows and detail content.
        let region = CGRect(x: Double(image.width) * 0.02, y: Double(image.height) * 0.45, width: 2, height: 2)
        return try XCTUnwrap(image.brightness(in: region))
    }

    func testBackButtonReturnsToToday() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Plan today")
        let app = application.app
        let back = app.buttons["taskDetail.close"]

        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "Back")
        back.tap()

        XCTAssertTrue(back.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        today.assertFixtureVisible()
    }

    func testBackSwipeCanCancelAndThenCloseTaskDetails() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        let title = "UI Test: Plan today"
        let detail = today.openTask(title)
        let app = application.app
        let close = app.buttons["taskDetail.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let initialCloseFrame = close.frame

        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let partial = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        edge.press(forDuration: 0.1, thenDragTo: partial, withVelocity: .slow, thenHoldForDuration: 1)
        XCTAssertTrue(close.wait(for: \.frame, toEqual: initialCloseFrame, timeout: 5))
        detail.assertTaskTitle(title)

        // The swipe doesn't have to start at the edge.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let trailing = app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: trailing, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        today.assertFixtureVisible()
    }

    func testProjectLinkClosesTaskDetailAndOpensProjectInItsTab() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Plan today")
        let app = application.app

        app.buttons["UI Test Project"].tap()

        let project = ProjectPage(app: app, title: "UI Test Project")
        project.assertVisible()
        XCTAssertFalse(app.buttons["taskDetail.close"].exists)
        XCTAssertTrue(app.buttons["Settings"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["quickAdd.open"].isHittable)
        project.backToProjects().assertProjectVisible("UI Test Project")
    }

    func testProjectLinkReturnsToAlreadyOpenProject() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let app = application.app
        app.buttons["Projects"].firstMatch.tap()
        let project = ProjectsPage(app: app).openProject(id: 1, title: "UI Test Project")
        app.staticTexts["task.remote.1.title"].tap()
        TaskDetailPage(app: app).assertTaskTitle("UI Test: Plan today")

        app.buttons["UI Test Project"].tap()

        XCTAssertTrue(app.buttons["taskDetail.close"].waitForNonExistence(timeout: 5))
        project.assertVisible()
        project.backToProjects().assertProjectVisible("UI Test Project")
    }

    func testMovingFromProjectListOffersToOpenTheMovedTask() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch().assertFixtureVisible()
        let app = application.app
        let title = "UI Test: Plan today"
        let destination = "UI Test Context Project"
        let project = AppPage(app: app).showProjects().openProject(id: 1, title: "UI Test Project")
        project.assertTaskVisible(title)

        app.staticTexts["task.remote.1.title"].press(forDuration: 1)
        selectMoveDestination(destination, in: app)

        let toast = app.buttons["Task moved to \(destination)"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["UI Test Project"].exists)
        XCTAssertFalse(app.buttons["taskDetail.close"].exists)
        toast.tap()

        TaskDetailPage(app: app).assertTaskTitle(title)
        XCTAssertTrue(app.buttons[destination].exists)
        app.buttons["taskDetail.close"].tap()
        project.assertVisible()
        project.assertTaskAbsent(title)
    }

    func testMovingFromDetailOfflineKeepsItOpenAndReturnsToSourceProject() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        application.launch(scenario: .cached).assertFixtureVisible()
        let app = application.app
        let title = "UI Test: Plan today"
        let destination = "UI Test Context Project"
        let project = AppPage(app: app).showProjects().openProject(id: 1, title: "UI Test Project")
        project.assertTaskVisible(title)
        app.staticTexts["task.remote.1.title"].tap()
        let detail = TaskDetailPage(app: app)
        detail.assertTaskTitle(title)

        app.buttons["taskDetail.more"].tap()
        selectMoveDestination(destination, in: app)

        let toast = app.staticTexts["Task moved to \(destination)"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Task moved to \(destination)"].exists)
        detail.assertTaskTitle(title)
        XCTAssertTrue(app.buttons[destination].exists)
        XCTAssertTrue(app.buttons["Pending sync"].waitForExistence(timeout: 5))

        app.buttons["taskDetail.close"].tap()
        project.assertVisible()
        project.assertTaskAbsent(title)
    }

    private func selectMoveDestination(_ destination: String, in app: XCUIApplication) {
        let move = app.buttons["Move to Project"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        move.tap()
        let picker = app.navigationBars["Move to Project"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let choice = app.buttons[destination]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.tap()
    }

    func testToolbarShowsLabelsRemindersAndSubtasksOnTheLeading() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Plan today")

        let app = application.app
        let actions = ["taskDetail.addLabels", "taskDetail.addReminder", "taskDetail.addSubtask"]
            .map { app.buttons[$0] }
        for action in actions {
            XCTAssertTrue(action.waitForExistence(timeout: 5))
        }
        for (leading, trailing) in zip(actions, actions.dropFirst()) {
            XCTAssertLessThan(leading.frame.midX, trailing.frame.midX)
        }
        XCTAssertLessThan(actions[actions.count - 1].frame.maxX, app.frame.midX)
        XCTAssertFalse(app.buttons["taskDetail.addRelation"].exists)
        XCTAssertFalse(app.buttons["taskDetail.addAttachmentFromToolbar"].exists)
    }

    func testToolbarCompletesAndReopensTheTaskFromTheTrailingEdge() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Plan today")

        let app = application.app
        let completion = app.buttons["taskDetail.toolbarCompletion"]
        XCTAssertTrue(completion.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(completion.frame.minX, app.frame.midX)
        XCTAssertEqual(completion.label, "Mark as Done")
        completion.tap()
        XCTAssertTrue(completion.wait(for: \.label, toEqual: "Mark as Not Done", timeout: 5))
        completion.tap()
        XCTAssertTrue(completion.wait(for: \.label, toEqual: "Mark as Done", timeout: 5))
    }

    func testAttachmentSourcePickerOpensFromTheMoreMenuAndCanBeReopened() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Plan today")

        let app = application.app
        let more = app.buttons["taskDetail.more"]
        let add = app.buttons["Add Attachment"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["taskDetail.addAttachment"].exists)
        more.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()

        let files = app.buttons["Files"].firstMatch
        let photoLibrary = app.buttons["Photo Library"].firstMatch
        XCTAssertTrue(files.waitForExistence(timeout: 5))
        XCTAssertTrue(photoLibrary.exists)
        let cancel = app.buttons["Cancel"]
        if cancel.exists {
            cancel.tap()
        } else {
            // A popover can visibly cover the navigation bar while still
            // reporting the underlying title in the accessibility hierarchy.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.15)).tap()
        }
        XCTAssertTrue(photoLibrary.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["taskDetail.addAttachment"].exists)
        more.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(photoLibrary.waitForExistence(timeout: 5))
    }

    func testCommentComposerHidesBottomToolbarWhileTyping() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Review overdue")

        let app = application.app
        let addLabels = app.buttons["taskDetail.addLabels"]
        let more = app.buttons["taskDetail.more"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(addLabels.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["taskDetail.addComment"].exists)
        let draft = app.textFields["taskDetail.commentDraft"]
        for _ in 0 ..< 5 where !draft.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(draft.isHittable)
        draft.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(addLabels.waitForNonExistence(timeout: 5))
        XCTAssertTrue(more.isHittable)
        draft.typeText("Comment from task details")
        app.buttons["Send Comment"].tap()
        XCTAssertTrue(app.staticTexts["Comment from task details"].waitForExistence(timeout: 5))

        let scrollContent = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        scrollContent.press(forDuration: 0.05, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(addLabels.waitForExistence(timeout: 5))
    }

    func testCommentComposerStaysAboveKeyboardAfterPostingSeveralComments() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Review overdue")

        let app = application.app
        let keyboard = app.keyboards.firstMatch
        let draft = app.textFields["taskDetail.commentDraft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        for _ in 0 ..< 5 where !draft.isHittable {
            app.swipeUp()
        }
        draft.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))

        for index in 1 ... 6 {
            let comment = "Comment number \(index)"
            // Alternates both ways to send, since Return ends editing by default.
            if index.isMultiple(of: 2) {
                draft.typeText(comment + "\n")
            } else {
                draft.typeText(comment)
                app.buttons["Send Comment"].tap()
            }
            XCTAssertTrue(app.staticTexts[comment].waitForExistence(timeout: 5))
            let isAboveKeyboard = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in
                    keyboard.exists && draft.frame.maxY <= keyboard.frame.minY
                },
                object: nil,
            )
            XCTAssertEqual(XCTWaiter.wait(for: [isAboveKeyboard], timeout: 5), .completed)
        }
    }

    func testOwnCommentIsEditedInPlace() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Review overdue")

        let app = application.app
        let draft = app.textFields["taskDetail.commentDraft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        for _ in 0 ..< 5 where !draft.isHittable {
            app.swipeUp()
        }
        draft.tap()
        draft.typeText("First version")
        app.buttons["Send Comment"].tap()

        let comment = app.staticTexts["First version"]
        XCTAssertTrue(comment.waitForExistence(timeout: 5))
        comment.press(forDuration: 1)
        let edit = app.buttons["taskDetail.editComment"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()

        // A growing field is a text view to XCUITest.
        let editor = app.descendants(matching: .any)["taskDetail.commentEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["taskDetail.saveCommentEdit"].isEnabled)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        editor.typeText(" edited")
        app.buttons["taskDetail.saveCommentEdit"].tap()

        XCTAssertTrue(app.staticTexts["First version edited"].waitForExistence(timeout: 5))
        XCTAssertFalse(editor.exists)
    }

    func testImageOnlyDescriptionOffersSeparatePreviewAndEditor() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        _ = today.openTask("UI Test: Review overdue")

        let app = application.app
        let edit = app.buttons["taskDetail.editDescription"]
        let image = app.buttons["Test image"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertEqual(edit.label, "Edit Description")
        XCTAssertGreaterThanOrEqual(edit.frame.minY, image.frame.maxY)
        edit.tap()

        let sheet = app.navigationBars["Edit Description"]
        XCTAssertTrue(app.webViews.firstMatch.images["Test image"].waitForExistence(timeout: 10))
        XCTAssertFalse(sheet.buttons["Save"].isEnabled)
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        XCTAssertTrue(image.waitForExistence(timeout: 5))
        image.tap()
        XCTAssertTrue(app.otherElements["QLPreviewControllerView"].waitForExistence(timeout: 5))
    }

    func testDetailMetadataSurvivesEditingAndReturningFromToday() {
        continueAfterFailure = false
        let application = UITestApp()
        defer { application.terminate() }
        let today = application.launch()
        today.assertFixtureVisible()
        let title = "UI Test: Plan today"

        let detail = today.openTask(title)
        let app = application.app
        let descriptionText = app.staticTexts["Draft agenda"]
        XCTAssertTrue(descriptionText.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["taskDetail.editDescription"].exists)
        descriptionText.tap()
        let sheet = app.navigationBars["Edit Description"]
        XCTAssertTrue(app.webViews.firstMatch.textViews.firstMatch.waitForExistence(timeout: 10))
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

        detail.assertNavigationMetadata(priority: "High")
        detail.selectLowPriority()
        detail.assertNavigationMetadata(priority: "Low")
        let returnedToday = detail.backToToday()
        returnedToday.assertFixtureVisible()

        let reopenedDetail = returnedToday.openTask(title)
        reopenedDetail.assertNavigationMetadata(priority: "Low")
        reopenedDetail.backToToday().assertFixtureVisible()
    }
}

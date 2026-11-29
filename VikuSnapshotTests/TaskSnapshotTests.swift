import Foundation
import SwiftUI
import Tasks
import VikunjaCore
import XCTest

@MainActor
final class TaskSnapshotTests: XCTestCase {
    private let project = Project(id: .remote(1), title: "Studio")
    private let label = Label(id: .remote(1), title: "Design", hexColor: "3867D6")

    func testEmptyQuickAdd() async {
        let viewModel = await quickAdd()
        VisualSnapshot(size: CGSize(width: 402, height: 280))
            .assert(QuickAddSheetView(viewModel: viewModel), named: "empty-light")
    }

    func testQuickAddDraftDark() async {
        let viewModel = await quickAdd(draft: "Review sketches before handing off the proposal")
        VisualSnapshot(colorScheme: .dark, size: CGSize(width: 402, height: 280))
            .assert(QuickAddSheetView(viewModel: viewModel), named: "draft-dark")
    }

    func testQuickAddCompactAccessible() async {
        let viewModel = await quickAdd(draft: "Revisar los bocetos antes de entregar la propuesta", language: .spanish)
        viewModel.pickProject(nil)
        XCTAssertFalse(viewModel.canSave)
        let presentation = VisualSnapshot(
            locale: Locale(identifier: "es_MX"), textSize: .accessibility1, size: CGSize(width: 320, height: 400),
        )
        presentation.assert(QuickAddSheetView(viewModel: viewModel), named: "draft-compact-accessible-es")
    }

    func testTaskDetail() async {
        let viewModel = await taskDetail()
        VisualSnapshot().assert(detail(viewModel), named: "checklist-light")
    }

    func testTaskDetailDark() async {
        let viewModel = await taskDetail()
        VisualSnapshot(colorScheme: .dark).assert(detail(viewModel), named: "checklist-dark")
    }

    private func quickAdd(
        draft: String? = nil,
        language: NaturalLanguageDateParser.Language = .english,
    ) async -> QuickAddTaskViewModel {
        let projects = FakeProjectRepository()
        projects.projects = [project]
        let labels = FakeLabelRepository()
        labels.labels = [label]

        let viewModel = QuickAddTaskViewModel(
            taskRepository: FakeTaskRepository(),
            projectRepository: projects,
            toastPresenter: FakeToastPresenter(),
            syntaxStore: SnapshotQuickAddSyntaxStore(),
            labelRepository: labels,
            dateParsingContext: .init(
                referenceDate: VisualSnapshot.referenceDate, timeZone: .gmt, languages: [language],
            ),
        )
        await viewModel.load()
        XCTAssertEqual(viewModel.loadState, .loaded)
        if let draft {
            viewModel.input = "\(draft) @Design"
            viewModel.pickProject(project)
            let dueDate = VisualSnapshot.referenceDate.addingTimeInterval(10 * 86400)
            viewModel.pickDueDate(dueDate)
            XCTAssertEqual(viewModel.dueDate, dueDate)
            XCTAssertEqual(viewModel.selectedLabels, [label])
            XCTAssertTrue(viewModel.canSave)
        }
        return viewModel
    }

    private func detail(_ viewModel: TaskDetailViewModel) -> some View {
        NavigationStack {
            TaskDetailView(viewModel: viewModel)
        }
    }

    private func taskDetail() async -> TaskDetailViewModel {
        let task = VikunjaTask(
            id: .remote(1),
            title: "Prepare the studio proposal",
            description: """
            <p>Include the latest concept and the final estimate.</p>
            <ul data-type="taskList">
              <li data-type="taskItem" data-checked="true"><p>Review sketches</p></li>
              <li data-type="taskItem" data-checked="false"><p>Confirm the estimate</p></li>
            </ul>
            """,
            priority: .high,
            projectID: project.id,
            labels: [label],
        )
        let tasks = FakeTaskRepository()
        tasks.tasks = [task]
        let projects = FakeProjectRepository()
        projects.projects = [project]
        let sync = TestScreenSync()
        let content = EmptyTaskContentRepository()
        let viewModel = TaskDetailViewModel(
            syncTrigger: sync,
            localData: sync,
            task: task,
            project: project,
            repository: tasks,
            labelRepository: FakeLabelRepository(),
            relationRepository: FakeTaskRelationRepository(),
            commentRepository: content,
            attachmentRepository: content,
            projectRepository: projects,
            toastPresenter: FakeToastPresenter(),
        )
        await viewModel.load()
        await viewModel.loadComments()
        await viewModel.loadAttachments()
        XCTAssertEqual(viewModel.loadState, .loaded)
        return viewModel
    }
}

private struct EmptyTaskContentRepository: TaskCommentRepositoryProtocol, TaskAttachmentRepositoryProtocol {
    func fetchCommentSnapshot(taskID: EntityID) async throws -> TaskCommentSnapshot {
        TaskCommentSnapshot(comments: [], lastSuccessfulDownloadAt: VisualSnapshot.referenceDate)
    }

    func fetchComments(taskID: EntityID) async throws -> [TaskComment] {
        []
    }

    func fetchAttachments(taskID: Int) async throws -> [TaskAttachment] {
        []
    }

    func addComment(_ text: String, toTask taskID: EntityID) async throws -> TaskComment {
        throw VikunjaError.notFound
    }

    func updateComment(_ commentID: EntityID, text: String, onTask taskID: EntityID) async throws -> TaskComment {
        throw VikunjaError.notFound
    }

    func deleteComment(_ commentID: EntityID, fromTask taskID: EntityID) async throws {
        throw VikunjaError.notFound
    }

    func uploadAttachment(data: Data, fileName: String, mimeType: String, toTask taskID: Int) async throws -> [TaskAttachment] {
        throw VikunjaError.notFound
    }

    func downloadAttachment(_ id: Int, fromTask taskID: Int, previewSize: AttachmentPreviewSize?) async throws -> Data {
        throw VikunjaError.notFound
    }

    func deleteAttachment(_ id: Int, fromTask taskID: Int) async throws {
        throw VikunjaError.notFound
    }
}

@MainActor
private final class SnapshotQuickAddSyntaxStore: QuickAddSyntaxStore {
    private(set) var syntax: QuickAddSyntax? = .todoist

    func setSyntax(_ syntax: QuickAddSyntax?) {
        self.syntax = syntax
    }
}

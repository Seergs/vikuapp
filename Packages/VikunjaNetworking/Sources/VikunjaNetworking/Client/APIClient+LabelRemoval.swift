import VikunjaCore

extension APIClient {
    /// Vikunja answers 403 both when a label is no longer on the task and when
    /// the person can't edit the task, with nothing to tell them apart. Reading
    /// the task back settles it: the rejection only stands while the label is
    /// still there. If the task can't be read, that failure is reported.
    func removeLabel(_ labelID: Int, with removal: Endpoint, checking task: Endpoint) async throws {
        do {
            try await send(removal)
        } catch let error as VikunjaError {
            guard case .server(_, statusCode: 403) = error else { throw error }
            let current: TaskDTO = try await send(task)
            guard current.labels?.contains(where: { $0.id == labelID }) != true else { throw error }
        }
    }
}

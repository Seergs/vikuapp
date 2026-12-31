import Foundation

/// The server's own error codes for a write whose outcome already holds.
/// They come in the `code` field of both v1 and v2 error bodies. The HTTP
/// status alone is not enough: a 404 can also mean the task is gone, or that
/// a proxy answered instead of Vikunja.
enum VikunjaErrorCode: Int {
    case relationAlreadyExists = 4008
    case relationDoesNotExist = 4009
    case commentDoesNotExist = 4015
    case projectInTrash = 3018
    case parentProjectInTrash = 3019
    case taskNotInTrash = 4042
    case labelAlreadyOnTask = 8001
    case labelDoesNotExist = 8002
    case savedFilterDoesNotExist = 11001

    func matches(_ body: Data) -> Bool {
        (try? JSONDecoder().decode(ProblemDetailDTO.self, from: body))?.code == rawValue
    }
}

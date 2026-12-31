import SwiftUI

/// What removing a connection takes with it, shown under every confirmation.
struct ConnectionRemovalMessage: View {
    let viewModel: ConnectionFormViewModel

    var body: some View {
        // Alerts and confirmation dialogs only render plain text.
        if !lines.isEmpty {
            Text(verbatim: lines.joined(separator: "\n\n"))
        }
    }

    private var lines: [String] {
        var lines: [String] = []
        if viewModel.isLastConnection {
            lines.append(String(
                // swiftlint:disable:next line_length
                localized: "This is your only connection, so you'll go back to the welcome screen. Your tasks stay on the server, but changes that haven't synced will be lost.",
                bundle: .module,
            ))
        }
        if viewModel.notificationsEnabledForThisConnection {
            lines.append(String(
                localized: "This will also turn off push notifications and delete its webhooks.",
                bundle: .module,
            ))
        }
        return lines
    }
}

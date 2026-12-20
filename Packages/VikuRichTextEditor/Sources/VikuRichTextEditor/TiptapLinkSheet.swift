import SwiftUI
import VikuDesignSystem

struct TiptapLinkContext {
    let href: String?
    let atCaret: Bool

    init?(_ value: Any?) {
        guard let fields = value as? [String: Any], let atCaret = fields["atCaret"] as? Bool else { return nil }
        self.href = fields["href"] as? String
        self.atCaret = atCaret
    }
}

enum TiptapLinkResult: String {
    case applied
    case invalidURL
    case unavailable
}

struct TiptapLinkSheet: View {
    let context: TiptapLinkContext
    @Binding var result: TiptapLinkResult?
    let isSubmitting: Bool
    let onCancel: () -> Void
    let onSubmit: (String?, String) -> Void

    @Environment(\.vikuPalette) private var palette
    @FocusState private var urlFocused: Bool
    @State private var url = ""
    @State private var label = ""

    private var hasLink: Bool {
        context.href != nil
    }

    private var canSubmit: Bool {
        !isSubmitting && result != .unavailable && !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(text: $url) { Text("URL", bundle: .module) }
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("descriptionEditor.linkURL")
                        .focused($urlFocused)
                        .onSubmit {
                            if canSubmit {
                                onSubmit(url, label)
                            }
                        }
                    if context.atCaret {
                        TextField(text: $label) { Text("Display Text (Optional)", bundle: .module) }
                            .accessibilityIdentifier("descriptionEditor.linkText")
                    }
                } footer: {
                    switch result {
                    case .invalidURL:
                        Text("Enter a valid web address.", bundle: .module)
                            .foregroundStyle(palette.semanticDangerText)
                            .accessibilityAddTraits(.updatesFrequently)
                    case .unavailable:
                        Text("The text changed. Close this sheet and select the text again.", bundle: .module)
                            .foregroundStyle(palette.semanticDangerText)
                            .accessibilityAddTraits(.updatesFrequently)
                    default:
                        EmptyView()
                    }
                }

                if hasLink {
                    Button(role: .destructive) {
                        onSubmit(nil, "")
                    } label: {
                        Text("Remove Link", bundle: .module)
                    }
                    .disabled(isSubmitting || result == .unavailable)
                }
            }
            .navigationTitle(hasLink ? Text("Edit Link", bundle: .module) : Text("Insert Link", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onCancel) {
                        Text("Cancel", bundle: .module)
                    }
                    .disabled(isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        onSubmit(url, label)
                    } label: {
                        if hasLink {
                            Text("Save", bundle: .module)
                        } else {
                            Text("Insert", bundle: .module)
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .onAppear {
                url = context.href ?? ""
                urlFocused = true
            }
            .onChange(of: url) {
                if result == .invalidURL {
                    result = nil
                }
            }
        }
        .interactiveDismissDisabled(isSubmitting)
    }
}

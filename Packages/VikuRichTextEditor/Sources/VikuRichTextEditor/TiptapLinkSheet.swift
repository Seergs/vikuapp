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

/// Inserts a link to the address chosen in a `RichTextEditor.LinkPicker`.
public struct InsertRichTextLinkAction {
    let insert: @MainActor (String) -> Void

    @MainActor
    public func callAsFunction(_ url: String) {
        insert(url)
    }
}

public extension EnvironmentValues {
    /// Set inside a `RichTextEditor.LinkPicker`'s content.
    @Entry var insertRichTextLink: InsertRichTextLinkAction?
}

struct TiptapLinkSheet: View {
    let context: TiptapLinkContext
    @Binding var result: TiptapLinkResult?
    let picker: RichTextEditor.LinkPicker?
    let isSubmitting: Bool
    let onCancel: () -> Void
    let onSubmit: (String?, String) -> Void

    @Environment(\.vikuPalette) private var palette
    @FocusState private var urlFocused: Bool
    @State private var url = ""
    @State private var label = ""
    @State private var hasAppeared = false
    @State private var showsPicker = false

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

                if let picker {
                    Section {
                        Button {
                            showsPicker = true
                        } label: {
                            SwiftUI.Label {
                                HStack {
                                    Text(verbatim: picker.title)
                                    Spacer()
                                    Image(systemName: "chevron.forward")
                                        .font(VikuFont.footnote.weight(.semibold))
                                        .foregroundStyle(palette.textTertiary)
                                        .accessibilityHidden(true)
                                }
                            } icon: {
                                Image(systemName: picker.systemImage)
                            }
                        }
                        .disabled(isSubmitting || result == .unavailable)
                        .accessibilityIdentifier("descriptionEditor.linkPicker")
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
            .navigationDestination(isPresented: $showsPicker) {
                picker?.content
                    .environment(\.insertRichTextLink, InsertRichTextLinkAction(insert: insertPicked))
                    .disabled(isSubmitting)
            }
            .onAppear {
                // Also runs when coming back from the picker, which keeps what was typed.
                guard !hasAppeared else { return }
                hasAppeared = true
                url = context.href ?? ""
                urlFocused = true
            }
            .onChange(of: url) {
                if result == .invalidURL {
                    result = nil
                }
            }
            .onChange(of: result) {
                // A failure is explained next to the address.
                if result == .invalidURL || result == .unavailable {
                    showsPicker = false
                }
            }
        }
        .interactiveDismissDisabled(isSubmitting)
    }

    private func insertPicked(_ address: String) {
        guard !isSubmitting else { return }
        url = address
        onSubmit(address, label)
    }
}

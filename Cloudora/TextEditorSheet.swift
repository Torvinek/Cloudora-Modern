import SwiftUI
import UIKit

struct TextEditorRequest: Identifiable {
    let entry: Entry
    let language: TextLanguage
    let offline: Bool
    var id: String { entry.path }
}

@MainActor
final class TextEditorModel: ObservableObject {
    @Published var text = ""
    @Published var editable = false
    @Published private(set) var busy = true
    @Published private(set) var error: String?
    @Published private(set) var saved = false
    @Published private(set) var loaded = false
    @Published private(set) var dirty = false
    @Published private(set) var revision: StrongETag?
    private var document: TextDocument?
    let request: TextEditorRequest
    private let workspace: Workspace

    init(workspace: Workspace, request: TextEditorRequest) {
        self.workspace = workspace
        self.request = request
    }

    var canEdit: Bool { loaded && !request.offline && revision != nil }

    func update(_ value: String) {
        text = value
        dirty = document.map { !$0.text.utf8.elementsEqual(value.utf8) } ?? false
        if dirty { saved = false }
    }

    func load() async {
        busy = true
        error = nil
        workspace.preparing += 1
        defer { busy = false; workspace.preparing -= 1 }
        do {
            guard request.entry.size <= Int64(TextDocument.maxBytes) else { throw TextProblem.size }
            let opened: TextDocument
            if request.offline {
                let url = workspace.store.file(request.entry)
                opened = try await Task.detached(priority: .utility) { try TextDocument(file: url) }.value
            } else {
                opened = try await workspace.provider.openText(at: request.entry.path)
            }
            try Task.checkCancellation()
            document = opened
            revision = opened.revision
            text = opened.text
            dirty = false
            editable = false
            saved = false
            loaded = true
        } catch { if !Task.isCancelled { self.error = message(error) } }
    }

    func save() async {
        guard !busy, editable, dirty, let document = document, revision != nil else { return }
        busy = true
        error = nil
        workspace.preparing += 1
        defer { busy = false; workspace.preparing -= 1 }
        do {
            let buffer = try document.bytes(for: text)
            let next = try await workspace.provider.saveText(buffer, at: request.entry.path, matching: document,
                                                        wifiOnly: workspace.uploadWiFiOnly())
            self.document = try TextDocument(data: buffer, revision: next)
            self.revision = next
            dirty = false
            saved = true
            if next == nil { editable = false }
            await workspace.refresh()
        } catch {
            if !Task.isCancelled { self.error = message(error) }
        }
    }
}

struct TextEditorSheet: View {
    @Environment(\.cloudoraTheme) private var theme
    @StateObject private var model: TextEditorModel
    @StateObject private var controls = CodeEditorControls()
    @AppStorage("codeFontSize") private var fontSize = 14.0
    @Environment(\.dismiss) private var dismiss
    @State private var searching = false
    @State private var find = ""
    @State private var replacement = ""
    @State private var searchMessage: String?
    @State private var confirmDiscard = false

    init(workspace: Workspace, request: TextEditorRequest) {
        _model = StateObject(wrappedValue: TextEditorModel(workspace: workspace, request: request))
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if model.loaded {
                    status
                    if searching { searchBar }
                    CodeTextView(text: Binding(get: { model.text }, set: { model.update($0) }),
                                 language: model.request.language, editable: model.editable && !model.busy,
                                 fontSize: CGFloat(fontSize), controls: controls)
                } else if let problem = model.error {
                    VStack(spacing: 12) {
                        Text(problem).foregroundColor(.secondary)
                        Button("retry") { Task { await model.load() } }.disabled(model.busy)
                    }.padding()
                } else { ProgressView() }
            }
            .navigationTitle(model.request.entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { tools }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(model.dirty || model.busy)
        .confirmationDialog("textDiscardPrompt", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("textDiscard", role: .destructive) { dismiss() }
            Button("cancel", role: .cancel) {}
        }
        .task { if !model.loaded { await model.load() } }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(model.request.language.rawValue + " · UTF-8").font(.system(.caption, design: .monospaced))
                Spacer()
                if model.busy { ProgressView() }
                else if model.saved { Label("textSaved", systemImage: "checkmark.circle") }
                else if model.dirty { Text("textUnsaved") }
                else if !model.editable { Text("textReadOnly") }
            }
            if let error = model.error {
                Text(error).font(.footnote).foregroundColor(.red)
                if model.dirty {
                    Button("textCopyDraft") { UIPasteboard.general.string = model.text }
                        .font(.footnote)
                }
            } else if !model.request.offline && model.revision == nil {
                Text("textNoValidator").font(.footnote).foregroundColor(.secondary)
            }
        }
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.panel)
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("search", text: $find).textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never).disableAutocorrection(true)
                    .onSubmit { findNext() }
                Button("textFindNext") { findNext() }.disabled(find.isEmpty)
            }
            if model.editable {
                TextField("textReplacement", text: $replacement).textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never).disableAutocorrection(true)
                HStack {
                    Button("textReplace") { replace(all: false) }
                    Button("textReplaceAll") { replace(all: true) }
                }.disabled(find.isEmpty || model.busy)
            }
            if let searchMessage = searchMessage { Text(searchMessage).font(.caption).foregroundColor(.secondary) }
        }
        .padding(10)
        .background(theme.canvas)
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("textClose") {
                if model.dirty { confirmDiscard = true } else { dismiss() }
            }.disabled(model.busy)
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            if model.loaded {
                Menu {
                    if model.canEdit {
                        Button(model.editable ? tr("textReadOnly") : tr("textEdit")) { model.editable.toggle() }
                    }
                    Button("search") { searching.toggle(); searchMessage = nil }
                    if model.editable {
                        Button("textUndo") { controls.undo() }
                        Button("textRedo") { controls.redo() }
                    }
                    Button("textFontUp") { fontSize = min(28, fontSize + 1) }
                    Button("textFontDown") { fontSize = max(10, fontSize - 1) }
                } label: { Label("actions", systemImage: "ellipsis.circle") }
                .accessibilityIdentifier("code-actions")
                .disabled(model.busy)
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if model.editable {
                Button("save") { Task { await model.save() } }.disabled(!model.dirty || model.busy)
            }
        }
    }

    private func findNext() { searchMessage = controls.find(find) ? nil : tr("noResults") }

    private func replace(all: Bool) {
        do { searchMessage = try controls.replace(find, with: replacement, all: all) ? nil : tr("noResults") }
        catch { searchMessage = message(error) }
    }
}

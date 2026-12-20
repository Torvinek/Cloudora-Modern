import SwiftUI

struct TrashPanel: View {
    private enum Action: String {
        case restore = "recoverRestore"
        case delete = "recoverDeleteForever"
        case empty = "recoverEmpty"

        var prompt: LocalizedStringKey {
            switch self {
            case .restore: return "recoverTrashConfirm"
            case .delete: return "recoverDeleteConfirm"
            case .empty: return "recoverEmptyConfirm"
            }
        }
    }

    private struct Pending {
        let action: Action
        let ids: [String]
    }

    @ObservedObject var model: Workspace
    let api: Nextcloud
    @Environment(\.dismiss) private var dismiss
    @State private var items = [TrashItem]()
    @State private var selection = Set<String>()
    @State private var pending: Pending?
    @State private var loading = true
    @State private var working = false
    @State private var problem: String?
    @State private var notice: String?
    private var canDelete: Bool { model.recovery?.deleteFromTrash == true }

    var body: some View {
        NavigationView {
            List {
                if loading || working { ProgressView() }
                if let problem = problem {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(problem).foregroundColor(.red)
                        Button("retry") { Task { await load() } }.disabled(working)
                    }
                }
                if let notice = notice { Text(notice).font(.footnote) }
                if items.isEmpty && !loading && problem == nil { Text("recoverTrashEmpty").foregroundColor(.secondary) }
                ForEach(items) { item in
                    Button { toggle(item.id) } label: { row(item) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection.contains(item.id) ? .isSelected : [])
                        .disabled(working)
                        .contextMenu { actions([item.id]) }
                }
            }
            .navigationTitle("recoverTrash")
            .toolbar { tools }
            .confirmationDialog(pending?.action.prompt ?? "recoverTrashConfirm", isPresented: showPrompt,
                                titleVisibility: .visible, presenting: pending) { next in
                Button(tr(next.action.rawValue), role: next.action == .restore ? nil : .destructive) {
                    perform(next)
                }
                Button("cancel", role: .cancel) {}
            }
            .refreshable { if !working { await load() } }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(working)
        .task { await load() }
    }

    private var showPrompt: Binding<Bool> {
        Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
    }

    private func row(_ item: TrashItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                .foregroundColor(.accentColor)
            Image(systemName: item.folder ? "folder.fill" : "doc.fill").foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).foregroundColor(.primary)
                if let location = item.originalLocation { Text(location).font(.caption).foregroundColor(.secondary) }
                if let date = item.deletedAt { Text(date.formatted()).font(.caption).foregroundColor(.secondary) }
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("zipClose") { dismiss() }.disabled(working) }
        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                if !selection.isEmpty { actions(items.filter { selection.contains($0.id) }.map(\.id)) }
                if !items.isEmpty && canDelete {
                    Button("recoverEmpty", role: .destructive) { pending = Pending(action: .empty, ids: []) }
                }
                if selection.count < items.count && !items.isEmpty {
                    Button("recoverSelectAll") { selection = Set(items.map(\.id)) }
                }
                if !selection.isEmpty { Button("recoverClearSelection") { selection.removeAll() } }
            } label: {
                Label(selection.isEmpty ? tr("actions") : tr("actions") + " (\(selection.count))", systemImage: "ellipsis.circle")
            }.disabled(loading || working || items.isEmpty)
        }
    }

    @ViewBuilder private func actions(_ ids: [String]) -> some View {
        Button("recoverRestore") { if !working { pending = Pending(action: .restore, ids: ids) } }
        if canDelete {
            Button("recoverDeleteForever", role: .destructive) {
                if !working { pending = Pending(action: .delete, ids: ids) }
            }
        }
    }

    private func toggle(_ id: String) {
        if !selection.insert(id).inserted { selection.remove(id) }
    }

    private func load() async {
        loading = true
        problem = nil
        defer { loading = false }
        do {
            items = try await api.trashItems()
            selection.formIntersection(items.map(\.id))
        } catch { if !Task.isCancelled { problem = message(error) } }
    }

    private func perform(_ next: Pending) {
        guard !working, !loading, next.action == .restore || canDelete else { return }
        working = true
        notice = nil
        model.preparing += 1
        Task {
            defer { working = false; model.preparing -= 1 }
            var completed = 0
            let count = next.action == .empty ? 1 : next.ids.count
            var failure: String?
            do {
                switch next.action {
                case .empty:
                    try await api.emptyTrash()
                    completed = 1
                case .restore, .delete:
                    for id in next.ids {
                        if next.action == .restore { try await api.restoreTrash(id) }
                        else { try await api.deleteTrash(id) }
                        completed += 1
                    }
                }
            } catch { failure = message(error) }
            await load()
            if let failure = failure {
                problem = failure + " · " + String(format: tr("recoverProgress"), completed, count)
            } else { notice = tr("done") }
            if next.action == .restore && completed > 0 { await model.refresh() }
        }
    }
}

struct VersionPanel: View {
    @ObservedObject var model: Workspace
    let api: Nextcloud
    let file: Entry
    let fileID: String
    @Environment(\.dismiss) private var dismiss
    @State private var history: VersionHistory?
    @State private var pending: FileVersion?
    @State private var loading = true
    @State private var working = false
    @State private var error: String?
    @State private var export: Presentation?
    @State private var temp: URL?

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("recoverCurrent")) {
                    Text(file.name)
                    metadata(date: history?.currentDate ?? file.modified, size: history?.currentSize ?? file.size)
                }
                if loading || working { ProgressView() }
                if let error = error {
                    Text(error).foregroundColor(.red)
                    Button("retry") { Task { await load() } }.disabled(working)
                }
                if history?.previous.isEmpty == true && !loading && error == nil { Text("recoverNoVersions").foregroundColor(.secondary) }
                ForEach(history?.previous ?? []) { version in
                    VStack(alignment: .leading, spacing: 5) {
                        if let label = version.label { Text(label).font(.headline) }
                        else if version.date == nil { Text(version.id).font(.headline) }
                        metadata(date: version.date, size: version.size)
                        HStack(spacing: 16) {
                            Button("download") { download(version) }
                            Button("recoverRestore") { pending = version }
                        }
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .disabled(loading || working)
                    }
                }
            }
            .navigationTitle("recoverVersions")
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("zipClose") { dismiss() }.disabled(working)
            }}
            .confirmationDialog("recoverVersionConfirm", isPresented: showPrompt, titleVisibility: .visible,
                                presenting: pending) { version in
                Button("recoverRestore", role: .destructive) { restore(version) }
                Button("cancel", role: .cancel) {}
            }
            .refreshable { if !working { await load() } }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(working)
        .task { await load() }
        .sheet(item: $export, onDismiss: clearTemp) { item in
            if case .export(let url) = item.content { ShareSheet(url: url) }
        }
    }

    private var showPrompt: Binding<Bool> {
        Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
    }

    @ViewBuilder private func metadata(date: Date?, size: Int64?) -> some View {
        if let date = date { Text(date.formatted()).font(.subheadline).foregroundColor(.secondary) }
        if let size = size { Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).font(.caption) }
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do { history = try await api.versions(for: fileID, path: file.path) }
        catch { if !Task.isCancelled { self.error = message(error) } }
    }

    private func restore(_ version: FileVersion) {
        run {
            try await api.restoreVersion(version.id, for: fileID)
            // The caller's Entry is a snapshot. Close so reopening shows the new current file.
            await model.refresh()
            dismiss()
        }
    }

    private func download(_ version: FileVersion) {
        run {
            let url = try model.store.stage(file.name)
            temp = url.deletingLastPathComponent()
            do {
                try await api.downloadVersion(version.id, for: fileID, to: url)
                export = Presentation(content: .export(url))
            } catch {
                clearTemp()
                throw error
            }
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !working, !loading else { return }
        working = true
        error = nil
        model.preparing += 1
        Task {
            defer { working = false; model.preparing -= 1 }
            do { try await action() }
            catch { self.error = message(error) }
        }
    }

    private func clearTemp() {
        if let temp = temp { try? FileManager.default.removeItem(at: temp) }
        temp = nil
    }
}

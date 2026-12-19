import SwiftUI

struct ArchiveSheet: View {
    @StateObject private var model: ArchiveModel
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var destination: String
    @State private var choosing = false

    init(workspace: Workspace, request: ArchiveRequest) {
        self.workspace = workspace
        _model = StateObject(wrappedValue: ArchiveModel(workspace: workspace, request: request))
        _name = State(initialValue: request.defaultName)
        _destination = State(initialValue: request.defaultFolder)
    }

    var body: some View {
        NavigationView {
            List {
                status
                if model.request.packing || model.members != nil {
                    Section {
                        TextField("name", text: $name)
                            .textInputAutocapitalization(.never).disableAutocorrection(true)
                        Button { choosing = true } label: {
                            VStack(alignment: .leading) {
                                Text("zipDestination")
                                Text(destination.isEmpty ? "/" : destination).font(.caption).foregroundColor(.secondary)
                            }
                        }
                        Button(model.request.packing ? tr("zipCreate") : tr("zipExtract")) {
                            model.save(to: destination, name: name)
                        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }.disabled(model.running || model.completion != nil)
                }
                if let members = model.members {
                    Section(header: Text("zipContents")) {
                        ForEach(members) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(item.path, systemImage: item.folder ? "folder" : "doc")
                                if !item.folder {
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                                        .font(.caption).foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(model.request.packing ? tr("zipCreate") : tr("zipContents"))
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("zipClose") { dismiss() }.disabled(model.running)
            }}
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(model.running)
        .task { if !model.request.packing { model.preview() } }
        .onDisappear {
            if !choosing { model.cleanPreview() }
        }
        .sheet(isPresented: $choosing) {
            ArchiveDestination(workspace: workspace, destination: $destination)
        }
    }

    @ViewBuilder private var status: some View {
        if model.running {
            Section {
                if let percent = model.percent {
                    ProgressView(value: percent) { Text(model.phase) }
                } else {
                    ProgressView(model.phase)
                }
                Button("cancel", role: .cancel) { model.cancel() }
            }
        }
        if let problem = model.problem {
            Section {
                Text(problem).foregroundColor(.red)
                if !model.running && !model.request.packing && model.members == nil {
                    Button("retry") { model.preview() }
                }
            }
        }
        if let completion = model.completion {
            Section {
                Label("done", systemImage: "checkmark.circle.fill")
                Text(completion).foregroundColor(.secondary)
            }
        }
    }
}

private struct ArchiveDestination: View {
    let workspace: Workspace
    @Binding var destination: String
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var folders = [Entry]()
    @State private var problem: String?
    @State private var ready = false

    var body: some View {
        NavigationView {
            List {
                if !folder.isEmpty {
                    Button("back") {
                        folder = folder.split(separator: "/").dropLast().map { "/" + String($0) }.joined()
                    }
                }
                if let problem = problem {
                    Text(problem).foregroundColor(.red)
                    Button("retry") { Task { await load(folder) } }
                } else if !ready {
                    ProgressView()
                }
                ForEach(folders) { item in
                    Button { folder = item.path } label: { Label(item.name, systemImage: "folder") }
                }
            }
            .navigationTitle(folder.isEmpty ? "/" : folder)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("zipChooseFolder") { destination = folder; dismiss() }.disabled(!ready)
                }
            }
            .task(id: folder) { await load(folder) }
        }.navigationViewStyle(.stack)
    }

    private func load(_ path: String) async {
        problem = nil
        ready = false
        folders = []
        do {
            let entries = try await workspace.provider.children(at: path)
            guard !Task.isCancelled, folder == path else { return }
            folders = entries.filter(\.folder).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            ready = true
        } catch { if !Task.isCancelled && folder == path { problem = message(error) } }
    }
}

import SwiftUI

struct FileDetails: View {
    @ObservedObject var model: Workspace
    let file: Entry
    @Environment(\.dismiss) private var dismiss
    @State private var algorithm = FileChecksum.sha256
    @State private var expected = ""
    @State private var calculated = ""
    @State private var error: String?
    @State private var job: Task<Void, Never>?

    var body: some View {
        NavigationView {
            Form {
                Section {
                    field("name", file.name)
                    field("detailPath", file.path)
                    if !file.folder {
                        field("detailSize", ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                        let ext = (file.name as NSString).pathExtension
                        if !ext.isEmpty { field("detailExtension", ext) }
                    }
                    if !file.mime.isEmpty { field("detailMIME", file.mime) }
                    if let modified = file.modified { field("detailModified", modified.formatted()) }
                    if let info = file.details {
                        if let created = info.created { field("detailCreated", created.formatted()) }
                        if let owner = info.owner { field("detailOwner", owner) }
                        if let identifier = info.fileID { field("detailID", identifier) }
                        if let permissions = info.permissions { field("detailPermissions", permissions) }
                        if let checksums = info.checksums, !checksums.isEmpty {
                            field("serverHashes", checksums.joined(separator: "\n"))
                        }
                    }
                    field("offline", tr(model.savedPaths.contains(file.path) ? "detailYes" : "detailNo"))
                }
                if !file.folder { checksums }
            }
            .navigationTitle("fileDetails")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } } }
        }
        .navigationViewStyle(.stack)
        .onDisappear { job?.cancel() }
    }

    private func field(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr(key)).font(.caption).foregroundColor(.secondary)
            Text(value).textSelection(.enabled)
        }
    }

    private var checksums: some View {
        Section(header: Text("fileChecksum")) {
            Picker("checksumAlgorithm", selection: $algorithm) {
                ForEach(FileChecksum.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .disabled(job != nil)
            .onChange(of: algorithm) { _ in
                calculated = ""
                expected = ""
                error = nil
            }
            if algorithm == .md5 || algorithm == .sha1 { Text("legacyChecksum").font(.footnote) }
            if let server = serverHash {
                Button("useServerHash") { expected = server }
            }
            TextField("expectedChecksum", text: $expected)
                .textInputAutocapitalization(.never).disableAutocorrection(true)
            if let error = error { Text(error).foregroundColor(.red) }
            if job != nil {
                ProgressView()
                Button("cancel") { job?.cancel() }
            } else {
                Button("calculateChecksum") { calculate() }
            }
            if !calculated.isEmpty {
                Text(calculated).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                if !expected.isEmpty {
                    if let matches = algorithm.compare(calculated, with: expected) {
                        Text(matches ? tr("checksumMatch") : tr("checksumMismatch"))
                            .foregroundColor(matches ? .green : .red)
                    } else { Text("invalidChecksum").foregroundColor(.red) }
                }
            }
        }
    }

    private var serverHash: String? {
        let name = algorithm.rawValue.replacingOccurrences(of: "-", with: "")
        for value in file.details?.checksums ?? [] {
            let parts = value.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].uppercased().replacingOccurrences(of: "-", with: "") == name {
                return String(parts[1])
            }
        }
        return nil
    }

    private func calculate() {
        let algorithm = algorithm
        error = nil
        calculated = ""
        job = Task {
            defer { job = nil }
            do { calculated = try await model.checksum(file, algorithm: algorithm) }
            catch { if !Task.isCancelled { self.error = message(error) } }
        }
    }
}

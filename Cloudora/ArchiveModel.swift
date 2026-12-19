import SwiftUI

enum ArchiveRequest: Identifiable {
    case pack([Entry], folder: String)
    case preview(Entry, offline: Bool)

    var id: String {
        switch self {
        case .pack: return "pack"
        case .preview(let item, _): return item.path
        }
    }

    var defaultName: String {
        switch self {
        case .pack(let files, _): return files.count == 1 ? files[0].name + ".zip" : tr("zipDefaultName") + ".zip"
        case .preview(let item, _): return (item.name as NSString).deletingPathExtension
        }
    }

    var defaultFolder: String {
        switch self {
        case .pack(_, let folder): return folder
        case .preview(let item, _): return item.parent
        }
    }

    var packing: Bool { if case .pack = self { return true }; return false }
}

@MainActor
final class ArchiveModel: ObservableObject {
    @Published private(set) var members: [ZipMember]?
    @Published private(set) var running = false
    @Published private(set) var phase = ""
        @Published private(set) var problem: String?
    private var task: Task<Void, Never>?
    private var source: URL?
    private var sourceDirectory: URL?
    let request: ArchiveRequest
    private let workspace: Workspace

    init(workspace: Workspace, request: ArchiveRequest) {
        self.workspace = workspace
        self.request = request
    }

    func preview() {
        guard members == nil, case .preview(let entry, let offline) = request else { return }
        run {
            let url: URL
            if offline {
                url = self.workspace.store.file(entry)
            } else {
                guard entry.size >= 0, UInt64(entry.size) <= ZipArchive.maxBytes else { throw ZipProblem.limit }
                self.phase = tr("zipFetching")
                url = try self.workspace.store.stage(entry.name)
                self.sourceDirectory = url.deletingLastPathComponent()
                try await self.workspace.provider.download(entry.path, to: url, meter: nil)
            }
            self.phase = tr("zipReading")
            do {
                self.members = try await ArchiveExecutor.background { progress in
                    try ZipArchive.inspect(url) { if progress.isCancelled { throw CancellationError() } }
                }
                self.source = url
            } catch {
                self.cleanPreview()
                throw error
            }
        }
    }

    func queue(to folder: String, name: String) -> Bool {
        problem = nil
        do {
            try Paths.validate(name)
            _ = try ZipArchive.components(of: name, folder: false)
            switch request {
            case .pack(let files, _):
                let output = name.lowercased().hasSuffix(".zip") ? name : name + ".zip"
                _ = try ZipArchive.components(of: output, folder: false)
                workspace.enqueue(.archive(.pack(files, folder: folder, name: output)), folder + "/" + output)
            case .preview:
                guard let source = source else { throw ZipProblem.incomplete }
                workspace.enqueue(.archive(.unpack(source, owned: sourceDirectory != nil, folder: folder, name: name)), folder + "/" + name)
                sourceDirectory = nil
                self.source = nil
            }
            workspace.navigate(.transfers)
            return true
        } catch { problem = message(error); return false }
    }

    func cancel() { task?.cancel() }

    func cleanPreview() {
        if let sourceDirectory = sourceDirectory { try? FileManager.default.removeItem(at: sourceDirectory) }
        sourceDirectory = nil
        source = nil
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        guard !running else { return }
        running = true
        problem = nil
        workspace.preparing += 1
        task = Task {
            defer {
                workspace.preparing -= 1
                running = false
                task = nil
            }
            do { try await operation() }
            catch {
                if source == nil { cleanPreview() }
                if let issue = error as? ZipProblem, case .partial = issue { problem = message(issue) }
                else { problem = Task.isCancelled ? tr("cancelled") : message(error) }
            }
        }
    }

}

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
    @Published private(set) var percent: Double?
    @Published private(set) var problem: String?
    @Published private(set) var completion: String?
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
                self.members = try await Self.background { progress in
                    try ZipArchive.inspect(url) { if progress.isCancelled { throw CancellationError() } }
                }
                self.source = url
            } catch {
                self.cleanPreview()
                throw error
            }
        }
    }

    func save(to folder: String, name: String) {
        run {
            try Paths.validate(name)
            _ = try ZipArchive.components(of: name, folder: false)
            switch self.request {
            case .pack(let files, _):
                let output = name.lowercased().hasSuffix(".zip") ? name : name + ".zip"
                _ = try ZipArchive.components(of: output, folder: false)
                try await self.pack(files, into: folder, name: output)
                self.completion = folder + "/" + output
            case .preview:
                guard let source = self.source else { throw ZipProblem.incomplete }
                try await self.unpack(source, into: folder, name: name)
                self.completion = folder + "/" + name
            }
            await self.workspace.refresh()
        }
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
        completion = nil
        percent = nil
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

    private static func background<T>(_ operation: @escaping (Progress) throws -> T) async throws -> T {
        let cancellation = Progress(totalUnitCount: 0)
        let worker = Task.detached(priority: .utility) { try operation(cancellation) }
        return try await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: { cancellation.cancel() })
    }

    private struct Source {
        let entry: Entry
        let path: String
    }

    private func contents(_ files: [Entry]) async throws -> [Source] {
        var pending = files.reversed().map { Source(entry: $0, path: $0.name) }
        var result = [Source]()
        var names = ZipArchive.Names()
        var bytes: UInt64 = 0
        while let source = pending.popLast() {
            try Task.checkCancellation()
            let entry = source.entry
            let parts = try ZipArchive.components(of: source.path, folder: entry.folder)
            try names.insert(parts, folder: entry.folder, checkCancelled: { try Task.checkCancellation() })
            result.append(source)
            if entry.folder {
                let children = try await workspace.provider.children(at: entry.path)
                guard children.count <= ZipArchive.maxEntries - result.count - pending.count else { throw ZipProblem.limit }
                pending.append(contentsOf: children.reversed().map { Source(entry: $0, path: source.path + "/" + $0.name) })
            } else {
                guard entry.size >= 0, UInt64(entry.size) <= ZipArchive.maxBytes - bytes else { throw ZipProblem.limit }
                bytes += UInt64(entry.size)
            }
        }
        return result
    }

    private func pack(_ files: [Entry], into folder: String, name: String) async throws {
        let provider = workspace.provider
        let wifiOnly = try workspace.uploadWiFiOnly()
        try await checkDestination(folder, name: name)
        phase = tr("zipReading")
        let planned = try await contents(files)
        guard !planned.isEmpty else { throw ZipProblem.incomplete }
        let output = try workspace.store.stage(name)
        let staging = output.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: staging) }
        let input = staging.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: false)
        let writer = try ZipWriter(output: output)
        let cancellation = Progress(totalUnitCount: 0)
        phase = tr("zipPacking")
        var bytes: UInt64 = 0
        try await withTaskCancellationHandler(operation: {
            for (index, item) in planned.enumerated() {
                try Task.checkCancellation()
                let source = item.entry.folder ? input : input.appendingPathComponent("content")
                if !item.entry.folder {
                    try await provider.download(item.entry.path, to: source, meter: nil)
                    let count = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard count >= 0, UInt64(count) <= ZipArchive.maxBytes - bytes else { throw ZipProblem.limit }
                    bytes += UInt64(count)
                }
                try await writer.add(source, as: item.path, folder: item.entry.folder, cancellation: cancellation)
                if !item.entry.folder { try FileManager.default.removeItem(at: source) }
                percent = Double(index + 1) / Double(planned.count)
            }
        }, onCancel: { cancellation.cancel() })
        await writer.close()
        let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, UInt64(size) <= ZipArchive.maxBytes else { throw ZipProblem.limit }
        phase = tr("zipUploading")
        percent = nil
        try await provider.upload(output, to: folder + "/" + name, wifiOnly: wifiOnly, meter: nil)
    }

    private func unpack(_ source: URL, into folder: String, name: String) async throws {
        let wifiOnly = try workspace.uploadWiFiOnly()
        try await checkDestination(folder, name: name)
        let stage = try workspace.store.stage("files")
        defer { try? FileManager.default.removeItem(at: stage.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        phase = tr("zipExtracting")
        let entries = try await Self.background { [weak self] cancellation in
            try ZipArchive.extract(source, into: stage, cancellation: cancellation) { index, count in
                if index % 20 == 0 || count == index {
                    Task { @MainActor in
                        guard let self = self, self.running, self.phase == tr("zipExtracting") else { return }
                        self.percent = Double(index) / Double(count)
                    }
                }
            }
        }
        let provider = workspace.provider
        let root = folder + "/" + name
        try Task.checkCancellation()
        try await provider.perform(.createFolder(root))
        phase = tr("zipUploading")
        percent = 0
        var created = Set<String>([root])
        do {
            for (index, entry) in entries.enumerated() {
                try Task.checkCancellation()
                let parts = entry.path.split(separator: "/").map(String.init)
                let directories = entry.folder ? parts : Array(parts.dropLast())
                var path = root
                for directory in directories {
                    path += "/" + directory
                    if created.insert(path).inserted { try await provider.perform(.createFolder(path)) }
                }
                if !entry.folder {
                    try await provider.upload(Paths.file(stage, entry.path), to: root + "/" + entry.path,
                                              wifiOnly: wifiOnly, meter: nil)
                }
                percent = Double(index + 1) / Double(entries.count)
            }
        } catch { throw ZipProblem.partial }
    }

    private func checkDestination(_ folder: String, name: String) async throws {
        let children = try await workspace.provider.children(at: folder)
        guard !children.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw CloudError.http(412)
        }
    }
}

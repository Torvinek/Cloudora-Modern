import Foundation

enum ArchiveWork {
    case pack([Entry], folder: String, name: String)
    case unpack(URL, owned: Bool, folder: String, name: String)

    var ownedSource: URL? {
        if case .unpack(let url, true, _, _) = self { return url }
        return nil
    }
}

@MainActor
struct ArchiveExecutor {
    let workspace: Workspace
    let report: @MainActor (String, Double?) -> Void

    func perform(_ work: ArchiveWork) async throws {
        switch work {
        case .pack(let files, let folder, let name): try await pack(files, into: folder, name: name)
        case .unpack(let source, _, let folder, let name): try await unpack(source, into: folder, name: name)
        }
    }

    static func background<T>(_ operation: @escaping (Progress) throws -> T) async throws -> T {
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

    func pack(_ files: [Entry], into folder: String, name: String) async throws {
        let provider = workspace.provider
        let wifiOnly = try workspace.uploadWiFiOnly()
        try await checkDestination(folder, name: name)
        report("zipReading", nil)
        let planned = try await contents(files)
        guard !planned.isEmpty else { throw ZipProblem.incomplete }
        let output = try workspace.store.stage(name)
        let staging = output.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: staging) }
        let input = staging.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: false)
        let writer = try ZipWriter(output: output)
        let cancellation = Progress(totalUnitCount: 0)
        report("zipPacking", 0)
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
                report("zipPacking", Double(index + 1) / Double(planned.count))
            }
        }, onCancel: { cancellation.cancel() })
        await writer.close()
        let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, UInt64(size) <= ZipArchive.maxBytes else { throw ZipProblem.limit }
        report("zipUploading", nil)
        try await provider.upload(output, to: folder + "/" + name, wifiOnly: wifiOnly, meter: nil)
    }

    func unpack(_ source: URL, into folder: String, name: String) async throws {
        let wifiOnly = try workspace.uploadWiFiOnly()
        try await checkDestination(folder, name: name)
        let stage = try workspace.store.stage("files")
        defer { try? FileManager.default.removeItem(at: stage.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        report("zipExtracting", 0)
        let entries = try await Self.background { cancellation in
            try ZipArchive.extract(source, into: stage, cancellation: cancellation) { index, count in
                if index % 20 == 0 || count == index {
                    Task { @MainActor in
                        report("zipExtracting", Double(index) / Double(count))
                    }
                }
            }
        }
        let provider = workspace.provider
        let root = folder + "/" + name
        try Task.checkCancellation()
        try await provider.perform(.createFolder(root))
        report("zipUploading", 0)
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
                report("zipUploading", Double(index + 1) / Double(entries.count))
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

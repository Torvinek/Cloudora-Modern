import Foundation

struct Transfer: Identifiable {
    enum Kind {
        case upload(URL), download(Entry), keep(Entry), preview(Entry), playback(PlaybackSelection)
        case mutation(StorageMutation), favorite(Entry), archive(ArchiveWork)
        case checksum(Entry, FileChecksum, offline: Bool)

        var title: String {
            switch self {
            case .upload: return "upload"
            case .download: return "download"
            case .keep: return "keep"
            case .preview: return "queuePreview"
            case .playback: return "playerDownloadPlay"
            case .mutation(.createFolder): return "newFolder"
            case .mutation(.delete): return "delete"
            case .mutation(.copy): return "copy"
            case .mutation(.move): return "move"
            case .favorite: return "favorites"
            case .archive(.pack): return "zipCreate"
            case .archive(.unpack): return "zipExtract"
            case .checksum: return "fileChecksum"
            }
        }

        var symbol: String {
            switch self {
            case .upload: return "arrow.up.circle.fill"
            case .download, .keep, .preview, .playback: return "arrow.down.circle.fill"
            case .archive: return "archivebox.fill"
            case .checksum: return "checkmark.shield"
            case .mutation(.delete): return "trash"
            case .mutation(.createFolder): return "folder.badge.plus"
            case .mutation: return "folder"
            case .favorite: return "star.fill"
            }
        }
    }

    enum Status: Equatable {
        case queued, held, running, paused, cancelling, done, failed(String), cancelled

        var pending: Bool {
            switch self {
            case .queued, .held, .running, .paused, .cancelling: return true
            default: return false
            }
        }
    }

    var id = UUID()
    let kind: Kind
    let path: String
    var status = Status.queued
    var result: URL?
    var digest: String?
    var fraction: Double?
    var phase: String?
    var rate: Double = 0
    var remaining: Double?
    var canPauseRunning = false
    var retryAllowed = true
    var pending: Bool { status.pending }

    var access: OperationAccess {
        switch kind {
        case .upload, .keep: return .file(path: path, writing: true)
        case .download, .preview, .playback, .checksum: return .file(path: path, writing: false)
        case .archive, .mutation, .favorite: return .exclusive
        }
    }

    var canPauseNetwork: Bool {
        switch kind {
        case .upload, .download, .keep, .preview, .playback: return true
        default: return false
        }
    }

    var shouldRefresh: Bool {
        switch kind {
        case .upload, .mutation, .favorite, .archive: return true
        default: return false
        }
    }

    var stagedInput: URL? {
        switch kind {
        case .upload(let url): return url
        case .archive(let work): return work.ownedSource
        default: return nil
        }
    }

    var canRetry: Bool {
        guard retryAllowed, !pending, status != .done else { return false }
        if case .mutation(.delete) = kind { return false }
        return true
    }
}

struct TransferRecord: Codable {
    enum Kind: Codable {
        case upload(String), download(Entry), keep(Entry)
    }

    let id: UUID
    let path: String
    let kind: Kind
    let created: Date
}

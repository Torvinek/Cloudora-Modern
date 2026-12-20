import SwiftUI
import Network

@MainActor
final class Accounts: ObservableObject {
    @Published private(set) var profiles: [Account] = []
    @Published private(set) var workspace: Workspace?
    @Published var error: String?
    @Published var adding = false
    @Published var locked = false

    init() { restore() }

    func restore() {
        do {
            profiles = try Vault.read()
            locked = false
            if let first = profiles.first { select(first) }
        } catch { locked = true; self.error = message(error) }
    }

    func connect(server: URL, login: String, password: String, kind: ServerKind = .nextcloud,
                 hostKey: String? = nil) async throws {
        guard !locked, !login.isEmpty, !password.isEmpty, !login.contains(":") else { throw CloudError.permission }
        let pin = kind == .sftp ? try SFTPHostKey(hostKey ?? "").line : nil
        var account = Account(server: server, login: login, password: password, uid: login, kind: kind, hostKey: pin)
        switch kind {
        case .nextcloud:
            let profile = try await Nextcloud(account: account).profile()
            try Paths.validate(profile.id)
            account.uid = profile.id
        case .webDAV:
            try await WebDAV(account: account).validateRoot()
        case .smb:
            _ = try await SMBStorage(account: account).children(at: "")
        case .sftp:
            _ = try await SFTPStorage(account: account).children(at: "")
        }
        try Task.checkCancellation()
        if let match = profiles.first(where: { $0.kind == kind && $0.server == server && $0.uid == account.uid }) {
            account.id = match.id
        }
        try update([account] + profiles.filter { $0.id != account.id })
        adding = false
    }

    private func update(_ list: [Account]) throws {
        guard workspace?.busy != true else { throw CloudError.permission }
        try Vault.save(list)
        profiles = list
        if let first = list.first { select(first) } else { workspace = nil }
    }

    private func select(_ account: Account) {
        workspace?.store.cleanTemp()
        Thumbnails.shared.clear()
        workspace = Workspace(account)
    }

    func switchTo(_ account: Account) {
        do { try update([account] + profiles.filter { $0.id != account.id }) }
        catch { self.error = message(error) }
    }

    func logout() {
        guard let current = workspace, !current.busy else { return }
        do {
            try current.store.clear()
            try update(profiles.filter { $0.id != current.account.id })
            Thumbnails.shared.clear()
        } catch { self.error = message(error) }
    }
}

enum SectionID: String, CaseIterable {
    case files, photos, favorites, transfers, settings
    var symbol: String {
        switch self {
        case .files: return "folder.fill"
        case .photos: return "photo.on.rectangle.angled"
        case .favorites: return "star.fill"
        case .transfers: return "arrow.up.arrow.down"
        case .settings: return "gearshape.fill"
        }
    }
}

enum Ordering: String, CaseIterable { case byName, byDate, bySize }

struct Presentation: Identifiable {
    enum Content { case preview(URL), export(URL), link(URL) }
    let id = UUID()
    let content: Content
}

@MainActor
final class Workspace: ObservableObject {
    let account: Account
    let nextcloud: Nextcloud?
    let provider: any StorageProvider
    let store: LocalStore
    @Published var section = SectionID.files
    @Published var path = ""
    @Published var offline = false
    @Published var entries = [Entry]() { didSet { rebuildVisible() } }
    @Published var saved = [Entry]() { didSet { savedPaths = Set(saved.map(\.path)) } }
    private(set) var savedPaths = Set<String>()
    @Published var query = "" { didSet { rebuildVisible() } }
    @Published var order = Ordering(rawValue: UserDefaults.standard.string(forKey: "fileSort") ?? "") ?? .byName { didSet { rebuildVisible() } }
    @Published var limit = 100
    @Published var loading = false
    @Published var error: String?
    @Published var history = [String]()
    @Published private(set) var diagnostics: [ServerCheck] = []
    @Published private(set) var checking = false
    @Published private(set) var recovery: RecoveryFeatures?
    @Published var quota: Profile.Quota?
    @Published private(set) var transfers = [Transfer]()
    @Published var presentation: Presentation?
    @Published var media: PlaybackSelection?
    @Published var showsPinSettings = false
    @Published private(set) var playbackHistory = [PlaybackBookmark]()
    @Published var preparing = 0
    @Published var changing = false
    private let network = NWPathMonitor()
    private var loadedOffline = false
    private var loadedTransfers = false
    private var navigation: Task<Void, Never>?
    private var generation = UUID()
    private var workers = [UUID: Task<Void, Never>]()
    private var active = [UUID: OperationAccess]()
    private var meters = [UUID: TransferMeter]()
    private var checksumWaiters = [UUID: CheckedContinuation<String, Error>]()
    private var listingReload: Task<Void, Never>?

    init(_ account: Account) {
        self.account = account
        let nextcloud = account.kind == .nextcloud ? Nextcloud(account: account) : nil
        self.nextcloud = nextcloud
        switch account.kind {
        case .nextcloud, .webDAV: provider = nextcloud?.files ?? WebDAV(account: account)
        case .smb: provider = SMBStorage(account: account)
        case .sftp: provider = SFTPStorage(account: account)
        }
        store = LocalStore(owner: account.id)
        network.start(queue: DispatchQueue(label: "pl.torvin.cloudora.connectivity"))
        store.cleanTemp()
        history = store.history()
        playbackHistory = store.mediaHistory()
    }

    deinit { network.cancel() }

    var availableSections: [SectionID] {
        SectionID.allCases.filter { section in
            switch section {
            case .photos: return provider.capabilities.contains(.photos)
            case .favorites: return provider.capabilities.contains(.favorites)
            default: return true
            }
        }
    }

    func detectRecovery() async {
        guard let nextcloud = nextcloud else { return }
        do { recovery = try await nextcloud.recoveryFeatures() }
        catch {
            if !Task.isCancelled { recovery = nil }
        }
    }

    func diagnose() async {
        guard !checking else { return }
        checking = true
        diagnostics = []
        defer { checking = false }
        let checks = await ServerCheck.run(for: account)
        if !Task.isCancelled { diagnostics = checks }
    }

    var busy: Bool { changing || preparing > 0 || transfers.contains(where: \.pending) }
    @Published private(set) var visible = [Entry]()
    private func rebuildVisible() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visible = entries.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }.sorted { a, b in
            if a.folder != b.folder { return a.folder }
            if order == .bySize && a.size != b.size { return a.size > b.size }
            if order == .byDate && a.modified != b.modified { return (a.modified ?? .distantPast) > (b.modified ?? .distantPast) }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    var title: String {
        if offline { return tr("offline") }
        if section == .files, let last = path.split(separator: "/").last { return String(last) }
        return tr(section.rawValue)
    }

    func navigate(_ tab: SectionID, to folder: String = "", local: Bool = false) {
        section = tab
        path = folder
        offline = local
        query = ""
        entries = []
        order = tab == .photos ? .byDate : (Ordering(rawValue: UserDefaults.standard.string(forKey: "fileSort") ?? "") ?? .byName)
        limit = 100
        navigation?.cancel()
        navigation = Task { await refresh() }
    }

    func refresh() async {
        let ticket = UUID()
        generation = ticket
        loading = true
        defer { if generation == ticket { loading = false } }
        if !loadedOffline {
            let disk = store
            let local = await Task.detached(priority: .utility) { disk.saved() }.value
            guard generation == ticket, !Task.isCancelled else { return }
            saved = local
            loadedOffline = true
        }
        if offline { entries = saved; return }
        do {
            let rows: [Entry]
            switch section {
            case .settings:
                guard let nextcloud = nextcloud else { return }
                let profile = try await nextcloud.profile()
                if ticket == generation { quota = profile.quota }
                return
            case .transfers: return
            case .files: rows = try await provider.children(at: path)
            case .photos: rows = try await nextcloud?.list(.photos(limit)) ?? []
            case .favorites: rows = try await nextcloud?.list(.favorites) ?? []
            }
            guard ticket == generation else { return }
            entries = rows
        } catch {
            if ticket == generation && !Task.isCancelled { self.error = message(error) }
        }
    }

    func change(_ mutation: StorageMutation) {
        let path: String
        switch mutation {
        case .createFolder(let item), .delete(let item, _): path = item
        case .copy(_, let target, _), .move(_, let target, _): path = target
        }
        enqueue(.mutation(mutation), path)
    }

    func toggleFavorite(_ item: Entry) {
        guard provider.capabilities.contains(.favorites) else { return }
        enqueue(.favorite(item), item.path)
    }

    func share(_ item: Entry) {
        guard !changing, let nextcloud = nextcloud else { return }
        changing = true
        Task {
            defer { changing = false }
            do {
                let url = try await nextcloud.share(item.path)
                presentation = Presentation(content: .link(url))
            } catch { self.error = message(error) }
        }
    }

    func uploadWiFiOnly() throws -> Bool {
        let wifiOnly = UserDefaults.standard.bool(forKey: "wifiOnly")
        if wifiOnly && !network.currentPath.usesInterfaceType(.wifi) { throw CloudError.wifi }
        return wifiOnly
    }

    func checksum(_ item: Entry, algorithm: FileChecksum) async throws -> String {
        let job = Transfer(kind: .checksum(item, algorithm, offline: offline), path: item.path)
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                checksumWaiters[job.id] = continuation
                submit(job)
            }
        }, onCancel: {
            Task { @MainActor [weak self] in self?.cancel(job.id) }
        })
    }

    func removeSaved(_ item: Entry) {
        do { try store.remove(item); loadedOffline = false; Task { await refresh() } }
        catch { self.error = message(error) }
    }

    func open(_ item: Entry) {
        if item.folder { navigate(.files, to: item.path) }
        else if item.mediaKind != nil { play(item) }
        else { quickLook(item) }
    }

    func quickLook(_ item: Entry) {
        if offline { presentation = Presentation(content: .preview(store.file(item))) }
        else { enqueue(.preview(item), item.path) }
    }

    func play(_ item: Entry) {
        let origin = playbackOrigin(for: item, offlineOnly: offline)
        let supportsStreaming = provider.capabilities.contains(.httpResources)
        let queue = PlaybackQueue(startingWith: item, in: offline || supportsStreaming ? visible : [])
        let selection = PlaybackSelection(queue: queue, origin: origin, offlineOnly: offline, resumes: true)
        if case .remote = origin, !supportsStreaming {
            enqueue(.playback(selection), item.path)
        } else {
            media = selection
        }
    }

    func play(_ selection: PlaybackSelection, from downloaded: URL) {
        media = PlaybackSelection(queue: selection.queue, origin: .local(downloaded),
                                  offlineOnly: selection.offlineOnly, resumes: selection.resumes)
    }

    func playbackOrigin(for item: Entry, offlineOnly: Bool) -> PlaybackSelection.Origin {
        if offlineOnly || (!item.etag.isEmpty && savedPaths.contains(item.path) && saved.contains(where: {
            $0.path == item.path && $0.etag == item.etag
        })) {
            return .local(store.file(item))
        }
        return .remote
    }

    func resumePosition(for file: Entry) -> Double {
        playbackHistory.first { $0.path == file.path }?.position(for: file) ?? 0
    }

    func rememberPlayback(_ file: Entry, at seconds: Double, completed: Bool) {
        guard seconds.isFinite, seconds >= 0 else { return }
        guard seconds >= 3 || completed || playbackHistory.contains(where: { $0.path == file.path }) else { return }
        playbackHistory.removeAll { $0.path == file.path }
        playbackHistory.insert(PlaybackBookmark(path: file.path, mime: file.mime, revision: file.etag,
                                                seconds: seconds, updated: Date(), completed: completed), at: 0)
        playbackHistory = Array(playbackHistory.prefix(80))
        try? store.recordMedia(playbackHistory)
    }

    func importFiles(_ urls: [URL], into folder: String) {
        let disk = store
        preparing += 1
        Task {
            defer { preparing -= 1 }
            for url in urls {
                do {
                    let staged = try await Task.detached(priority: .utility) {
                        try disk.importFile(url, name: url.lastPathComponent)
                    }.value
                    enqueue(.upload(staged), folder + "/" + staged.lastPathComponent)
                } catch { self.error = message(error) }
            }
        }
    }

    func enqueue(_ kind: Transfer.Kind, _ path: String) {
        submit(Transfer(kind: kind, path: path))
    }

    private func submit(_ job: Transfer) {
        do { transfers.append(try store.persist(job)) }
        catch {
            var failed = job
            failed.status = .failed(message(error))
            transfers.append(failed)
            self.error = message(error)
        }
        pump()
    }

    func restoreTransfers() async {
        guard !loadedTransfers else { return }
        let disk = store
        let stored = await Task.detached(priority: .utility) { disk.pendingTransfers() }.value
        guard !loadedTransfers, !Task.isCancelled else { return }
        loadedTransfers = true
        let current = Set(transfers.map(\.id))
        transfers.append(contentsOf: stored.filter { !current.contains($0.id) })
    }

    private func forgetTransfer(_ id: UUID) {
        do { try store.forgetPending(id) }
        catch { self.error = message(error) }
    }

    func pump() {
        let preferences = UserDefaults.standard
        let custom = preferences.object(forKey: "parallelTransfers") as? Int ?? 1
        let profile = TransferProfile(rawValue: preferences.string(forKey: "transferProfile") ?? "") ?? .custom
        let limit = profile.parallelTransfers(custom: custom)
        while let next = transfers.first(where: { $0.status == .queued }),
              next.access.canStart(while: Array(active.values), limit: limit) {
            active[next.id] = next.access
            setStatus(next.id, .running)
            workers[next.id] = Task {
                let result: Result<Receipt, Error>
                do { result = .success(try await execute(next)) }
                catch { result = .failure(error) }
                finish(next, with: result, cancelled: Task.isCancelled)
                pump()
            }
        }
    }

    private enum Receipt {
        case finished, preview(URL), export(URL), digest(String), playback(PlaybackSelection, URL)
    }

    private func execute(_ next: Transfer) async throws -> Receipt {
        try Task.checkCancellation()
        switch next.kind {
        case .upload(let src):
            try await provider.upload(src, to: next.path, wifiOnly: uploadWiFiOnly(), meter: meter(next))
            return .finished
        case .mutation(let mutation):
            try await provider.perform(mutation)
            return .finished
        case .favorite(let file):
            guard let nextcloud = nextcloud else { throw CloudError.unsupported }
            try await nextcloud.setFavorite(!file.favorite, at: file.path)
            return .finished
        case .archive(let work):
            try await ArchiveExecutor(workspace: self) { [weak self] phase, fraction in
                self?.report(next.id, phase: phase, fraction: fraction)
            }.perform(work)
            if let input = work.ownedSource { removeStaged(input) }
            return .finished
        case .checksum(let entry, let algorithm, let local):
            return .digest(try await computeChecksum(next, entry: entry, algorithm: algorithm, local: local))
        case .keep(let file), .preview(let file), .download(let file):
            return try await download(next, file: file)
        case .playback(let selection):
            return try await download(next, file: selection.file)
        }
    }

    private func download(_ job: Transfer, file: Entry) async throws -> Receipt {
        let url = try store.stage(file.name)
        do {
            try await provider.download(file.path, to: url, meter: meter(job))
            try Task.checkCancellation()
            switch job.kind {
            case .keep:
                let disk = store
                try await Task.detached(priority: .utility) { try disk.save(url, entry: file) }.value
                removeStaged(url)
                saved.removeAll { $0.path == file.path }
                saved.append(file)
                if offline { entries = saved }
                return .finished
            case .preview: return .preview(url)
            case .playback(let selection): return .playback(selection, url)
            default: return .export(url)
            }
        } catch {
            removeStaged(url)
            throw error
        }
    }

    private func computeChecksum(_ job: Transfer, entry: Entry, algorithm: FileChecksum, local: Bool) async throws -> String {
        let url = local ? store.file(entry) : try store.stage(entry.name)
        defer { if !local { removeStaged(url) } }
        if !local { try await provider.download(entry.path, to: url, meter: meter(job)) }
        report(job.id, phase: "fileChecksum", fraction: 0)
        let digest = Task.detached(priority: .utility) { [weak self] in
            try algorithm.digest(of: url) { progress in
                Task { @MainActor in self?.report(job.id, stats: progress, phase: "fileChecksum") }
            }
        }
        return try await withTaskCancellationHandler(operation: {
            try await digest.value
        }, onCancel: { digest.cancel() })
    }

    private func meter(_ job: Transfer) -> TransferMeter {
        let value = TransferMeter { [weak self] progress in
            Task { @MainActor in
                self?.report(job.id, stats: progress, phase: nil, canPause: job.canPauseNetwork)
            }
        }
        meters[job.id] = value
        return value
    }

    private func report(_ id: UUID, phase: String, fraction: Double?) {
        guard let index = transfers.firstIndex(where: { $0.id == id && $0.status == .running }) else { return }
        if transfers[index].phase == "zipUploading" && phase == "zipExtracting" { return }
        transfers[index].phase = phase
        transfers[index].fraction = fraction
        transfers[index].rate = 0
        transfers[index].remaining = nil
    }

    private func report(_ id: UUID, stats: OperationProgress, phase: String?, canPause: Bool = false) {
        guard let index = transfers.firstIndex(where: { $0.id == id && $0.status == .running }) else { return }
        if phase == nil && transfers[index].phase == "fileChecksum" { return }
        transfers[index].fraction = stats.fraction
        transfers[index].phase = phase
        transfers[index].rate = stats.rate
        transfers[index].remaining = stats.remaining
        transfers[index].canPauseRunning = canPause
    }

    private func finish(_ job: Transfer, with result: Result<Receipt, Error>, cancelled: Bool) {
        workers[job.id] = nil
        active[job.id] = nil
        meters[job.id] = nil
        let waiter = checksumWaiters.removeValue(forKey: job.id)
        switch result {
        case .success(let receipt):
            forgetTransfer(job.id)
            if case .upload(let source) = job.kind { removeStaged(source) }
            store.removeTransfer(job.id)
            guard let index = transfers.firstIndex(where: { $0.id == job.id }) else { return }
            switch receipt {
            case .finished: break
            case .digest(let digest):
                transfers[index].digest = digest
                waiter?.resume(returning: digest)
            case .preview(let url):
                transfers[index].result = url
                if presentation == nil && media == nil { presentation = Presentation(content: .preview(url)) }
            case .export(let url):
                transfers[index].result = url
                if presentation == nil && media == nil { presentation = Presentation(content: .export(url)) }
            case .playback(let selection, let url):
                transfers[index].result = url
                if presentation == nil && media == nil { play(selection, from: url) }
            }
            setStatus(job.id, .done)
            if job.shouldRefresh { scheduleListingReload() }
        case .failure(let cause):
            waiter?.resume(throwing: cause)
            if let zip = cause as? ZipProblem, case .partial = zip {
                if let index = transfers.firstIndex(where: { $0.id == job.id }) { transfers[index].retryAllowed = false }
                setStatus(job.id, .failed(message(cause)))
                scheduleListingReload()
            } else if cancelled || cause is CancellationError {
                setStatus(job.id, .cancelled)
                if job.shouldRefresh { scheduleListingReload() }
            } else {
                setStatus(job.id, .failed(message(cause)))
                if waiter == nil { error = message(cause) }
            }
        }
    }

    private func scheduleListingReload() {
        listingReload?.cancel()
        listingReload = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            await self?.refresh()
        }
    }

    private func setStatus(_ id: UUID, _ status: Transfer.Status) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[index].status = status
        if status != .running { transfers[index].canPauseRunning = false }
        let outcome: String
        switch status {
        case .done: outcome = tr("done")
        case .cancelled: outcome = tr("cancelled")
        case .failed(let reason): outcome = reason
        case .queued:
            transfers[index].rate = 0
            transfers[index].remaining = nil
            transfers[index].fraction = nil
            transfers[index].phase = nil
            return
        default: return
        }
        let job = transfers[index]
        history.insert(Date().formatted() + " · " + tr(job.kind.title) + " · " + job.path + " · " + outcome, at: 0)
        history = Array(history.prefix(100))
        do { try store.record(history) } catch { self.error = message(error) }
    }

    func pause(_ id: UUID) {
        guard let job = transfers.first(where: { $0.id == id }) else { return }
        if job.status == .queued {
            setStatus(id, .held)
            pump()
        } else if job.status == .running && meters[id]?.pause() == true {
            setStatus(id, .paused)
        }
    }

    func resume(_ id: UUID) {
        guard let job = transfers.first(where: { $0.id == id }) else { return }
        if job.status == .held {
            setStatus(id, .queued)
            pump()
        } else if job.status == .paused {
            setStatus(id, .running)
            meters[id]?.resume()
        }
    }

    func cancel(_ id: UUID) {
        guard let job = transfers.first(where: { $0.id == id }), job.pending, job.status != .cancelling else { return }
        forgetTransfer(id)
        if let worker = workers[id] {
            setStatus(id, .cancelling)
            worker.cancel()
            meters[id]?.resume()
        } else {
            checksumWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
            setStatus(id, .cancelled)
            pump()
        }
    }

    func retry(_ id: UUID) {
        guard let index = transfers.firstIndex(where: { $0.id == id }), transfers[index].canRetry else { return }
        do {
            transfers[index] = try store.persist(transfers[index])
            setStatus(id, .queued)
            pump()
        } catch { self.error = message(error) }
    }

    func clearFinished() {
        guard presentation == nil && media == nil else { return }
        for job in transfers where !job.pending {
            store.removeTransfer(job.id)
            if let input = job.stagedInput { removeStaged(input) }
            if let result = job.result { removeStaged(result) }
        }
        transfers.removeAll { !$0.pending }
        do { try store.record([]); history.removeAll() } catch { self.error = message(error) }
    }

    private func removeStaged(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

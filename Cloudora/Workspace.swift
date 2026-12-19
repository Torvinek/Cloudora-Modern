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

    func connect(server: URL, login: String, password: String) async throws {
        guard !locked, !login.isEmpty, !password.isEmpty, !login.contains(":") else { throw CloudError.permission }
        var account = Account(server: server, login: login, password: password, uid: "")
        let profile = try await Nextcloud(account: account).profile()
        try Task.checkCancellation()
        try Paths.validate(profile.id)
        account.uid = profile.id
        if let match = profiles.first(where: { $0.server == server && $0.uid == profile.id }) { account.id = match.id }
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
            try update(profiles.filter { $0.id != current.api.account.id })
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

struct Transfer: Identifiable {
    enum Kind { case upload(URL), download(Entry), keep(Entry), preview(Entry) }
    enum Status: Equatable { case queued, running, done, failed(String), cancelled }
    let id = UUID()
    let kind: Kind
    let path: String
    var status = Status.queued
    var result: URL?
    var rate: Double = 0
    var remaining: Double?
    var pending: Bool { status == .queued || status == .running }
    var isUpload: Bool { if case .upload = kind { return true }; return false }
}

struct Presentation: Identifiable {
    enum Content { case preview(URL), export(URL), link(URL) }
    let id = UUID()
    let content: Content
}

@MainActor
final class Workspace: ObservableObject {
    let api: Nextcloud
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
    @Published var diagnostics = ""
    @Published var checking = false
    @Published private(set) var recovery: RecoveryFeatures?
    @Published var quota: Profile.Quota?
    @Published var transfers = [Transfer]()
    @Published var presentation: Presentation?
    @Published var preparing = 0
    @Published var changing = false
    private let network = NWPathMonitor()
    private var loadedOffline = false
    private var navigation: Task<Void, Never>?
    private var generation = UUID()
    private var worker: Task<Void, Never>?
    private var activeID: UUID?

    init(_ account: Account) {
        let nextcloud = Nextcloud(account: account)
        api = nextcloud
        provider = nextcloud
        store = LocalStore(owner: account.id)
        network.start(queue: DispatchQueue(label: "pl.torvin.cloudora.connectivity"))
        store.cleanTemp()
        history = store.history()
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
        do { recovery = try await api.recoveryFeatures() }
        catch {
            if !Task.isCancelled { recovery = nil }
        }
    }

    func diagnose() async {
        checking = true
        defer { checking = false }
        do {
            diagnostics = "OCS…"
            let version = try await api.serverVersion()
            diagnostics = "Nextcloud " + version + " · WebDAV…"
            _ = try await provider.children(at: "")
            diagnostics = "Nextcloud " + version + " · OCS ✓ · WebDAV ✓"
        } catch { diagnostics += " · " + message(error) }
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
                let profile = try await api.profile()
                if ticket == generation { quota = profile.quota }
                return
            case .transfers: return
            case .files: rows = try await provider.children(at: path)
            case .photos: rows = try await api.list(.photos(limit))
            case .favorites: rows = try await api.list(.favorites)
            }
            guard ticket == generation else { return }
            entries = rows
        } catch {
            if ticket == generation && !Task.isCancelled { self.error = message(error) }
        }
    }

    func change(_ mutation: StorageMutation) {
        mutate { try await self.provider.perform(mutation) }
    }

    func toggleFavorite(_ item: Entry) {
        guard provider.capabilities.contains(.favorites) else { return }
        mutate { try await self.api.setFavorite(!item.favorite, at: item.path) }
    }

    private func mutate(_ operation: @escaping () async throws -> Void) {
        guard !changing else { return }
        changing = true
        Task {
            defer { changing = false }
            do {
                try await operation()
                await refresh()
            } catch { self.error = message(error) }
        }
    }

    func share(_ item: Entry) {
        guard !changing, provider.capabilities.contains(.publicLinks) else { return }
        changing = true
        Task {
            defer { changing = false }
            do {
                let url = try await api.share(item.path)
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
        preparing += 1
        defer { preparing -= 1 }
        let url: URL
        let isTemporary = !offline
        if isTemporary {
            url = try store.stage(item.name)
        } else {
            url = store.file(item)
        }
        defer {
            if isTemporary { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        }
        if isTemporary { try await provider.download(item.path, to: url, meter: nil) }
        let worker = Task.detached(priority: .utility) { try algorithm.digest(of: url) }
        return try await withTaskCancellationHandler(operation: {
            try await worker.value
        }, onCancel: { worker.cancel() })
    }

    func removeSaved(_ item: Entry) {
        do { try store.remove(item); loadedOffline = false; Task { await refresh() } }
        catch { self.error = message(error) }
    }

    func open(_ item: Entry) {
        if item.folder { navigate(.files, to: item.path) }
        else if offline { presentation = Presentation(content: .preview(store.file(item))) }
        else { enqueue(.preview(item), item.path) }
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
        transfers.append(Transfer(kind: kind, path: path))
        pump()
    }

    private func pump() {
        guard worker == nil, let next = transfers.first(where: { $0.status == .queued }) else { return }
        activeID = next.id
        update(next.id, .running)
        worker = Task {
            defer { worker = nil; activeID = nil; pump() }
            do {
                try Task.checkCancellation()
                let meter = TransferMeter { [weak self] rate, eta in
                    Task { @MainActor in
                        guard let self = self, let i = self.transfers.firstIndex(where: { $0.id == next.id && $0.status == .running }) else { return }
                        self.transfers[i].rate = rate
                        self.transfers[i].remaining = eta
                    }
                }
                switch next.kind {
                case .upload(let src):
                    let wifiOnly = try uploadWiFiOnly()
                    try await provider.upload(src, to: next.path, wifiOnly: wifiOnly, meter: meter)
                    try? FileManager.default.removeItem(at: src)
                    update(next.id, .done)
                    if !transfers.contains(where: { $0.isUpload && $0.pending }) { await refresh() }
                case .keep(let file), .preview(let file), .download(let file):
                    let url = try store.stage(file.name)
                    try await provider.download(file.path, to: url, meter: meter)
                    switch next.kind {
                    case .keep:
                        try store.save(url, entry: file)
                        update(next.id, .done)
                        let disk = store
                        saved = await Task.detached { disk.saved() }.value
                        if offline { entries = saved }
                    case .preview:
                        update(next.id, .done, url)
                        if presentation == nil { presentation = Presentation(content: .preview(url)) }
                    default:
                        update(next.id, .done, url)
                        if presentation == nil { presentation = Presentation(content: .export(url)) }
                    }
                }
            } catch {
                if Task.isCancelled { update(next.id, .cancelled) }
                else { update(next.id, .failed(message(error))); self.error = message(error) }
            }
        }
    }

    private func update(_ id: UUID, _ status: Transfer.Status, _ result: URL? = nil) {
        if let i = transfers.firstIndex(where: { $0.id == id }) {
            transfers[i].status = status
            transfers[i].result = result
            let outcome: String
            switch status {
            case .done: outcome = tr("done")
            case .cancelled: outcome = tr("cancelled")
            case .failed(let reason): outcome = reason
            default: return
            }
            history.insert(Date().formatted() + " · " + transfers[i].path + " · " + outcome, at: 0)
            history = Array(history.prefix(100))
            do { try store.record(history) } catch { self.error = message(error) }
        }
    }

    func cancel(_ job: Transfer) {
        if activeID == job.id { worker?.cancel() } else { update(job.id, .cancelled) }
    }
    func retry(_ job: Transfer) { update(job.id, .queued); pump() }
    func clearFinished() {
        for job in transfers where !job.pending {
            if case .upload(let url) = job.kind { try? FileManager.default.removeItem(at: url) }
            if let url = job.result { try? FileManager.default.removeItem(at: url) }
        }
        transfers.removeAll { !$0.pending }
        do { try store.record([]); history.removeAll() } catch { self.error = message(error) }
    }
}

import SwiftUI

extension Color {
    static let sky = Color(red: 56/255, green: 189/255, blue: 248/255)
    static let panel = Color(UIColor.secondarySystemGroupedBackground)
}

@main
struct CloudoraApp: App {
    @Environment(\.scenePhase) private var lifecycle
    @StateObject private var accounts = Accounts()
    @StateObject private var pinLock = AppPinLock()
    @AppStorage("accent") private var accent = "iris"
    @AppStorage("appearance") private var appearance = "system"
    private var theme: CloudoraTheme { CloudoraTheme(rawValue: accent) ?? .iris }

    var body: some Scene {
        WindowGroup {
            Group {
                if !pinLock.showContent {
                    theme.canvas.ignoresSafeArea()
                } else if accounts.locked {
                    Button("retry") { accounts.restore() }
                } else if let model = accounts.workspace {
                    Home(model: model).id(model.account.id)
                        .sheet(isPresented: $accounts.adding) { SignIn() }
                } else { SignIn() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                Thumbnails.shared.clear()
            }
            .environmentObject(accounts)
            .environmentObject(pinLock)
            .task { pinLock.scene(lifecycle) }
            .onChange(of: lifecycle) { pinLock.scene($0) }
            .environment(\.cloudoraTheme, theme)
            .tint(theme.accent)
            .preferredColorScheme(CloudoraTheme.colorScheme(appearance))
            .alert("error", isPresented: Binding(get: { accounts.error != nil }, set: { if !$0 { accounts.error = nil } })) {
                Button("OK") { accounts.error = nil }
            } message: { Text(accounts.error ?? "") }
        }
    }
}

private struct BrowserSession: Codable {
    let server: URL
    let flow: LoginFlow
    let expiry: Date
    var granted: LoginFlow.Result?
}

struct SignIn: View {
    @Environment(\.cloudoraTheme) private var theme
    @Environment(\.scenePhase) private var phase
    @State private var session: BrowserSession?
    @State private var hasLeft = false
    @EnvironmentObject var accounts: Accounts
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var address = "https://"
    @State private var login = ""
    @State private var password = ""
    @State private var hostKey = ""
    @State private var manual = false
    @State private var kind = ServerKind.nextcloud
    @State private var job: Task<Void, Never>?
    @State private var problem: String?
    @State private var waiting = false

    private var usesCredentials: Bool { manual || kind != .nextcloud }

    private var connectionFields: (hint: String, address: String, example: String) {
        switch kind {
        case .nextcloud: return ("connectHint", "server", "https://cloud.example.org")
        case .webDAV: return ("webDAVHint", "webDAVAddress", "https://files.example.org/dav/")
        case .smb: return ("smbHint", "smbAddress", "smb://nas.example.org/share")
        case .sftp: return ("sftpHint", "sftpAddress", "sftp://nas.example.org/folder")
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("Mark").resizable().frame(width: 92, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: theme.accent.opacity(0.24), radius: 16, y: 8)
                VStack(spacing: 6) {
                    Text("Cloudora").font(.system(.largeTitle, design: .rounded).bold())
                    Text(tr(connectionFields.hint))
                        .foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: 16) {
                    Picker("serverType", selection: $kind) {
                        ForEach(ServerKind.allCases, id: \.self) { type in
                            Text(type.title).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("server-type")
                    .onChange(of: kind) { newKind in
                        if address.hasSuffix("://") { address = newKind.prefix }
                        password = ""
                        problem = nil
                    }
                    Text(tr(connectionFields.address)).font(.subheadline.bold())
                    TextField(connectionFields.example, text: $address)
                        .keyboardType(.URL).textContentType(.URL)
                        .accessibilityIdentifier("server-address")
                    if usesCredentials {
                        Divider()
                        TextField("login", text: $login).textContentType(.username)
                            .accessibilityIdentifier("server-login")
                        Divider()
                        SecureField(kind == .nextcloud ? tr("appPassword") : tr("serverPassword"),
                                    text: $password).textContentType(.password)
                            .accessibilityIdentifier("server-password")
                        if kind == .sftp {
                            Divider()
                            TextField("sftpHostKey", text: $hostKey)
                                .accessibilityIdentifier("sftp-host-key")
                            if let key = try? SFTPHostKey(hostKey) {
                                Text(key.fingerprint).font(.caption.monospaced()).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .textInputAutocapitalization(.never).disableAutocorrection(true)
                .padding(20).background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
                .disabled(job != nil || session != nil)
                if let problem = problem { Text(problem).font(.callout).foregroundColor(.red) }
                if session != nil {
                    if job != nil { ProgressView() }
                    Text("waiting").multilineTextAlignment(.center)
                    if job == nil { Button("finishLogin") { resumeLogin() } }
                    Button("cancel") { cancelLogin() }
                } else if job != nil {
                    ProgressView()
                    if waiting { Text("waiting").multilineTextAlignment(.center) }
                    Button("cancel") { job?.cancel(); job = nil; waiting = false }
                } else {
                    Button(action: start) {
                        Label(usesCredentials ? tr("signIn") : tr("openBrowser"),
                              systemImage: usesCredentials ? "key.fill" : "arrow.up.right")
                            .font(.headline).frame(maxWidth: .infinity).padding()
                            .foregroundColor(.white).background(theme.strong, in: RoundedRectangle(cornerRadius: 16))
                    }.accessibilityIdentifier("sign-in")
                    if kind == .nextcloud {
                        Button(manual ? tr("browserMode") : tr("manualMode")) { manual.toggle(); problem = nil }
                    }
                    if accounts.adding { Button("cancel") { dismiss() } }
                }
            }.frame(maxWidth: 450).padding(24).padding(.top, 44).frame(maxWidth: .infinity)
        }.background(theme.canvas.ignoresSafeArea())
        .onAppear {
            do {
                if let saved = try Vault.load(BrowserSession.self, named: "pendingLogin") {
                    session = saved
                    address = saved.server.absoluteString
                    resumeLogin()
                }
            } catch { problem = message(error) }
        }
        .onChange(of: phase) { phase in
            guard session != nil else { return }
            if phase != .active { hasLeft = true }
            else if hasLeft { hasLeft = false; resumeLogin() }
        }
        .onDisappear { job?.cancel() }
    }

    private func cancelLogin() {
        job?.cancel()
        job = nil
        do {
            try Vault.store(nil as BrowserSession?, named: "pendingLogin")
            session = nil
            hasLeft = false
        } catch { problem = message(error) }
    }

    private func resumeLogin() {
        guard job == nil, var pending = session else { return }
        guard pending.expiry > Date() else { cancelLogin(); problem = tr("expired"); return }
        problem = nil
        job = Task { @MainActor in
            defer { if !Task.isCancelled { job = nil } }
            do {
                if pending.granted == nil {
                    pending.granted = try await pending.flow.wait(for: pending.server, until: pending.expiry)
                    try Task.checkCancellation()
                    try Vault.store(pending, named: "pendingLogin")
                    session = pending
                }
                guard let result = pending.granted else { throw CloudError.response }
                try await accounts.connect(server: pending.server, login: result.loginName, password: result.appPassword)
                try Vault.store(nil as BrowserSession?, named: "pendingLogin")
                session = nil
            } catch {
                if !Task.isCancelled {
                    let stage = pending.granted == nil ? tr("pollStage") : tr("profileStage")
                    problem = stage + " · " + message(error)
                }
            }
        }
    }

    private func start() {
        problem = nil
        job = Task { @MainActor in
            defer { if !Task.isCancelled { job = nil; waiting = false } }
            do {
                let url = try kind.address(address)
                if usesCredentials {
                    try await accounts.connect(server: url, login: login, password: password, kind: kind,
                                               hostKey: kind == .sftp ? hostKey : nil)
                } else {
                    let flow = try await LoginFlow.start(url)
                    try Task.checkCancellation()
                    let pending = BrowserSession(server: url, flow: flow, expiry: Date().addingTimeInterval(1200))
                    try Vault.store(pending, named: "pendingLogin")
                    session = pending
                    openURL(flow.login) { accepted in
                        if !accepted { cancelLogin(); problem = tr("browserFailed") }
                    }
                }
            } catch { if !Task.isCancelled { problem = message(error) } }
        }
    }
}

struct Home: View {
    @Environment(\.cloudoraTheme) private var theme
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 0) {
            NavigationView {
                Group {
                    switch model.section {
                    case .settings: Preferences(model: model)
                    case .transfers: Transfers(model: model)
                    default: Browser(model: model)
                    }
                }
                .background(theme.canvas.ignoresSafeArea())
                .navigationTitle(model.title)
            }
            .navigationViewStyle(.stack)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !model.showsPinSettings {
                Divider()
                tabBar
            }
        }
        .task { await model.refresh() }
        .task { await model.restoreTransfers() }
        .task { await model.detectRecovery() }
        .fullScreenCover(item: $model.media) { playback in
            PlayerView(workspace: model, selection: playback)
        }
        .sheet(item: $model.presentation) { item in
            switch item.content {
            case .preview(let url): PreviewFile(url: url)
            case .export(let url), .link(let url): ShareSheet(url: url)
            }
        }
        .alert("error", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(model.availableSections, id: \.self) { tab in
                Button { model.navigate(tab) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tab.symbol).font(.system(size: 19, weight: .semibold)).frame(height: 23)
                            .overlay(alignment: .topTrailing) {
                                if tab == .transfers && model.transfers.contains(where: \.pending) {
                                    Circle().fill(theme.secondary).frame(width: 8, height: 8).offset(x: 5, y: -3)
                                }
                            }
                        Text(tr(tab.rawValue)).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                    }.frame(maxWidth: .infinity).padding(.vertical, 8).contentShape(Rectangle())
                }
                .foregroundColor(tab == model.section ? theme.accent : .secondary)
                .accessibilityIdentifier("tab-" + tab.rawValue)
                .accessibilityAddTraits(tab == model.section ? .isSelected : [])
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background { Rectangle().fill(.regularMaterial).ignoresSafeArea(.container, edges: .bottom) }
    }
}

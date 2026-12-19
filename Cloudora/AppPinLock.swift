import LocalAuthentication
import SwiftUI
import UIKit

@MainActor
final class AppPinLock: ObservableObject {
    private struct Record: Codable {
        let pin: String
        var biometricState: Data?
        var biometricScheme: BiometricScheme?
        var failures = 0
        var blockedUntil: Date?
    }

    private enum BiometricScheme: String, Codable {
        case legacy, domain
    }

    private struct Cover {
        let window: UIWindow
        weak var previous: UIWindow?
    }

    @Published private(set) var enabled = false
    @Published private(set) var showContent = true
    @Published private(set) var locked = false
    @Published private(set) var hasBiometrics = false
    @Published private(set) var authenticating = false
    @Published private(set) var problem: String?
    @Published private(set) var prompt = PinPromptState()
    private var record: Record?
    private var failedToLoad = false
    private var covers = [ObjectIdentifier: Cover]()

    init() { restore() }

    func scene(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            if (enabled || failedToLoad) && !locked { cover(maskOnly: true) }
        case .background:
            if enabled || failedToLoad {
                if !locked {
                    locked = true
                    prompt.beginLock(enrolled: hasBiometrics)
                    problem = nil
                }
                cover(maskOnly: true)
            }
        case .active:
            if locked || failedToLoad {
                cover(maskOnly: false)
                startAutomaticBiometrics()
            } else { uncover() }
        @unknown default: break
        }
    }

    func restore() {
        do {
            record = try Vault.load(Record.self, named: "appPin")
            enabled = record != nil
            hasBiometrics = record?.biometricState != nil
            failedToLoad = false
            locked = enabled
            prompt.beginLock(enrolled: enabled && hasBiometrics)
            showContent = !enabled
            problem = nil
        } catch {
            failedToLoad = true
            locked = true
            showContent = false
            problem = message(error)
        }
    }

    func enable(_ pin: String, confirm: String) throws {
        guard record == nil, !failedToLoad else { throw CloudError.permission }
        guard PinCode.valid(pin) else { throw PinFailure.invalid }
        guard PinCode.matches(pin, confirm) else { throw PinFailure.mismatch }
        try persist(Record(pin: pin))
    }

    func change(from current: String, to pin: String, confirm: String) throws {
        guard PinCode.valid(pin) else { throw PinFailure.invalid }
        guard PinCode.matches(pin, confirm) else { throw PinFailure.mismatch }
        try verify(current)
        try persist(Record(pin: pin, biometricState: record?.biometricState, biometricScheme: record?.biometricScheme))
    }

    func disable(pin: String) throws {
        try verify(pin)
        try persist(nil)
        uncover()
    }

    func biometricAvailability() -> BiometricAvailability {
        let context = LAContext()
        var error: NSError?
        let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let label: String
        switch context.biometryType {
        case .faceID: label = "pinFaceID"
        case .touchID: label = "pinTouchID"
        default: label = "pinBiometrics"
        }
        let issue = available ? nil : Self.pinFailure(error)
        return BiometricAvailability(label: label, issue: issue)
    }

    func toggleBiometrics(_ flag: Bool) async throws {
        guard var current = record, !locked else { throw CloudError.permission }
        if flag {
            let context = try await authenticateBiometrically()
            guard !locked else { throw PinFailure.biometricCancelled }
            let scheme = Self.preferredScheme(context)
            guard let state = Self.fingerprint(context, scheme: scheme) else { throw PinFailure.biometrics }
            current.biometricState = state
            current.biometricScheme = scheme
        } else {
            current.biometricState = nil
            current.biometricScheme = nil
        }
        try persist(current)
    }

    private func authenticateBiometrically() async throws -> LAContext {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        var availabilityError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &availabilityError) else {
            throw Self.pinFailure(availabilityError)
        }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                    localizedReason: tr("pinBiometricReason")) else {
                throw PinFailure.biometricFailed
            }
            return context
        } catch { throw Self.pinFailure(error) }
    }

    private static func preferredScheme(_ context: LAContext) -> BiometricScheme {
        if #available(iOS 18.0, *), context.domainState.biometry.stateHash != nil { return .domain }
        return .legacy
    }

    private static func fingerprint(_ context: LAContext, scheme: BiometricScheme) -> Data? {
        switch scheme {
        case .legacy: return context.evaluatedPolicyDomainState
        case .domain:
            if #available(iOS 18.0, *) { return context.domainState.biometry.stateHash }
            return nil
        }
    }

    private static func pinFailure(_ error: Error?) -> PinFailure {
        if let failure = error as? PinFailure { return failure }
        guard let error = error as? LAError else { return .biometrics }
        switch error.code {
        case .biometryNotEnrolled: return .biometricNotEnrolled
        case .biometryLockout: return .biometricLocked
        case .passcodeNotSet: return .biometricPasscodeRequired
        case .userCancel, .systemCancel, .appCancel, .userFallback: return .biometricCancelled
        case .authenticationFailed: return .biometricFailed
        default: return .biometrics
        }
    }

    func unlock(_ pin: String) {
        guard locked && prompt.offersPIN && !authenticating else { return }
        do {
            try verify(pin)
            completeUnlock()
        } catch { problem = (error as? PinFailure)?.errorDescription ?? message(error) }
    }

    private func startAutomaticBiometrics() {
        guard locked, !failedToLoad, hasBiometrics, !authenticating, prompt.claimAutomaticAttempt() else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 230_000_000)
            guard locked, UIApplication.shared.applicationState == .active else {
                if locked { prompt.deferAutomaticAttempt() }
                return
            }
            await unlockBiometrically()
        }
    }

    func unlockBiometrically() async {
        guard locked, !authenticating, let enrolled = record?.biometricState else { return }
        authenticating = true
        problem = nil
        defer { authenticating = false }
        do {
            let context = try await authenticateBiometrically()
            guard var current = record, current.biometricState == enrolled,
                  Self.fingerprint(context, scheme: current.biometricScheme ?? .legacy) == enrolled
            else { throw PinFailure.biometricChanged }
            let scheme = Self.preferredScheme(context)
            if let state = Self.fingerprint(context, scheme: scheme) {
                current.biometricState = state
                current.biometricScheme = scheme
            }
            current.failures = 0
            current.blockedUntil = nil
            try persist(current)
            completeUnlock()
        } catch {
            prompt.revealPIN()
            problem = Self.pinFailure(error).errorDescription
        }
    }

    func retryKeychain() {
        restore()
        if locked { cover(maskOnly: false); startAutomaticBiometrics() }
        else { uncover() }
    }

    private func verify(_ pin: String) throws {
        guard var current = record else { throw CloudError.keychain }
        if let until = current.blockedUntil, until > Date() {
            throw PinFailure.wait(Int(ceil(until.timeIntervalSinceNow)))
        }
        if PinCode.matches(pin, current.pin) {
            if current.failures > 0 {
                current.failures = 0
                current.blockedUntil = nil
                try persist(current)
            }
        } else {
            current.failures = min(20, current.failures + 1)
            if current.failures >= 5 {
                let seconds = PinCode.delay(after: current.failures)
                current.blockedUntil = Date().addingTimeInterval(Double(seconds))
                try persist(current)
                throw PinFailure.wait(seconds)
            }
            try persist(current)
            throw PinFailure.incorrect
        }
    }

    private func persist(_ value: Record?) throws {
        try Vault.store(value, named: "appPin")
        record = value
        enabled = value != nil
        hasBiometrics = value?.biometricState != nil
    }

    private func completeUnlock() {
        problem = nil
        locked = false
        showContent = true
        uncover()
    }

    private func cover(maskOnly: Bool) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            let id = ObjectIdentifier(scene)
            let window: UIWindow
            if let old = covers[id] {
                window = old.window
                if let root = window.rootViewController as? UIHostingController<PinCover>,
                   root.rootView.maskOnly != maskOnly || root.rootView.keychain != failedToLoad {
                    root.rootView = PinCover(lock: self, maskOnly: maskOnly, keychain: failedToLoad)
                }
            } else {
                let key = scene.windows.first(where: \.isKeyWindow)
                window = UIWindow(windowScene: scene)
                window.windowLevel = .alert + 1
                window.rootViewController = UIHostingController(rootView: PinCover(lock: self, maskOnly: maskOnly, keychain: failedToLoad))
                covers[id] = Cover(window: window, previous: key)
            }
            window.isUserInteractionEnabled = !maskOnly
            window.isHidden = false
            if !maskOnly && scene.activationState != .background && !window.isKeyWindow {
                window.makeKey()
            }
        }
    }

    private func uncover() {
        for cover in covers.values {
            let wasKey = cover.window.isKeyWindow
            cover.window.isHidden = true
            if wasKey { cover.previous?.makeKey() }
            cover.window.rootViewController = nil
        }
        covers.removeAll()
    }
}

struct BiometricAvailability {
    let label: String
    let issue: PinFailure?
}

enum PinFailure: Error, LocalizedError {
    case invalid, mismatch, incorrect, biometrics, wait(Int)
    case biometricNotEnrolled, biometricLocked, biometricPasscodeRequired
    case biometricCancelled, biometricFailed, biometricChanged

    var errorDescription: String? {
        switch self {
        case .invalid: return tr("pinSixDigits")
        case .mismatch: return tr("pinMismatch")
        case .incorrect: return tr("pinWrong")
        case .biometrics: return tr("pinBiometricsAvailabilityHint")
        case .biometricNotEnrolled: return tr("pinBiometricsNotEnrolled")
        case .biometricLocked: return tr("pinBiometricsLocked")
        case .biometricPasscodeRequired: return tr("pinBiometricsNeedPasscode")
        case .biometricCancelled, .biometricFailed: return tr("pinBiometricsFallback")
        case .biometricChanged: return tr("pinBiometricsChanged")
        case .wait(let seconds): return String(format: tr("pinWait"), seconds)
        }
    }
}

private struct PinCover: View {
    @ObservedObject var lock: AppPinLock
    let maskOnly: Bool
    let keychain: Bool
    @AppStorage("accent") private var accent = "iris"
    @AppStorage("appearance") private var appearance = "system"
    @State private var pin = ""
    private var theme: CloudoraTheme { CloudoraTheme(rawValue: accent) ?? .iris }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 22) {
                    Image("Mark").resizable().frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .shadow(color: theme.accent.opacity(0.25), radius: 24, y: 7)
                        .accessibilityHidden(true)
                    if !maskOnly { unlockControls }
                }
                .frame(maxWidth: 350)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .background {
            ZStack {
                theme.canvas
                LinearGradient(colors: [theme.accent.opacity(0.20), theme.secondary.opacity(0.08), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }.ignoresSafeArea()
        }
        .environment(\.cloudoraTheme, theme)
        .tint(theme.accent)
        .preferredColorScheme(CloudoraTheme.colorScheme(appearance))
    }

    private var unlockControls: some View {
        VStack(spacing: 12) {
            Text("pinUnlockTitle")
                .font(.system(.title2, design: .rounded).bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let problem = lock.problem {
                Text(problem).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
            }
            if keychain {
                Button("retry") { lock.retryKeychain() }.buttonStyle(.borderedProminent)
            } else if lock.prompt.offersPIN {
                pinCard
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "lock.shield.fill").font(.title2).foregroundColor(theme.accent)
                    ProgressView().accessibilityLabel("pinBiometricWaiting")
                    Text("pinBiometricWaiting").font(.subheadline).foregroundColor(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 22)
            }
        }
    }

    private var pinCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("pinEnterHint").font(.subheadline).foregroundColor(.secondary)
            PinDots(count: pin.count, selected: true)
                .frame(maxWidth: .infinity, minHeight: 20)
            PinPad(append: { PinCode.append($0, to: &pin) }, erase: {
                if !pin.isEmpty { pin.removeLast() }
            }, canErase: !pin.isEmpty)
            .accessibilityIdentifier("app-pin-unlock")
            Button {
                lock.unlock(pin)
                pin = ""
            } label: {
                Label("pinUnlock", systemImage: "lock.open").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).disabled(pin.count != PinCode.length || lock.authenticating)
            if lock.hasBiometrics {
                Button("pinBiometricsRetry") { Task { await lock.unlockBiometrically() } }
                    .frame(maxWidth: .infinity)
                    .disabled(lock.authenticating)
            }
        }
        .padding(18)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct PinSettings: View {
    private enum Field: Hashable { case current, pin, confirm }
    @ObservedObject var workspace: Workspace
    @EnvironmentObject var lock: AppPinLock
    @Environment(\.cloudoraTheme) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var selected = Field.pin
    @State private var current = ""
    @State private var pin = ""
    @State private var confirm = ""
    @State private var problem: String?
    @State private var notice: String?
    @State private var availability: BiometricAvailability?
    @State private var busy = false

    var body: some View {
        Form {
            Section(header: Text(lock.enabled ? "pinChange" : "pinSetup")) {
                if lock.enabled { field("pinCurrent", value: current, field: .current) }
                field("pinNew", value: pin, field: .pin)
                field("pinConfirm", value: confirm, field: .confirm)
            }
            Section {
                PinPad(append: enter, erase: erase, canErase: selectedCount > 0)
                    .disabled(busy)
                Button(lock.enabled ? "pinChange" : "pinSetup") {
                    perform {
                        if lock.enabled { try lock.change(from: current, to: pin, confirm: confirm) }
                        else { try lock.enable(pin, confirm: confirm) }
                    }
                }.disabled(busy || pin.count != PinCode.length || confirm.count != PinCode.length || (lock.enabled && current.count != PinCode.length))
                if lock.enabled {
                    Button("pinDisable", role: .destructive) { perform { try lock.disable(pin: current) } }
                        .disabled(busy || current.count != PinCode.length)
                }
                if let notice = notice { Text(notice).font(.footnote).foregroundColor(.secondary) }
                if let problem = problem { Text(problem).font(.footnote).foregroundColor(.red) }
            }
            biometricSection
        }
        .navigationTitle("pinSettings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            workspace.showsPinSettings = true
            selected = lock.enabled ? .current : .pin
            refreshAvailability()
        }
        .onDisappear { workspace.showsPinSettings = false }
        .onChange(of: phase) { if $0 == .active && !busy { refreshAvailability() } }
    }

    private var biometricSection: some View {
        Section(header: Text("pinBiometricSettings")) {
            Toggle(tr(availability?.label ?? "pinBiometrics"),
                   isOn: Binding(get: { lock.hasBiometrics }, set: changeBiometrics))
                .disabled(!lock.enabled || busy)
                .accessibilityIdentifier("pin-biometric-toggle")
            if !lock.enabled {
                Text("pinSetupFirst").font(.footnote).foregroundColor(.secondary)
            } else if let issue = availability?.issue {
                Text(issue.errorDescription ?? tr("pinBiometricsUnavailable"))
                    .font(.footnote).foregroundColor(.secondary)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("pinAppSettings") { openURL(url) }
                }
            } else {
                Text("pinBiometricExplanation").font(.footnote).foregroundColor(.secondary)
            }
        }
    }

    private var selectedCount: Int {
        switch selected {
        case .current: return current.count
        case .pin: return pin.count
        case .confirm: return confirm.count
        }
    }

    private func field(_ key: String, value: String, field: Field) -> some View {
        Button { selected = field } label: {
            HStack(spacing: 10) {
                Text(tr(key)).foregroundColor(.primary)
                Spacer(minLength: 0)
                PinDots(count: value.count, selected: selected == field)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .background {
                if selected == field {
                    RoundedRectangle(cornerRadius: 10).fill(theme.accent.opacity(0.10))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr(key))
        .accessibilityValue(String(format: tr("pinDigitCount"), value.count))
        .accessibilityIdentifier(key)
        .accessibilityAddTraits(selected == field ? .isSelected : [])
    }

    private func enter(_ digit: Int) {
        switch selected {
        case .current:
            PinCode.append(digit, to: &current)
            if current.count == PinCode.length { selected = .pin }
        case .pin:
            PinCode.append(digit, to: &pin)
            if pin.count == PinCode.length { selected = .confirm }
        case .confirm:
            PinCode.append(digit, to: &confirm)
        }
    }

    private func erase() {
        switch selected {
        case .current: if !current.isEmpty { current.removeLast() }
        case .pin: if !pin.isEmpty { pin.removeLast() }
        case .confirm: if !confirm.isEmpty { confirm.removeLast() }
        }
    }

    private func refreshAvailability() { availability = lock.biometricAvailability() }

    private func changeBiometrics(_ flag: Bool) {
        guard lock.enabled && !busy else { return }
        problem = nil
        notice = nil
        busy = true
        Task {
            defer { busy = false; refreshAvailability() }
            do { try await lock.toggleBiometrics(flag) }
            catch { problem = (error as? PinFailure)?.errorDescription ?? message(error) }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            selected = lock.enabled ? .current : .pin
            current = ""
            pin = ""
            confirm = ""
            problem = nil
            notice = lock.enabled ? tr("pinSaved") : nil
            refreshAvailability()
        } catch {
            current = ""
            problem = (error as? PinFailure)?.errorDescription ?? message(error)
        }
    }
}

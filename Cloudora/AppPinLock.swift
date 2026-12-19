import LocalAuthentication
import SwiftUI
import UIKit

@MainActor
final class AppPinLock: ObservableObject {
    private struct Record: Codable {
        let pin: String
        var biometricState: Data?
        var failures = 0
        var blockedUntil: Date?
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
    private var record: Record?
    private var failedToLoad = false
    private var covers = [ObjectIdentifier: Cover]()

    init() { restore() }

    func scene(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            if enabled || failedToLoad { cover(maskOnly: !locked) }
        case .background:
            if enabled || failedToLoad {
                locked = true
                cover(maskOnly: false)
            }
        case .active:
            if locked || failedToLoad { cover(maskOnly: false) }
            else { uncover() }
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
        try persist(Record(pin: pin, biometricState: record?.biometricState))
    }

    func disable(pin: String) throws {
        try verify(pin)
        try persist(nil)
        uncover()
    }

    func toggleBiometrics(_ flag: Bool) async throws {
        guard var current = record, !locked else { throw CloudError.permission }
        if flag {
            let context = LAContext()
            context.localizedFallbackTitle = ""
            guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
                  try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: tr("pinBiometricReason")),
                  let state = context.evaluatedPolicyDomainState, !locked
            else { throw PinFailure.biometrics }
            current.biometricState = state
        } else {
            current.biometricState = nil
        }
        try persist(current)
    }

    func unlock(_ pin: String) {
        do {
            try verify(pin)
            completeUnlock()
        } catch { problem = (error as? PinFailure)?.errorDescription ?? message(error) }
    }

    func unlockBiometrically() async {
        guard !authenticating, let enrolled = record?.biometricState else { return }
        authenticating = true
        defer { authenticating = false }
        let context = LAContext()
        context.localizedFallbackTitle = ""
        do {
            guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
                throw PinFailure.biometrics
            }
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: tr("pinBiometricReason")),
                  context.evaluatedPolicyDomainState == enrolled else { throw PinFailure.biometrics }
            if var current = record {
                current.failures = 0
                current.blockedUntil = nil
                self.record = current
                try persist(current)
            }
            completeUnlock()
        } catch { problem = tr("pinBiometricsUnavailable") }
    }

    func retryKeychain() {
        restore()
        if locked { cover(maskOnly: false) }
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
            if let cover = covers[id] {
                if maskOnly { continue }
                if let root = cover.window.rootViewController as? UIHostingController<PinCover>,
                   root.rootView.maskOnly || root.rootView.keychain != failedToLoad { root.rootView = PinCover(lock: self, maskOnly: false, keychain: failedToLoad) }
            } else {
                let key = scene.windows.first(where: \.isKeyWindow)
                let window = UIWindow(windowScene: scene)
                window.windowLevel = .alert + 1
                window.rootViewController = UIHostingController(rootView: PinCover(lock: self, maskOnly: maskOnly, keychain: failedToLoad))
                covers[id] = Cover(window: window, previous: key)
                window.makeKeyAndVisible()
            }
        }
        if !maskOnly {
            for cover in covers.values where cover.window.windowScene?.activationState == .foregroundActive {
                if !cover.window.isKeyWindow { cover.window.makeKey() }
            }
        }
    }

    private func uncover() {
        for cover in covers.values {
            cover.window.isHidden = true
            cover.previous?.makeKey()
            cover.window.rootViewController = nil
        }
        covers.removeAll()
    }
}

enum PinFailure: Error, LocalizedError {
    case invalid, mismatch, incorrect, biometrics, wait(Int)

    var errorDescription: String? {
        switch self {
        case .invalid: return tr("pinSixDigits")
        case .mismatch: return tr("pinMismatch")
        case .incorrect: return tr("pinWrong")
        case .biometrics: return tr("pinBiometricsUnavailable")
        case .wait(let seconds): return String(format: tr("pinWait"), seconds)
        }
    }
}

private struct PinCover: View {
    @ObservedObject var lock: AppPinLock
    let maskOnly: Bool
    let keychain: Bool
    @State private var pin = ""

    var body: some View {
        VStack(spacing: 18) {
            Image("Mark").resizable().frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            if !maskOnly {
                Text("pinUnlockTitle").font(.title2.bold())
                if let problem = lock.problem { Text(problem).font(.footnote).foregroundColor(.secondary) }
                if keychain {
                    Button("retry") { lock.retryKeychain() }
                } else {
                    SecureField("pinCode", text: $pin)
                        .keyboardType(.numberPad).textContentType(nil)
                        .accessibilityIdentifier("app-pin-unlock")
                        .onChange(of: pin) { pin = PinCode.digits($0) }
                        .textFieldStyle(.roundedBorder)
                    Button("pinUnlock") { lock.unlock(pin); pin = "" }
                        .buttonStyle(.borderedProminent).disabled(pin.count != 6)
                    if lock.hasBiometrics {
                        Button("pinBiometrics") { Task { await lock.unlockBiometrically() } }
                            .disabled(lock.authenticating)
                    }
                }
            }
        }.frame(maxWidth: 340).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.canvas.ignoresSafeArea()).tint(.iris)
    }
}

struct PinSettings: View {
    @EnvironmentObject var lock: AppPinLock
    @State private var current = ""
    @State private var pin = ""
    @State private var confirm = ""
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section(header: Text(lock.enabled ? "pinChange" : "pinSetup")) {
                if lock.enabled { field("pinCurrent", text: $current) }
                field("pinNew", text: $pin)
                field("pinConfirm", text: $confirm)
                Button(lock.enabled ? "pinChange" : "pinSetup") {
                    perform {
                        if lock.enabled { try lock.change(from: current, to: pin, confirm: confirm) }
                        else { try lock.enable(pin, confirm: confirm) }
                    }
                }.disabled(busy || pin.count != 6 || confirm.count != 6 || (lock.enabled && current.count != 6))
                if lock.enabled {
                    Button("pinDisable", role: .destructive) { perform { try lock.disable(pin: current) } }
                        .disabled(busy || current.count != 6)
                }
            }
            if lock.enabled {
                Toggle("pinBiometrics", isOn: Binding(get: { lock.hasBiometrics }, set: { flag in
                    guard !busy else { return }
                    problem = nil
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await lock.toggleBiometrics(flag) }
                        catch { problem = tr("pinBiometricsUnavailable") }
                    }
                })).disabled(busy)
            }
            if let problem = problem { Text(problem).font(.footnote).foregroundColor(.red) }
        }
        .navigationTitle("pinSettings")
    }

    private func field(_ key: String, text: Binding<String>) -> some View {
        SecureField(tr(key), text: text)
            .keyboardType(.numberPad)
            .textContentType(nil)
            .accessibilityIdentifier(key)
            .onChange(of: text.wrappedValue) { text.wrappedValue = PinCode.digits($0) }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            current = ""
            pin = ""
            confirm = ""
            problem = nil
        } catch {
            current = ""
            problem = (error as? PinFailure)?.errorDescription ?? message(error)
        }
    }
}

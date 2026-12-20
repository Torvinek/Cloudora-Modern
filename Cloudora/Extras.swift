import SwiftUI
import QuickLook
import PhotosUI
import UniformTypeIdentifiers

struct Preferences: View {
    @ObservedObject var model: Workspace
    @EnvironmentObject var accounts: Accounts
    @AppStorage("appearance") private var theme = "system"
    @AppStorage("accent") private var accent = "iris"
    @AppStorage("wifiOnly") private var wifiOnly = false
    @AppStorage("parallelTransfers") private var parallelTransfers = 1
    @AppStorage("transferProfile") private var transferProfile = TransferProfile.custom.rawValue
    @AppStorage("fileGrid") private var fileGrid = false
    @AppStorage("fileSort") private var fileSort = Ordering.byName.rawValue
    @AppStorage("showThumbnails") private var showThumbnails = true
    @AppStorage("scanQuality") private var scanQuality = ScanQuality.standard.rawValue
    @EnvironmentObject private var pinLock: AppPinLock
    @State private var confirm = false
    var body: some View {
        Form {
            Section(header: Text("settingsPrivacy")) {
                NavigationLink(destination: PinSettings(workspace: model)) {
                    HStack {
                        Text("pinSettings")
                        Spacer()
                        Text(pinLock.enabled ? tr("detailYes") : tr("detailNo")).foregroundColor(.secondary)
                    }
                }.accessibilityIdentifier("settings-pin")
                Text("privacy").font(.footnote).foregroundColor(.secondary)
            }
            Section(header: Text("storage")) {
                Text(model.account.kind.title).font(.subheadline.bold())
                Text(model.account.server.absoluteString).font(.footnote).foregroundColor(.secondary)
                if let quota = model.quota {
                    if let used = quota.used {
                        Text(Profile.Quota.formattedBytes(used)).font(.title2.bold())
                    }
                    if let limit = quota.limit {
                        if let used = quota.used, limit > 0 {
                            ProgressView(value: min(1, Double(used) / Double(limit)))
                        }
                        Text(String(format: tr("quotaLimit"), Profile.Quota.formattedBytes(limit)))
                    } else {
                        Text(quota.isUnlimited ? tr("unlimited") : tr("quotaUnavailable"))
                    }
                } else if model.loading { ProgressView() }
                if model.nextcloud != nil {
                    Button("refresh") { Task { await model.refresh() } }
                }
            }
            Section(header: Text("accounts")) {
                ForEach(accounts.profiles) { account in
                    Button { accounts.switchTo(account) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(account.label).lineLimit(2)
                                Text(account.kind.title).font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            if account.id == model.account.id { Image(systemName: "checkmark") }
                        }
                    }
                }
                Button("addAccount") { accounts.adding = true }
                Button("logout", role: .destructive) { confirm = true }
            }.disabled(model.busy)
            if model.busy { Text("busy") }
            Section(header: Text("settingsAppearance")) {
                ThemePicker(selection: $accent)
                Picker("theme", selection: $theme) {
                    Text("system").tag("system")
                    Text("light").tag("light")
                    Text("dark").tag("dark")
                }
            }
            Section(header: Text("files")) {
                Picker("settingsLayout", selection: $fileGrid) {
                    Text("listView").tag(false)
                    Text("gridView").tag(true)
                }
                Picker("settingsDefaultSort", selection: $fileSort) {
                    ForEach(Ordering.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0.rawValue) }
                }
                if model.nextcloud != nil {
                    Toggle("settingsThumbnails", isOn: $showThumbnails)
                        .onChange(of: showThumbnails) { if !$0 { Thumbnails.shared.clear() } }
                    Button("purge") { Thumbnails.shared.clear() }
                }
            }
            Section(header: Text("scanDocument")) {
                Picker("scanQuality", selection: $scanQuality) {
                    ForEach(ScanQuality.allCases, id: \.self) { Text(tr($0.title)).tag($0.rawValue) }
                }
            }
            Section(header: Text("transfers")) {
                Toggle("wifiOnly", isOn: $wifiOnly)
                Picker("networkProfile", selection: $transferProfile) {
                    ForEach(TransferProfile.allCases, id: \.self) { profile in
                        Text(profile.title).tag(profile.rawValue)
                    }
                }
                .onChange(of: transferProfile) { _ in model.pump() }
                if transferProfile == TransferProfile.custom.rawValue {
                    Picker("queueParallel", selection: $parallelTransfers) {
                        ForEach(1...3, id: \.self) { Text(String($0)).tag($0) }
                    }.onChange(of: parallelTransfers) { _ in model.pump() }
                } else {
                    Text(String(format: tr("networkProfileSlots"),
                                (TransferProfile(rawValue: transferProfile) ?? .custom)
                                    .parallelTransfers(custom: parallelTransfers)))
                        .foregroundColor(.secondary)
                }
            }
            Section(header: Text("diagnosticSection")) {
                Button("diagnose") { Task { await model.diagnose() } }
                    .accessibilityIdentifier("server-diagnostics").disabled(model.checking)
                if model.checking { ProgressView("diagnosticRunning") }
                ForEach(model.diagnostics) { check in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(check.service.title).font(.subheadline.bold())
                        switch check.result {
                        case .success(let version):
                            Label(version.flatMap { $0.isEmpty ? nil : $0 }.map {
                                String(format: tr("diagnosticVersion"), $0)
                            } ?? tr("diagnosticOK"), systemImage: "checkmark.circle.fill")
                                .foregroundColor(.secondary)
                        case .warning(let explanation):
                            Label(explanation, systemImage: "exclamationmark.triangle")
                                .foregroundColor(.secondary)
                        case .failure(let explanation):
                            Label(explanation, systemImage: "xmark.circle")
                                .foregroundColor(.red)
                        }
                    }
                    .font(.footnote)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("diagnostic-" + check.service.rawValue)
                }
            }

        }
        .confirmationDialog("logoutConfirm", isPresented: $confirm, titleVisibility: .visible) {
            Button("logout", role: .destructive) { accounts.logout() }
        }
    }
}

struct Transfers: View {
    @Environment(\.cloudoraTheme) private var theme
    @ObservedObject var model: Workspace

    var body: some View {
        List {
            if model.transfers.isEmpty { Text("noTransfers").foregroundColor(.secondary) }
            ForEach(model.transfers) { job in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: job.kind.symbol).foregroundColor(theme.accent).font(.title2)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr(job.kind.title)).font(.subheadline.weight(.semibold))
                        Text(job.path).lineLimit(2).truncationMode(.middle).font(.caption)
                        status(job)
                    }
                    Spacer(minLength: 0)
                    controls(job)
                }.padding(.vertical, 4)
            }
            if !model.history.isEmpty {
                Section(header: Text("history")) {
                    ForEach(Array(model.history.enumerated()), id: \.offset) { _, value in Text(value).font(.caption) }
                }
            }
        }.toolbar { Button("clear") { model.clearFinished() }.disabled(model.presentation != nil || model.media != nil) }
    }

    private func status(_ job: Transfer) -> some View {
        Group {
            switch job.status {
            case .queued: Text("queued")
            case .held, .paused: Text("queuePaused")
            case .cancelling: Text("queueCancelling")
            case .running: progress(job)
            case .done: Text("done")
            case .cancelled: Text("cancelled")
            case .failed(let reason): Text(reason).foregroundColor(.red)
            }
        }.font(.caption).foregroundColor(.secondary)
    }

    @ViewBuilder private func progress(_ job: Transfer) -> some View {
        if let phase = job.phase { Text(tr(phase)) }
        if let fraction = job.fraction {
            ProgressView(value: fraction)
            Text(fraction.formatted(.percent.precision(.fractionLength(0))))
        } else { ProgressView() }
        if job.rate > 0 && job.rate.isFinite {
            Text(ByteCountFormatter.string(fromByteCount: Int64(min(job.rate, 1_000_000_000_000)), countStyle: .file) + "/s")
            if let seconds = job.remaining, seconds.isFinite, seconds < 1_000_000_000 {
                Text(String(format: tr("queueETA"), Int(ceil(seconds))))
            }
        }
    }

    @ViewBuilder private func controls(_ job: Transfer) -> some View {
        if job.status != .cancelling && (job.pending || job.canRetry || job.result != nil || job.digest != nil) {
            Menu {
                if job.status == .held || job.status == .paused {
                    Button("queueResume") { model.resume(job.id) }
                }
                if job.status == .queued || (job.status == .running && job.canPauseRunning) {
                    Button("queuePause") { model.pause(job.id) }
                }
                if job.pending { Button("cancel", role: .destructive) { model.cancel(job.id) } }
                if job.canRetry { Button("retry") { model.retry(job.id) } }
                if let url = job.result {
                    if case .playback(let selection) = job.kind { Button("playerPlay") { model.play(selection, from: url) } }
                    Button("export") { model.presentation = Presentation(content: .export(url)) }
                }
                if let digest = job.digest {
                    Button("queueCopyChecksum") { UIPasteboard.general.string = digest }
                }
            } label: { Label("actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct PreviewFile: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: NSURL
        let close: () -> Void
        init(_ file: URL, close: @escaping () -> Void) { url = file as NSURL; self.close = close }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url }
        @objc func finish() { close() }
    }
    func makeCoordinator() -> Source { Source(url) { dismiss() } }
    func makeUIViewController(context: Context) -> UINavigationController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        preview.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
            target: context.coordinator, action: #selector(Source.finish))
        return UINavigationController(rootViewController: preview)
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

struct Gallery: UIViewControllerRepresentable {
    @ObservedObject var model: Workspace
    let folder: String

    @MainActor final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let model: Workspace
        let folder: String
        init(_ model: Workspace, folder: String) { self.model = model; self.folder = folder }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            let store = model.store
            for result in results {
                let provider = result.itemProvider
                guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
                    model.error = tr("unsupported")
                    continue
                }
                let suggestion = provider.suggestedName
                model.preparing += 1
                provider.loadFileRepresentation(forTypeIdentifier: type) { [self] url, _ in
                    do {
                        guard let url = url else { throw CloudError.unsupported }
                        var name = suggestion ?? UUID().uuidString
                        if (name as NSString).pathExtension.isEmpty && !url.pathExtension.isEmpty { name += "." + url.pathExtension }
                        let staged = try store.stage(name)
                        try FileManager.default.copyItem(at: url, to: staged)
                        Task { @MainActor in
                            model.enqueue(.upload(staged), folder + "/" + staged.lastPathComponent)
                            model.preparing -= 1
                        }
                    } catch {
                        Task { @MainActor in model.error = message(error); model.preparing -= 1 }
                    }
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model, folder: folder) }
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.selectionLimit = 12
        config.filter = .images
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
}

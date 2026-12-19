import AVFoundation
import AVKit
import SwiftUI

struct PlaybackSelection: Identifiable {
    enum Origin {
        case remote
        case local(URL)

        var url: URL? { if case .local(let url) = self { return url }; return nil }
    }

    let id = UUID()
    let file: Entry
    let origin: Origin
}

@MainActor
final class PlaybackModel: ObservableObject {
    let player = AVPlayer()
    let selection: PlaybackSelection
    @Published private(set) var buffering = true
    @Published private(set) var airPlaying = false
    @Published private(set) var speed: Float = 1
    @Published private(set) var elapsed = 0
    @Published private(set) var problem: String?
    private let workspace: Workspace
    private var loader: MediaRangeLoader?
    private var itemObserver: NSKeyValueObservation?
    private var statusObserver: NSKeyValueObservation?
    private var routeObserver: NSKeyValueObservation?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var started = false
    private var completed = false
    private var lastSaved = Date.distantPast
    private var audioActive = false

    init(workspace: Workspace, selection: PlaybackSelection) {
        self.workspace = workspace
        self.selection = selection
    }

    func start() {
        guard player.currentItem == nil else { return }
        problem = nil
        buffering = true
        started = false
        completed = false
        elapsed = 0
        do {
            let item: AVPlayerItem
            switch selection.origin {
            case .local(let url):
                guard FileManager.default.fileExists(atPath: url.path) else { throw CloudError.http(404) }
                item = AVPlayerItem(url: url)
            case .remote:
                let request = try workspace.api.mediaRequest(for: selection.file.path)
                let media = try MediaRangeLoader(request: request, name: selection.file.name) { [weak self] error in
                    Task { @MainActor in
                        guard let self = self, self.player.currentItem != nil else { return }
                        self.showProblem(error)
                    }
                }
                loader = media
                item = AVPlayerItem(asset: media.asset)
                item.preferredForwardBufferDuration = 8
            }

            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
            audioActive = true
            player.allowsExternalPlayback = true
            player.replaceCurrentItem(with: item)
            observe(item)
        } catch { showProblem(error) }
    }

    func stop() {
        if started { savePosition(force: true) }
        player.pause()
        if let timeObserver = timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver = endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failureObserver = failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        endObserver = nil
        failureObserver = nil
        itemObserver = nil
        statusObserver = nil
        routeObserver = nil
        player.replaceCurrentItem(with: nil)
        loader?.close()
        loader = nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }

    func selectSpeed(_ selection: Float) {
        speed = selection
        if #available(iOS 16.0, *) { player.defaultRate = selection }
        if player.rate > 0 { player.rate = selection }
    }

    func updateRoute() {
        airPlaying = player.isExternalPlaybackActive ||
            AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: { $0.portType == .airPlay })
    }

    private func observe(_ item: AVPlayerItem) {
        itemObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self = self, self.player.currentItem === item else { return }
                if item.status == .readyToPlay { self.begin(item) }
                else if item.status == .failed { self.showProblem(item.error ?? MediaProblem.unavailable) }
            }
        }
        statusObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self = self, self.problem == nil, player.currentItem === item else { return }
                self.buffering = !self.started || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if player.timeControlStatus == .playing, player.rate > 0, player.rate != self.speed {
                    if #unavailable(iOS 16.0) { player.rate = self.speed }
                }
            }
        }
        routeObserver = player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateRoute() }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                               object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.completed = true
                self?.savePosition(force: true)
            }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                                                   object: item, queue: .main) { [weak self] notice in
            let error = notice.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in self?.showProblem(error ?? MediaProblem.unavailable) }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1),
                                                       queue: .main) { [weak self] time in
            Task { @MainActor in
                let seconds = time.seconds
                if seconds.isFinite, seconds >= 0, seconds < 1_000_000 {
                    self?.elapsed = Int(seconds)
                }
                self?.savePosition(force: false)
            }
        }
    }

    private func begin(_ item: AVPlayerItem) {
        guard !started, problem == nil else { return }
        started = true
        buffering = false
        let position = workspace.resumePosition(for: selection.file)
        let duration = item.duration.seconds
        if position >= 3, !duration.isFinite || position < duration - 3 {
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) { [weak self] _ in
                Task { @MainActor in
                    if self?.player.currentItem === item { self?.player.play() }
                }
            }
        } else { player.play() }
    }

    private func showProblem(_ error: Error) {
        if problem == nil { problem = message(error) }
        buffering = false
    }

    private func savePosition(force: Bool) {
        guard started, force || problem == nil, force || Date().timeIntervalSince(lastSaved) >= 15 else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds >= 0 else { return }
        if player.rate > 0, let duration = player.currentItem?.duration.seconds,
           duration.isFinite, seconds < duration - 4 { completed = false }
        workspace.rememberPlayback(selection.file, at: seconds, completed: completed)
        lastSaved = Date()
    }
}

struct PlayerView: View {
    @Environment(\.cloudoraTheme) private var theme
    @ObservedObject var workspace: Workspace
    @StateObject private var model: PlaybackModel
    @Environment(\.dismiss) private var dismiss
    @State private var share = false

    init(workspace: Workspace, selection: PlaybackSelection) {
        self.workspace = workspace
        _model = StateObject(wrappedValue: PlaybackModel(workspace: workspace, selection: selection))
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if let problem = model.problem {
                    ScrollView {
                        VStack(spacing: 16) {
                            Image(systemName: "play.slash").font(.largeTitle).accessibilityHidden(true)
                            Text(problem).multilineTextAlignment(.center)
                            Button("retry") { model.stop(); model.start() }
                            if model.selection.origin.url == nil {
                                Button("playerDownloadPlay") { fallback(play: true) }
                                Button("playerOpenElsewhere") { fallback(play: false) }
                            } else { Button("playerOpenElsewhere") { share = true } }
                        }.frame(maxWidth: 430).padding(24).frame(maxWidth: .infinity)
                    }
                } else {
                    NativePlayback(player: model.player).accessibilityIdentifier("native-player")
                }
                HStack(spacing: 14) {
                    Text(model.selection.file.name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    if model.buffering && model.problem == nil {
                        ProgressView().accessibilityLabel("playerBuffering")
                    }
                    if model.problem == nil {
                        Text(String(format: "%d:%02d", model.elapsed / 60, model.elapsed % 60))
                            .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                            .accessibilityLabel("playerElapsed")
                            .accessibilityValue(String(format: "%d:%02d", model.elapsed / 60, model.elapsed % 60))
                            .accessibilityIdentifier("player-time")
                    }
                    if model.airPlaying { Text("playerAirPlayActive").font(.caption) }
                    RoutePicker().frame(width: 44, height: 44)
                }.padding(.horizontal, 12).background(Color.panel)
            }
            .background(theme.canvas)
            .navigationTitle("Cloudora Player")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("zipClose") { model.stop(); dismiss() } }
                ToolbarItem(placement: .primaryAction) { playerMenu }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            model.updateRoute()
        }
        .sheet(isPresented: $share) {
            if let url = model.selection.origin.url { ShareSheet(url: url) }
        }
    }

    private var playerMenu: some View {
        Menu {
            Picker("playerSpeed", selection: Binding(get: { model.speed }, set: { model.selectSpeed($0) })) {
                ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                    Text(value.formatted(.number.precision(.fractionLength(0...2))) + "×").tag(value)
                }
            }
            if model.selection.origin.url == nil {
                Button("playerDownloadPlay") { fallback(play: true) }
                Button("playerOpenElsewhere") { fallback(play: false) }
            } else { Button("playerOpenElsewhere") { share = true } }
        } label: { Label("actions", systemImage: "ellipsis.circle") }
    }

    private func fallback(play: Bool) {
        let file = model.selection.file
        model.stop()
        workspace.media = nil
        workspace.enqueue(play ? .playback(file) : .download(file), file.path)
        workspace.navigate(.transfers)
    }
}

private struct NativePlayback: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = false
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .label
        view.activeTintColor = .systemBlue
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct ContinuePlayback: View {
    @ObservedObject var workspace: Workspace
    let choose: (Entry) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List(workspace.playbackHistory.filter(\.resumable)) { item in
                Button {
                    choose(item.entry)
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.entry.name)
                        Text(item.updated.formatted()).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("playerContinue")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("zipClose") { dismiss() } } }
        }.navigationViewStyle(.stack)
    }
}

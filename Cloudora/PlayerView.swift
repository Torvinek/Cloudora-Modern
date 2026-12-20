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
    let queue: PlaybackQueue
    let origin: Origin
    let offlineOnly: Bool
    let resumes: Bool

    var file: Entry { queue.current }
}

@MainActor
final class PlaybackModel: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var selection: PlaybackSelection
    @Published private(set) var buffering = true
    @Published private(set) var airPlaying = false
    @Published private(set) var speed: Float = 1
    @Published private(set) var elapsed = 0
    @Published private(set) var problem: String?
    private let workspace: Workspace
    private var loader: MediaRangeLoader?
    private var loadAttempt: UUID?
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
        guard loadAttempt == nil else { return }
        let attempt = UUID()
        loadAttempt = attempt
        problem = nil
        buffering = true
        started = false
        completed = false
        lastSaved = .distantPast
        elapsed = 0
        do {
            let item: AVPlayerItem
            switch selection.origin {
            case .local(let url):
                guard FileManager.default.fileExists(atPath: url.path) else { throw CloudError.http(404) }
                item = AVPlayerItem(url: url)
            case .remote:
                let request = try workspace.provider.mediaRequest(for: selection.file.path)
                let media = try MediaRangeLoader(request: request, name: selection.file.name) { [weak self] error in
                    Task { @MainActor in
                        guard let self = self, self.loadAttempt == attempt else { return }
                        self.showProblem(error)
                    }
                }
                loader = media
                item = AVPlayerItem(asset: media.asset)
                item.preferredForwardBufferDuration = 8
            }

            if !audioActive {
                let mode: AVAudioSession.Mode = selection.file.mediaKind == .audio ? .default : .moviePlayback
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: mode)
                try AVAudioSession.sharedInstance().setActive(true)
                audioActive = true
            }
            player.allowsExternalPlayback = true
            player.replaceCurrentItem(with: item)
            observe(item)
        } catch { showProblem(error) }
    }

    func stop() {
        releaseItem()
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }

    func chooseTrack(_ index: Int) {
        var queue = selection.queue
        guard queue.select(index) else { return }
        releaseItem()
        let origin = workspace.playbackOrigin(for: queue.current, offlineOnly: selection.offlineOnly)
        selection = PlaybackSelection(queue: queue, origin: origin, offlineOnly: selection.offlineOnly, resumes: false)
        start()
    }

    private func releaseItem() {
        if started { savePosition(force: true) }
        loadAttempt = nil
        started = false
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
                guard let self = self, self.player.currentItem === item else { return }
                self.completed = true
                if self.selection.queue.hasNext { self.chooseTrack(self.selection.queue.index + 1) }
                else { self.savePosition(force: true) }
            }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
                                                                   object: item, queue: .main) { [weak self] notice in
            let error = notice.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self = self, self.player.currentItem === item else { return }
                self.showProblem(error ?? MediaProblem.unavailable)
            }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1),
                                                       queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self = self, self.player.currentItem === item else { return }
                let seconds = time.seconds
                if seconds.isFinite, seconds >= 0, seconds < 1_000_000 {
                    self.elapsed = Int(seconds)
                }
                self.savePosition(force: false)
            }
        }
    }

    private func begin(_ item: AVPlayerItem) {
        guard !started, problem == nil else { return }
        started = true
        buffering = false
        let position = selection.resumes ? workspace.resumePosition(for: selection.file) : 0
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
    @State private var showsQueue = false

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
                        .accessibilityIdentifier("player-track-title")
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
                if model.selection.queue.tracks.count > 1 { queueControls }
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
        .sheet(isPresented: $showsQueue) { queueSheet }
    }

    private var queueControls: some View {
        let queue = model.selection.queue
        return HStack(spacing: 12) {
            Button { model.chooseTrack(queue.index - 1) } label: {
                Label("playerPreviousTrack", systemImage: "backward.end.fill").labelStyle(.iconOnly)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(!queue.hasPrevious)
            .accessibilityIdentifier("player-previous-track")
            Button { showsQueue = true } label: {
                Label(String(format: tr("playerQueuePosition"), queue.index + 1, queue.tracks.count),
                      systemImage: "list.bullet")
                    .font(.subheadline.monospacedDigit())
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("playerQueue")
            .accessibilityValue(String(format: tr("playerQueuePosition"), queue.index + 1, queue.tracks.count))
            .accessibilityIdentifier("player-queue")
            Button { model.chooseTrack(queue.index + 1) } label: {
                Label("playerNextTrack", systemImage: "forward.end.fill").labelStyle(.iconOnly)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(!queue.hasNext)
            .accessibilityIdentifier("player-next-track")
        }
        .frame(maxWidth: .infinity)
        .background(Color.panel)
    }

    private var queueSheet: some View {
        NavigationView {
            List {
                ForEach(model.selection.queue.tracks.indices, id: \.self) { index in
                    let playing = model.selection.queue.index == index
                    Button {
                        model.chooseTrack(index)
                        showsQueue = false
                    } label: {
                        Label(model.selection.queue.tracks[index].name,
                              systemImage: playing ? "waveform" : "music.note")
                    }
                    .accessibilityAddTraits(playing ? .isSelected : [])
                    .accessibilityIdentifier("player-queue-track-\(index)")
                }
            }
            .navigationTitle("playerQueue")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("zipClose") { showsQueue = false } } }
        }
        .navigationViewStyle(.stack)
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
        let selection = model.selection
        model.stop()
        workspace.media = nil
        workspace.enqueue(play ? .playback(selection) : .download(selection.file), selection.file.path)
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

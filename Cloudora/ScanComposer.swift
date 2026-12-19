import SwiftUI
import PhotosUI
import VisionKit
import AVFoundation
import UniformTypeIdentifiers
import ImageIO

struct ScanComposer: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var pages = [ScanPage]()
    @State private var quality: ScanQuality
    @State private var destination: String
    @State private var filename = tr("scanDefaultName")
    @State private var camera = false
    @State private var photos = false
    @State private var choosing = false
    @State private var crop: ScanPage?
    @State private var share: Presentation?
    @State private var exportTemp: URL?
    @State private var working: Task<Void, Never>?
    @State private var fraction: Double?
    @State private var error: String?

    init(workspace: Workspace, folder: String) {
        self.workspace = workspace
        _destination = State(initialValue: folder)
        _quality = State(initialValue: ScanQuality(rawValue: UserDefaults.standard.string(forKey: "scanQuality") ?? "") ?? .standard)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    if VNDocumentCameraViewController.isSupported {
                        Button { openCamera() } label: { Label("scanCamera", systemImage: "doc.viewfinder") }
                    }
                    Button { photos = true } label: { Label("scanImport", systemImage: "photo.on.rectangle") }
                    Text(String(format: tr("scanCount"), pages.count, ScanRenderer.maxPages)).font(.footnote)
                }.disabled(working != nil || pages.count >= ScanRenderer.maxPages)
                if let error = error { Text(error).font(.footnote).foregroundColor(.red) }
                if working != nil {
                    Section {
                        if let fraction = fraction { ProgressView(value: fraction) }
                        else { ProgressView() }
                        Button("cancel") { working?.cancel() }
                    }
                }
                if !pages.isEmpty {
                    Section(header: Text("scanPages")) { pageRows }.disabled(working != nil)
                    Section(header: Text("scanOutput")) {
                        TextField("name", text: $filename)
                        Picker("scanQuality", selection: $quality) {
                            ForEach(ScanQuality.allCases, id: \.self) { Text(tr($0.title)).tag($0) }
                        }
                        Button { choosing = true } label: {
                            VStack(alignment: .leading) {
                                Text("zipDestination")
                                Text(destination.isEmpty ? "/" : destination).font(.caption).foregroundColor(.secondary)
                            }
                        }
                        Button("scanShare") { makePDF(upload: false) }
                        Button("scanUpload") { makePDF(upload: true) }
                    }.disabled(working != nil)
                }
            }
            .navigationTitle("scanDocument")
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("zipClose") { close() }.disabled(working != nil)
            }}
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(true)
        .fullScreenCover(isPresented: $camera) {
            DocumentCamera { result in
                camera = false
                switch result {
                case .success(let scan): if let scan = scan { receiveScan(scan) }
                case .failure(let cause): error = message(cause)
                }
            }.ignoresSafeArea()
        }
        .sheet(isPresented: $photos) {
            ScanPhotos(limit: ScanRenderer.maxPages - pages.count) { providers in
                photos = false
                if !providers.isEmpty { receivePhotos(providers) }
            }
        }
        .sheet(isPresented: $choosing) { FolderDestination(workspace: workspace, destination: $destination) }
        .sheet(item: $share, onDismiss: clearExport) { item in
            if case .export(let url) = item.content { ShareSheet(url: url) }
        }
        .sheet(item: $crop) { page in
            CropScanPage(page: page) { crop in
                if let index = pages.firstIndex(where: { $0.id == page.id }) { pages[index].crop = crop }
            }
        }
    }

    private var pageRows: some View {
        ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
            HStack(spacing: 12) {
                ScanThumbnail(page: page).frame(width: 50, height: 62)
                Text(String(format: tr("scanPage"), index + 1))
                Spacer()
                Menu {
                    Button("scanCrop") { crop = page }
                    Button("scanRotate") { pages[index].turns = (page.turns + 1) % 4 }
                    Button("scanMoveUp") { pages.swapAt(index, index - 1) }.disabled(index == 0)
                    Button("scanMoveDown") { pages.swapAt(index, index + 1) }.disabled(index + 1 == pages.count)
                    Button("delete", role: .destructive) {
                        remove(page.file)
                        pages.removeAll { $0.id == page.id }
                    }
                } label: { Label("actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
            }
        }
    }

    private func openCamera() {
        error = nil
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized, .notDetermined: camera = true
        default: error = tr("scanCameraDenied")
        }
    }

    private func receiveScan(_ scan: VNDocumentCameraScan) {
        let available = ScanRenderer.maxPages - pages.count
        let count = min(scan.pageCount, available)
        let store = workspace.store
        run {
            for index in 0..<count {
                try Task.checkCancellation()
                let image = scan.imageOfPage(at: index)
                let processed = try await Task.detached(priority: .utility) {
                    try ScanRenderer.cameraPage(image, store: store)
                }.value
                pages.append(processed)
                try Task.checkCancellation()
                fraction = Double(index + 1) / Double(count)
            }
            if scan.pageCount > count { error = tr("scanPageLimit") }
        }
    }

    private func receivePhotos(_ providers: [NSItemProvider]) {
        let store = workspace.store
        run {
            var skipped = false
            for (index, provider) in providers.enumerated() {
                try Task.checkCancellation()
                do { pages.append(try await importPhoto(provider, store: store)) }
                catch { if Task.isCancelled { throw CancellationError() }; skipped = true }
                fraction = Double(index + 1) / Double(providers.count)
            }
            if skipped { error = tr("scanMissingPhoto") }
        }
    }

    private func importPhoto(_ provider: NSItemProvider, store: LocalStore) async throws -> ScanPage {
        guard let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) else {
            throw CloudError.unsupported
        }
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                do {
                    if let error = error { throw error }
                    guard let url = url else { throw CloudError.unsupported }
                    continuation.resume(returning: try ScanRenderer.importPage(url, store: store))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func makePDF(upload: Bool) {
        let name = filename.lowercased().hasSuffix(".pdf") ? filename : filename + ".pdf"
        let snapshot = pages
        let quality = quality
        run {
            try Paths.validate(filename)
            let url = try workspace.store.stage(name)
            do {
                let worker = Task.detached(priority: .utility) {
                    try ScanRenderer.pdf(pages: snapshot, quality: quality, to: url) { count in
                        Task { @MainActor in
                            fraction = Double(count) / Double(snapshot.count)
                        }
                    }
                    try Task.checkCancellation()
                    guard CGPDFDocument(url as CFURL)?.numberOfPages == snapshot.count else {
                        throw CloudError.response
                    }
                }
                try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                if upload {
                    workspace.enqueue(.upload(url), destination + "/" + name)
                    close()
                    workspace.navigate(.transfers)
                } else {
                    exportTemp = url
                    share = Presentation(content: .export(url))
                }
            } catch {
                remove(url)
                throw error
            }
        }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        guard working == nil else { return }
        workspace.preparing += 1
        fraction = nil
        error = nil
        working = Task {
            defer { workspace.preparing -= 1; working = nil }
            do { try await operation() }
            catch { self.error = Task.isCancelled ? tr("cancelled") : message(error) }
        }
    }

    private func close() {
        for page in pages { remove(page.file) }
        pages.removeAll()
        clearExport()
        dismiss()
    }

    private func clearExport() {
        if let file = exportTemp { remove(file) }
        exportTemp = nil
    }

    private func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

private struct ScanThumbnail: View {
    let page: ScanPage
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image = image {
                let sideways = !page.turns.isMultiple(of: 2)
                GeometryReader { proxy in
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: sideways ? proxy.size.height : proxy.size.width,
                               height: sideways ? proxy.size.width : proxy.size.height)
                        .rotationEffect(.degrees(Double(page.turns) * 90))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            } else { Image(systemName: "doc").foregroundColor(.secondary) }
        }.task(id: page.id) {
            let url = page.file
            image = await Task.detached(priority: .utility) {
                ScanRenderer.thumbnail(url, maxPixels: 230).map { UIImage(cgImage: $0) }
            }.value
        }
        .accessibilityHidden(true)
    }
}

private struct CropScanPage: View {
    let page: ScanPage
    let finish: (ScanCrop) -> Void
    @State private var edit: ScanCrop
    @State private var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    init(page: ScanPage, finish: @escaping (ScanCrop) -> Void) {
        self.page = page
        self.finish = finish
        _edit = State(initialValue: page.crop)
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    if let image = image {
                        GeometryReader { proxy in
                            let scale = min(proxy.size.width / image.size.width, proxy.size.height / image.size.height)
                            let w = image.size.width * scale
                            let h = image.size.height * scale
                            let frame = edit.normalized
                            ZStack(alignment: .topLeading) {
                                Image(uiImage: image).resizable().frame(width: w, height: h)
                                Rectangle().strokeBorder(Color.sky, lineWidth: 3)
                                    .frame(width: frame.width * w, height: frame.height * h)
                                    .offset(x: frame.minX * w, y: frame.minY * h)
                            }.frame(width: proxy.size.width, height: proxy.size.height)
                        }.frame(height: 230).accessibilityHidden(true)
                    }
                    edge("scanCropTop", amount: $edit.top)
                    edge("scanCropBottom", amount: $edit.bottom)
                    edge("scanCropLeft", amount: $edit.left)
                    edge("scanCropRight", amount: $edit.right)
                    Button("scanResetCrop") { edit = ScanCrop() }
                }.padding()
            }
            .navigationTitle("scanCrop")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("save") { finish(edit); dismiss() } }
            }
            .task {
                let url = page.file
                image = await Task.detached(priority: .utility) {
                    ScanRenderer.thumbnail(url, maxPixels: 650).map { UIImage(cgImage: $0) }
                }.value
            }
        }.navigationViewStyle(.stack)
    }

    private func edge(_ key: String, amount: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            Text(tr(key)).font(.caption)
            Slider(value: amount, in: 0...0.45, step: 0.01).accessibilityLabel(tr(key))
        }
    }
}

private struct DocumentCamera: UIViewControllerRepresentable {
    let finish: (Result<VNDocumentCameraScan?, Error>) -> Void

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let finish: (Result<VNDocumentCameraScan?, Error>) -> Void
        init(_ finish: @escaping (Result<VNDocumentCameraScan?, Error>) -> Void) { self.finish = finish }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) { finish(.success(scan)) }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { finish(.success(nil)) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { finish(.failure(error)) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
}

private struct ScanPhotos: UIViewControllerRepresentable {
    let limit: Int
    let finish: ([NSItemProvider]) -> Void

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let finish: ([NSItemProvider]) -> Void
        init(_ finish: @escaping ([NSItemProvider]) -> Void) { self.finish = finish }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) { finish(results.map(\.itemProvider)) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selection = .ordered
        config.selectionLimit = max(1, limit)
        config.preferredAssetRepresentationMode = .current
        let controller = PHPickerViewController(configuration: config)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
}

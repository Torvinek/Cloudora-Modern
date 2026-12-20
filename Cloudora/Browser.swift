import SwiftUI
import UniformTypeIdentifiers

struct Browser: View {
    @Environment(\.cloudoraTheme) private var theme
    @ObservedObject var model: Workspace
    @AppStorage("fileGrid") private var grid = false
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var trash = false
    @State private var versionedFile: Entry?
    @State private var measurementFile: Entry?
    @State private var document: TextEditorRequest?
    @State private var archive: ArchiveRequest?
    @State private var details: Entry?
    @State private var edit: Edit?
    @State private var deletion: Entry?
    @State private var sharing: Entry?
    @State private var picking = false
    @State private var gallery = false
    @State private var scanner = false
    @State private var continuing = false
    @State private var resumeFile: Entry?
    @State private var target = ""
    var body: some View {
        content
        .onChange(of: model.section) { _ in resetSelection() }
        .onChange(of: model.path) { _ in resetSelection() }
        .onChange(of: model.offline) { _ in resetSelection() }
        .searchable(text: $model.query, prompt: Text("search"))
        .toolbar { tools }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            do { model.importFiles(try result.get(), into: target) }
            catch { model.error = message(error) }
        }
        .sheet(isPresented: $continuing, onDismiss: {
            if let file = resumeFile { model.play(file) }
            resumeFile = nil
        }) {
            ContinuePlayback(workspace: model) { resumeFile = $0 }
        }
        .sheet(isPresented: $scanner) { ScanComposer(workspace: model, folder: target) }
        .sheet(isPresented: $gallery) { Gallery(model: model, folder: target) }
        .sheet(item: $measurementFile) { file in
            DownloadMeasurementView(provider: model.provider, file: file)
        }
        .sheet(isPresented: $trash) {
            if let nextcloud = model.nextcloud { TrashPanel(model: model, api: nextcloud) }
        }
        .sheet(item: $versionedFile) { file in
            if let nextcloud = model.nextcloud, let fileID = file.details?.fileID {
                VersionPanel(model: model, api: nextcloud, file: file, fileID: fileID)
            }
        }
        .sheet(item: $document) { TextEditorSheet(workspace: model, request: $0) }
        .sheet(item: $archive) { ArchiveSheet(workspace: model, request: $0) }
        .sheet(item: $details) { FileDetails(model: model, file: $0) }
        .sheet(item: $edit) { item in EditSheet(model: model, edit: item) }
        .confirmationDialog("deleteConfirm", isPresented: shown($deletion), titleVisibility: .visible, presenting: deletion) { file in
            Button(role: .destructive) { model.change(.delete(file.path, folder: file.folder)) } label: { Text(file.name) }
        }
        .confirmationDialog("shareConfirm", isPresented: shown($sharing), titleVisibility: .visible, presenting: sharing) { file in
            Button("createLink") { model.share(file) }
        }
    }

    private var content: some View {
        let items = model.visible
        return ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 14) {
                if model.section == .files && !model.offline {
                    HStack {
                        Button { model.navigate(.files, local: true) } label: {
                            Label("offline", systemImage: "arrow.down.circle.fill")
                            Spacer()
                            Text("\(model.saved.count)").foregroundColor(.secondary)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }.font(.subheadline.weight(.medium)).padding().background(Color.panel, in: RoundedRectangle(cornerRadius: 16))
                }
                if selecting {
                    HStack {
                        Button("cancel") { resetSelection() }
                        Spacer()
                        Menu {
                            let files = model.entries.filter { selected.contains($0.path) }
                            if files.contains(where: { !$0.folder }) {
                                Button("keep") {
                                    for file in files where !file.folder { model.enqueue(.keep(file), file.path) }
                                    resetSelection()
                                }
                            }
                            Button("zipCreate") {
                                archive = .pack(files, folder: model.path)
                                resetSelection()
                            }
                        } label: { Text(tr("actions") + " (\(selected.count))") }.disabled(selected.isEmpty)
                    }
                }
                if model.loading || model.preparing > 0 || model.changing { ProgressView() }
                if items.isEmpty && !model.loading {
                    VStack(spacing: 16) {
                        Image(systemName: model.query.isEmpty ? "tray" : "magnifyingglass").font(.largeTitle).foregroundColor(theme.accent)
                        Text(model.query.isEmpty ? tr("empty") : tr("noResults")).foregroundColor(.secondary)
                        Button("refresh") { Task { await model.refresh() } }
                    }.padding(.top, 70)
                }
                if model.section == .photos || grid {
                    photos(items)
                } else {
                    rows(items)
                }
            }.frame(maxWidth: 960).padding(.horizontal).padding(.bottom, 30).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func photos(_ items: [Entry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 4)], spacing: 4) {
            ForEach(items) { file in
                Button { activate(file) } label: {
                    Color.panel.aspectRatio(1, contentMode: .fit)
                        .overlay(Artwork(file: file, api: model.nextcloud, local: model.offline))
                        .overlay(alignment: .bottom) { Text(file.name).font(.caption).lineLimit(1).padding(3).background(.regularMaterial) }
                        .overlay(alignment: .topTrailing) { if selected.contains(file.path) { Image(systemName: "checkmark.circle.fill").background(Color.panel, in: Circle()) } }
                        .clipped().cornerRadius(7).accessibilityLabel(file.name)
                }.contextMenu { actions(file) }
            }
        }
        if model.section == .photos && model.entries.count >= model.limit {
            Button("more") { model.limit += 100; Task { await model.refresh() } }
        }
    }

    private func rows(_ items: [Entry]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { file in
                HStack(spacing: 10) {
                    Button { activate(file) } label: {
                        HStack(spacing: 12) {
                            if selecting { Image(systemName: selected.contains(file.path) ? "checkmark.circle.fill" : "circle") }
                            Artwork(file: file, api: model.nextcloud, local: model.offline)
                                .frame(width: 44, height: 44).clipped().cornerRadius(10)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(file.name).lineLimit(1).truncationMode(.middle)
                                HStack(spacing: 5) {
                                    if file.favorite { Image(systemName: "star.fill").foregroundColor(.orange) }
                                    if model.savedPaths.contains(file.path) {
                                        Image(systemName: "arrow.down.circle.fill").foregroundColor(theme.accent)
                                    }
                                    if !file.folder { Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) }
                                    if let date = file.modified { Text(date, style: .date) }
                                }.font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).contextMenu { actions(file) }
                    Menu { actions(file) } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }.accessibilityLabel("actions").accessibilityIdentifier("file-actions:" + file.path).disabled(model.changing)
                }.padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 9)
                Divider().padding(.leading, 68)
            }
        }.background(Color.panel, in: RoundedRectangle(cornerRadius: 16))
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            if model.offline || !model.path.isEmpty {
                Button {
                    let parent = model.path.split(separator: "/").dropLast().map { "/" + String($0) }.joined()
                    model.navigate(.files, to: parent)
                } label: { Label("back", systemImage: "chevron.left") }
            }
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                Button(grid ? tr("listView") : tr("gridView")) { grid.toggle() }
                if !model.offline { Button("selectFiles") { selecting = true } }
                Picker("sort", selection: $model.order) {
                    ForEach(Ordering.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
                }
                if model.section == .files && !model.offline && model.playbackHistory.contains(where: \.resumable) {
                    Button("playerContinue") { continuing = true }
                }
                if model.section == .files && !model.offline && model.recovery?.trash == true {
                    Button("recoverTrash") { trash = true }
                }
                Button("refresh") { Task { await model.refresh(); await model.detectRecovery() } }
            } label: { Label("sort", systemImage: "arrow.up.arrow.down.circle") }
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            if model.section == .files && !model.offline {
                Menu {
                    Button { edit = Edit(action: .newFolder) } label: { Label("newFolder", systemImage: "folder.badge.plus") }
                    Button { target = model.path; picking = true } label: { Label("upload", systemImage: "doc.badge.plus") }
                    Button { target = model.path; gallery = true } label: { Label("gallery", systemImage: "photo") }
                    Button { target = model.path; scanner = true } label: { Label("scanDocument", systemImage: "doc.viewfinder") }
                } label: { Label("add", systemImage: "plus.circle.fill") }.disabled(model.changing)
            }
        }
    }

    private func resetSelection() {
        selected.removeAll()
        selecting = false
    }

    private func activate(_ file: Entry) {
        guard selecting else { model.open(file); return }
        if !selected.insert(file.path).inserted { selected.remove(file.path) }
    }

    private func shown(_ item: Binding<Entry?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    @ViewBuilder private func actions(_ file: Entry) -> some View {
        Button("fileDetails") { details = file }
        if file.mediaKind != nil {
            Button("playerPlay") { model.play(file) }
            Button("queuePreview") { model.quickLook(file) }
        }
        if file.looksLikeMedia {
            Button("playerOpenElsewhere") {
                if model.offline { model.presentation = Presentation(content: .export(model.store.file(file))) }
                else { model.enqueue(.download(file), file.path) }
            }
        }
        if !file.folder, model.offline || model.provider.capabilities.contains(.httpResources),
           let language = TextLanguage(name: file.name) {
            Button("textOpen") { document = TextEditorRequest(entry: file, language: language, offline: model.offline) }
        }
        if !file.folder && file.name.lowercased().hasSuffix(".zip") {
            Button("zipContents") { archive = .preview(file, offline: model.offline) }
        }
        if !model.offline {
            Button("zipCreate") { archive = .pack([file], folder: file.parent) }
        }
        if model.offline {
            Button("export") { model.presentation = Presentation(content: .export(model.store.file(file))) }
            Button("forget", role: .destructive) { model.removeSaved(file) }
        } else {
            if model.provider.capabilities.contains(.favorites) {
                Button(file.favorite ? tr("unstar") : tr("star")) { model.toggleFavorite(file) }
            }
            if !file.folder {
                if model.recovery?.versions == true, file.details?.fileID != nil {
                    Button("recoverVersions") { versionedFile = file }
                }
                Button("download") { model.enqueue(.download(file), file.path) }
                if file.size >= DownloadMeasurement.minimumSize, model.provider.capabilities.contains(.httpResources) {
                    Button("networkMeasure") { measurementFile = file }
                }
                Button("keep") { model.enqueue(.keep(file), file.path) }
            }
            if model.provider.capabilities.contains(.publicLinks) { Button("share") { sharing = file } }
            Button("rename") { edit = Edit(action: .rename, file: file) }
            Button("copy") { edit = Edit(action: .copy, file: file) }
            Button("move") { edit = Edit(action: .move, file: file) }
            Button("delete", role: .destructive) { deletion = file }
        }
    }
}

struct Artwork: View {
    @Environment(\.cloudoraTheme) private var theme
    @AppStorage("showThumbnails") private var showThumbnails = true
    let file: Entry
    let api: Nextcloud?
    let local: Bool
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                theme.accent.opacity(0.08)
                Image(systemName: file.symbol).font(.title2)
                    .foregroundStyle(LinearGradient(colors: [theme.secondary, theme.accent], startPoint: .top, endPoint: .bottom))
            }
        }
        .task(id: file.etag + file.path + String(showThumbnails)) {
            image = nil
            if let api = api, showThumbnails && !local && file.photo {
                image = try? await Thumbnails.shared.image(file, api: api)
            }
        }
    }
}

struct Edit: Identifiable {
    enum Action: String { case newFolder, rename, copy, move }
    let id = UUID()
    let action: Action
    var file: Entry?
}

struct EditSheet: View {
    @ObservedObject var model: Workspace
    let edit: Edit
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var folder = ""
    @State private var folders = [Entry]()
    @State private var problem: String?
    @State private var ready = false
    private var choosing: Bool { edit.action == .copy || edit.action == .move }
    var body: some View {
        NavigationView {
            Form {
                TextField("name", text: $name).disableAutocorrection(true).textInputAutocapitalization(.never)
                if choosing {
                    Section(header: Text(folder.isEmpty ? "/" : folder)) {
                        if !folder.isEmpty {
                            Button("back") { folder = folder.split(separator: "/").dropLast().map { "/" + $0 }.joined() }
                        }
                        ForEach(folders) { dir in
                            Button { folder = dir.path } label: { Label(dir.name, systemImage: "folder") }
                        }
                    }
                }
                if let problem = problem { Text(problem).foregroundColor(.red) }
            }
            .navigationTitle(tr(edit.action.rawValue))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("save") {
                        do {
                            try Paths.validate(name)
                            if let file = edit.file {
                                let dest = (choosing ? folder : file.parent) + "/" + name
                                guard dest != file.path else { throw CloudError.name }
                                model.change(edit.action == .copy
                                    ? .copy(file.path, to: dest, folder: file.folder)
                                    : .move(file.path, to: dest, folder: file.folder))
                            } else { model.change(.createFolder(model.path + "/" + name)) }
                            dismiss()
                        } catch { problem = message(error) }
                    }.disabled(name.isEmpty || (choosing && !ready))
                }
            }
            .onAppear { name = edit.file?.name ?? "" }
            .task(id: folder) {
                guard choosing else { return }
                ready = false; problem = nil; folders = []
                do {
                    let all = try await model.provider.children(at: folder)
                    try Task.checkCancellation()
                    folders = all.filter { $0.folder && $0.path != edit.file?.path }
                    ready = true
                } catch { if !Task.isCancelled { problem = message(error) } }
            }
        }.navigationViewStyle(.stack)
    }
}

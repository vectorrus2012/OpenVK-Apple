// Выбор и подготовка вложений для комментариев и записей.
import SwiftUI
#if !os(watchOS)
import UniformTypeIdentifiers
#endif

struct WallDocumentView: View {
    let document: OVKDocument

    var body: some View {
        if let url = document.url {
            Link(destination: url) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }

    private var label: some View {
        HStack {
            Image(systemName: "doc.text").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading) {
                Text(document.title).lineLimit(2)
                if !document.subtitle.isEmpty {
                    Text(document.subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            if document.url != nil { Image(systemName: "arrow.up.right").font(.caption) }
        }
        .padding(6)
    }
}

#if os(iOS)
/// В новых iOS системное меню привязывается к маленькой кнопке и скрывает
/// «Отмена». У комментария оставляем четыре крупные строки у нижнего края.
struct CommentAttachmentMenu: ViewModifier {
    @Binding var presented: Bool
    @Binding var draft: WallDraft
    @State private var choice: ComposerMediaKind?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var panelHeight: CGFloat = 294

    func body(content: Content) -> some View {
        content
            .disabled(presented)
            .accessibilityHidden(presented)
            .overlay {
                ZStack(alignment: .bottom) {
                    if presented {
                        Color.black.opacity(0.4).ignoresSafeArea()
                            .onTapGesture { presented = false }
                            .accessibilityHidden(true)
                        GeometryReader { geo in
                            if geo.size.height < max(290, panelHeight) {
                                ScrollView { panel.frame(maxWidth: .infinity).padding(10) }
                            } else {
                                panel
                                    .padding(.horizontal, 10).padding(.bottom, 8)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            }
                        }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                    }
                }
                .allowsHitTesting(presented)
                .animation(.easeOut(duration: 0.18), value: presented)
            }
            .sheet(item: $choice) { kind in
                AttachmentSource(kind: kind, initial: draft) { draft = $0 }
            }
    }

    private var panel: some View {
        VStack(spacing: 9) {
            VStack(spacing: 0) {
                ForEach(ComposerMediaKind.allCases) { kind in
                    if kind != .photo { Divider() }
                    Button {
                        presented = false
                        choice = kind
                    } label: { row(kind.rawValue) }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            Button { presented = false } label: { row("Отмена").font(.title3.bold()) }
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .font(.title3)
        .foregroundStyle(Color.blue)
        .buttonStyle(.plain)
        .frame(maxWidth: 480)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { presented = false }
    }

    private func row(_ title: String) -> some View {
        Text(title).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
    }
}
#endif

struct AttachmentPickerButton: View {
    @Binding var draft: WallDraft
    var compact = false
    @State private var showOptions = false
    @State private var kind: ComposerMediaKind?

    var body: some View {
        Group {
            #if os(macOS)
            Menu { options } label: { label }
                .fixedSize()
            #else
            Button { showOptions = true } label: { label }
                .buttonStyle(.plain)
                .confirmationDialog("Прикрепить", isPresented: $showOptions, titleVisibility: .hidden) {
                    options
                    Button("Отмена", role: .cancel) {}
                }
            #endif
        }
        .accessibilityLabel("Прикрепить")
        .disabled(draft.remaining == 0)
        .sheet(item: $kind) { choice in
            AttachmentSource(kind: choice, initial: draft) { draft = $0 }
        }
    }

    @ViewBuilder private var label: some View {
        if compact {
            Image(systemName: "plus").font(.title3).foregroundStyle(Color.accentColor)
                .frame(minWidth: 32, minHeight: 36).contentShape(Rectangle())
        } else {
            Label("Прикрепить", systemImage: "paperclip").foregroundStyle(Color.accentColor)
        }
    }

    @ViewBuilder private var options: some View {
        ForEach(ComposerMediaKind.allCases) { choice in
            Button(choice.rawValue) { kind = choice }
        }
    }
}

private struct AttachmentThumbnail: View {
    let item: ComposerAttachment
    #if !os(watchOS)
    @State private var local: CGImage?
    #endif

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.13)
            if let url = item.previewURL {
                #if os(watchOS)
                WatchCachedImage(url: url) { $0.resizable().scaledToFill() } placeholder: { icon }
                #else
                if url.isFileURL {
                    if let local {
                        Image(decorative: local, scale: 1).resizable().scaledToFill()
                    } else {
                        icon.task(id: url) {
                            local = try? await PhotoRenderer.shared.preview(PhotoEdit(source: url), maxPixel: 160)
                        }
                    }
                } else {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { icon }
                }
                #endif
            } else { icon }
        }
        .frame(width: 38, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    private var icon: some View { Image(systemName: item.kind.icon).foregroundStyle(Color.accentColor) }
}

struct AttachmentTray: View {
    @Binding var draft: WallDraft

    var body: some View {
        if !draft.items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(draft.items) { item in
                        HStack(spacing: 6) {
                            AttachmentThumbnail(item: item)
                            Text(item.title).font(.caption).lineLimit(2).frame(maxWidth: 92, alignment: .leading)
                            Button { draft.remove(item) } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    .frame(width: 30, height: 38)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Убрать \(item.title)")
                        }
                        .padding(4).background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }.frame(height: 50)
        }
    }
}

private struct AttachmentSource: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    let kind: ComposerMediaKind
    let onDone: (WallDraft) -> Void
    @State private var selected: WallDraft
    @State private var items: [ComposerAttachment] = []
    @State private var loading = false
    @State private var more = false
    @State private var failure: String?
    @State private var progress: String?
    @State private var uploadError: String?
    #if !os(watchOS)
    @State private var photos = false
    @State private var videos = false
    @State private var files = false
    @State private var remoteEdit: ProfilePhoto?
    private struct ProfilePhoto: Identifiable {
        let item: ComposerAttachment
        let file: URL
        var id: String { item.id }
    }
    #endif

    init(kind: ComposerMediaKind, initial: WallDraft, onDone: @escaping (WallDraft) -> Void) {
        self.kind = kind
        _selected = State(initialValue: initial)
        self.onDone = onDone
    }

    var body: some View {
        #if os(watchOS)
        NavigationStack { library }
        #else
        #if os(iOS)
        NavigationView { content }.navigationViewStyle(.stack)
        #else
        content.frame(minWidth: 560, idealWidth: 660, minHeight: 480, idealHeight: 600)
        #endif
        #endif
    }

    #if !os(watchOS)
    private var content: some View {
        library
            .interactiveDismissDisabled(progress != nil)
            .importPhotos(isPresented: $photos, limit: selected.remaining) { urls in
                Task { await upload(urls) }
            }
            .sheet(isPresented: $videos) {
                MediaPicker(kind: .videos, selectionLimit: max(1, selected.remaining)) { urls in
                    Task { await upload(urls) }
                } onCancel: {}
            }
            .fileImporter(isPresented: $files, allowedContentTypes: kind == .audio ? [.audio] : [.data],
                          allowsMultipleSelection: true) { result in
                do {
                    let urls = try result.get()
                    Task { await upload(urls) }
                } catch where (error as NSError).code == NSUserCancelledError {
                } catch { uploadError = WallError.describe(error) }
            }
            .sheet(item: $remoteEdit) { photo in
                PhotoFilterEditor(batch: PhotoBatch(urls: [photo.file])) { urls in
                    if urls.first == photo.file { selected.add(photo.item) }
                    else { Task { await upload(urls, replacing: photo.item) } }
                }
            }
    }
    #endif

    private var library: some View {
        VStack(spacing: 4) {
            #if os(macOS)
            Text(kind.rawValue).font(.headline).padding(.top)
            #endif
            if !selected.items.isEmpty {
                AttachmentTray(draft: $selected).padding(.horizontal, 8).disabled(progress != nil)
            }
            List {
                #if !os(watchOS)
                Section {
                    Button {
                        switch kind {
                        case .photo: photos = true
                        case .video: videos = true
                        case .audio, .doc: files = true
                        }
                    } label: {
                        Label("Загрузить с устройства", systemImage: "square.and.arrow.up")
                    }
                    .disabled(selected.remaining == 0 || progress != nil)
                    if let progress { HStack { ProgressView(); Text(progress) } }
                    if let uploadError {
                        Text(showErrors ? uploadError : "Не удалось загрузить файл.")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                } footer: {
                    Text("Выбрано \(selected.items.count) из \(WallDraft.limit). Файлы загружаются на сервер до отправки. Отмена не удалит их с сервера.").font(.caption)
                }
                #endif
                Section("Из профиля") {
                    ForEach(items) { item in row(item) }
                    if loading { ProgressView() }
                    else if let failure {
                        if showErrors { Text(failure).font(.caption).foregroundStyle(.secondary) }
                        Button("Повторить") { Task { await load() } }
                    } else if items.isEmpty {
                        Text("Нет доступных файлов").foregroundStyle(.secondary)
                    } else if more {
                        Button("Показать ещё") { Task { await load() } }
                    }
                }
            }
            #if os(macOS)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Готово", action: commit).keyboardShortcut(.defaultAction)
            }.disabled(progress != nil).padding()
            #endif
        }
        .navigationTitle(kind.rawValue)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        #if !os(macOS)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Отмена") { dismiss() }.disabled(progress != nil)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово", action: commit).disabled(progress != nil)
            }
        }
        #endif
        .task { if items.isEmpty { await load() } }
    }

    private func commit() {
        onDone(selected)
        dismiss()
    }

    private func row(_ item: ComposerAttachment) -> some View {
        let checked = selected.items.contains { $0.id == item.id }
        return HStack {
            Button {
                if checked { selected.remove(item) } else { selected.add(item) }
            } label: {
                HStack {
                    AttachmentThumbnail(item: item)
                    VStack(alignment: .leading) {
                        Text(item.title).lineLimit(2)
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                }.contentShape(Rectangle())
            }
            .accessibilityAddTraits(checked ? .isSelected : [])
            #if !os(watchOS)
            if kind == .photo, let url = item.previewURL, let scheme = url.scheme, ["http", "https"].contains(scheme.lowercased()) {
                Button { Task { await editPhoto(item, url: url) } } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 36, height: 40)
                }.accessibilityLabel("Фильтры для \(item.title)")
            }
            #endif
        }
        .buttonStyle(.plain)
        .disabled(progress != nil || (!checked && selected.remaining == 0))
    }

    #if !os(watchOS)
    private func editPhoto(_ photo: ComposerAttachment, url: URL) async {
        guard progress == nil else { return }
        progress = "Открываем фотографию…"
        uploadError = nil
        defer { progress = nil }
        do {
            let (temporary, response) = try await OpenVKNetwork.mediaSession.download(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
            else { throw PhotoRenderError.unreadable }
            let copy = OpenVKCacheMaintenance.mediaPickerTemporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: temporary, to: copy)
            remoteEdit = ProfilePhoto(item: photo, file: copy)
        } catch { uploadError = WallError.describe(error) }
    }

    private func upload(_ urls: [URL], replacing original: ComposerAttachment? = nil) async {
        guard progress == nil else { return }
        let replace = original.flatMap { source in selected.items.first { $0.id == source.id } }
        let limit = selected.remaining + (replace == nil ? 0 : 1)
        guard urls.count <= limit else {
            uploadError = "Можно добавить ещё \(limit) файлов. Выберите меньше файлов."
            return
        }
        uploadError = nil
        defer { progress = nil }
        let uploader = MediaUpload(client: session.client, userID: session.currentUser?.id)
        for (index, url) in urls.enumerated() {
            progress = "Загрузка \(index + 1) из \(urls.count)…"
            do {
                let item = try await uploader.upload(url, as: kind)
                if let replace { selected.replace(replace, with: item) } else { selected.add(item) }
            } catch {
                uploadError = url.lastPathComponent + " — " + WallError.describe(error)
                break
            }
        }
    }
    #endif

    private func load() async {
        guard !loading else { return }
        loading = true
        failure = nil
        defer { loading = false }
        do {
            let next = try await page()
            var seen = Set(items.map(\.id))
            let fresh = next.items.filter { seen.insert($0.id).inserted }
            items.append(contentsOf: fresh)
            more = !fresh.isEmpty && next.more
        } catch {
            if !Task.isCancelled { failure = WallError.describe(error) }
        }
    }

    private func page() async throws -> (items: [ComposerAttachment], more: Bool) {
        #if os(watchOS)
        let count = 25
        #else
        let count = 100
        #endif
        let owner = session.currentUser?.id
        var query = ["offset": String(items.count), "count": String(count)]
        if let owner { query["owner_id"] = String(owner) }

        func fetch<Value: Decodable>(_ type: Value.Type, _ method: String,
                                     convert: (Value, String?) -> ComposerAttachment?) async throws -> ([ComposerAttachment], Bool) {
            let result: OpenVKResponse<OVKList<LibraryEntry<Value>>> = try await session.client.method(method, query: query)
            let batch = result.response?.items ?? []
            let more = result.response?.count.map { items.count + batch.count < $0 } ?? (batch.count == count)
            return (batch.compactMap { convert($0.value, $0.key) }, more)
        }
        switch kind {
        case .doc:
            return try await fetch(OVKDocument.self, "Docs.get") { doc, _ in doc.attachment }
        case .audio:
            return try await fetch(OVKAudio.self, "Audio.get") { audio, _ in
                guard let id = audio.id, let user = audio.ownerId ?? owner else { return nil }
                #if os(watchOS)
                let artwork: URL? = nil
                #else
                let artwork = audio.artworkURL
                #endif
                return ComposerAttachment(token: kind.token(owner: user, id: id), kind: kind,
                    title: audio.displayTitle, subtitle: "", previewURL: artwork)
            }
        case .video:
            func videos(_ method: String) async throws -> ([ComposerAttachment], Bool) {
                try await fetch(OVKVideo.self, method) { video, key in
                    guard let id = video.id, let user = video.ownerId ?? owner else { return nil }
                    return ComposerAttachment(token: kind.token(owner: user, id: id, key: key), kind: kind,
                        title: video.title ?? "Видео #\(id)", subtitle: "", previewURL: video.previewURL)
                }
            }
            do { return try await videos("Video.get") }
            catch { try Task.checkCancellation(); return try await videos("Videos.get") }
        case .photo:
            query["photo_sizes"] = "1"
            func images(_ method: String) async throws -> ([ComposerAttachment], Bool) {
                try await fetch(OVKPhoto.self, method) { photo, key in
                    guard let id = photo.id, let user = photo.ownerId ?? owner else { return nil }
                    return ComposerAttachment(token: kind.token(owner: user, id: id, key: key), kind: kind,
                        title: photo.text?.isEmpty == false ? (photo.text ?? "") : "Фото #\(id)",
                        subtitle: "", previewURL: photo.bestURL)
                }
            }
            // Старые инстансы поддерживают только Photos.get по альбому.
            if let result = try? await images("Photos.getAll"), !result.0.isEmpty { return result }
            for album in ["profile", "wall", "-7", "-6"] {
                try Task.checkCancellation()
                query["album_id"] = album
                if let result = try? await images("Photos.get"), !result.0.isEmpty { return result }
            }
            query["album_id"] = nil
            try Task.checkCancellation()
            return try await images("Photos.get")
        }
    }
}

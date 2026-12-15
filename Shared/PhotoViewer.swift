import SwiftUI

struct PhotoSelection: Identifiable {
    let index: Int
    var id: Int { index }
}

extension View {
    /// Презентация принадлежит всему альбому, чтобы удаление миниатюры
    /// не закрыло просмотр соседних снимков.
    func photoGallery(_ photos: [OVKPhoto], selection: Binding<PhotoSelection?>) -> some View {
        #if os(iOS)
        fullScreenCover(item: selection) { page in PhotoViewer(photos: photos, start: page.index) }
        #else
        sheet(item: selection) { page in PhotoViewer(photos: photos, start: page.index) }
        #endif
    }
}

#if !os(watchOS)
/// Все фотографии проходят через ту же медиасессию, что и редактор.
/// На диск попадает временная загрузка, в память декодируем только нужный размер.
struct WallRemoteImage<Content: View>: View {
    let url: URL?
    let maxPixel: Int
    var retry = false
    @ViewBuilder let content: (Image) -> Content
    @State private var bitmap: CGImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let bitmap { content(Image(decorative: bitmap, scale: 1)) }
            else if failed || url == nil {
                if retry, url != nil {
                    Button { attempt += 1 } label: { Label("Загрузить ещё раз", systemImage: "arrow.clockwise") }
                        .buttonStyle(.plain)
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 44)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .task(id: "\(attempt)|\(url?.absoluteString ?? "")") {
            bitmap = nil
            failed = false
            guard let url else { return }
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 30
                let (local, response) = try await OpenVKNetwork.mediaSession.download(for: request)
                defer { try? FileManager.default.removeItem(at: local) }
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    throw PhotoRenderError.unreadable
                }
                let image = try await PhotoRenderer.shared.preview(PhotoEdit(source: local), maxPixel: maxPixel)
                try Task.checkCancellation()
                bitmap = image
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
#endif

struct WallPhotoButton: View {
    let photo: OVKPhoto
    @State private var selection: PhotoSelection?

    var body: some View {
        Button { selection = PhotoSelection(index: 0) } label: {
            if let url = photo.bestURL {
                #if os(watchOS)
                WatchCachedImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                #else
                WallRemoteImage(url: url, maxPixel: 1200) { image in
                    image.resizable().scaledToFit()
                }
                #endif
            }
        }
        .buttonStyle(.plain)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityLabel("Открыть фотографию")
        .photoGallery([photo], selection: $selection)
    }
}

struct PhotoViewer: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [OVKPhoto]
    @State private var index: Int
    private let avatarURL: URL?
    #if !os(watchOS)
    @State private var filterBatch: PhotoBatch?
    @State private var copy: URL?
    @State private var confirmCopy = false
    @State private var preparing = false
    @State private var notice: String?
    @AppStorage("ovk.showErrors") private var showErrors = true
    #endif

    init(photos: [OVKPhoto], start: Int = 0, avatarURL: URL? = nil) {
        _photos = State(initialValue: photos)
        _index = State(initialValue: photos.indices.contains(start) ? start : 0)
        self.avatarURL = avatarURL
    }

    private var current: OVKPhoto? { photos.indices.contains(index) ? photos[index] : nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 32, height: 34)
                }.accessibilityLabel("Закрыть")
                Spacer(minLength: 0)
                if photos.count > 1 {
                    Text("\(index + 1) / \(photos.count)").font(.caption.monospacedDigit())
                    Spacer(minLength: 0)
                }
                if let photo = current, let target = photo.wallTarget,
                   target.isMine(userID: session.currentUser?.id, fromID: nil) {
                    #if !os(watchOS)
                    if let url = photo.bestURL {
                        Button { Task { await openFilters(url) } } label: {
                            Image(systemName: "slider.horizontal.3").frame(width: 38, height: 38)
                        }.accessibilityLabel("Фильтры для копии")
                    }
                    #endif
                    WallActionsButton(target: target, author: nil, text: photo.text ?? "", photoKey: photo.accessKey)
                        .id(target)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .buttonStyle(.plain)
            #if os(iOS)
            if photos.count > 1 {
                TabView(selection: $index) {
                    ForEach(photos.indices, id: \.self) { position in
                        ZoomPhoto(url: photos[position].bestURL).tag(position)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            } else {
                ZoomPhoto(url: current?.bestURL ?? avatarURL)
            }
            #else
            ZoomPhoto(url: current?.bestURL ?? avatarURL).id(current?.bestURL)
            #endif
            if let caption = current?.text, !caption.isEmpty {
                ScrollView {
                    Text(caption).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 66).padding(.horizontal, 12)
            }
            if let photo = current, let target = photo.wallTarget {
                PhotoActions(photo: photo, target: target).id(target)
            }
            #if !os(iOS)
            if photos.count > 1 {
                HStack {
                    Button { index -= 1 } label: { Image(systemName: "chevron.left").frame(width: 40, height: 32) }
                        .disabled(index == 0).accessibilityLabel("Предыдущее фото")
                    Spacer()
                    Button { index += 1 } label: { Image(systemName: "chevron.right").frame(width: 40, height: 32) }
                        .disabled(index + 1 >= photos.count).accessibilityLabel("Следующее фото")
                }
                .buttonStyle(.plain).padding(.horizontal)
            }
            #endif
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 820, minHeight: 400, idealHeight: 680)
        #endif
        .onReceive(session.wallEvents) { event in
            guard event.target.kind == .photo, !photos.isEmpty else { return }
            let old = index
            let deletedBefore = photos.firstIndex { $0.wallTarget == event.target }.map { $0 < old } ?? false
            let previousCount = photos.count
            event.apply(to: &photos)
            if photos.isEmpty { dismiss() }
            else if photos.count != previousCount {
                index = max(0, min(old - (deletedBefore ? 1 : 0), photos.count - 1))
            }
        }
        #if !os(watchOS)
        .disabled(preparing)
        .interactiveDismissDisabled(preparing)
        .overlay {
            if preparing { ProgressView().padding().background(.ultraThinMaterial, in: Circle()) }
        }
        .sheet(item: $filterBatch, onDismiss: { confirmCopy = copy != nil }) { batch in
            PhotoFilterEditor(batch: batch) { urls in
                guard let result = urls.first, result != batch.urls.first else { return }
                copy = result
            }
        }
        .alert("Сохранить копию в OpenVK?", isPresented: $confirmCopy, presenting: copy) { file in
            Button("Сохранить копию") {
                copy = nil
                Task { await uploadCopy(file) }
            }
            Button("Отмена", role: .cancel) { copy = nil }
        } message: { _ in
            Text("Будет загружена новая фотография. Оригинал и его вложения сохранятся.")
        }
        .alert("Фотография", isPresented: Binding(
            get: { notice != nil }, set: { if !$0 { notice = nil } }
        )) { Button("OK") { notice = nil } } message: { Text(notice ?? "") }
        #endif
    }

    #if !os(watchOS)
    private func openFilters(_ url: URL) async {
        guard !preparing else { return }
        copy = nil
        preparing = true
        defer { preparing = false }
        do {
            let (temporary, reply) = try await OpenVKNetwork.mediaSession.download(from: url)
            guard let http = reply as? HTTPURLResponse, (200..<300).contains(http.statusCode)
            else { throw PhotoRenderError.unreadable }
            let file = OpenVKCacheMaintenance.mediaPickerTemporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: temporary, to: file)
            filterBatch = PhotoBatch(urls: [file])
        } catch { if showErrors { notice = WallError.describe(error) } }
    }

    private func uploadCopy(_ file: URL) async {
        guard !preparing else { return }
        preparing = true
        defer { preparing = false }
        do {
            let upload = MediaUpload(client: session.client, userID: session.currentUser?.id)
            _ = try await upload.upload(file, as: .photo)
            notice = "Копия загружена в OpenVK."
        } catch { if showErrors { notice = WallError.describe(error) } }
    }
    #endif
}

private struct ZoomPhoto: View {
    let url: URL?
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero
    #if !os(watchOS)
    @GestureState private var pinch: CGFloat = 1
    private var magnification: CGFloat { min(max(1, zoom * pinch), 6) }
    #else
    private var magnification: CGFloat { zoom }
    #endif

    var body: some View {
        GeometryReader { area in
            ZStack {
                Color.black
                if let url {
                    #if os(watchOS)
                    WatchCachedImage(url: url) { image in
                        surface(image, size: area.size)
                    } placeholder: { ProgressView() }
                    #else
                    WallRemoteImage(url: url, maxPixel: 4096, retry: true) { image in
                        surface(image, size: area.size)
                    }
                    #endif
                }
            }
            .frame(width: area.size.width, height: area.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { setZoom(zoom > 1 ? 1 : 2.5) }
            #if !os(watchOS)
            .simultaneousGesture(MagnificationGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { value in setZoom(zoom * value) })
            #endif
        }
    }

    private func surface(_ image: Image, size: CGSize) -> some View {
        let shifted = clamped(offset, plus: drag, size: size)
        return image.resizable().scaledToFit()
            .frame(width: size.width, height: size.height)
            .scaleEffect(magnification)
            .offset(shifted)
            .gesture(DragGesture()
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in offset = clamped(offset, plus: value.translation, size: size) },
                including: zoom > 1 ? .all : .none)
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(max(1, value), 6)
        if zoom == 1 { offset = .zero }
    }

    private func clamped(_ origin: CGSize, plus translation: CGSize, size: CGSize) -> CGSize {
        let x = size.width * (magnification - 1) / 2
        let y = size.height * (magnification - 1) / 2
        return CGSize(width: min(x, max(-x, origin.width + translation.width)),
                      height: min(y, max(-y, origin.height + translation.height)))
    }
}

private struct PhotoActions: View {
    @EnvironmentObject private var session: WallSession
    let photo: OVKPhoto
    let target: WallTarget
    @State private var comments = false
    @State private var refreshing = true

    var body: some View {
        HStack(spacing: 4) {
            Button { comments = true } label: {
                Label(photo.comments?.count.map(String.init) ?? "", systemImage: "bubble.left")
                    .frame(minWidth: 32, minHeight: 36)
            }
            .accessibilityLabel("Комментарии к фотографии")
            .buttonStyle(.plain)
            .sheet(isPresented: $comments) {
                PhotoDiscussion(target: target).foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            RepostButton(target: target, key: photo.accessKey)
            Spacer(minLength: 0)
            WallLikeButton(target: target, likes: photo.likes).disabled(refreshing)
        }
        #if os(watchOS)
        .font(.caption2)
        #else
        .padding(.horizontal, 22)
        .padding(.vertical, 6)
        #endif
        .task { await refresh() }
        .onReceive(session.wallEvents) { event in
            if event.target == target, case .comments = event.change { commentsChanged = true }
        }
    }

    @State private var commentsChanged = false

    // В некоторых версиях Photos.getById поле user_likes всегда равно нулю.
    private func refresh() async {
        struct LikeStatus: Decodable { let liked: Int }
        defer { refreshing = false }
        let suffix = photo.accessKey.flatMap { $0.isEmpty ? nil : "_" + $0 } ?? ""
        let ref = "\(target.owner)_\(target.id)" + suffix
        let query = ["photos": ref, "extended": "1", "photo_sizes": "1"]
        let result: OpenVKResponse<OVKList<OVKPhoto>>? = try? await session.client.method("Photos.getById", query: query)
        let item = result?.response?.items?.first { $0.wallTarget == target }
        guard !Task.isCancelled else { return }
        if !commentsChanged, let count = item?.comments?.count {
            session.wallEvents.send(WallEvent(target: target, change: .comments(count)))
        }
        var state = target.likeForm
        if let uid = session.currentUser?.id { state["user_id"] = String(uid) }
        let status: OpenVKResponse<LikeStatus>? = try? await session.client.method("Likes.isLiked", query: state)
        guard !Task.isCancelled else { return }
        let count = item?.likes?.count ?? photo.likes?.count
        let liked = status?.response?.liked ?? item?.likes?.userLikes ?? photo.likes?.userLikes
        session.wallEvents.send(WallEvent(target: target, change: .likes(OVKCounters(count: count, userLikes: liked))))
    }
}

private struct PhotoDiscussion: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    let target: WallTarget
    @State private var draft = ""
    @State private var items: [OVKWallPost] = []
    @State private var authors = WallAuthors()
    @State private var more = false
    @State private var offset = 0
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        SocialSheet {
            VStack(spacing: 0) {
                List {
                    #if os(watchOS)
                    editor
                    #endif
                    ForEach(items) { comment in
                        VStack(alignment: .leading, spacing: 5) {
                            WallAuthorButton(author: authors.author(comment), date: comment.date)
                            if let text = comment.text { Text(text) }
                            ForEach(comment.attachments ?? [], id: \.presentationID) { WallMediaView(attachment: $0) }
                        }
                    }
                    if busy { ProgressView() }
                    else if let failure {
                        if showErrors { Text(failure).font(.caption) }
                        Button("Обновить комментарии") { Task { await load(reset: true) } }
                    } else if items.isEmpty {
                        Text("Комментариев пока нет").foregroundStyle(.secondary)
                    } else if more {
                        Button("Загрузить ещё") { Task { await load(reset: false) } }
                    }
                }
                .wallNavigation()
                #if !os(watchOS)
                Divider()
                editor.padding()
                #endif
            }
            .navigationTitle("Комментарии к фото")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() } } }
            .task { await load(reset: true) }
        }
    }

    private var editor: some View {
        HStack {
            TextField("Комментарий", text: $draft)
                #if !os(watchOS)
                .textFieldStyle(.roundedBorder)
                #endif
            Button { Task { await send() } } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title2)
            }.buttonStyle(.plain).accessibilityLabel("Отправить")
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.disabled(busy)
    }

    private func load(reset: Bool) async {
        guard !busy else { return }
        busy = true
        failure = nil
        defer { busy = false }
        var query = target.ids
        let start = reset ? 0 : offset
        query["offset"] = String(start)
        query["count"] = "30"
        query["fields"] = "photo_100"
        query["extended"] = "1"
        query["sort"] = "desc"
        do {
            let response: OpenVKResponse<OVKExtendedList<OVKWallPost>> =
                try await session.client.method("Photos.getComments", query: query)
            guard let page = response.response, let batch = page.items else { throw WallActionError.unconfirmed }
            if reset { items = []; authors = WallAuthors() }
            authors.add(page)
            var seen = Set(items.map(\.id))
            let added = batch.filter { seen.insert($0.id).inserted }
            items += added
            offset = start + batch.count
            more = !added.isEmpty && (page.count.map { $0 > offset } ?? (batch.count == 30))
            if let total = page.count { session.wallEvents.send(WallEvent(target: target, change: .comments(total))) }
        } catch { if !Task.isCancelled { failure = WallError.describe(error) } }
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !text.isEmpty else { return }
        busy = true
        var form = target.ids
        form["message"] = text
        do {
            let result: OpenVKResponse<CreatedComment> = try await session.client.postMethod("Photos.createComment", form: form)
            guard result.response?.accepted == true else { throw WallActionError.unconfirmed }
            draft = ""
            busy = false
            await load(reset: true)
        } catch {
            busy = false
            failure = WallError.describe(error)
        }
    }
}

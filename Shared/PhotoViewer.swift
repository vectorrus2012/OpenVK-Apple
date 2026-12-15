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
    let open: () -> Void

    var body: some View {
        Button(action: open) {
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
    }
}

// Маршрут содержит неизменяемый адрес снимка. Поздние ответы о лайках и
// комментариях не должны менять идентификатор уже открытого окна.
private enum PhotoDialog: Identifiable, Hashable {
    case comments(WallTarget)
    case share(WallTarget, key: String?)
    var id: Self { self }
}

struct PhotoViewer: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [OVKPhoto]
    @State private var index: Int
    @State private var dialog: PhotoDialog?
    @State private var pendingCommentCount: WallEvent?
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
                        #if os(iOS)
                        .accessibilityLabel("Фотография")
                        .accessibilityValue("\(index + 1) из \(photos.count)")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment where index + 1 < photos.count: index += 1
                            case .decrement where index > 0: index -= 1
                            default: break
                            }
                        }
                        #endif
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
            ZoomPhoto(photos: photos, index: $index, avatarURL: avatarURL, onSwipeExit: closeBySwipe)
            #else
            ZoomPhoto(url: current?.bestURL ?? avatarURL).id(current?.bestURL)
            #endif
            if let caption = current?.text, !caption.isEmpty {
                ScrollView {
                    WallText(caption).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 66).padding(.horizontal, 12)
            }
            if let photo = current, let target = photo.wallTarget {
                PhotoActions(photo: photo, target: target) { dialog = $0 }
                    .id(target)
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
        .sheet(item: $dialog, onDismiss: publishCommentCount) { choice in
            switch choice {
            case .comments(let target):
                PhotoDiscussion(target: target) { count in
                    pendingCommentCount = WallEvent(target: target, change: .comments(count))
                }
            case .share(let target, let key):
                RepostSheet(target: target, key: key)
            }
        }
        .onReceive(session.wallEvents) { event in
            guard event.target.kind == .photo, photos.contains(where: { $0.wallTarget == event.target }) else { return }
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

    // Передаём итог в альбом и ленту после закрытия диалога, когда перестроение
    // родительского списка уже не может прервать ввод комментария.
    private func publishCommentCount() {
        guard let update = pendingCommentCount else { return }
        pendingCommentCount = nil
        session.wallEvents.send(update)
    }

    #if os(iOS)
    private func closeBySwipe() {
        guard dialog == nil, !preparing, filterBatch == nil else { return }
        dismiss()
    }
    #endif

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
    #if os(iOS)
    let photos: [OVKPhoto]
    @Binding var index: Int
    let avatarURL: URL?
    let onSwipeExit: () -> Void
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.18)))
        private var drag: CGSize = .zero
    #else
    let url: URL?
    @GestureState private var drag: CGSize = .zero
    #endif
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    #if !os(watchOS)
    @GestureState private var pinch: CGFloat?
    private var magnification: CGFloat { min(max(1, zoom * (pinch ?? 1)), 6) }
    #else
    private var magnification: CGFloat { zoom }
    #endif

    var body: some View {
        GeometryReader { area in
            ZStack {
                Color.black
                #if os(iOS)
                pages(size: area.size)
                #else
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
                #endif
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
            #if os(iOS)
            // Один жест различает перемещение, выход и перелистывание. У вложенного
            // TabView свой распознаватель конкурировал с перетаскиванием фотографии.
            .simultaneousGesture(DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .updating($drag) { value, state, _ in
                    if pinch == nil { state = value.translation }
                }
                .onEnded { value in
                    guard pinch == nil else { return }
                    if zoom > 1 {
                        offset = clamped(offset, plus: value.translation, size: area.size)
                    } else if PhotoSwipe.shouldDismiss(translation: value.translation,
                                                       predicted: value.predictedEndTranslation,
                                                       height: area.size.height, zoom: zoom, pinching: false) {
                        onSwipeExit()
                    } else {
                        let step = PhotoSwipe.pageStep(translation: value.translation,
                                                       predicted: value.predictedEndTranslation, width: area.size.width)
                        if step != 0 { move(step) }
                    }
                })
            .onChange(of: index) { _ in setZoom(1) }
            #endif
        }
    }

    #if os(iOS)
    private func move(_ step: Int) {
        guard photos.indices.contains(index + step) else { return }
        withAnimation(.easeOut(duration: 0.2)) { index += step }
    }

    // Держим в памяти только текущий снимок и его ближайших соседей.
    // Для аватара без объекта OVKPhoto остаётся единственная страница с URL.
    private func pages(size: CGSize) -> some View {
        let start = max(0, index - 1)
        let end = min(max(1, photos.count), index + 2)
        let sliding = zoom == 1 && pinch == nil
        let vertical = PhotoSwipe.isVertical(drag)
        let atEdge = (drag.width > 0 && index == 0) || (drag.width < 0 && index >= photos.count - 1)
        let dx = sliding && !vertical ? drag.width * (atEdge ? 0.2 : 1) : 0
        let dy = sliding && vertical ? drag.height : 0
        return ForEach(start..<max(start, end), id: \.self) { position in
            let active = position == index
            let source = photos.indices.contains(position) ? (photos[position].bestURL ?? avatarURL) : avatarURL
            WallRemoteImage(url: source, maxPixel: 4096, retry: true) { image in
                image.resizable().scaledToFit()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(active ? magnification : 1)
                    .offset(active && zoom > 1 ? clamped(offset, plus: drag, size: size) : .zero)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .offset(x: CGFloat(position - index) * (size.width + 12) + dx, y: dy)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
        }
    }
    #else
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
    #endif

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
    let present: (PhotoDialog) -> Void
    @State private var displayedLikes: OVKCounters?
    @State private var displayedComments: Int?
    @State private var refreshing = true

    var body: some View {
        HStack(spacing: 4) {
            Button { present(.comments(target)) } label: {
                Label((displayedComments ?? photo.comments?.count).map(String.init) ?? "", systemImage: "bubble.left")
                    .frame(minWidth: 32, minHeight: 36)
            }
            .accessibilityLabel("Комментарии к фотографии")
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            ShareActionButton { present(.share(target, key: photo.accessKey)) }
            Spacer(minLength: 0)
            WallLikeButton(target: target, likes: displayedLikes ?? photo.likes).disabled(refreshing)
        }
        #if os(watchOS)
        .font(.caption2)
        #else
        .padding(.horizontal, 22)
        .padding(.vertical, 6)
        #endif
        .task { await refresh() }
        .onReceive(session.wallEvents) { event in
            guard event.target == target else { return }
            switch event.change {
            case .comments(let count): displayedComments = count
            case .likes(let likes): displayedLikes = likes
            default: break
            }
        }
    }

    // Чтение счётчиков обновляет только эту панель, без рассылки изменений по всей ленте.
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
        if displayedComments == nil { displayedComments = item?.comments?.count }
        var state = target.likeForm
        if let uid = session.currentUser?.id { state["user_id"] = String(uid) }
        let status: OpenVKResponse<LikeStatus>? = try? await session.client.method("Likes.isLiked", query: state)
        guard !Task.isCancelled else { return }
        let count = item?.likes?.count ?? photo.likes?.count
        let liked = status?.response?.liked ?? item?.likes?.userLikes ?? photo.likes?.userLikes
        if displayedLikes == nil { displayedLikes = OVKCounters(count: count, userLikes: liked) }
    }
}

private struct PhotoDiscussion: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    let target: WallTarget
    let onCount: (Int) -> Void
    @State private var draft = ""
    @FocusState private var writingComment: Bool
    @State private var showingAttachments = false
    @State private var attachments = WallDraft()
    @State private var delivery: PhotoCommentDelivery?
    @State private var sending = false
    @State private var verificationNote: String?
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
                            if let text = comment.text { WallText(text) }
                            WallMediaList(items: comment.attachments ?? [])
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
            #if os(iOS)
            .modifier(CommentAttachmentMenu(presented: $showingAttachments, draft: $attachments))
            #endif
            .navigationTitle("Комментарии к фото")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() }.disabled(sending) } }
            .task { await load(reset: true) }
        }
        .interactiveDismissDisabled(sending)
    }

    private var editor: some View {
        VStack(spacing: 6) {
            if let note = verificationNote {
                Text(note).font(.caption).foregroundStyle(Color.secondary)
                if let pending = delivery {
                    Button("Проверить и прикрепить снова") {
                        Task {
                            guard !busy, !sending else { return }
                            sending = true
                            await verify(pending)
                            sending = false
                        }
                    }.disabled(busy || sending)
                }
                Button("Скрыть") {
                    verificationNote = nil
                    delivery = nil
                }.disabled(sending)
            }
            CommentInput(draft: $draft, attachments: $attachments, showingAttachments: $showingAttachments,
                         focus: $writingComment, loading: busy || delivery != nil, sending: sending) {
                Task { await send() }
            }
        }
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
            if let total = page.count { onCount(total) }
        } catch { if !Task.isCancelled { failure = WallError.describe(error) } }
    }

    private func send() async {
        guard !busy, !sending, delivery == nil, let fields = attachments.fields(text: draft),
              let user = session.currentUser?.id else { return }
        let host = session.server
        sending = true
        defer { sending = false }
        do {
            let form = target.commentForm(fields, replyingTo: nil)
            let result: OpenVKResponse<CreatedComment> = try await session.client.postMethod("Photos.createComment", form: form)
            guard let created = result.response, created.accepted else { throw WallActionError.unconfirmed }
            let files = attachments.items
            draft = ""
            attachments = WallDraft()
            writingComment = false
            verificationNote = nil
            if !files.isEmpty, let id = created.id, id > 0 {
                let sent = PhotoCommentDelivery(id: id, author: user, server: host, fields: fields, files: files)
                delivery = sent
                await verify(sent)
            } else {
                if !files.isEmpty { verificationNote = "Комментарий отправлен без подтверждения вложений. Сервер не вернул номер." }
                await load(reset: true)
            }
        } catch { failure = WallError.describe(error) }
    }

    private func verify(_ sent: PhotoCommentDelivery) async {
        verificationNote = "Комментарий создан. Не удалось подтвердить все вложения."
        await load(reset: true)
        guard failure == nil, !Task.isCancelled, session.currentUser?.id == sent.author,
              session.server == sent.server else { return }
        switch sent.status(in: items) {
        case .verified: break
        case .uncertain: return
        case .missing:
            // Некоторые версии Photos.createComment принимают attachments, но сохраняют
            // лишь текст. Wall.editComment адресует тот же объект по ID без второго POST создания.
            let address = target.comment(sent.id)
            let form = sent.fields.merging(address.ids) { _, value in value }
            do {
                let result: OpenVKResponse<WallActionResult> = try await session.client.postMethod("Wall.editComment", form: form)
                guard result.response?.confirms(address) == true else { throw WallActionError.unconfirmed }
                await load(reset: true)
                guard failure == nil else { return }
                if sent.files.contains(where: { $0.kind == .video }), sent.status(in: items) != .verified {
                    // Общий список комментариев некоторых серверов пропускает видео.
                    let detail: OpenVKResponse<OVKList<OVKWallPost>> =
                        try await session.client.method("Wall.getComment", query: address.ids)
                    if let found = detail.response?.items?.first(where: { $0.id == sent.id && $0.fromId == sent.author }),
                       let index = items.firstIndex(where: { $0.id == sent.id }), sent.status(in: [found]) == .verified {
                        items[index].attachments = found.attachments
                    }
                }
                guard sent.status(in: items) == .verified else { return }
            } catch {
                if showErrors { verificationNote = "Комментарий создан. Вложения не подтверждены. " + WallError.describe(error) }
                return
            }
        }
        verificationNote = nil
        delivery = nil
    }
}

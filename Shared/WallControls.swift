import SwiftUI

@MainActor
extension WallSession {
    /// Отправляем изменение один раз. При потере связи после POST повтор может изменить результат.
    func updateWall(_ target: WallTarget, from author: Int?, text: String?, photoKey: String? = nil) async throws {
        let user = currentUser?.id
        let host = server
        guard target.isMine(userID: user, fromID: author) else { throw WallActionError.unavailable }
        guard pendingWallActions.insert(target).inserted else { throw WallActionError.busy }
        defer { pendingWallActions.remove(target) }
        let api = client
        let request = target.mutation(text: text)
        let result: OpenVKResponse<WallActionResult> = try await api.postMethod(request.method, form: request.form)
        guard result.response?.confirms(target) == true else { throw WallActionError.unconfirmed }

        // Photos.delete в части версий OpenVK отвечает 1 даже при отказе.
        // Убеждаемся, что та же фотография действительно исчезла.
        if target.kind == .photo && text == nil {
            let code = ComposerMediaKind.photo.token(owner: target.owner, id: target.id, key: photoKey)
            let lookup: OpenVKResponse<OVKList<OVKPhoto>> = try await api.method(
                "Photos.getById", query: ["photos": String(code.dropFirst(5))])
            guard let page = lookup.response, let remaining = page.items else { throw WallActionError.unconfirmed }
            guard remaining.isEmpty, (page.count ?? 0) == 0 else { throw WallActionError.stillAvailable }
        }
        guard currentUser?.id == user, server == host else { throw WallActionError.unavailable }
        wallEvents.send(WallEvent(target: target, change: text.map(WallEvent.Change.text) ?? .deleted))
    }

    func toggleWallLike(_ target: WallTarget, liked: Bool) async throws {
        let user = currentUser?.id
        let host = server
        guard pendingWallActions.insert(target).inserted else { throw WallActionError.busy }
        defer { pendingWallActions.remove(target) }
        let result: OpenVKResponse<WallLikeResult> = try await client.postMethod(
            liked ? "Likes.delete" : "Likes.add", form: target.likeForm)
        guard let total = result.response?.count else { throw WallActionError.unconfirmed }
        guard currentUser?.id == user, server == host else { throw WallActionError.unavailable }
        let updated = OVKCounters(count: total, userLikes: liked ? 0 : 1)
        wallEvents.send(WallEvent(target: target, change: .likes(updated)))
    }
}

struct WallLikeButton: View {
    @EnvironmentObject private var session: WallSession
    let target: WallTarget
    let likes: OVKCounters?
    @State private var sending = false
    private var liked: Bool { likes?.userLikes == 1 }

    var body: some View {
        Button {
            guard !sending else { return }
            sending = true
            Task {
                defer { sending = false }
                do { try await session.toggleWallLike(target, liked: liked) }
                catch { session.errorText = WallError.describe(error) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: liked ? "heart.fill" : "heart")
                Text(String(likes?.count ?? 0)).monospacedDigit()
            }
            .foregroundStyle(liked ? Color.red : Color.secondary)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
            .frame(minHeight: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sending)
        .accessibilityLabel(liked ? "Убрать отметку «Нравится»" : "Нравится")
        .accessibilityValue(String(likes?.count ?? 0))
    }
}

struct WallActionsButton: View {
    @EnvironmentObject private var session: WallSession
    let target: WallTarget
    let author: Int?
    let text: String
    var photoKey: String? = nil
    @State private var options = false
    @State private var editing = false
    @State private var confirming = false
    @State private var deleting = false
    @State private var problem: String?
    @AppStorage("ovk.showErrors") private var showErrors = true

    private var deletePrompt: String {
        switch target.kind {
        case .post: return "Удалить запись?"
        case .comment: return "Удалить комментарий?"
        case .photo: return "Удалить фотографию из OpenVK?"
        }
    }

    var body: some View {
        if target.isMine(userID: session.currentUser?.id, fromID: author) {
            Button { options = true } label: {
                Image(systemName: deleting ? "hourglass" : "ellipsis")
                    .font(.headline).frame(width: 34, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Действия")
            .disabled(deleting)
            .confirmationDialog("Действия", isPresented: $options, titleVisibility: .hidden) {
                Button(target.kind == .photo ? "Изменить описание" : "Редактировать") { editing = true }
                Button("Удалить", role: .destructive) { confirming = true }
                Button("Отмена", role: .cancel) {}
            }
            .sheet(isPresented: $editing) {
                WallTextEditor(target: target, author: author, original: text)
            }
            .alert(deletePrompt, isPresented: $confirming) {
                Button("Отмена", role: .cancel) {}
                Button("Удалить", role: .destructive) {
                    deleting = true
                    Task {
                        defer { deleting = false }
                        do { try await session.updateWall(target, from: author, text: nil, photoKey: photoKey) }
                        catch { if showErrors { problem = WallError.describe(error) } }
                    }
                }
            } message: {
                Text(target.kind == .photo
                     ? "Фотография будет удалена с сервера, в том числе из записей, где она прикреплена."
                     : "Действие нельзя отменить в приложении.")
            }
            .alert("Не удалось подтвердить удаление", isPresented: Binding(
                get: { problem != nil }, set: { if !$0 { problem = nil } }
            )) { Button("OK") { problem = nil } } message: { Text(problem ?? "") }
        }
    }
}

private struct WallTextEditor: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    let target: WallTarget
    let author: Int?
    let original: String
    @State private var draft: String
    @State private var saving = false
    @State private var problem: String?

    init(target: WallTarget, author: Int?, original: String) {
        self.target = target
        self.author = author
        self.original = original
        _draft = State(initialValue: original)
    }

    private var title: String {
        switch target.kind {
        case .post: return "Редактирование записи"
        case .comment: return "Редактирование комментария"
        case .photo: return "Описание фотографии"
        }
    }

    private var value: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            #if os(watchOS)
            TextField("Текст", text: $draft)
            #else
            TextEditor(text: $draft)
                .padding(8)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
                .frame(minHeight: 100)
            if target.kind != .photo {
                Text("При изменении текста вложения сохраняются.").font(.caption).foregroundStyle(.secondary)
            }
            #endif
            if showErrors, let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("Отмена") { dismiss() }
                Spacer()
                Button(saving ? "Сохранение…" : "Сохранить") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await session.updateWall(target, from: author, text: value)
                            dismiss()
                        } catch { problem = WallError.describe(error) }
                    }
                }
                .disabled(value.isEmpty || value == original.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        .padding()
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        #if os(macOS)
        .frame(minWidth: 450, idealWidth: 560, minHeight: 280, idealHeight: 360)
        #endif
    }
}

// Одна карточка для ленты, стены и начала обсуждения. В обсуждении кнопка
// «Ответить» фокусирует поле ввода и не открывает ещё одну копию экрана.
struct WallText: View {
    private let text: AttributedString
    init(_ raw: String) {
        var linked = WallLinks.attributed(raw)
        for run in linked.runs where run.link != nil {
            linked[run.range].foregroundColor = Color.accentColor
            linked[run.range].underlineStyle = .single
        }
        text = linked
    }

    var body: some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
            #if !os(watchOS)
            .textSelection(.enabled)
            #endif
    }
}

struct WallMediaList: View {
    let items: [OVKAttachment]
    @EnvironmentObject private var navigation: WallNavigation

    var body: some View {
        ForEach(items.indices, id: \.self) { position in
            let item = items[position]
            if let photo = item.photo, photo.bestURL != nil {
                WallPhotoButton(photo: photo) {
                    navigation.photo = WallGallery(items, selected: position)
                }
            } else {
                WallMediaView(attachment: item)
            }
        }
    }
}

struct WallPostCard: View {
    let post: OVKWallPost
    let author: WallAuthor
    var wallOwner: Int? = nil
    var reply: (() -> Void)? = nil

    var body: some View {
        let target = WallTarget.post(post, context: wallOwner)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                WallAuthorButton(author: author, date: post.date)
                Spacer(minLength: 0)
                if let target {
                    WallActionsButton(target: target, author: post.fromId, text: post.text ?? "")
                }
            }
            if let text = post.text, !text.isEmpty {
                #if os(watchOS)
                WallText(text).font(.caption)
                #else
                WallText(text)
                #endif
            }
            if let point = post.geo, let url = point.mapURL {
                Link(destination: url) {
                    Label(point.name ?? point.coordinates, systemImage: "mappin.and.ellipse")
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
            WallMediaList(items: post.attachments ?? [])
            ForEach(post.copies ?? [], id: \.timelineID) { copy in
                VStack(alignment: .leading, spacing: 5) {
                    if let id = copy.authorId { WallAuthorButton(author: .fallback(id), date: copy.date) }
                    if let text = copy.text, !text.isEmpty { WallText(text) }
                    WallMediaList(items: copy.attachments ?? [])
                }
                .padding(.leading, 8)
                .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 2) }
            }
            HStack(spacing: 8) {
                if let reply {
                    Button(action: reply) {
                        Label("Ответить", systemImage: "arrowshape.turn.up.left")
                            #if os(watchOS)
                            .labelStyle(.iconOnly)
                            #endif
                            .frame(minHeight: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                } else {
                    WallCommentsButton(post: post, owner: wallOwner, author: author)
                }
                Spacer(minLength: 0)
                if let target { RepostButton(target: target, count: post.reposts?.count ?? 0) }
                if let target { WallLikeButton(target: target, likes: post.likes) }
            }
            #if os(watchOS)
            .font(.caption2)
            #else
            .font(.subheadline)
            #endif
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }
}

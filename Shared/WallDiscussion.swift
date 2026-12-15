// Навигация карточек и комментарии для всех приложений OpenVK.
import SwiftUI

#if os(watchOS)
typealias WallSession = WatchSessionStore
typealias WallAuthor = WatchPostAuthor
typealias WallUserView = WatchUserProfileView
typealias WallGroupView = WatchGroupProfileView
typealias WallMediaView = WatchAttachmentView
typealias WallError = OpenVKWatchError
#else
typealias WallSession = SessionStore
typealias WallAuthor = PostAuthor
typealias WallUserView = UserProfileView
typealias WallGroupView = GroupProfileView
typealias WallMediaView = AttachmentView
typealias WallError = OpenVKError
#endif

struct WallAuthors {
    private var authors: [Int: WallAuthor] = [:]

    mutating func add(_ page: OVKExtendedList<OVKWallPost>?) {
        for user in page?.profiles ?? [] where user.id > 0 { authors[user.id] = .user(user) }
        for group in page?.groups ?? [] where group.id != Int.min { authors[-abs(group.id)] = .group(group) }
    }

    func author(_ post: OVKWallPost, owner: WallAuthor = .unknown) -> WallAuthor {
        guard let id = post.authorId, id != 0 else { return owner }
        if let author = authors[id] { return author }
        switch owner {
        case .user(let user) where user.id == id: return owner
        case .group(let group) where -group.id == id: return owner
        default: return .fallback(id)
        }
    }
}

// Единственная точка перехода располагается вне List. NavigationLink внутри
// строки перехватывал нажатия на счётчики и вложения всей карточки.
final class WallNavigation: ObservableObject {
    enum Target {
        case author(WallAuthor)
        case discussion(OVKWallPost, Int, WallAuthor)
    }
    @Published var target: Target?
    // Строка с миниатюрой может исчезнуть при обновлении ленты. Храним
    // выбранное вложение на уровне списка до выхода из просмотрщика.
    @Published var photo: WallGallery?
}

private struct WallNavigationModifier: ViewModifier {
    @EnvironmentObject private var session: WallSession
    @StateObject private var navigation = WallNavigation()
    let posts: Binding<[OVKWallPost]>?
    let owner: Int?

    private var presented: Binding<Bool> {
        Binding(get: { navigation.target != nil }, set: { if !$0 { navigation.target = nil } })
    }

    @ViewBuilder private var destination: some View {
        switch navigation.target {
        case .author(let author):
            switch author {
            case .user(let user): WallUserView(user: user)
            case .group(let group): WallGroupView(group: group)
            case .fallback(let id): WallProfileLookup(id: id)
            case .unknown: EmptyView()
            }
        case .discussion(let post, let owner, let author):
            WallDiscussion(post: post, owner: owner, author: author)
        case nil: EmptyView()
        }
    }

    func body(content: Content) -> some View {
        content
            .environmentObject(navigation)
            .onReceive(session.wallEvents) { event in
                guard let posts, event.target.kind != .comment else { return }
                event.apply(to: &posts.wrappedValue, owner: owner)
            }
            #if os(iOS)
            .fullScreenCover(item: $navigation.photo) { gallery in PhotoViewer(photos: gallery.photos, start: gallery.start) }
            .background {
                NavigationLink(isActive: presented) { destination } label: { EmptyView() }
                    .hidden().allowsHitTesting(false)
            }
            #else
            .sheet(item: $navigation.photo) { gallery in PhotoViewer(photos: gallery.photos, start: gallery.start) }
            .navigationDestination(isPresented: presented) { destination }
            #endif
    }
}

extension View {
    func wallNavigation(posts: Binding<[OVKWallPost]>? = nil, owner: Int? = nil) -> some View {
        modifier(WallNavigationModifier(posts: posts, owner: owner))
    }
}

/// Некоторые серверы возвращают только ID автора без массива profiles.
private struct WallProfileLookup: View {
    @EnvironmentObject private var session: WallSession
    let id: Int
    @State private var user: OVKUser?
    @State private var group: OVKGroup?
    @State private var failed = false

    var body: some View {
        Group {
            if let user { WallUserView(user: user) }
            else if let group { WallGroupView(group: group) }
            else if failed { Button("Повторить загрузку профиля") { Task { await load() } } }
            else { ProgressView() }
        }
        .task { if user == nil && group == nil { await load() } }
    }

    private func load() async {
        failed = false
        do {
            if id > 0 {
                let response: OpenVKResponse<[OVKUser]> = try await session.client.method(
                    "Users.get", query: ["user_ids": String(id), "fields": "photo_200,status,screen_name"])
                user = response.response?.first
            } else {
                let response: OpenVKResponse<OVKList<OVKGroup>> = try await session.client.method(
                    "Groups.getById", query: ["group_ids": String(id.magnitude)])
                group = response.response?.items?.first
            }
        } catch { if !Task.isCancelled { session.errorText = WallError.describe(error) } }
        failed = user == nil && group == nil
    }
}

struct WallAuthorButton: View {
    @EnvironmentObject private var navigation: WallNavigation
    let author: WallAuthor
    let date: Date?

    var body: some View {
        Button { navigation.target = .author(author) } label: {
            #if os(watchOS)
            HStack(spacing: 6) {
                WatchAvatar(url: author.avatarURL, systemImage: author.icon, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(author.name).font(.caption.bold()).lineLimit(1)
                    if let date { Text(date, style: .relative).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            .contentShape(Rectangle())
            #else
            AuthorHeaderContent(author: author, date: date)
            #endif
        }
        .buttonStyle(.plain)
        .disabled(!canOpen)
        .accessibilityHint("Открыть профиль")
    }

    private var canOpen: Bool {
        switch author {
        case .unknown, .fallback(0): return false
        default: return true
        }
    }
}

struct WallCommentsButton: View {
    @EnvironmentObject private var navigation: WallNavigation
    let post: OVKWallPost
    let owner: Int?
    let author: WallAuthor

    var body: some View {
        Button {
            if let id = post.wallOwner(owner) {
                navigation.target = .discussion(post, id, author)
            }
        } label: {
            Label(String(post.comments?.count ?? 0), systemImage: "bubble.left.fill")
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                .frame(minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(post.wallOwner(owner) == nil)
        .accessibilityLabel("Комментарии, \(post.comments?.count ?? 0)")
    }
}

struct WallDiscussion: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @State var post: OVKWallPost
    let owner: Int
    let author: WallAuthor
    @State private var replyTo: OVKWallPost?
    @FocusState private var writingComment: Bool
    private var target: WallTarget { WallTarget(kind: .post, owner: owner, id: post.id) }
    @State private var comments: [OVKWallPost] = []
    @State private var authors = WallAuthors()
    @State private var offset = 0
    @State private var hasMore = false
    @State private var loading = false
    @State private var failed = false
    @State private var sending = false
    @State private var draft = ""
    @State private var attachments = WallDraft()
    @State private var showingAttachments = false
    @State private var sentVideos: Set<Int> = []
    @State private var videos: [Int: [OVKAttachment]] = [:]
    private let pageSize = 25
    private var parameters: [String: String] { ["owner_id": String(owner), "post_id": String(post.id)] }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                List {
                    WallPostCard(post: post, author: author, wallOwner: owner) {
                        beginReply(to: nil, reader: reader)
                    }
                    #if os(watchOS)
                    editor.id("editor")
                    #endif
                    if comments.isEmpty && !loading && !failed {
                        Text("Комментариев пока нет").foregroundStyle(.secondary)
                    }
                    ForEach(comments) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            let address = target.comment(item.id)
                            HStack(spacing: 4) {
                                WallAuthorButton(author: authors.author(item), date: item.date)
                                Spacer(minLength: 0)
                                WallActionsButton(target: address, author: item.fromId, text: item.text ?? "")
                            }
                            if let reply = item.replyToID, reply > 0 {
                                quote(reply, userID: item.replyToUserID, reader: reader)
                            }
                            if let text = item.text, !text.isEmpty { WallText(text) }
                            WallMediaList(items: item.attachments ?? [])
                            if !hasVideo(item) {
                                ForEach(videos[item.id] ?? [], id: \.self) { WallMediaView(attachment: $0) }
                            }
                            HStack {
                                Button("Ответить") { beginReply(to: item, reader: reader) }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.accentColor)
                                    .disabled(sending)
                                Spacer()
                                WallLikeButton(target: address, likes: item.likes)
                            }.font(.caption)
                        }
                        .padding(.vertical, 4)
                        .id(item.id)
                        .task(id: item.id) {
                            let empty = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                && (item.attachments ?? []).isEmpty
                            if (sentVideos.contains(item.id) || empty) && videos[item.id] == nil {
                                await recoverVideo(item)
                            }
                        }
                        #if !os(watchOS)
                        .contextMenu {
                            Button("Проверить вложения") { Task { await recoverVideo(item, manual: true) } }
                        }
                        #endif
                    }
                    if loading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if failed || hasMore {
                        Button(failed ? "Повторить загрузку" : "Ещё комментарии") {
                            Task { await load(reset: failed && comments.isEmpty) }
                        }
                    }
                }
                #if !os(watchOS)
                .listStyle(.plain)
                #endif
            }
            #if !os(watchOS)
            Divider()
            editor.padding(10)
            #endif
        }
        #if os(iOS)
        .modifier(CommentAttachmentMenu(presented: $showingAttachments, draft: $attachments))
        #endif
        .navigationTitle("Комментарии")
        #if os(iOS)
        .navigationBarHidden(false)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .wallNavigation()
        .onReceive(session.wallEvents, perform: apply)
        .refreshable { await load(reset: true) }
        .task { if comments.isEmpty { await load(reset: true) } }
    }

    private func beginReply(to comment: OVKWallPost?, reader: ScrollViewProxy) {
        guard !sending else { return }
        replyTo = comment
        #if os(watchOS)
        withAnimation { reader.scrollTo("editor", anchor: .top) }
        #else
        writingComment = true
        #endif
    }

    private func quote(_ id: Int, userID: Int?, reader: ScrollViewProxy) -> some View {
        let parent = comments.first { $0.id == id }
        let name = parent.map { authors.author($0).name } ?? userID.map { "Автор #\($0)" } ?? "Комментарий #\(id)"
        return Button {
            withAnimation { reader.scrollTo(id, anchor: .center) }
        } label: {
            Label(name + (parent?.text.map { " · " + $0 } ?? ""), systemImage: "arrowshape.turn.up.left")
                .lineLimit(1).font(.caption).foregroundStyle(.secondary)
        }.buttonStyle(.plain).disabled(parent == nil)
    }

    private func updateCount(_ count: Int) {
        let count = max(0, count)
        post.comments = OVKCounters(count: count)
        session.wallEvents.send(WallEvent(target: target, change: .comments(count)))
    }

    private func apply(_ event: WallEvent) {
        if event.target == target || event.target.kind == .photo {
            var current = [post]
            event.apply(to: &current, owner: owner)
            guard let first = current.first else { dismiss(); return }
            post = first
        }
        guard event.target.kind != .post else { return }
        let previous = comments.count
        event.apply(to: &comments, owner: owner, parent: target)
        if let replyTo { self.replyTo = comments.first { $0.id == replyTo.id } }
        if comments.count < previous {
            offset = max(0, offset - 1)
            videos[event.target.id] = nil
            sentVideos.remove(event.target.id)
            updateCount((post.comments?.count ?? previous) - 1)
        }
    }

    private var editor: some View {
        VStack(spacing: 5) {
            if let replyTo {
                HStack(spacing: 8) {
                    Image(systemName: "arrowshape.turn.up.left.fill").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ответ для " + authors.author(replyTo).name).font(.caption.bold()).lineLimit(1)
                        Text(replyTo.text?.isEmpty == false ? (replyTo.text ?? "") : "Вложение")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button { self.replyTo = nil } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 32, height: 32)
                    }.buttonStyle(.plain).accessibilityLabel("Отменить ответ")
                }
            }
            CommentInput(draft: $draft, attachments: $attachments, showingAttachments: $showingAttachments,
                         focus: $writingComment, loading: loading, sending: sending) {
                Task { await send() }
            }
        }.disabled(sending)
    }

    private func hasVideo(_ item: OVKWallPost) -> Bool {
        item.attachments?.contains { $0.video != nil } == true
    }

    // В некоторых версиях OpenVK getComments пропускает видео. Уточняем
    // только нужный комментарий, не запрашивая по одному всю страницу.
    private func recoverVideo(_ item: OVKWallPost, manual: Bool = false) async {
        guard !hasVideo(item) else { return }
        do {
            let response: OpenVKResponse<OVKList<OVKWallPost>> = try await session.client.method(
                "Wall.getComment", query: ["owner_id": String(owner), "comment_id": String(item.id)])
            guard let found = response.response?.items?.first(where: { $0.id == item.id }) else { return }
            videos[item.id] = (found.attachments ?? []).filter { $0.video != nil }
        } catch {
            if manual && !Task.isCancelled { session.errorText = WallError.describe(error) }
        }
    }

    private func load(reset: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let start = reset ? 0 : offset
        var query = parameters
        query["sort"] = "desc"
        query["offset"] = String(start)
        query["count"] = String(pageSize)
        query["extended"] = "1"
        query["need_likes"] = "1"
        do {
            let result: OpenVKResponse<OVKExtendedList<OVKWallPost>> =
                try await session.client.method("Wall.getComments", query: query)
            guard let page = result.response else { failed = true; return }
            if reset {
                comments = []
                authors = WallAuthors()
            }
            authors.add(page)
            var seen = Set(comments.map(\.id))
            let batch = page.items ?? []
            let fresh = batch.filter { seen.insert($0.id).inserted }
            comments.append(contentsOf: fresh)
            offset = start + batch.count
            if let total = page.count { updateCount(total) }
            hasMore = !fresh.isEmpty && (page.count.map { offset < $0 } ?? (batch.count == pageSize))
            failed = false
        } catch {
            if Task.isCancelled { return }
            failed = true
            session.errorText = WallError.describe(error)
        }
    }

    private func send() async {
        guard !sending, !loading, let fields = attachments.fields(text: draft) else { return }
        sending = true
        defer { sending = false }
        let form = target.commentForm(fields, replyingTo: replyTo?.id)
        do {
            let result: OpenVKResponse<CreatedComment> =
                try await session.client.postMethod("Wall.createComment", form: form)
            guard let created = result.response, created.accepted else {
                session.errorText = "Сервер не подтвердил отправку комментария."
                return
            }
            if attachments.hasVideo, let id = created.id { sentVideos.insert(id) }
            draft = ""
            replyTo = nil
            writingComment = false
            updateCount((post.comments?.count ?? comments.count) + 1)
            attachments = WallDraft()
            await load(reset: true)
        } catch { session.errorText = WallError.describe(error) }
    }
}

// Единая панель для комментариев под записями и фотографиями.
struct CommentInput: View {
    @Binding var draft: String
    @Binding var attachments: WallDraft
    @Binding var showingAttachments: Bool
    var focus: FocusState<Bool>.Binding
    let loading: Bool
    let sending: Bool
    let send: () -> Void

    var body: some View {
        VStack(spacing: 5) {
            AttachmentTray(draft: $attachments)
            HStack(spacing: 5) {
                #if os(iOS)
                Button {
                    focus.wrappedValue = false
                    showingAttachments = true
                } label: {
                    Image(systemName: "plus").font(.title2).frame(width: 38, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Прикрепить")
                .disabled(attachments.remaining == 0)
                TextField("Комментарий", text: $draft)
                    .focused(focus).textFieldStyle(.roundedBorder)
                #else
                AttachmentPickerButton(draft: $attachments, compact: true)
                TextField("Комментарий", text: $draft).focused(focus)
                #endif
                Button {
                    send()
                } label: {
                    if sending { ProgressView() }
                    else { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("Отправить комментарий")
                .disabled(attachments.fields(text: draft) == nil || loading)
            }
        }.disabled(sending)
    }
}

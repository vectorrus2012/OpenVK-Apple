// OpenVK iOS 2.0
// Файл: FeedView.swift
// Назначение: лента новостей, карточки постов и медиа-вложения.

import SwiftUI
import AVKit

struct FeedView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var posts: [OVKWallPost] = []
    @State private var usersById: [Int: OVKUser] = [:]
    @State private var groupsById: [Int: OVKGroup] = [:]
    @State private var isLoading = false
    @Binding var composerShown: Bool

    var body: some View {
        List {
            if isLoading && posts.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            ForEach(posts) { post in
                PostCardView(
                    post: post,
                    author: author(for: post),
                    likeAction: { await toggleLike(post) }
                )
            }
        }
        .listStyle(.plain)
        .refreshable { await load() }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button { composerShown = true } label: { Image(systemName: "square.and.pencil") } }
            ToolbarItem(placement: .navigationBarTrailing) { Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") } }
        }
        .sheet(isPresented: $composerShown) {
            ComposerView(onPublished: { Task { await load() } })
        }
        .task { if posts.isEmpty { await load() } }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await session.client.method(
                "Newsfeed.get",
                query: ["count": "50", "extended": "1"]
            )
            let response = result.response
            posts = response?.items ?? []
            usersById = Dictionary(uniqueKeysWithValues: (response?.profiles ?? []).map { ($0.id, $0) })
            groupsById = Dictionary(uniqueKeysWithValues: (response?.groups ?? []).map { ($0.id, $0) })
        } catch { session.errorText = OpenVKError.describe(error) }
    }

    private func author(for post: OVKWallPost) -> PostAuthor {
        guard let id = post.authorId else { return .unknown }
        if id > 0, let user = usersById[id] {
            return .user(user)
        }
        if id < 0, let group = groupsById[abs(id)] {
            return .group(group)
        }
        if let ownerId = post.ownerId, ownerId < 0, let group = groupsById[abs(ownerId)] {
            return .group(group)
        }
        return .fallback(id)
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let owner = post.ownerId else { return }
        do {
            let liked = post.likes?.userLikes == 1
            let method = liked ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKCounters> = try await session.client.method(method, query: ["type": "post", "owner_id": "\(owner)", "item_id": "\(post.id)"])
            await load()
        } catch { session.errorText = OpenVKError.describe(error) }
    }
}

enum PostAuthor {
    case user(OVKUser)
    case group(OVKGroup)
    case fallback(Int)
    case unknown

    var name: String {
        switch self {
        case .user(let user): return user.displayName
        case .group(let group): return group.title
        case .fallback(let id): return id == 0 ? "Неизвестный автор" : "Автор #\(id)"
        case .unknown: return "Неизвестный автор"
        }
    }

    var avatarURL: URL? {
        switch self {
        case .user(let user): return user.avatarURL
        case .group(let group): return group.avatarURL
        case .fallback, .unknown: return nil
        }
    }

    var iconName: String {
        switch self {
        case .group: return "person.3.fill"
        default: return "person.crop.circle.fill"
        }
    }
}

struct PostCardView: View {
    let post: OVKWallPost
    let author: PostAuthor
    let likeAction: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            authorHeader
            if let text = post.text, !text.isEmpty { Text(text).textSelection(.enabled) }
            ForEach(post.attachments ?? [], id: \.self) { attachment in AttachmentView(attachment: attachment) }
            HStack {
                Button { Task { await likeAction() } } label: { Label("\(post.likes?.count ?? 0)", systemImage: post.likes?.userLikes == 1 ? "heart.fill" : "heart") }
                Label("\(post.comments?.count ?? 0)", systemImage: "text.bubble")
                Label("\(post.reposts?.count ?? 0)", systemImage: "arrowshape.turn.up.right")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var authorHeader: some View {
        switch author {
        case .user(let user):
            NavigationLink {
                UserProfileView(user: user)
            } label: {
                AuthorHeaderContent(author: author, date: post.date)
            }
            .buttonStyle(.plain)
        case .group(let group):
            NavigationLink {
                GroupProfileView(group: group)
            } label: {
                AuthorHeaderContent(author: author, date: post.date)
            }
            .buttonStyle(.plain)
        case .fallback, .unknown:
            AuthorHeaderContent(author: author, date: post.date)
        }
    }
}

struct AuthorHeaderContent: View {
    let author: PostAuthor
    let date: Date?

    var body: some View {
        HStack(spacing: 10) {
            AuthorAvatarView(author: author)
            VStack(alignment: .leading, spacing: 2) {
                Text(author.name).font(.headline)
                if let date { Text(date, style: .date).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

struct AuthorAvatarView: View {
    let author: PostAuthor

    var body: some View {
        Group {
            if let url = author.avatarURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: author.iconName).foregroundStyle(Color.ovkBlue)
                }
            } else {
                Image(systemName: author.iconName).foregroundStyle(Color.ovkBlue)
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(Circle())
    }
}

struct AttachmentView: View {
    let attachment: OVKAttachment

    var body: some View {
        if let url = attachment.photo?.bestURL {
            AsyncImage(url: url) { image in image.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)) } placeholder: { ProgressView() }
        } else if let audio = attachment.audio {
            AudioAttachmentView(audio: audio)
        } else if let video = attachment.video {
            VideoAttachmentView(video: video)
        } else if let link = attachment.link {
            Link(link.title ?? link.url ?? "Ссылка", destination: URL(string: link.url ?? "https://openvk.org")!)
        }
    }
}

struct AudioAttachmentView: View {
    @EnvironmentObject private var audioPlayer: AudioPlaybackManager
    @EnvironmentObject private var audioCache: AudioCacheManager
    let audio: OVKAudio

    private var isCurrent: Bool { audioPlayer.isCurrent(audio) }
    private var isPlayingThisAudio: Bool { isCurrent && audioPlayer.isPlaying }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    // Если трек уже скачан, играем локальный файл без повторной загрузки из сети.
                    audioPlayer.toggle(audio, preferredURL: audioCache.cachedURL(for: audio))
                } label: {
                    Image(systemName: isPlayingThisAudio ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                }
                .disabled(audio.playbackURL == nil && audioCache.cachedURL(for: audio) == nil)

                VStack(alignment: .leading, spacing: 2) {
                    Text(audio.displayTitle).font(.subheadline).fontWeight(.semibold)
                    if audioCache.isCached(audio) {
                        Text("Сохранено в кэше").font(.caption).foregroundStyle(.secondary)
                    } else if audio.playbackURL == nil {
                        Text("Нет прямой ссылки для воспроизведения").font(.caption).foregroundStyle(.secondary)
                    } else if isCurrent {
                        Text("Сейчас играет в мини-плеере").font(.caption).foregroundStyle(.secondary)
                    } else if let duration = audio.duration, duration > 0 {
                        Text(formatDuration(duration)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            if isCurrent {
                AudioSeekBar()
            }
        }
        .padding(10)
        .background(isCurrent ? Color.ovkBlue.opacity(0.12) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func formatDuration(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct VideoAttachmentView: View {
    let video: OVKVideo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(video.title ?? "Видео").font(.subheadline).fontWeight(.semibold)
            if let playbackURL = video.playbackURL {
                SeekableVideoPlayerView(url: playbackURL)
                    .frame(minHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else if let previewURL = video.previewURL {
                ZStack {
                    AsyncImage(url: previewURL) { image in image.resizable().scaledToFit() } placeholder: { ProgressView() }
                    Image(systemName: "play.slash").font(.largeTitle).padding(14).background(.thinMaterial, in: Circle())
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                Text("У видео нет прямого MP4-файла в ответе API").font(.caption).foregroundStyle(.secondary)
            } else {
                Label("Видео недоступно для воспроизведения", systemImage: "play.slash").foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

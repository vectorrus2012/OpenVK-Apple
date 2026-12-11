// OpenVK for Apple Watch
// Файл: WatchFeedView.swift
// Назначение: лента и карточки публикаций в компактном стиле iOS-клиента.

import SwiftUI

enum WatchPostAuthor {
    case user(OVKUser)
    case group(OVKGroup)
    case fallback(Int)
    case unknown

    var name: String {
        switch self {
        case .user(let user): return user.displayName
        case .group(let group): return group.title
        case .fallback(let id): return "Автор #\(id)"
        case .unknown: return "OpenVK"
        }
    }

    var avatarURL: URL? {
        switch self {
        case .user(let user): return user.avatarURL
        case .group(let group): return group.avatarURL
        case .fallback, .unknown: return nil
        }
    }

    var icon: String {
        if case .group = self { return "person.3.fill" }
        return "person.crop.circle.fill"
    }
}

struct WatchFeedView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @State private var posts: [OVKWallPost] = []
    @State private var users: [Int: OVKUser] = [:]
    @State private var groups: [Int: OVKGroup] = [:]
    @State private var isLoading = false

    var body: some View {
        List {
            if posts.isEmpty && !isLoading {
                Text("Лента пуста")
                    .foregroundStyle(.secondary)
            }
            ForEach(posts) { post in
                WatchPostCard(
                    post: post,
                    author: author(for: post),
                    likeAction: { await toggleLike(post) }
                )
            }
        }
        .navigationTitle("Новости")
        .refreshable { await load() }
        .watchLoading(isLoading && posts.isEmpty)
        .task {
            if posts.isEmpty { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKExtendedList<OVKWallPost>> =
                try await session.client.method(
                    "Newsfeed.get",
                    query: ["count": "25", "extended": "1"]
                )
            posts = result.response?.items ?? []
            users = Dictionary(
                uniqueKeysWithValues: (result.response?.profiles ?? []).map { ($0.id, $0) }
            )
            groups = Dictionary(
                uniqueKeysWithValues: (result.response?.groups ?? []).map { ($0.id, $0) }
            )
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }

    private func author(for post: OVKWallPost) -> WatchPostAuthor {
        guard let id = post.authorId else { return .unknown }
        if id > 0, let user = users[id] { return .user(user) }
        if id < 0, let group = groups[abs(id)] { return .group(group) }
        return .fallback(id)
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let ownerId = post.ownerId ?? post.authorId else { return }
        do {
            let method = post.likes?.userLikes == 1 ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKFlexibleResult> = try await session.client.method(
                method,
                query: [
                    "type": "post",
                    "owner_id": String(ownerId),
                    "item_id": String(post.id)
                ]
            )
            await load()
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

struct WatchPostCard: View {
    let post: OVKWallPost
    let author: WatchPostAuthor
    let likeAction: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                WatchAvatar(url: author.avatarURL, systemImage: author.icon, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(author.name)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    if let date = post.date {
                        Text(date, style: .relative)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let text = post.text, !text.isEmpty {
                Text(text)
                    .font(.caption)
            }

            ForEach(post.attachments ?? [], id: \.self) { attachment in
                WatchAttachmentView(attachment: attachment)
            }

            HStack(spacing: 12) {
                Button {
                    Task { await likeAction() }
                } label: {
                    Label(
                        String(post.likes?.count ?? 0),
                        systemImage: post.likes?.userLikes == 1 ? "heart.fill" : "heart"
                    )
                }
                .buttonStyle(.plain)
                .foregroundStyle(post.likes?.userLikes == 1 ? .red : .secondary)

                Label(String(post.comments?.count ?? 0), systemImage: "bubble.left")
                    .foregroundStyle(.secondary)
            }
            .font(.caption2)
        }
        .padding(.vertical, 3)
    }
}

private struct WatchAttachmentView: View {
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    let attachment: OVKAttachment

    var body: some View {
        if let url = attachment.photo?.bestURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                ProgressView()
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        } else if let audio = attachment.audio {
            Button {
                audioPlayer.toggle(audio)
            } label: {
                Label(
                    audio.displayTitle,
                    systemImage: audioPlayer.isCurrent(audio) && audioPlayer.isPlaying
                        ? "pause.circle.fill"
                        : "play.circle.fill"
                )
                .font(.caption)
                .lineLimit(2)
            }
            .buttonStyle(.bordered)
        } else if let video = attachment.video {
            VStack(alignment: .leading, spacing: 4) {
                if let previewURL = video.previewURL {
                    AsyncImage(url: previewURL) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if let url = video.externalPlaybackURL {
                    Link(destination: url) {
                        Label(video.title ?? "Открыть видео", systemImage: "play.rectangle")
                            .font(.caption)
                    }
                } else {
                    Label(video.title ?? "Видео", systemImage: "play.rectangle")
                        .font(.caption)
                }
            }
        } else if let link = attachment.link,
                  let value = link.url,
                  let url = URL(string: value) {
            Link(link.title ?? value, destination: url)
                .font(.caption)
        }
    }
}

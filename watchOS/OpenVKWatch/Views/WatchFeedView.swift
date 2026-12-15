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
    @State private var authors = WallAuthors()
    @State private var isLoading = false

    var body: some View {
        List {
            if posts.isEmpty && !isLoading {
                Text("Лента пуста")
                    .foregroundStyle(.secondary)
            }
            ForEach(posts, id: \.timelineID) { post in
                WallPostCard(
                    post: post,
                    author: authors.author(post)
                )
            }
        }
        .navigationTitle("Новости")
        .wallNavigation(posts: $posts)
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
            authors = WallAuthors()
            authors.add(result.response)
            posts = result.response?.items ?? []
        } catch { session.errorText = WallError.describe(error) }
    }

}

struct WatchAttachmentView: View {
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    let attachment: OVKAttachment

    var body: some View {
        if let photo = attachment.photo, photo.bestURL != nil {
            WallPhotoButton(photo: photo)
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
                    WatchCachedImage(url: previewURL) { image in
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
        } else if let document = attachment.doc {
            WallDocumentView(document: document)
        } else if let link = attachment.link,
                  let value = link.url,
                  let url = URL(string: value) {
            Link(link.title ?? value, destination: url)
                .font(.caption)
        }
    }
}

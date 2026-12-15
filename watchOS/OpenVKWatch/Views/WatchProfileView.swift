// OpenVK for Apple Watch
// Файл: WatchProfileView.swift
// Назначение: профиль пользователя/группы и чтение стены.

import SwiftUI

struct WatchCurrentProfileView: View {
    @EnvironmentObject private var session: WatchSessionStore

    var body: some View {
        Group {
            if let user = session.currentUser {
                WatchUserProfileView(user: user, isCurrentUser: true)
            } else {
                VStack(spacing: 10) {
                    WatchAvatar(url: nil, size: 54)
                    Text("Профиль не загружен")
                    Button("Обновить") {
                        Task { await session.loadCurrentUser() }
                    }
                }
            }
        }
        .navigationTitle("Профиль")
    }
}

struct WatchUserProfileView: View {
    @EnvironmentObject private var session: WatchSessionStore
    let user: OVKUser
    var isCurrentUser = false

    @State private var authors = WallAuthors()
    @State private var posts: [OVKWallPost] = []
    @State private var isLoading = false

    var body: some View {
        List {
            profileHeader

            Section("Стена") {
                if posts.isEmpty && !isLoading {
                    Text("Нет доступных записей")
                        .foregroundStyle(.secondary)
                }
                ForEach(posts, id: \.timelineID) { post in
                    WatchPostCard(
                        post: post,
                        author: authors.author(post, owner: .user(user)),
                        wallOwner: user.id,
                        likeAction: { await toggleLike(post) }
                    )
                }
            }
        }
        .navigationTitle(isCurrentUser ? "Мой профиль" : user.displayName)
        .wallNavigation()
        .refreshable { await loadWall() }
        .watchLoading(isLoading && posts.isEmpty)
        .task {
            if posts.isEmpty { await loadWall() }
        }
    }

    private var profileHeader: some View {
        VStack(spacing: 5) {
            WatchAvatar(url: user.avatarURL, size: 54)
            Text(user.displayName)
                .font(.headline)
                .multilineTextAlignment(.center)
            if let screenName = user.screenName {
                Text("@\(screenName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let status = user.status, !status.isEmpty {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func loadWall() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKExtendedList<OVKWallPost>> =
                try await session.client.method(
                    "Wall.get",
                    query: ["owner_id": String(user.id), "count": "20", "extended": "1"]
                )
            authors = WallAuthors()
            authors.add(result.response)
            posts = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let ownerId = post.wallOwner(user.id) else { return }
        do {
            let method = post.likes?.userLikes == 1 ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKFlexibleResult> =
                try await session.client.method(
                    method,
                    query: [
                        "type": "post",
                        "owner_id": String(ownerId),
                        "item_id": String(post.id)
                    ]
                )
            await loadWall()
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

struct WatchGroupProfileView: View {
    @EnvironmentObject private var session: WatchSessionStore
    let group: OVKGroup

    @State private var authors = WallAuthors()
    @State private var posts: [OVKWallPost] = []
    @State private var isLoading = false

    var body: some View {
        List {
            VStack(spacing: 5) {
                WatchAvatar(
                    url: group.avatarURL,
                    systemImage: "person.3.fill",
                    size: 54
                )
                Text(group.title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                if let screenName = group.screenName {
                    Text("@\(screenName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)

            Section("Записи") {
                if posts.isEmpty && !isLoading {
                    Text("Нет доступных записей")
                        .foregroundStyle(.secondary)
                }
                ForEach(posts, id: \.timelineID) { post in
                    WatchPostCard(
                        post: post,
                        author: authors.author(post, owner: .group(group)),
                        wallOwner: -group.id,
                        likeAction: { await toggleLike(post) }
                    )
                }
            }
        }
        .navigationTitle(group.title)
        .wallNavigation()
        .refreshable { await loadWall() }
        .watchLoading(isLoading && posts.isEmpty)
        .task {
            if posts.isEmpty { await loadWall() }
        }
    }

    private func loadWall() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKExtendedList<OVKWallPost>> =
                try await session.client.method(
                    "Wall.get",
                    query: ["owner_id": "-\(group.id)", "count": "20", "extended": "1"]
                )
            authors = WallAuthors()
            authors.add(result.response)
            posts = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let ownerId = post.wallOwner(-group.id) else { return }
        do {
            let method = post.likes?.userLikes == 1 ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKFlexibleResult> =
                try await session.client.method(
                    method,
                    query: [
                        "type": "post",
                        "owner_id": String(ownerId),
                        "item_id": String(post.id)
                    ]
                )
            await loadWall()
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

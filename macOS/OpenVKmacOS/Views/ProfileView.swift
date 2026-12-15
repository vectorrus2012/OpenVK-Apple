// OpenVK for macOS Tahoe
// Файл: ProfileView.swift
// Назначение: профиль пользователя/группы, стена и переходы в медиа.

import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        if let currentUser = session.currentUser {
            UserProfileView(user: currentUser, isCurrentUser: true)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { Task { await session.loadCurrentUser() } } label: { Image(systemName: "arrow.clockwise") }
                    }
                }
        } else {
            VStack(spacing: 16) {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(Color.ovkBlue)
                    .frame(width: 120, height: 120)
                Text("OpenVK")
                    .font(.title2).bold()
                Button("Обновить профиль") { Task { await session.loadCurrentUser() } }
                Spacer()
            }
            .padding()
        }
    }
}

struct UserProfileView: View {
    @EnvironmentObject private var session: SessionStore
    let user: OVKUser
    var isCurrentUser = false

    @State private var authors = WallAuthors()
    @State private var posts: [OVKWallPost] = []
    @State private var isLoading = false

    var body: some View {
        List {
            ProfileHeaderSection(
                avatarURL: user.avatarURL,
                placeholder: "person.crop.circle.fill",
                title: user.displayName,
                subtitle: user.screenName.map { "@\($0)" },
                status: user.status,
                externalURL: openVKURL(path: user.screenName ?? "id\(user.id)")
            )

            Section("Медиа") {
                NavigationLink {
                    AudioLibraryView(owner: .user(user.id, user.displayName))
                } label: {
                    Label("Аудио пользователя", systemImage: "music.note.list")
                }

                NavigationLink {
                    VideoLibraryView(owner: .user(user.id, user.displayName))
                } label: {
                    Label("Видео пользователя", systemImage: "play.rectangle")
                }
            }

            Section("Стена") {
                if isLoading && posts.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if posts.isEmpty {
                    Text("Постов пока нет или стена недоступна")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(posts, id: \.timelineID) { post in
                        PostCardView(
                            post: post,
                            author: authors.author(post, owner: .user(user)),
                            wallOwner: user.id,
                            likeAction: { await toggleLike(post) }
                        )
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle(isCurrentUser ? "Мой профиль" : user.displayName)
        .wallNavigation()
        .refreshable { await loadWall() }
        .task { if posts.isEmpty { await loadWall() } }
    }

    private func loadWall() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await session.client.method(
                "Wall.get",
                query: ["owner_id": "\(user.id)", "count": "30", "extended": "1"]
            )
            authors = WallAuthors()
            authors.add(response.response)
            posts = response.response?.items ?? []
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let owner = post.wallOwner(user.id) else { return }
        do {
            let liked = post.likes?.userLikes == 1
            let method = liked ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKCounters> = try await session.client.method(
                method,
                query: ["type": "post", "owner_id": "\(owner)", "item_id": "\(post.id)"]
            )
            await loadWall()
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func openVKURL(path: String) -> URL? {
        let scheme = session.client.useHTTPS ? "https" : "http"
        return URL(string: "\(scheme)://\(session.client.server)/\(path)")
    }
}

struct GroupProfileView: View {
    @EnvironmentObject private var session: SessionStore
    let group: OVKGroup

    @State private var authors = WallAuthors()
    @State private var posts: [OVKWallPost] = []
    @State private var isLoading = false

    var body: some View {
        List {
            ProfileHeaderSection(
                avatarURL: group.avatarURL,
                placeholder: "person.3.fill",
                title: group.title,
                subtitle: group.screenName.map { "@\($0)" },
                status: nil,
                externalURL: openVKURL(path: group.screenName ?? "club\(group.id)")
            )

            Section("Медиа") {
                NavigationLink {
                    AudioLibraryView(owner: .group(group.id, group.title))
                } label: {
                    Label("Аудио группы", systemImage: "music.note.list")
                }

                NavigationLink {
                    VideoLibraryView(owner: .group(group.id, group.title))
                } label: {
                    Label("Видео группы", systemImage: "play.rectangle")
                }
            }

            Section("Записи группы") {
                if isLoading && posts.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if posts.isEmpty {
                    Text("Записей пока нет или стена недоступна")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(posts, id: \.timelineID) { post in
                        PostCardView(
                            post: post,
                            author: authors.author(post, owner: .group(group)),
                            wallOwner: -group.id,
                            likeAction: { await toggleLike(post) }
                        )
                    }
                }
            }
        }
        .listStyle(.inset)
        .navigationTitle(group.title)
        .wallNavigation()
        .refreshable { await loadWall() }
        .task { if posts.isEmpty { await loadWall() } }
    }

    private func loadWall() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await session.client.method(
                "Wall.get",
                query: ["owner_id": "-\(group.id)", "count": "30", "extended": "1"]
            )
            authors = WallAuthors()
            authors.add(response.response)
            posts = response.response?.items ?? []
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let owner = post.wallOwner(-group.id) else { return }
        do {
            let liked = post.likes?.userLikes == 1
            let method = liked ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKCounters> = try await session.client.method(
                method,
                query: ["type": "post", "owner_id": "\(owner)", "item_id": "\(post.id)"]
            )
            await loadWall()
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func openVKURL(path: String) -> URL? {
        let scheme = session.client.useHTTPS ? "https" : "http"
        return URL(string: "\(scheme)://\(session.client.server)/\(path)")
    }
}

struct ProfileHeaderSection: View {
    let avatarURL: URL?
    let placeholder: String
    let title: String
    let subtitle: String?
    let status: String?
    let externalURL: URL?

    var body: some View {
        Section {
            VStack(spacing: 12) {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: placeholder)
                        .resizable()
                        .scaledToFit()
                        .padding(18)
                        .foregroundStyle(Color.ovkBlue)
                }
                .frame(width: 104, height: 104)
                .clipShape(Circle())

                VStack(spacing: 4) {
                    Text(title)
                        .font(.title3)
                        .fontWeight(.bold)
                        .multilineTextAlignment(.center)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let status, !status.isEmpty {
                        Text(status).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

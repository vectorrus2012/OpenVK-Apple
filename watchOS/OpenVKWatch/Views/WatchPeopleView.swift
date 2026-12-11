// OpenVK for Apple Watch
// Файл: WatchPeopleView.swift
// Назначение: друзья и поиск пользователей OpenVK.

import SwiftUI

struct WatchPeopleView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @State private var people: [OVKUser] = []
    @State private var query = ""
    @State private var isLoading = false

    var body: some View {
        List {
            Section {
                TextField("Поиск людей", text: $query)
                Button("Найти") {
                    Task { await searchOrLoad() }
                }
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ForEach(people) { user in
                NavigationLink {
                    WatchUserProfileView(user: user)
                } label: {
                    HStack(spacing: 7) {
                        WatchAvatar(url: user.avatarURL, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(user.displayName)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .lineLimit(2)
                            if let status = user.status, !status.isEmpty {
                                Text(status)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Друзья")
        .refreshable { await loadFriends() }
        .watchLoading(isLoading && people.isEmpty)
        .task {
            if people.isEmpty { await loadFriends() }
        }
    }

    private func searchOrLoad() async {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            await loadFriends()
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKUser>> =
                try await session.client.method(
                    "Users.search",
                    query: [
                        "q": value,
                        "fields": "photo_200,status,screen_name",
                        "count": "40"
                    ]
                )
            people = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }

    private func loadFriends() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKUser>> =
                try await session.client.method(
                    "Friends.get",
                    query: [
                        "fields": "first_name,last_name,photo_200,status,screen_name",
                        "count": "60"
                    ]
                )
            people = await hydrate(result.response?.items ?? [])
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }

    private func hydrate(_ users: [OVKUser]) async -> [OVKUser] {
        let ids = users
            .filter { $0.firstName == nil && $0.lastName == nil }
            .map(\.id)
        guard !ids.isEmpty else { return users }
        do {
            let result: OpenVKResponse<[OVKUser]> =
                try await session.client.method(
                    "Users.get",
                    query: [
                        "user_ids": ids.map(String.init).joined(separator: ","),
                        "fields": "photo_200,status,screen_name"
                    ]
                )
            let values = Dictionary(
                uniqueKeysWithValues: (result.response ?? []).map { ($0.id, $0) }
            )
            return users.map { values[$0.id] ?? $0 }
        } catch {
            return users
        }
    }
}

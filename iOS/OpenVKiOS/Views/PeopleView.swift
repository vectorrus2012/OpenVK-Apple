// OpenVK iOS 2.0
// Файл: PeopleView.swift
// Назначение: друзья, поиск пользователей и переход в профиль.

import SwiftUI

enum PeopleMode { case friends, search }

struct PeopleView: View {
    @EnvironmentObject private var session: SessionStore
    let mode: PeopleMode
    var ownerId: Int? = nil
    var followers = false
    @State private var people: [OVKUser] = []
    @State private var query = ""
    @State private var isSearching = false

    var body: some View {
        VStack(spacing: 0) {
            SearchBarView(
                text: $query,
                prompt: "Поиск людей",
                isLoading: isSearching,
                onSubmit: { Task { await searchOrLoadFriends() } },
                onClear: { Task { await loadFriends() } }
            )
            .padding(.horizontal)
            .padding(.vertical, 8)

            List(people) { user in
                NavigationLink {
                    UserProfileView(user: user)
                } label: {
                    HStack {
                        AsyncImage(url: user.avatarURL) { $0.resizable().scaledToFill() } placeholder: { Image(systemName: "person.crop.circle") }
                            .frame(width: 44, height: 44).clipShape(Circle())
                        VStack(alignment: .leading) {
                            Text(user.displayName).font(.headline)
                            if let status = user.status, !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await searchOrLoadFriends() }
        }
        .task { await loadFriends() }
    }

    private func loadFriends() async {
        isSearching = true
        defer { isSearching = false }
        do {
            // OpenVK иногда возвращает из Friends.get только ID друзей. После этого
            // отдельным Users.get подтягиваем имена, аватары и статусы, чтобы в списке
            // не отображались строки вида «Пользователь #123».
            var parameters = ["fields": "first_name,last_name,photo_200,status,screen_name", "count": "100"]
            if let ownerId { parameters["user_id"] = String(ownerId) }
            let response: OpenVKResponse<OVKList<OVKUser>> = try await session.client.method(
                followers ? "Users.getFollowers" : "Friends.get", query: parameters
            )
            people = await hydrateUsersIfNeeded(response.response?.items ?? [])
        } catch { session.errorText = OpenVKError.describe(error) }
    }

    private func searchOrLoadFriends() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { await loadFriends(); return }
        await search(trimmed)
    }

    private func search(_ text: String) async {
        isSearching = true
        defer { isSearching = false }
        do {
            let response: OpenVKResponse<OVKList<OVKUser>> = try await session.client.method(
                "Users.search",
                query: ["q": text, "fields": "photo_200,status,screen_name", "count": "100"]
            )
            people = await hydrateUsersIfNeeded(response.response?.items ?? [])
        } catch { session.errorText = OpenVKError.describe(error) }
    }

    private func hydrateUsersIfNeeded(_ users: [OVKUser]) async -> [OVKUser] {
        let idsNeedingNames = users.filter { $0.firstName == nil && $0.lastName == nil }.map(\.id)
        guard !idsNeedingNames.isEmpty else { return users }

        do {
            let response: OpenVKResponse<[OVKUser]> = try await session.client.method(
                "Users.get",
                query: [
                    "user_ids": idsNeedingNames.map(String.init).joined(separator: ","),
                    "fields": "first_name,last_name,photo_200,status,screen_name"
                ]
            )
            let hydrated = Dictionary(uniqueKeysWithValues: (response.response ?? []).map { ($0.id, $0) })
            return users.map { hydrated[$0.id] ?? $0 }
        } catch {
            // Если Users.get недоступен, оставляем исходный список, но не ломаем экран друзей.
            return users
        }
    }
}

struct SearchBarView: View {
    @Binding var text: String
    let prompt: String
    let isLoading: Bool
    let onSubmit: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(onSubmit)

            if isLoading {
                ProgressView().controlSize(.small)
            } else if !text.isEmpty {
                Button {
                    text = ""
                    onClear()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Button("Найти", action: onSubmit)
                .buttonStyle(.bordered)
                .disabled(isLoading)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

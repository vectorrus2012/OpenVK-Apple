// OpenVK iOS 2.0
// Файл: GroupsView.swift
// Назначение: группы, поиск сообществ и переход на страницу группы.

import SwiftUI

struct GroupsView: View {
    var ownerId: Int? = nil
    @EnvironmentObject private var session: SessionStore
    @State private var groups: [OVKGroup] = []
    @State private var query = ""
    @State private var isSearching = false

    var body: some View {
        VStack(spacing: 0) {
            SearchBarView(
                text: $query,
                prompt: "Поиск групп",
                isLoading: isSearching,
                onSubmit: { Task { await searchOrLoadGroups() } },
                onClear: { Task { await load() } }
            )
            .padding(.horizontal)
            .padding(.vertical, 8)

            List(groups) { group in
                NavigationLink {
                    GroupProfileView(group: group)
                } label: {
                    HStack {
                        AsyncImage(url: group.avatarURL) { $0.resizable().scaledToFill() } placeholder: { Image(systemName: "person.3") }
                            .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading) {
                            Text(group.title).font(.headline)
                            if let screen = group.screenName { Text("@\(screen)").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .refreshable { await searchOrLoadGroups() }
        }
        .task { await load() }
    }

    private func load() async {
        isSearching = true
        defer { isSearching = false }
        do {
            var parameters = ["extended": "1", "count": "100"]
            if let ownerId { parameters["user_id"] = String(ownerId) }
            let response: OpenVKResponse<OVKList<OVKGroup>> = try await session.client.method("Groups.get", query: parameters)
            groups = response.response?.items ?? []
        } catch { session.errorText = OpenVKError.describe(error) }
    }

    private func searchOrLoadGroups() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { await load(); return }
        await search(trimmed)
    }

    private func search(_ text: String) async {
        isSearching = true
        defer { isSearching = false }
        do {
            let response: OpenVKResponse<OVKList<OVKGroup>> = try await session.client.method("Groups.search", query: ["q": text, "count": "100"])
            groups = response.response?.items ?? []
        } catch { session.errorText = OpenVKError.describe(error) }
    }
}

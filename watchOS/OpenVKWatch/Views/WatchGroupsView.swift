// OpenVK for Apple Watch
// Файл: WatchGroupsView.swift
// Назначение: группы пользователя и поиск сообществ.

import SwiftUI

struct WatchGroupsView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @State private var groups: [OVKGroup] = []
    @State private var query = ""
    @State private var isLoading = false

    var body: some View {
        List {
            Section {
                TextField("Поиск групп", text: $query)
                Button("Найти") {
                    Task { await searchOrLoad() }
                }
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            ForEach(groups) { group in
                NavigationLink {
                    WatchGroupProfileView(group: group)
                } label: {
                    HStack(spacing: 7) {
                        WatchAvatar(
                            url: group.avatarURL,
                            systemImage: "person.3.fill",
                            size: 30
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.title)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .lineLimit(2)
                            if let screenName = group.screenName {
                                Text("@\(screenName)")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Группы")
        .refreshable { await load() }
        .watchLoading(isLoading && groups.isEmpty)
        .task {
            if groups.isEmpty { await load() }
        }
    }

    private func searchOrLoad() async {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            await load()
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKGroup>> =
                try await session.client.method(
                    "Groups.search",
                    query: ["q": value, "count": "40"]
                )
            groups = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKGroup>> =
                try await session.client.method(
                    "Groups.get",
                    query: ["extended": "1", "count": "60"]
                )
            groups = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

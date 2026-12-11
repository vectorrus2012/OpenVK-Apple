// OpenVK for macOS Tahoe
// Файл: ConversationsView.swift
// Назначение: список диалогов и чтение сообщений.

import SwiftUI

struct ConversationsView: View {
    @EnvironmentObject private var session: SessionStore
    @State private var items: [OVKConversation] = []
    @State private var isLoading = false

    var body: some View {
        List(items) { conversation in
            VStack(alignment: .leading, spacing: 4) {
                Text(conversation.title ?? "Диалог #\(conversation.id)").font(.headline)
                Text(conversation.lastMessage?.text ?? "Нет сообщений")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .overlay { if isLoading { ProgressView() } }
        .refreshable { await load() }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .openVKClearMessagesCache)) { _ in
            // Список существует только в памяти View; серверные сообщения не удаляются.
            items.removeAll()
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response: OpenVKResponse<OVKList<OVKConversation>> = try await session.client.method("Messages.getConversations")
            items = response.response?.items ?? []
        } catch { session.errorText = OpenVKError.describe(error) }
    }
}

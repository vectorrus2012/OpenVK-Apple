// OpenVK for Apple Watch
// Файл: WatchMessagesView.swift
// Назначение: список диалогов, история и отправка коротких сообщений.

import SwiftUI

struct WatchConversationsView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @State private var conversations: [OVKConversation] = []
    @State private var isLoading = false

    var body: some View {
        List {
            if conversations.isEmpty && !isLoading {
                Text("Диалоги не найдены")
                    .foregroundStyle(.secondary)
            }

            ForEach(conversations) { conversation in
                if let peerId = conversation.peerId {
                    NavigationLink {
                        WatchMessageThreadView(
                            peerId: peerId,
                            title: title(for: conversation)
                        )
                    } label: {
                        conversationRow(conversation)
                    }
                } else {
                    conversationRow(conversation)
                        .opacity(0.6)
                }
            }
        }
        .navigationTitle("Сообщения")
        .refreshable { await load() }
        .watchLoading(isLoading && conversations.isEmpty)
        .task {
            if conversations.isEmpty { await load() }
        }
    }

    private func conversationRow(_ conversation: OVKConversation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title(for: conversation))
                .font(.caption)
                .fontWeight(.semibold)
                .lineLimit(1)
            Text(conversation.lastMessage?.text ?? "Нет сообщений")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    private func title(for conversation: OVKConversation) -> String {
        conversation.title ?? "Диалог #\(conversation.peerId ?? conversation.id)"
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKConversation>> =
                try await session.client.method(
                    "Messages.getConversations",
                    query: ["count": "40"]
                )
            conversations = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

struct WatchMessageThreadView: View {
    @EnvironmentObject private var session: WatchSessionStore
    let peerId: Int
    let title: String

    @State private var messages: [OVKMessage] = []
    @State private var text = ""
    @State private var isLoading = false
    @State private var isSending = false

    var body: some View {
        List {
            ForEach(messages) { message in
                messageBubble(message)
            }

            Section("Ответ") {
                TextField("Сообщение", text: $text, axis: .vertical)
                    .lineLimit(2...5)
                Button {
                    Task { await send() }
                } label: {
                    if isSending {
                        ProgressView()
                    } else {
                        Label("Отправить", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.openVKBlue)
                .disabled(
                    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || isSending
                )
            }
        }
        .navigationTitle(title)
        .refreshable { await load() }
        .watchLoading(isLoading && messages.isEmpty)
        .task {
            if messages.isEmpty { await load() }
        }
    }

    private func messageBubble(_ message: OVKMessage) -> some View {
        let isOutgoing = message.fromId == session.currentUser?.id
        return VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 2) {
            Text(message.text?.isEmpty == false ? message.text! : "Сообщение без текста")
                .font(.caption)
                .padding(6)
                .background(
                    isOutgoing ? Color.openVKBlue : Color.gray.opacity(0.25),
                    in: RoundedRectangle(cornerRadius: 9)
                )
                .foregroundStyle(isOutgoing ? Color.white : Color.primary)
            if let date = message.date {
                Text(date, style: .time)
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: isOutgoing ? .trailing : .leading)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKMessage>> =
                try await session.client.method(
                    "Messages.getHistory",
                    query: ["peer_id": String(peerId), "count": "40"]
                )
            messages = (result.response?.items ?? []).sorted {
                ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
            }
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }

    private func send() async {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        do {
            let randomId = Int.random(in: 1...Int.max)
            let _: OpenVKResponse<OVKFlexibleResult> =
                try await session.client.postMethod(
                    "Messages.send",
                    form: [
                        "peer_id": String(peerId),
                        "message": value,
                        "random_id": String(randomId)
                    ]
                )
            text = ""
            await load()
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

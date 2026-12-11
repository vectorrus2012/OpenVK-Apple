// OpenVK for Apple Watch
// Файл: WatchNewPostView.swift
// Назначение: создание текстовой записи на стене с часов.

import SwiftUI

struct WatchNewPostView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isPublishing = false
    @State private var published = false

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        List {
            Section("Текст записи") {
                TextField("Что нового?", text: $text, axis: .vertical)
                    .lineLimit(4...10)
            }

            Section {
                Button {
                    Task { await publish() }
                } label: {
                    if isPublishing {
                        ProgressView()
                    } else {
                        Label("Опубликовать", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.openVKBlue)
                .disabled(trimmedText.isEmpty || isPublishing)
            }

            if published {
                Label("Запись опубликована", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            Text("Фото, видео и файлы прикрепляются из iOS/macOS-версии. На часах доступна быстрая текстовая публикация.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .navigationTitle("Новый пост")
    }

    private func publish() async {
        guard !trimmedText.isEmpty else { return }
        isPublishing = true
        published = false
        defer { isPublishing = false }
        do {
            var form = ["message": trimmedText]
            if let id = session.currentUser?.id {
                form["owner_id"] = String(id)
            }
            let result: OpenVKResponse<OVKFlexibleResult> =
                try await session.client.postMethod("Wall.post", form: form)
            guard result.response?.success == true else {
                throw OpenVKWatchError.invalidResponse
            }
            text = ""
            published = true
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

// OpenVK for Apple Watch
// Файл: WatchSettingsView.swift
// Назначение: ошибки, сетевой кэш, сервер и выход из аккаунта.

import SwiftUI

struct WatchSettingsView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    @EnvironmentObject private var audioCache: WatchAudioCacheManager
    @ObservedObject private var phoneRelay = WatchPhoneRelay.shared
    @AppStorage("ovk.watch.showErrors") private var showErrors = true
    @AppStorage("ovk.watch.usePhoneRelay") private var usePhoneRelay = true
    @AppStorage("ovk.watch.directFallback") private var directFallback = true
    @State private var cacheMessage: String?

    var body: some View {
        List {
            Section("Ошибки") {
                Toggle("Показывать", isOn: $showErrors)
                    .onChange(of: showErrors) { _, value in
                        guard !value else { return }
                        session.clearVisibleError()
                        audioPlayer.errorText = nil
                        audioCache.errorText = nil
                    }
                Text("Сетевые операции продолжат выполняться, даже если предупреждения скрыты.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("iPhone и VPN") {
                Toggle("Через iPhone", isOn: $usePhoneRelay)
                    .onChange(of: usePhoneRelay) { _, value in
                        if value {
                            Task { await session.refreshPhoneSession() }
                        }
                    }
                Toggle("Прямой резерв", isOn: $directFallback)
                    .disabled(!usePhoneRelay)

                Button {
                    Task { await session.refreshPhoneSession() }
                } label: {
                    if session.isCheckingPhone {
                        ProgressView()
                    } else {
                        Label("Проверить iPhone", systemImage: "iphone.and.arrow.forward")
                    }
                }
                .disabled(!usePhoneRelay || session.isCheckingPhone)

                Text(session.phoneRelayMessage)
                    .font(.caption2)
                    .foregroundStyle(
                        session.phoneRelayAuthorized ? Color.green : Color.secondary
                    )

                Text(phoneRelay.isReachable ? "iPhone доступен сейчас" : "iPhone будет разбужен при запросе")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text("API-запрос выполняется на iPhone и использует его VPN. Токен на часы не передаётся.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Сеть") {
                Toggle("HTTPS", isOn: $session.useHTTPS)
                Text(session.server)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    URLCache.shared.removeAllCachedResponses()
                    cacheMessage = "Кэш очищен"
                } label: {
                    Label("Очистить кэш", systemImage: "trash")
                }
                if let cacheMessage {
                    Label(cacheMessage, systemImage: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }

            Section("Офлайн-аудио") {
                HStack {
                    Text("Записей")
                    Spacer()
                    Text(String(audioCache.cachedTracks.count))
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Размер")
                    Spacer()
                    Text(Self.byteCount(audioCache.cacheSizeBytes))
                        .foregroundStyle(.secondary)
                }
                Button(role: .destructive) {
                    do {
                        audioPlayer.stop()
                        try audioCache.clearCache()
                        cacheMessage = "Офлайн-аудио удалено"
                    } catch {
                        audioCache.errorText = "Не удалось очистить аудиокэш: \(error.localizedDescription)"
                    }
                } label: {
                    Label("Удалить всё аудио", systemImage: "music.note.slash")
                }
                .disabled(audioCache.cachedTracks.isEmpty)
                Text("Файлы хранятся на Apple Watch и доступны без интернета и iPhone.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Аккаунт") {
                Button("Выйти", role: .destructive) {
                    audioPlayer.stop()
                    session.signOut()
                }
            }

            Section("О приложении") {
                Text("OpenVK для Apple Watch")
                Text("watchOS 10+ · версия 1.0")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Настройки")
    }

    private static func byteCount(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: value)
    }
}

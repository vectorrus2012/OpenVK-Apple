// OpenVK Apple
// Файл: SettingsView.swift
// Назначение: настройки интерфейса, показа ошибок и управления локальными кэшами.

import SwiftUI

private enum CacheClearTarget: String, Identifiable {
    case all, audio, video, images, webVideo, messages, temporaryFiles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Очистить весь кэш?"
        case .audio: return "Очистить кэш аудио?"
        case .video: return "Очистить кэш видео?"
        case .images: return "Очистить кэш фото?"
        case .webVideo: return "Очистить кэш внешнего видео?"
        case .messages: return "Очистить кэш сообщений?"
        case .temporaryFiles: return "Удалить временные файлы?"
        }
    }

    var successMessage: String {
        switch self {
        case .all: return "Весь кэш приложения очищен."
        case .audio: return "Кэш аудио очищен."
        case .video: return "Кэш видео очищен."
        case .images: return "Кэш фото и сетевых изображений очищен."
        case .webVideo: return "Кэш внешнего видео очищен."
        case .messages: return "Список сообщений в памяти очищен."
        case .temporaryFiles: return "Временные файлы загрузки удалены."
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var audioCache: AudioCacheManager
    @EnvironmentObject private var videoCache: VideoCacheManager
    @ObservedObject private var watchRelay = WatchRelayManager.shared

    @AppStorage("ovk.theme") private var theme: String = "light"
    @AppStorage("ovk.showErrors") private var showErrors = true
    @AppStorage("ovk.pinManagedGroups") private var pinManagedGroups = false

    @State private var pendingCacheTarget: CacheClearTarget?
    @State private var isClearConfirmationPresented = false
    @State private var isClearingCache = false
    @State private var cacheMessage: String?
    @State private var cacheRevision = 0

    private var isDarkTheme: Binding<Bool> {
        Binding(
            get: { theme == "dark" },
            set: { theme = $0 ? "dark" : "light" }
        )
    }

    private var networkCacheSizeBytes: Int64 {
        _ = cacheRevision
        return OpenVKCacheMaintenance.networkCacheSizeBytes
    }

    private var temporaryFilesSizeBytes: Int64 {
        _ = cacheRevision
        return OpenVKCacheMaintenance.temporaryFilesSizeBytes
    }

    private var totalKnownCacheSizeBytes: Int64 {
        audioCache.cacheSizeBytes
            + videoCache.cacheSizeBytes
            + networkCacheSizeBytes
            + temporaryFilesSizeBytes
    }

    var body: some View {
        Form {
            Section("Интерфейс") {
                Toggle("Тёмная тема", isOn: isDarkTheme)
                Text(theme == "dark" ? "Включена тёмная тема." : "Включена светлая тема.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Сообщества") {
                Toggle("Закреплять группы, которыми я управляю", isOn: $pinManagedGroups)
            }

            Section("Сообщения об ошибках") {
                Toggle("Показывать сообщения об ошибках", isOn: $showErrors)
                    .onChange(of: showErrors) { value in
                        guard !value else { return }
                        // Скрываем уже показанные ошибки и не даём старому сообщению
                        // появиться снова после включения настройки.
                        session.errorText = nil
                        audioCache.errorText = nil
                        videoCache.errorText = nil
                        cacheMessage = nil
                    }
                Text("Если выключить настройку, операции продолжат выполняться, но приложение не будет показывать предупреждения API, сети и медиазагрузки. Их можно снова включить в любой момент.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Apple Watch и VPN") {
                cacheInfoRow(
                    "Часы",
                    value: watchRelay.isPaired ? "Связаны" : "Не связаны"
                )
                cacheInfoRow(
                    "Приложение",
                    value: watchRelay.isWatchAppInstalled ? "Установлено" : "Не установлено"
                )
                cacheInfoRow(
                    "Связь сейчас",
                    value: watchRelay.isReachable ? "Доступна" : "Ожидает запроса"
                )

                Button {
                    watchRelay.refreshStatus()
                } label: {
                    Label("Обновить статус", systemImage: "applewatch")
                }

                Text("Когда на часах включён режим «Через iPhone», запрос выполняется этим приложением и использует активный VPN телефона. OpenVK на iPhone может быть разбужен сообщением с часов.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if let error = watchRelay.lastError, !error.isEmpty {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Кэш") {
                // Группы оставляют ViewBuilder совместимым с iOS 15, где один
                // контейнер может иметь не более десяти непосредственных дочерних View.
                Group {
                    cacheInfoRow("Известный объём", value: byteCount(totalKnownCacheSizeBytes))
                    cacheButton("Очистить весь кэш", systemImage: "trash", target: .all)
                }
                Group {
                    cacheInfoRow("Аудио", value: byteCount(audioCache.cacheSizeBytes))
                    cacheButton("Очистить аудио", systemImage: "music.note", target: .audio)
                }
                Group {
                    cacheInfoRow("Видео", value: byteCount(videoCache.cacheSizeBytes))
                    cacheButton("Очистить видео", systemImage: "film", target: .video)
                }
                Group {
                    cacheInfoRow("Фото и сетевые изображения", value: byteCount(networkCacheSizeBytes))
                    cacheButton("Очистить фото", systemImage: "photo", target: .images)
                }
                Group {
                    cacheInfoRow("Внешнее видео", value: "WebKit")
                    cacheButton("Очистить внешнее видео", systemImage: "globe", target: .webVideo)
                }
                Group {
                    cacheInfoRow("Сообщения", value: "В памяти")
                    cacheButton("Очистить сообщения", systemImage: "message", target: .messages)
                }
                Group {
                    cacheInfoRow("Временные файлы", value: byteCount(temporaryFilesSizeBytes))
                    cacheButton("Удалить временные файлы", systemImage: "doc.badge.minus", target: .temporaryFiles)
                }

                if isClearingCache {
                    HStack {
                        ProgressView()
                        Text("Очистка…")
                    }
                } else if let cacheMessage {
                    Label(cacheMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }

                Text("Очистка не удаляет аккаунт, токен, настройки или сообщения с сервера. Для фото используется общий сетевой кэш приложения; сообщения очищаются только из открытого списка и загрузятся снова при обновлении.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Инстанс") {
                Text(session.server.isEmpty ? "api.openvk.org" : session.server)
                Toggle("HTTPS", isOn: $session.useHTTPS)
                    .onChange(of: session.useHTTPS) { value in
                        UserDefaults.standard.set(value, forKey: "ovk.useHTTPS")
                    }
            }

            Section("Аккаунт") {
                Button("Выйти", role: .destructive) { session.signOut() }
            }

            Section("О приложении") {
#if os(macOS)
                Text("OpenVK для macOS Tahoe")
#else
                Text("OpenVK iOS 2.0")
#endif
                Text("Создано на основе OpenVK Android Legacy. Лицензия: AGPL-3.0.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .compatibleScrollContentBackgroundHidden()
        .background(Color.legacyBackground)
        .onAppear { watchRelay.refreshStatus() }
        .confirmationDialog(
            pendingCacheTarget?.title ?? "Очистить кэш?",
            isPresented: $isClearConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Очистить", role: .destructive) {
                guard let target = pendingCacheTarget else { return }
                Task { await clearCache(target) }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Удалённые данные при необходимости будут загружены заново.")
        }
    }

    private func cacheButton(
        _ title: String,
        systemImage: String,
        target: CacheClearTarget
    ) -> some View {
        Button(role: .destructive) {
            pendingCacheTarget = target
            isClearConfirmationPresented = true
        } label: {
            Label(title, systemImage: systemImage)
        }
        .disabled(isClearingCache)
    }

    /// Аналог LabeledContent, доступный на iOS 15.5.
    private func cacheInfoRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
        }
    }

    @MainActor
    private func clearCache(_ target: CacheClearTarget) async {
        isClearingCache = true
        cacheMessage = nil
        defer {
            isClearingCache = false
            pendingCacheTarget = nil
            cacheRevision += 1
        }

        do {
            switch target {
            case .all: try await clearAllCaches()
            case .audio: try audioCache.clearCache()
            case .video: try videoCache.clearCache()
            case .images: OpenVKCacheMaintenance.clearImagesAndNetworkCache()
            case .webVideo: await OpenVKCacheMaintenance.clearWebVideoCache()
            case .messages: OpenVKCacheMaintenance.clearMessagesCache()
            case .temporaryFiles: try OpenVKCacheMaintenance.clearTemporaryFiles()
            }
            cacheMessage = target.successMessage
        } catch {
            if showErrors {
                session.errorText = "Не удалось очистить кэш: \(OpenVKError.describe(error))"
            }
        }
    }

    /// При полной очистке пробуем каждую категорию, даже если одна из них дала
    /// ошибку, а затем показываем первую найденную причину.
    @MainActor
    private func clearAllCaches() async throws {
        var firstError: Error?

        do { try audioCache.clearCache() }
        catch { firstError = error }

        do { try videoCache.clearCache() }
        catch { if firstError == nil { firstError = error } }

        OpenVKCacheMaintenance.clearImagesAndNetworkCache()
        await OpenVKCacheMaintenance.clearWebVideoCache()
        OpenVKCacheMaintenance.clearMessagesCache()

        do { try OpenVKCacheMaintenance.clearTemporaryFiles() }
        catch { if firstError == nil { firstError = error } }

        if let firstError { throw firstError }
    }

    private func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

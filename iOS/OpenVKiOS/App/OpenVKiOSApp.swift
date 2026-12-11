// OpenVK iOS 2.0
// Файл: OpenVKiOSApp.swift
// Назначение: точка входа приложения, подключает глобальные менеджеры сессии, аудио и кэша.

import SwiftUI

@main
struct OpenVKiOSApp: App {
    @StateObject private var session = SessionStore()
    @StateObject private var audioPlayer = AudioPlaybackManager()
    @StateObject private var audioCache = AudioCacheManager()
    @StateObject private var videoCache = VideoCacheManager()

    init() {
        // Активируем companion-канал до построения UI: сообщение с часов может
        // разбудить iOS-приложение в фоне для выполнения запроса через VPN.
        WatchRelayManager.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(audioPlayer)
                .environmentObject(audioCache)
                .environmentObject(videoCache)
        }
    }
}

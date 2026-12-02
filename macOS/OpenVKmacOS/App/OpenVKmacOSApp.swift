// OpenVK for macOS Tahoe
// Файл: OpenVKmacOSApp.swift
// Назначение: нативная точка входа macOS, подключает глобальные менеджеры и задаёт размер окна.

import SwiftUI

@main
struct OpenVKmacOSApp: App {
    @StateObject private var session = SessionStore()
    @StateObject private var audioPlayer = AudioPlaybackManager()
    @StateObject private var audioCache = AudioCacheManager()
    @StateObject private var videoCache = VideoCacheManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(session)
                .environmentObject(audioPlayer)
                .environmentObject(audioCache)
                .environmentObject(videoCache)
        }
        // Окно остаётся полностью изменяемым по размеру, а стартовое значение удобно
        // для боковой навигации на настольном экране.
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
    }
}

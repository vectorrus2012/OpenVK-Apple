// OpenVK for Apple Watch
// Файл: OpenVKWatchApp.swift
// Назначение: точка входа самостоятельного watchOS-приложения.

import SwiftUI

@main
struct OpenVKWatchApp: App {
    @StateObject private var session = WatchSessionStore()
    @StateObject private var audioPlayer = WatchAudioPlayer()
    @StateObject private var audioCache = WatchAudioCacheManager.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(session)
                .environmentObject(audioPlayer)
                .environmentObject(audioCache)
                .tint(.openVKBlue)
        }
    }
}

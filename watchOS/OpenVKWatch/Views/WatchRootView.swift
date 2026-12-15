// OpenVK for Apple Watch
// Файл: WatchRootView.swift
// Назначение: переключение между входом и основным интерфейсом, общий alert ошибок.

import SwiftUI

struct WatchRootView: View {
    @ObservedObject private var relay = WatchPhoneRelay.shared
    @EnvironmentObject private var session: WatchSessionStore
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    @EnvironmentObject private var audioCache: WatchAudioCacheManager
    @AppStorage("ovk.watch.showErrors") private var showErrors = true

    var body: some View {
        Group {
            if session.canBrowse {
                WatchMainMenuView()
                    .id(session.client.cacheScope)
            } else {
                WatchLoginView()
            }
        }
        .task(id: session.usePhoneRelay) { await session.refresh() }
        .onChange(of: relay.isReachable) { _, reachable in
            guard session.usePhoneRelay && reachable && session.canBrowse else { return }
            Task { await session.refreshPhoneSession() }
        }
        .alert("OpenVK", isPresented: errorBinding) {
            Button("OK", role: .cancel) {
                session.clearVisibleError()
                audioPlayer.errorText = nil
                audioCache.errorText = nil
            }
        } message: {
            Text(session.errorText ?? audioPlayer.errorText ?? audioCache.errorText ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: {
                showErrors && (
                    session.errorText != nil
                        || audioPlayer.errorText != nil
                        || audioCache.errorText != nil
                )
            },
            set: { value in
                if !value {
                    session.clearVisibleError()
                    audioPlayer.errorText = nil
                    audioCache.errorText = nil
                }
            }
        )
    }
}

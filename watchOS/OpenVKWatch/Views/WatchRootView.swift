// OpenVK for Apple Watch
// Файл: WatchRootView.swift
// Назначение: переключение между входом и основным интерфейсом, общий alert ошибок.

import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    @EnvironmentObject private var audioCache: WatchAudioCacheManager
    @AppStorage("ovk.watch.showErrors") private var showErrors = true

    var body: some View {
        Group {
            if session.isAuthorized {
                WatchMainMenuView()
            } else if !audioCache.cachedTracks.isEmpty {
                // Каталог хранится на самих часах: отсутствие iPhone/интернета
                // не должно закрывать уже загруженную музыку экраном входа.
                NavigationStack {
                    WatchOfflineAudioView()
                        .toolbar {
                            NavigationLink {
                                WatchLoginView()
                            } label: {
                                Image(systemName: "person.crop.circle.badge.plus")
                            }
                        }
                }
            } else {
                WatchLoginView()
            }
        }
        .task {
            await session.refreshPhoneSession()
            if session.isAuthorized && session.currentUser == nil {
                await session.loadCurrentUser()
            }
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

// OpenVK for Apple Watch
// Файл: WatchMainMenuView.swift
// Назначение: компактная навигация, повторяющая основные разделы iOS-клиента.

import SwiftUI

struct WatchMainMenuView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer

    var body: some View {
        NavigationStack {
            List {
                NavigationLink { WatchCurrentProfileView() } label: { profileHeader }
                    .listRowBackground(Color.clear)

                if session.showingSavedData {
                    Label("Сохранённые данные", systemImage: "icloud.slash")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                menuLink("Офлайн-аудио", icon: "arrow.down.circle") {
                    WatchOfflineAudioView()
                }

                if let audio = audioPlayer.currentAudio {
                    Section("Сейчас играет") {
                        HStack(spacing: 5) {
                            NavigationLink {
                                WatchNowPlayingView()
                            } label: {
                                Label(audio.displayTitle, systemImage: "music.note")
                                    .lineLimit(2)
                            }
                            Button {
                                audioPlayer.toggleCurrent()
                            } label: {
                                Image(systemName: audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section {
                    menuLink("Новости", icon: "newspaper.fill") {
                        WatchFeedView()
                    }
                    menuLink("Новый пост", icon: "square.and.pencil") {
                        WatchNewPostView()
                    }
                    menuLink("Сообщения", icon: "message.fill") {
                        WatchConversationsView()
                    }
                    menuLink("Друзья", icon: "person.2.fill") {
                        MyPeople { WatchPeopleView() }
                    }
                    menuLink("Группы", icon: "person.3.fill") {
                        WatchGroupsView()
                    }
                }

                Section("Медиа") {
                    menuLink("Аудио", icon: "music.note.list") {
                        WatchAudioLibraryView()
                    }
                    menuLink("Фотографии", icon: "photo.on.rectangle") {
                        WatchPhotosView()
                    }
                    menuLink("Видео", icon: "play.rectangle.fill") {
                        WatchVideosView()
                    }
                }

                Section {
                    menuLink("Мой профиль", icon: "person.crop.circle.fill") {
                        WatchCurrentProfileView()
                    }
                    menuLink("Настройки", icon: "gearshape.fill") {
                        WatchSettingsView()
                    }
                }
            }
            .navigationTitle("OpenVK")
            .refreshable { await session.refresh() }
        }
    }

    private var profileHeader: some View {
        HStack(spacing: 8) {
            WatchAvatar(url: session.currentUser?.avatarURL, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.currentUser?.displayName ?? "OpenVK")
                    .font(.subheadline.bold())
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Text(session.server)
                    .font(.system(size: 11))
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func menuLink<Destination: View>(
        _ title: String,
        icon: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            Label(title, systemImage: icon)
                .foregroundStyle(Color.primary)
        }
    }
}

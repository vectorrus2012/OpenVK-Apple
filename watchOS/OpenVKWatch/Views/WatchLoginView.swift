// OpenVK for Apple Watch
// Файл: WatchLoginView.swift
// Назначение: самостоятельная авторизация OpenVK с диктовкой или Scribble.

import SwiftUI

struct WatchLoginView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @EnvironmentObject private var audioCache: WatchAudioCacheManager
    @State private var server = "api.openvk.org"
    @State private var username = ""
    @State private var password = ""
    @State private var code = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: "applewatch")
                        .font(.system(size: 34))
                        .foregroundStyle(Color.openVKBlue)
                    Text("OpenVK")
                        .font(.headline)
                    if !audioCache.cachedTracks.isEmpty {
                        NavigationLink { WatchOfflineAudioView() } label: {
                            Label("Офлайн-аудио", systemImage: "music.note")
                        }
                    }
                    WatchConnectionPicker()
                    if session.usePhoneRelay {
                        Group {
                            Button {
                                Task { await session.refreshPhoneSession() }
                            } label: {
                                if session.isCheckingPhone {
                                    ProgressView()
                                } else {
                                    Label("Получить с iPhone", systemImage: "iphone")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.openVKBlue)

                            Text(session.phoneRelayMessage)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .disabled(session.isCheckingPhone)
                    } else {
                        TextField("Сервер", text: $server)
                            .textInputAutocapitalization(.never)
                        TextField("Логин", text: $username)
                            .textInputAutocapitalization(.never)
                        SecureField("Пароль", text: $password)
                        TextField("Код 2FA, если нужен", text: $code)

                        Toggle("HTTPS", isOn: $session.useHTTPS)

                        Button {
                            Task {
                                await session.signIn(
                                    server: server,
                                    username: username,
                                    password: password,
                                    code: code.isEmpty ? nil : code
                                )
                            }
                        } label: {
                            if session.isLoading {
                                ProgressView()
                            } else {
                                Label("Войти", systemImage: "arrow.right.circle.fill")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.openVKBlue)
                        .disabled(session.isLoading || username.isEmpty || password.isEmpty)
                    }
                }
                .padding(.horizontal, 4)
            }
            .navigationTitle("OpenVK")
            .onAppear { server = session.server }
            .onChange(of: session.usePhoneRelay) { _, _ in
                server = session.server
                password = ""
                code = ""
            }
        }
    }
}

struct WatchConnectionPicker: View {
    @EnvironmentObject private var session: WatchSessionStore

    var body: some View {
        Picker("Подключение", selection: Binding(
            get: { session.usePhoneRelay },
            set: { session.switchConnection(toPhone: $0) }
        )) {
            Text("iPhone (VPN)").tag(true)
            Text("Apple Watch").tag(false)
        }
        .pickerStyle(.navigationLink)
        .disabled(session.isLoading)
    }
}

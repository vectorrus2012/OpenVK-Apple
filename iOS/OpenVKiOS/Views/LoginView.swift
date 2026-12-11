// OpenVK iOS 2.0
// Файл: LoginView.swift
// Назначение: форма входа, выбор сервера и HTTPS.

import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var session: SessionStore
    @ObservedObject private var connectivity = ConnectivityMonitor.shared
    @AppStorage("ovk.showErrors") private var showErrors = true
    @State private var server = "api.openvk.org"
    @State private var username = ""
    @State private var password = ""
    @State private var twoFA = ""

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack {
                        Image(systemName: connectivity.isConnected ? "wifi" : "wifi.slash")
                        Text(connectivity.connectionDescription)
                    }
                    .font(.footnote)
                    .foregroundColor(connectivity.isConnected ? Color.secondary : Color.red)

                    Text("Клиент работает только с инстансами OpenVK и не совместим с VK/VKontakte.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextField("Сервер", text: $server)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    Toggle("HTTPS", isOn: $session.useHTTPS)

                    Button("Проверить подключение") {
                        Task { await session.testConnection(server: server) }
                    }
                    .disabled(server.isEmpty || session.isLoading || !connectivity.isConnected)
                } header: { Text("Инстанс") }

                Section {
                    TextField("Логин или email", text: $username)
                        .textInputAutocapitalization(.never)
                    SecureField("Пароль", text: $password)
                    TextField("2FA код, если требуется", text: $twoFA)
                        .textInputAutocapitalization(.never)
                } header: { Text("Авторизация") }

                if showErrors, let error = session.errorText, !error.isEmpty {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }

                Button {
                    Task { await session.signIn(server: server, username: username, password: password, code: twoFA.isEmpty ? nil : twoFA) }
                } label: {
                    if session.isLoading { ProgressView() } else { Text("Войти") }
                }
                .disabled(username.isEmpty || password.isEmpty || server.isEmpty || session.isLoading || !connectivity.isConnected)
            }
            .navigationTitle("OpenVK 2.0")
        }
    }
}

// OpenVK iOS 2.0
// Файл: SettingsView.swift
// Назначение: настройки темы, сервера и выхода из аккаунта.

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var session: SessionStore
    @AppStorage("ovk.theme") private var theme: String = "light"

    private var isDarkTheme: Binding<Bool> {
        Binding(
            get: { theme == "dark" },
            set: { theme = $0 ? "dark" : "light" }
        )
    }

    var body: some View {
        Form {
            Section("Интерфейс") {
                Toggle("Тёмная тема", isOn: isDarkTheme)
                Text(theme == "dark" ? "Включена тёмная тема." : "Включена светлая тема.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Инстанс") {
                Text(session.server.isEmpty ? "api.openvk.org" : session.server)
                Toggle("HTTPS", isOn: $session.useHTTPS)
                    .onChange(of: session.useHTTPS) { value in UserDefaults.standard.set(value, forKey: "ovk.useHTTPS") }
            }

            Section("Аккаунт") {
                Button("Выйти", role: .destructive) { session.signOut() }
            }

            Section("О приложении") {
                Text("OpenVK iOS 2.0")
                Text("Интерфейс переработан по концептам VK App 2.0: синяя верхняя панель, выдвигающееся боковое меню, компактные списки аудио/видео/групп.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Создано на основе OpenVK Android Legacy. Лицензия: AGPL-3.0.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .compatibleScrollContentBackgroundHidden()
        .background(Color.legacyBackground)
    }
}

// OpenVK for macOS Tahoe
// Файл: RootView.swift
// Назначение: переключает экран входа и основной интерфейс.

import SwiftUI

struct RootView: View {
    @EnvironmentObject private var session: SessionStore
    @AppStorage("ovk.theme") private var theme: String = "light"
    @AppStorage("ovk.showErrors") private var showErrors = true

    var body: some View {
        Group {
            if session.isAuthorized {
                MainShellView()
                    .task { await session.loadCurrentUser() }
            } else {
                LoginView()
            }
        }
        .preferredColorScheme(theme == "dark" ? .dark : .light)
        .alert("Ошибка", isPresented: Binding(get: { showErrors && session.errorText != nil }, set: { if !$0 { session.errorText = nil } })) {
            Button("OK", role: .cancel) { session.errorText = nil }
        } message: { Text(session.errorText ?? "") }
    }
}

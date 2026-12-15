// OpenVK for Apple Watch
// Файл: WatchGroupsView.swift
// Назначение: группы пользователя и поиск сообществ.

import SwiftUI

struct WatchGroupsView: View {
    var body: some View {
        CommunityDirectory(owner: nil).navigationTitle("Группы")
    }
}

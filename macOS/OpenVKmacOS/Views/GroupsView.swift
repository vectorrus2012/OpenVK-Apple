// OpenVK for macOS Tahoe
// Файл: GroupsView.swift
// Назначение: группы, поиск сообществ и переход на страницу группы.

import SwiftUI

struct GroupsView: View {
    var ownerId: Int? = nil
    var body: some View { CommunityDirectory(owner: ownerId) }
}

// OpenVK for Apple Watch
// Файл: WatchTheme.swift
// Назначение: общие цвета и компактные компоненты в стиле iOS-клиента.

import SwiftUI

extension Color {
    static let openVKBlue = Color(red: 0.22, green: 0.49, blue: 0.73)
}

struct WatchAvatar: View {
    let url: URL?
    var systemImage = "person.crop.circle.fill"
    var size: CGFloat = 34

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: systemImage)
                        .foregroundStyle(Color.openVKBlue)
                }
            } else {
                Image(systemName: systemImage)
                    .foregroundStyle(Color.openVKBlue)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct WatchLoadingOverlay: ViewModifier {
    let isLoading: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if isLoading {
                ProgressView()
                    .padding(10)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
    }
}

extension View {
    func watchLoading(_ isLoading: Bool) -> some View {
        modifier(WatchLoadingOverlay(isLoading: isLoading))
    }
}

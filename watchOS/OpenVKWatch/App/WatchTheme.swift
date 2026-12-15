// OpenVK for Apple Watch
// Файл: WatchTheme.swift
// Назначение: общие цвета и компактные компоненты в стиле iOS-клиента.

import SwiftUI
import ImageIO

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
                WatchCachedImage(url: url) { image in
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
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .fixedSize()
                    .allowsHitTesting(false)
                    .accessibilityLabel("Загрузка")
            }
        }
    }
}

extension View {
    func watchLoading(_ isLoading: Bool) -> some View {
        modifier(WatchLoadingOverlay(isLoading: isLoading))
    }
}

/// Каталог API содержит ссылки. Для просмотра без сети сохраняем отдельно
/// уменьшенные копии уже показанных картинок, размером до 400 пикселей.
struct WatchCachedImage<Content: View, Placeholder: View>: View {
    @EnvironmentObject private var session: WatchSessionStore
    let url: URL
    @ViewBuilder var content: (Image) -> Content
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image { content(Image(uiImage: image)) }
            else if failed { Image(systemName: "photo").foregroundStyle(.secondary) }
            else { placeholder() }
        }
        .task(id: url) {
            failed = false
            image = nil
            let key = session.client.cacheScope.map { WatchReadCache.imageKey(scope: $0, url: url) }
            let result = await WatchThumbnailLoader.thumbnail(url: url, key: key)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }
}

private enum WatchThumbnailLoader {
    static func thumbnail(url: URL, key: String?) async -> UIImage? {
        if let key, let data = WatchReadCache.read(key), let saved = UIImage(data: data) {
            return saved
        }
        guard let (data, response) = try? await OpenVKWatchNetwork.session.data(from: url),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 400
        ]
        guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let image = UIImage(cgImage: preview)
        if let key, let jpeg = image.jpegData(compressionQuality: 0.78) {
            WatchReadCache.store(jpeg, key: key)
        }
        return image
    }
}

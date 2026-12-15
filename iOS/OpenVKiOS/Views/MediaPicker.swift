// OpenVK iOS 2.0
// Файл: MediaPicker.swift
// Назначение: совместимый с iOS 15.5 выбор фото/видео из системной галереи.

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// SwiftUI-обёртка над `PHPickerViewController`.
/// Используется вместо `PhotosPicker`/`PhotosPickerItem`, которые доступны только с iOS 16.
struct MediaPicker: UIViewControllerRepresentable {
    enum MediaKind {
        case images
        case videos
        case imagesAndVideos
    }

    let kind: MediaKind
    let selectionLimit: Int
    let onPicked: ([URL]) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.selectionLimit = selectionLimit
        configuration.selection = .ordered
        switch kind {
        case .images:
            configuration.filter = .images
        case .videos:
            configuration.filter = .videos
        case .imagesAndVideos:
            configuration.filter = .any(of: [.images, .videos])
        }
        let controller = PHPickerViewController(configuration: configuration)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(kind: kind, onPicked: onPicked, onCancel: onCancel)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let kind: MediaKind
        private let onPicked: ([URL]) -> Void
        private let onCancel: () -> Void

        init(kind: MediaKind, onPicked: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.kind = kind
            self.onPicked = onPicked
            self.onCancel = onCancel
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard !results.isEmpty else {
                picker.dismiss(animated: true)
                onCancel()
                return
            }

            var pickedURLs = [URL?](repeating: nil, count: results.count)
            let group = DispatchGroup()
            let lock = NSLock()

            for (index, result) in results.enumerated() {
                let provider = result.itemProvider
                // У Live Photo есть и фото, и ролик. Для фильтров запрашиваем
                // статичный кадр, даже если провайдер первым предлагает видео.
                let supportedTypes: [String]
                let images = [UTType.image.identifier, UTType.jpeg.identifier, UTType.png.identifier]
                let movies = [UTType.movie.identifier, UTType.mpeg4Movie.identifier]
                switch kind {
                case .images: supportedTypes = images
                case .videos: supportedTypes = movies
                case .imagesAndVideos: supportedTypes = images + movies
                }
                guard let typeIdentifier = supportedTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else {
                    continue
                }

                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { temporaryURL, _ in
                    defer { group.leave() }
                    guard let temporaryURL else { return }

                    let ext = temporaryURL.pathExtension.isEmpty ? Self.fallbackExtension(for: typeIdentifier) : temporaryURL.pathExtension
                    // Своя подпапка позволяет безопасно очистить только файлы OpenVK.
                    let destinationURL = OpenVKCacheMaintenance.mediaPickerTemporaryDirectory
                        .appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension(ext)
                    do {
                        if FileManager.default.fileExists(atPath: destinationURL.path) {
                            try FileManager.default.removeItem(at: destinationURL)
                        }
                        // PHPicker отдаёт временный файл, поэтому копируем его в свой temporaryDirectory.
                        try FileManager.default.copyItem(at: temporaryURL, to: destinationURL)
                        lock.lock()
                        pickedURLs[index] = destinationURL
                        lock.unlock()
                    } catch {
                        print("MediaPicker copy error:", error)
                    }
                }
            }

            group.notify(queue: .main) {
                self.onPicked(pickedURLs.compactMap { $0 })
                picker.dismiss(animated: true)
            }
        }

        private static func fallbackExtension(for typeIdentifier: String) -> String {
            switch typeIdentifier {
            case UTType.movie.identifier, UTType.mpeg4Movie.identifier:
                return "mp4"
            case UTType.png.identifier:
                return "png"
            default:
                return "jpg"
            }
        }
    }
}

// OpenVK for macOS Tahoe
// Файл: MediaPicker.swift
// Назначение: системный выбор фото/видео через файловую панель macOS.

import SwiftUI
import UniformTypeIdentifiers

/// Нативная macOS-замена iOS `PHPickerViewController`.
///
/// `fileImporter` выдаёт security-scoped URL. Выбранные файлы немедленно копируются
/// во временный каталог контейнера, поэтому сетевой upload может безопасно продолжиться
/// после закрытия системной панели и без хранения постоянного доступа к исходнику.
struct MediaPicker: View {
    enum MediaKind {
        case images
        case videos
        case imagesAndVideos
    }

    @Environment(\.dismiss) private var dismiss
    @State private var isImporterPresented = false

    let kind: MediaKind
    let selectionLimit: Int
    let onPicked: ([URL]) -> Void
    let onCancel: () -> Void

    private var allowedContentTypes: [UTType] {
        switch kind {
        case .images: return [.image]
        case .videos: return [.movie, .video, .mpeg4Movie]
        case .imagesAndVideos: return [.image, .movie, .video]
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Открывается системный выбор файлов…")
                .foregroundStyle(.secondary)
        }
        .frame(width: 320, height: 140)
        .onAppear { isImporterPresented = true }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: selectionLimit != 1
        ) { result in
            switch result {
            case .success(let urls):
                let copied = urls.prefix(max(selectionLimit, 1)).compactMap(copyToTemporaryDirectory)
                if copied.isEmpty { onCancel() } else { onPicked(copied) }
            case .failure:
                onCancel()
            }
            dismiss()
        }
    }

    private func copyToTemporaryDirectory(_ sourceURL: URL) -> URL? {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension
        // Все временные копии лежат в собственной подпапке, чтобы настройка
        // «Очистить временные файлы» не затрагивала чужие системные данные.
        var destination = OpenVKCacheMaintenance.mediaPickerTemporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        if !ext.isEmpty { destination.appendPathExtension(ext) }

        do {
            try FileManager.default.copyItem(at: sourceURL, to: destination)
            return destination
        } catch {
            return nil
        }
    }
}

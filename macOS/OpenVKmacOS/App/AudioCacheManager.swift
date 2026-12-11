// OpenVK for macOS Tahoe
// Файл: AudioCacheManager.swift
// Назначение: кэширование аудио и внутренних MP4-видео в каталоге Caches.

import Foundation
import WebKit

/// Кэш аудиозаписей OpenVK.
///
/// Менеджер хранит mp3/mp4-аудио в `Caches/OpenVKAudioCache` и умеет скачивать
/// один трек, все загруженные треки пользователя или массив треков как плейлист.
@MainActor
final class AudioCacheManager: ObservableObject {
    @Published private(set) var cachedIds: Set<String> = []
    @Published private(set) var progressById: [String: Double] = [:]
    @Published private(set) var isCachingPlaylist = false
    @Published var errorText: String?

    private let fileManager = FileManager.default
    private let cacheDirectory: URL

    init() {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        cacheDirectory = base.appendingPathComponent("OpenVKAudioCache", isDirectory: true)
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        reloadCachedIds()
    }

    func cachedURL(for audio: OVKAudio) -> URL? {
        let url = fileURL(for: audio)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func isCached(_ audio: OVKAudio) -> Bool {
        cachedIds.contains(audio.stablePlaybackId) || cachedURL(for: audio) != nil
    }

    /// Скачивает один трек и возвращает локальный URL файла.
    @discardableResult
    func cache(_ audio: OVKAudio) async -> URL? {
        if let existing = cachedURL(for: audio) { return existing }
        guard let remoteURL = audio.playbackURL else {
            errorText = "У аудиозаписи нет прямой ссылки для кэширования."
            return nil
        }

        progressById[audio.stablePlaybackId] = 0.05
        do {
            let (temporaryURL, _) = try await OpenVKNetwork.mediaSession.download(from: remoteURL)
            let destination = fileURL(for: audio)
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: temporaryURL, to: destination)
            cachedIds.insert(audio.stablePlaybackId)
            progressById[audio.stablePlaybackId] = 1
            return destination
        } catch {
            progressById[audio.stablePlaybackId] = nil
            errorText = "Не удалось скачать аудио: \(OpenVKError.describe(error))"
            return nil
        }
    }

    /// Кэширует все треки из текущего списка: это может быть плейлист, аудио друга или аудио группы.
    func cachePlaylist(_ audios: [OVKAudio]) async {
        isCachingPlaylist = true
        defer { isCachingPlaylist = false }
        for audio in audios where !isCached(audio) {
            _ = await cache(audio)
        }
    }

    func removeFromCache(_ audio: OVKAudio) {
        try? fileManager.removeItem(at: fileURL(for: audio))
        cachedIds.remove(audio.stablePlaybackId)
        progressById[audio.stablePlaybackId] = nil
    }

    /// Удаляет все локальные аудиофайлы и сразу синхронизирует состояние UI.
    /// Ошибка одного файла не оставляет в интерфейсе устаревшие отметки «В кэше».
    func clearCache() throws {
        let files = (try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        var firstError: Error?
        for file in files {
            do { try fileManager.removeItem(at: file) }
            catch { if firstError == nil { firstError = error } }
        }
        cachedIds.removeAll()
        progressById.removeAll()
        errorText = nil
        if let firstError { throw firstError }
    }

    var cacheSizeBytes: Int64 { fileManager.sizeOfDirectory(at: cacheDirectory) }

    func reloadCachedIds() {
        let files = (try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        cachedIds = Set(files.map { $0.deletingPathExtension().lastPathComponent })
    }

    private func fileURL(for audio: OVKAudio) -> URL {
        let safeName = audio.stablePlaybackId.replacingOccurrences(of: "/", with: "_")
        let ext = audio.playbackURL?.pathExtension.isEmpty == false ? audio.playbackURL!.pathExtension : "mp3"
        return cacheDirectory.appendingPathComponent(safeName).appendingPathExtension(ext)
    }
}

/// Кэш видеозаписей OpenVK.
///
/// Работает так же, как `AudioCacheManager`: сохраняет прямой MP4 из `playbackURL`
/// в `Caches/OpenVKVideoCache`. Если API не вернул прямой MP4, кэширование невозможно.
@MainActor
final class VideoCacheManager: ObservableObject {
    @Published private(set) var cachedIds: Set<String> = []
    @Published private(set) var progressById: [String: Double] = [:]
    @Published private(set) var isCachingPlaylist = false
    @Published var errorText: String?

    private let fileManager = FileManager.default
    private let cacheDirectory: URL

    init() {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory
        cacheDirectory = base.appendingPathComponent("OpenVKVideoCache", isDirectory: true)
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        reloadCachedIds()
    }

    func cachedURL(for video: OVKVideo) -> URL? {
        let url = fileURL(for: video)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func isCached(_ video: OVKVideo) -> Bool {
        cachedIds.contains(video.stablePlaybackId) || cachedURL(for: video) != nil
    }

    @discardableResult
    func cache(_ video: OVKVideo) async -> URL? {
        if let existing = cachedURL(for: video) { return existing }
        guard let remoteURL = video.playbackURL else {
            errorText = "У видео нет прямой MP4-ссылки для кэширования."
            return nil
        }

        progressById[video.stablePlaybackId] = 0.05
        do {
            let (temporaryURL, _) = try await OpenVKNetwork.mediaSession.download(from: remoteURL)
            let destination = fileURL(for: video)
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: temporaryURL, to: destination)
            cachedIds.insert(video.stablePlaybackId)
            progressById[video.stablePlaybackId] = 1
            return destination
        } catch {
            progressById[video.stablePlaybackId] = nil
            errorText = "Не удалось скачать видео: \(OpenVKError.describe(error))"
            return nil
        }
    }

    func cachePlaylist(_ videos: [OVKVideo]) async {
        isCachingPlaylist = true
        defer { isCachingPlaylist = false }
        for video in videos where !isCached(video) {
            _ = await cache(video)
        }
    }

    func removeFromCache(_ video: OVKVideo) {
        try? fileManager.removeItem(at: fileURL(for: video))
        cachedIds.remove(video.stablePlaybackId)
        progressById[video.stablePlaybackId] = nil
    }

    /// Полная очистка локальных MP4 с обновлением всех опубликованных признаков кэша.
    func clearCache() throws {
        let files = (try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        var firstError: Error?
        for file in files {
            do { try fileManager.removeItem(at: file) }
            catch { if firstError == nil { firstError = error } }
        }
        cachedIds.removeAll()
        progressById.removeAll()
        errorText = nil
        if let firstError { throw firstError }
    }

    var cacheSizeBytes: Int64 { fileManager.sizeOfDirectory(at: cacheDirectory) }

    func reloadCachedIds() {
        let files = (try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        cachedIds = Set(files.map { $0.deletingPathExtension().lastPathComponent })
    }

    private func fileURL(for video: OVKVideo) -> URL {
        let safeName = video.stablePlaybackId.replacingOccurrences(of: "/", with: "_")
        return cacheDirectory.appendingPathComponent(safeName).appendingPathExtension("mp4")
    }
}

// MARK: - Other application caches

extension Notification.Name {
    /// Сообщения не записываются на диск: уведомление очищает текущий массив диалогов в памяти.
    static let openVKClearMessagesCache = Notification.Name("OpenVK.clearMessagesCache")
    /// После очистки URLCache открытая фототека сбрасывает свои модели и превью.
    static let openVKClearImagesCache = Notification.Name("OpenVK.clearImagesCache")
}

/// Обслуживание кэшей, которые не принадлежат конкретному media manager.
/// Здесь намеренно не удаляются Keychain, настройки, токен и пользовательские данные.
enum OpenVKCacheMaintenance {
    private static let pickerDirectoryName = "OpenVKMediaPicker"

    static var mediaPickerTemporaryDirectory: URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(pickerDirectoryName, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var networkCacheSizeBytes: Int64 {
        Int64(URLCache.shared.currentDiskUsage + URLCache.shared.currentMemoryUsage)
    }

    static var temporaryFilesSizeBytes: Int64 {
        FileManager.default.sizeOfDirectory(at: mediaPickerTemporaryDirectory)
    }

    /// AsyncImage, аватары и фотографии используют общий URLCache. Foundation не
    /// позволяет удалить только один URL-префикс надёжно, поэтому категория очищает
    /// общий сетевой кэш приложения и просит открытые фотосписки сбросить превью.
    static func clearImagesAndNetworkCache() {
        URLCache.shared.removeAllCachedResponses()
        OpenVKNetwork.apiSession.configuration.urlCache?.removeAllCachedResponses()
        OpenVKNetwork.mediaSession.configuration.urlCache?.removeAllCachedResponses()
        NotificationCenter.default.post(name: .openVKClearImagesCache, object: nil)
    }

    /// Удаляет только memory/disk cache WebKit. Cookies, авторизация сайтов,
    /// localStorage и история при этом сохраняются.
    @MainActor
    static func clearWebVideoCache() async {
        let types: Set<String> = [WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache]
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }

    static func clearMessagesCache() {
        NotificationCenter.default.post(name: .openVKClearMessagesCache, object: nil)
    }

    /// Удаляется только собственная подпапка пикера; весь системный temporaryDirectory
    /// трогать нельзя, потому что там могут находиться файлы других компонентов.
    static func clearTemporaryFiles() throws {
        let directory = mediaPickerTemporaryDirectory
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}

private extension FileManager {
    func sizeOfDirectory(at directory: URL) -> Int64 {
        guard let enumerator = enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
}

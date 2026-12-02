// OpenVK for macOS Tahoe
// Файл: AudioCacheManager.swift
// Назначение: кэширование аудио и внутренних MP4-видео в каталоге Caches.

import Foundation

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

    func reloadCachedIds() {
        let files = (try? fileManager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        cachedIds = Set(files.map { $0.deletingPathExtension().lastPathComponent })
    }

    private func fileURL(for video: OVKVideo) -> URL {
        let safeName = video.stablePlaybackId.replacingOccurrences(of: "/", with: "_")
        return cacheDirectory.appendingPathComponent(safeName).appendingPathExtension("mp4")
    }
}

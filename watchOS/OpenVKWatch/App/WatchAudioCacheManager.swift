// OpenVK for Apple Watch
// Файл: WatchAudioCacheManager.swift
// Назначение: постоянный офлайн-каталог аудио и загрузка файлов через iPhone/VPN.

import Foundation

struct WatchCachedAudio: Codable, Identifiable, Hashable {
    let cacheKey: String
    let fileName: String
    let audioId: Int?
    let ownerId: Int?
    let artist: String?
    let title: String?
    let duration: Int?

    var id: String { cacheKey }
    var displayTitle: String {
        let value = [artist, title].compactMap { part in
            guard let part, !part.isEmpty else { return nil }
            return part
        }.joined(separator: " — ")
        return value.isEmpty ? "Аудиозапись" : value
    }
    var audio: OVKAudio {
        OVKAudio(
            id: audioId,
            ownerId: ownerId,
            artist: artist,
            title: title,
            url: nil,
            duration: duration,
            cacheKey: cacheKey
        )
    }
}

@MainActor
final class WatchAudioCacheManager: ObservableObject {
    static let shared = WatchAudioCacheManager()

    @Published private(set) var cachedTracks: [WatchCachedAudio] = []
    @Published private(set) var progressById: [String: Double] = [:]
    @Published private(set) var isCachingAll = false
    @Published private(set) var bulkCompleted = 0
    @Published private(set) var bulkTotal = 0
    @Published private(set) var cacheSizeBytes: Int64 = 0
    @Published var errorText: String? {
        didSet {
            let showErrors = UserDefaults.standard.object(forKey: "ovk.watch.showErrors") as? Bool ?? true
            if errorText != nil && !showErrors { errorText = nil }
        }
    }

    private let fileManager = FileManager.default
    private let cacheDirectory: URL
    private let catalogURL: URL
    private var cancellationRequested = false

    private init() {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        cacheDirectory = base.appendingPathComponent("OpenVKOfflineAudio", isDirectory: true)
        catalogURL = cacheDirectory.appendingPathComponent("catalog.json")
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        loadCatalog()
    }

    func cachedURL(for audio: OVKAudio) -> URL? {
        guard let item = cachedTracks.first(where: { $0.cacheKey == audio.offlineCacheKey }) else {
            return nil
        }
        return localURL(for: item)
    }

    func localURL(for item: WatchCachedAudio) -> URL? {
        let url = cacheDirectory.appendingPathComponent(item.fileName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func isCached(_ audio: OVKAudio) -> Bool {
        cachedURL(for: audio) != nil
    }

    /// Сначала просит iPhone скачать файл через VPN. При разрешённом резервном
    /// режиме часы пробуют прямую загрузку, если companion недоступен.
    @discardableResult
    func cache(_ audio: OVKAudio) async -> Bool {
        let key = audio.offlineCacheKey
        if isCached(audio) || progressById[key] != nil { return true }
        guard let remoteURL = audio.playbackURL else {
            errorText = "У «\(audio.displayTitle)» нет прямой ссылки для загрузки."
            return false
        }

        errorText = nil
        progressById[key] = 0.08
        let usePhone = UserDefaults.standard.object(forKey: "ovk.watch.usePhoneRelay") as? Bool ?? true
        let directFallback = UserDefaults.standard.object(forKey: "ovk.watch.directFallback") as? Bool ?? true
        var phoneError: Error?

        if usePhone {
            do {
                let reply = try await WatchPhoneRelay.shared.send(
                    WatchRelayRequest(
                        action: .downloadAudio,
                        parameters: transferParameters(for: audio, remoteURL: remoteURL)
                    )
                )
                guard reply.success else {
                    throw WatchPhoneRelayError.unavailable(
                        reply.errorMessage ?? "iPhone не смог подготовить аудиофайл."
                    )
                }
                // Файл уже поставлен iPhone в очередь WatchConnectivity. Окончание
                // отмечается в receiveTransferredFile после фактического получения.
                // На очень быстрой связи файл способен прийти раньше replyHandler.
                progressById[key] = isCached(audio) ? nil : 0.55
                return true
            } catch {
                phoneError = error
                if !directFallback {
                    progressById[key] = nil
                    errorText = "Не удалось загрузить через iPhone: \(error.localizedDescription)"
                    return false
                }
            }
        }

        do {
            try await downloadDirectly(audio, from: remoteURL)
            return true
        } catch {
            progressById[key] = nil
            let prefix = phoneError.map {
                "iPhone: \($0.localizedDescription) Прямая загрузка: "
            } ?? "Не удалось загрузить аудио: "
            errorText = prefix + error.localizedDescription
            return false
        }
    }

    func cacheAll(_ audios: [OVKAudio]) async {
        guard !isCachingAll else { return }
        var seen = Set<String>()
        let unique = audios.filter { seen.insert($0.offlineCacheKey).inserted }
        isCachingAll = true
        cancellationRequested = false
        bulkCompleted = 0
        bulkTotal = unique.count
        defer { isCachingAll = false }

        for audio in unique {
            if cancellationRequested { break }
            _ = await cache(audio)
            bulkCompleted += 1
        }
    }

    func cancelCachingAll() {
        cancellationRequested = true
    }

    func remove(_ audio: OVKAudio) {
        guard let item = cachedTracks.first(where: { $0.cacheKey == audio.offlineCacheKey }) else { return }
        remove(item)
    }

    func remove(_ item: WatchCachedAudio) {
        try? fileManager.removeItem(at: cacheDirectory.appendingPathComponent(item.fileName))
        cachedTracks.removeAll { $0.cacheKey == item.cacheKey }
        progressById[item.cacheKey] = nil
        saveCatalog()
        reloadSize()
    }

    func clearCache() throws {
        let files = try fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: nil
        )
        for file in files { try fileManager.removeItem(at: file) }
        cachedTracks.removeAll()
        progressById.removeAll()
        cacheSizeBytes = 0
        errorText = nil
        try fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    /// Вызывается после того, как WatchPhoneRelay синхронно скопировал временный
    /// WCSessionFile: исходный URL действителен только во время delegate callback.
    func receiveTransferredFile(at stagingURL: URL, metadata: [String: Any]?) {
        defer { try? fileManager.removeItem(at: stagingURL) }
        do {
            guard let metadata,
                  let rawKey = metadata["cacheKey"] as? String,
                  !rawKey.isEmpty else {
                throw CacheError.invalidMetadata
            }
            let key = Self.safeComponent(rawKey)
            let fileExtension = Self.safeExtension(metadata["fileExtension"] as? String)
            let item = WatchCachedAudio(
                cacheKey: key,
                fileName: "\(key).\(fileExtension)",
                audioId: Self.intValue(metadata["audioId"]),
                ownerId: Self.intValue(metadata["ownerId"]),
                artist: metadata["artist"] as? String,
                title: metadata["title"] as? String,
                duration: Self.intValue(metadata["duration"])
            )
            try installFile(from: stagingURL, item: item)
        } catch {
            if let key = metadata?["cacheKey"] as? String { progressById[key] = nil }
            errorText = "Не удалось сохранить аудио на часах: \(error.localizedDescription)"
        }
    }

    private func downloadDirectly(_ audio: OVKAudio, from remoteURL: URL) async throws {
        let (temporaryURL, response) = try await OpenVKWatchNetwork.session.download(from: remoteURL)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw CacheError.http(http.statusCode)
        }
        let fileExtension = Self.safeExtension(remoteURL.pathExtension)
        let key = audio.offlineCacheKey
        let item = WatchCachedAudio(
            cacheKey: key,
            fileName: "\(key).\(fileExtension)",
            audioId: audio.id,
            ownerId: audio.ownerId,
            artist: audio.artist,
            title: audio.title,
            duration: audio.duration
        )
        try installFile(from: temporaryURL, item: item)
    }

    private func installFile(from source: URL, item: WatchCachedAudio) throws {
        let values = try source.resourceValues(forKeys: [.fileSizeKey])
        guard (values.fileSize ?? 0) > 0 else { throw CacheError.emptyFile }
        let destination = cacheDirectory.appendingPathComponent(item.fileName)
        try? fileManager.removeItem(at: destination)
        do {
            try fileManager.moveItem(at: source, to: destination)
        } catch {
            try fileManager.copyItem(at: source, to: destination)
        }
        cachedTracks.removeAll { $0.cacheKey == item.cacheKey }
        cachedTracks.append(item)
        cachedTracks.sort { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
        progressById[item.cacheKey] = nil
        saveCatalog()
        reloadSize()
    }

    private func transferParameters(for audio: OVKAudio, remoteURL: URL) -> [String: String] {
        var result = [
            "cacheKey": audio.offlineCacheKey,
            "url": remoteURL.absoluteString,
            "fileExtension": Self.safeExtension(remoteURL.pathExtension),
            "artist": audio.artist ?? "",
            "title": audio.title ?? "",
            "duration": audio.duration.map(String.init) ?? ""
        ]
        if let id = audio.id { result["audioId"] = String(id) }
        if let ownerId = audio.ownerId { result["ownerId"] = String(ownerId) }
        return result
    }

    private func loadCatalog() {
        guard let data = try? Data(contentsOf: catalogURL),
              let decoded = try? JSONDecoder().decode([WatchCachedAudio].self, from: data) else {
            cachedTracks = []
            reloadSize()
            return
        }
        cachedTracks = decoded.filter {
            fileManager.fileExists(atPath: cacheDirectory.appendingPathComponent($0.fileName).path)
        }
        saveCatalog()
        reloadSize()
    }

    private func saveCatalog() {
        guard let data = try? JSONEncoder().encode(cachedTracks) else { return }
        try? data.write(to: catalogURL, options: .atomic)
    }

    private func reloadSize() {
        cacheSizeBytes = cachedTracks.reduce(into: Int64(0)) { result, item in
            let url = cacheDirectory.appendingPathComponent(item.fileName)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            result += Int64(size)
        }
    }

    private static func safeComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let filtered = value.unicodeScalars.filter { allowed.contains($0) }
        let result = String(String.UnicodeScalarView(filtered))
        return result.isEmpty ? UUID().uuidString : String(result.prefix(96))
    }

    private static func safeExtension(_ value: String?) -> String {
        let filtered = (value ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
        return filtered.isEmpty ? "mp3" : String(filtered.prefix(8))
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }
}

private enum CacheError: LocalizedError {
    case invalidMetadata
    case emptyFile
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .invalidMetadata: return "iPhone не передал описание аудиофайла."
        case .emptyFile: return "Получен пустой аудиофайл."
        case .http(let code): return "Медиасервер вернул HTTP \(code)."
        }
    }
}

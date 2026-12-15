// OpenVK for macOS Tahoe
// Файл: OpenVKModels.swift
// Назначение: устойчивые Decodable-модели ответов OpenVK API.

import Foundation

struct OpenVKResponse<T: Decodable>: Decodable {
    let response: T?
    let error: OVKAPIError?
}

struct OVKAuthorization: Decodable {
    let accessToken: String
    let expiresIn: Int?
    let userId: Int?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case userId = "user_id"
    }
}

/// Универсальный ответ для методов, которые могут вернуть true/1, id или объект.
/// Используется для API-методов, где OpenVK может вернуть `1`, `true`, строку или объект.
struct OVKFlexibleResult: Decodable {
    let success: Bool

    init(from decoder: Decoder) throws {
        if let value = try? decoder.singleValueContainer().decode(Bool.self) { success = value; return }
        if let value = try? decoder.singleValueContainer().decode(Int.self) { success = value != 0; return }
        if let value = try? decoder.singleValueContainer().decode(String.self) { success = ["1", "true", "ok"].contains(value.lowercased()); return }
        success = true
    }
}

struct OVKList<T: Decodable>: Decodable {
    let count: Int?
    let items: [T]?
    let nextFrom: String?

    enum CodingKeys: String, CodingKey { case count, items, nextFrom = "next_from" }

    init(count: Int?, items: [T]?, nextFrom: String?) {
        self.count = count
        self.items = items
        self.nextFrom = nextFrom
    }

    init(from decoder: Decoder) throws {
        if let array = try? [T](from: decoder) {
            count = array.count
            items = array
            nextFrom = nil
            return
        }

        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.decodeFlexibleIntIfPresent(.count)
        items = c.decodeLossyArrayIfPresent(T.self, forKey: .items)
        if let s = try? c.decodeIfPresent(String.self, forKey: .nextFrom) {
            nextFrom = s
        } else if let i = c.decodeFlexibleIntIfPresent(.nextFrom) {
            nextFrom = String(i)
        } else {
            nextFrom = nil
        }
    }
}


struct OVKExtendedList<T: Decodable>: Decodable {
    let count: Int?
    let items: [T]?
    let profiles: [OVKUser]?
    let groups: [OVKGroup]?
    let nextFrom: String?

    enum CodingKeys: String, CodingKey { case count, items, profiles, groups, nextFrom = "next_from" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.decodeFlexibleIntIfPresent(.count)
        items = c.decodeLossyArrayIfPresent(T.self, forKey: .items)
        profiles = c.decodeLossyArrayIfPresent(OVKUser.self, forKey: .profiles)
        groups = c.decodeLossyArrayIfPresent(OVKGroup.self, forKey: .groups)
        if let s = try? c.decodeIfPresent(String.self, forKey: .nextFrom) {
            nextFrom = s
        } else if let i = c.decodeFlexibleIntIfPresent(.nextFrom) {
            nextFrom = String(i)
        } else {
            nextFrom = nil
        }
    }
}

/// Пользователь OpenVK.
///
/// Некоторые методы API могут вернуть не объект пользователя, а только числовой ID.
/// Поэтому декодер поддерживает оба формата: `{ ... }` и `123`.
struct OVKUser: Identifiable, Decodable, Hashable {
    let id: Int
    let firstName: String?
    let lastName: String?
    let screenName: String?
    let status: String?
    let photo50: String?
    let photo100: String?
    let photo200: String?

    var displayName: String {
        let joined = [firstName, lastName].compactMap { $0 }.joined(separator: " ")
        return joined.isEmpty ? "Пользователь #\(id)" : joined
    }

    var avatarURL: URL? { URL(string: photo200 ?? photo100 ?? photo50 ?? "") }

    enum CodingKeys: String, CodingKey { case id, firstName = "first_name", lastName = "last_name", screenName = "screen_name", status, photo50 = "photo_50", photo100 = "photo_100", photo200 = "photo_200" }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let rawId = try? single.decode(Int.self) {
            id = rawId
            firstName = nil
            lastName = nil
            screenName = nil
            status = nil
            photo50 = nil
            photo100 = nil
            photo200 = nil
            return
        }

        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleIntIfPresent(.id) ?? 0
        firstName = try? c.decodeIfPresent(String.self, forKey: .firstName)
        lastName = try? c.decodeIfPresent(String.self, forKey: .lastName)
        screenName = try? c.decodeIfPresent(String.self, forKey: .screenName)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        photo50 = try? c.decodeIfPresent(String.self, forKey: .photo50)
        photo100 = try? c.decodeIfPresent(String.self, forKey: .photo100)
        photo200 = try? c.decodeIfPresent(String.self, forKey: .photo200)
    }
}

struct OVKGroup: Identifiable, Decodable, Hashable {
    let id: Int
    let name: String?
    let screenName: String?
    let photo50: String?
    let photo100: String?
    let photo200: String?
    var title: String { name ?? "Группа #\(id)" }
    var avatarURL: URL? { URL(string: photo200 ?? photo100 ?? photo50 ?? "") }

    enum CodingKeys: String, CodingKey { case id, name, screenName = "screen_name", photo50 = "photo_50", photo100 = "photo_100", photo200 = "photo_200" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleIntIfPresent(.id) ?? 0
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        screenName = try? c.decodeIfPresent(String.self, forKey: .screenName)
        photo50 = try? c.decodeIfPresent(String.self, forKey: .photo50)
        photo100 = try? c.decodeIfPresent(String.self, forKey: .photo100)
        photo200 = try? c.decodeIfPresent(String.self, forKey: .photo200)
    }
}

struct OVKWallPost: Identifiable, Decodable, Hashable {
    let id: Int
    let ownerId: Int?
    let fromId: Int?
    let sourceId: Int?
    let date: Date?
    var text: String?
    let replyToID: Int?
    let replyToUserID: Int?
    let copies: [OVKWallPost]?
    var likes: OVKCounters?
    var reposts: OVKCounters?
    let geo: PostLocation?
    var comments: OVKCounters?
    var attachments: [OVKAttachment]?

    var authorId: Int? {
        if let fromId, fromId != 0 { return fromId }
        if let sourceId, sourceId != 0 { return sourceId }
        if let ownerId, ownerId != 0 { return ownerId }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case id, ownerId = "owner_id", fromId = "from_id", sourceId = "source_id"
        case postId = "post_id"
        case reply = "reply_to_comment", legacyReply = "reply_to_cid", replyUser = "reply_to_uid"
        case copies = "copy_history"
        case geo, date, text, likes, reposts, comments, attachments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let identifier = c.decodeFlexibleIntIfPresent(.id) ?? c.decodeFlexibleIntIfPresent(.postId) else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: decoder.codingPath, debugDescription: "Нет ID записи"))
        }
        id = identifier
        ownerId = c.decodeFlexibleIntIfPresent(.ownerId) ?? c.decodeFlexibleIntIfPresent(.sourceId)
        fromId = c.decodeFlexibleIntIfPresent(.fromId)
        sourceId = c.decodeFlexibleIntIfPresent(.sourceId)
        replyToID = c.decodeFlexibleIntIfPresent(.reply) ?? c.decodeFlexibleIntIfPresent(.legacyReply)
        replyToUserID = c.decodeFlexibleIntIfPresent(.replyUser)
        copies = c.decodeLossyArrayIfPresent(OVKWallPost.self, forKey: .copies)
        date = c.decodeFlexibleDateIfPresent(.date)
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        likes = try? c.decodeIfPresent(OVKCounters.self, forKey: .likes)
        geo = try? c.decode(PostLocation.self, forKey: .geo)
        reposts = try? c.decodeIfPresent(OVKCounters.self, forKey: .reposts)
        comments = try? c.decodeIfPresent(OVKCounters.self, forKey: .comments)
        attachments = c.decodeLossyArrayIfPresent(OVKAttachment.self, forKey: .attachments) ?? []
    }
}

struct OVKAttachment: Decodable, Hashable {
    let type: String?
    var photo: OVKPhoto?
    let video: OVKVideo?
    let audio: OVKAudio?
    let link: OVKLink?
    let doc: OVKDocument?

    enum CodingKeys: String, CodingKey { case type, photo, video, audio, link, doc }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        photo = try? c.decodeIfPresent(OVKPhoto.self, forKey: .photo)
        video = try? c.decodeIfPresent(OVKVideo.self, forKey: .video)
        audio = try? c.decodeIfPresent(OVKAudio.self, forKey: .audio)
        link = try? c.decodeIfPresent(OVKLink.self, forKey: .link)
        doc = try? c.decodeIfPresent(OVKDocument.self, forKey: .doc)
    }
}

struct OVKPhoto: Identifiable, Decodable, Hashable {
    let id: Int?
    let ownerId: Int?
    var text: String?
    var likes: OVKCounters?
    var comments: OVKCounters?
    let accessKey: String?
    let photo2560: String?
    let photo604: String?
    let photo807: String?
    let photo1280: String?
    let sizes: [OVKPhotoSize]?
    enum CodingKeys: String, CodingKey { case likes, comments, accessKey = "access_key", photo2560 = "photo_2560", caption, id, ownerId = "owner_id", text, photo604 = "photo_604", photo807 = "photo_807", photo1280 = "photo_1280", sizes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleIntIfPresent(.id)
        ownerId = c.decodeFlexibleIntIfPresent(.ownerId)
        text = (try? c.decode(String.self, forKey: .text)) ?? (try? c.decode(String.self, forKey: .caption))
        accessKey = try? c.decode(String.self, forKey: .accessKey)
        likes = try? c.decode(OVKCounters.self, forKey: .likes)
        comments = try? c.decode(OVKCounters.self, forKey: .comments)
        photo2560 = try? c.decode(String.self, forKey: .photo2560)
        photo604 = try? c.decodeIfPresent(String.self, forKey: .photo604)
        photo807 = try? c.decodeIfPresent(String.self, forKey: .photo807)
        photo1280 = try? c.decodeIfPresent(String.self, forKey: .photo1280)
        sizes = c.decodeLossyArrayIfPresent(OVKPhotoSize.self, forKey: .sizes)
    }
}

struct OVKPhotoSize: Decodable, Hashable {
    let type: String?
    let url: String?
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey { case type, url, width, height }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        width = c.decodeFlexibleIntIfPresent(.width)
        height = c.decodeFlexibleIntIfPresent(.height)
    }
}

/// Видео OpenVK.
///
/// На разных инстансах OpenVK поля могут называться по-разному: `owner_id`,
/// `ownerId`, `oid`, `video_id`, `vid`. Поэтому декодер читает несколько
/// вариантов ключей. Сейчас чужие видео не добавляются в профиль, но owner/id
/// всё равно полезны для стабильных ключей, кэша и сравнения результатов API.
struct OVKVideo: Identifiable, Decodable, Hashable {
    let id: Int?
    let ownerId: Int?
    let title: String?
    let image: [OVKVideoImage]?
    let photoURLString: String?
    let files: OVKVideoFiles?
    let duration: Int?
    let url: String?
    let player: String?
    let link: String?
    let src: String?

    var stablePlaybackId: String {
        if let ownerId, let id { return "video_\(ownerId)_\(id)" }
        if let id { return "video_\(id)" }
        return playbackURL?.absoluteString ?? title ?? UUID().uuidString
    }

    /// Ключ для проверки, есть ли этот ролик уже в профиле пользователя.
    var mediaKey: String {
        if let ownerId, let id { return "\(ownerId)_\(id)" }
        if let id { return "unknown_\(id)" }
        return stablePlaybackId
    }

    var previewURL: URL? {
        // Сначала используем реальные превью из API OpenVK, затем плоские поля photo_*,
        // затем строим превью для YouTube по video id.
        if let bestImage = image?.sorted(by: { ($0.width ?? 0) < ($1.width ?? 0) }).last?.url,
           let url = URL(string: bestImage) { return url }
        if let photoURLString, let url = URL(string: photoURLString) { return url }
        if let youtubeID = youtubeVideoID { return URL(string: "https://img.youtube.com/vi/\(youtubeID)/hqdefault.jpg") }
        return nil
    }

    var isInternalMP4Video: Bool { playbackURL != nil }

    private var youtubeVideoID: String? {
        let rawCandidates = [files?.external, player, link, url, src].compactMap { $0 }
        for raw in rawCandidates {
            if let id = Self.extractYouTubeID(from: raw) { return id }
        }
        return nil
    }

    var playbackURL: URL? {
        let candidates = [files?.bestPlaybackURL?.absoluteString, url, src, player, link].compactMap { $0 }
        for raw in candidates {
            if let direct = Self.extractMP4URL(from: raw) { return direct }
        }
        return nil
    }

    /// Ссылка для внешних видеохостингов: YouTube, iframe/embed-плееры и другие
    /// не-MP4 адреса. AVPlayer их не воспроизводит, поэтому экран видео открывает
    /// такую ссылку через WKWebView или системный universal link.
    var externalPlaybackURL: URL? {
        let candidates = [files?.external, player, link, url, src].compactMap { $0 }
        for raw in candidates {
            if let external = Self.extractExternalVideoURL(from: raw) { return external }
        }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case id, vid, videoId = "video_id", ownerId = "owner_id", owner, oid
        case title, image, files, duration, url, player, link, src
        case photo, photo50 = "photo_50", photo100 = "photo_100", photo200 = "photo_200", photo320 = "photo_320", photo640 = "photo_640", photo800 = "photo_800", photo1280 = "photo_1280", thumb, thumbnail, preview
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleIntIfPresent(.id)
            ?? c.decodeFlexibleIntIfPresent(.videoId)
            ?? c.decodeFlexibleIntIfPresent(.vid)
        ownerId = c.decodeFlexibleIntIfPresent(.ownerId)
            ?? c.decodeFlexibleIntIfPresent(.owner)
            ?? c.decodeFlexibleIntIfPresent(.oid)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        photoURLString = Self.firstPreviewString(in: c)
        files = try? c.decodeIfPresent(OVKVideoFiles.self, forKey: .files)
        duration = c.decodeFlexibleIntIfPresent(.duration)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        player = try? c.decodeIfPresent(String.self, forKey: .player)
        link = try? c.decodeIfPresent(String.self, forKey: .link)
        src = try? c.decodeIfPresent(String.self, forKey: .src)

        if let array = c.decodeLossyArrayIfPresent(OVKVideoImage.self, forKey: .image) {
            image = array
        } else if let url = try? c.decodeIfPresent(String.self, forKey: .image) {
            image = [OVKVideoImage(url: url, width: nil, height: nil)]
        } else {
            image = nil
        }
    }

    static func extractMP4URL(from raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        let normalized = raw.replacingOccurrences(of: "\\/", with: "/")
        if let url = URL(string: normalized), url.pathExtension.lowercased() == "mp4" { return url }

        let pattern = #"https?:\/\/[^\s"'<>]+?\.mp4(?:\?[^\s"'<>]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        guard let match = regex.firstMatch(in: normalized, range: range),
              let swiftRange = Range(match.range, in: normalized) else { return nil }
        return URL(string: String(normalized[swiftRange]))
    }

    static func extractExternalVideoURL(from raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        let normalized = raw
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "&amp;", with: "&")

        // Сначала берём обычную ссылку, если поле уже содержит URL.
        if let url = URL(string: normalized), url.scheme?.hasPrefix("http") == true {
            return url.pathExtension.lowercased() == "mp4" ? nil : url
        }

        // Затем вытаскиваем первую http(s)-ссылку из iframe/html/player-поля.
        let pattern = #"https?:\/\/[^\s"'<>]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        let matches = regex.matches(in: normalized, range: range)
        for match in matches {
            guard let swiftRange = Range(match.range, in: normalized),
                  let url = URL(string: String(normalized[swiftRange])) else { continue }
            if url.pathExtension.lowercased() != "mp4" { return url }
        }
        return nil
    }

    private static func firstPreviewString(in container: KeyedDecodingContainer<CodingKeys>) -> String? {
        let keys: [CodingKeys] = [.photo1280, .photo800, .photo640, .photo320, .photo200, .photo100, .photo50, .photo, .thumbnail, .thumb, .preview]
        for key in keys {
            if let value = try? container.decodeIfPresent(String.self, forKey: key), !value.isEmpty { return value }
        }
        return nil
    }

    static func extractYouTubeID(from raw: String) -> String? {
        let normalized = raw
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "&amp;", with: "&")
        let patterns = [
            #"(?:youtube\.com/watch\?v=|youtube\.com/embed/|youtu\.be/)([A-Za-z0-9_-]{6,})"#,
            #"youtube\.com/shorts/([A-Za-z0-9_-]{6,})"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            guard let match = regex.firstMatch(in: normalized, range: range), match.numberOfRanges > 1,
                  let swiftRange = Range(match.range(at: 1), in: normalized) else { continue }
            return String(normalized[swiftRange])
        }
        return nil
    }
}

/// Ответ `Video.save`: OpenVK/VK-подобный API сначала создаёт запись и отдаёт URL,
/// на который затем нужно отправить сам файл multipart-запросом.
struct OVKVideoUploadTarget: Decodable {
    let uploadURL: URL?
    let ownerId: Int?
    let videoId: Int?

    enum CodingKeys: String, CodingKey {
        case uploadURL = "upload_url", uploadUrl = "uploadUrl", url
        case ownerId = "owner_id", owner, oid
        case videoId = "video_id", videoIdCamel = "videoId", id, vid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .uploadURL))
            ?? (try? c.decodeIfPresent(String.self, forKey: .uploadUrl))
            ?? (try? c.decodeIfPresent(String.self, forKey: .url))
        uploadURL = raw.flatMap { URL(string: $0) }
        ownerId = c.decodeFlexibleIntIfPresent(.ownerId)
            ?? c.decodeFlexibleIntIfPresent(.owner)
            ?? c.decodeFlexibleIntIfPresent(.oid)
        videoId = c.decodeFlexibleIntIfPresent(.videoId)
            ?? c.decodeFlexibleIntIfPresent(.videoIdCamel)
            ?? c.decodeFlexibleIntIfPresent(.id)
            ?? c.decodeFlexibleIntIfPresent(.vid)
    }
}

struct OVKVideoFiles: Decodable, Hashable {
    let mp4144: String?
    let mp4240: String?
    let mp4360: String?
    let mp4480: String?
    let mp4720: String?
    let mp41080: String?
    let ogv480: String?
    let external: String?
    let discoveredMP4: [String]

    var bestPlaybackURL: URL? {
        let ordered = [mp41080, mp4720, mp4480, mp4360, mp4240, mp4144, ogv480, external] + discoveredMP4
        for raw in ordered.compactMap({ $0 }) {
            if let url = OVKVideo.extractMP4URL(from: raw) { return url }
        }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case mp4144 = "mp4_144"
        case mp4240 = "mp4_240"
        case mp4360 = "mp4_360"
        case mp4480 = "mp4_480"
        case mp4720 = "mp4_720"
        case mp41080 = "mp4_1080"
        case ogv480 = "ogv_480"
        case external
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mp4144 = try? c.decodeIfPresent(String.self, forKey: .mp4144)
        mp4240 = try? c.decodeIfPresent(String.self, forKey: .mp4240)
        mp4360 = try? c.decodeIfPresent(String.self, forKey: .mp4360)
        mp4480 = try? c.decodeIfPresent(String.self, forKey: .mp4480)
        mp4720 = try? c.decodeIfPresent(String.self, forKey: .mp4720)
        mp41080 = try? c.decodeIfPresent(String.self, forKey: .mp41080)
        ogv480 = try? c.decodeIfPresent(String.self, forKey: .ogv480)
        external = try? c.decodeIfPresent(String.self, forKey: .external)

        // Собираем нестандартные ключи `files`, чтобы не потерять прямую cdn.openvk.org/...mp4 ссылку.
        if let raw = try? decoder.container(keyedBy: AnyCodingKey.self) {
            discoveredMP4 = raw.allKeys.compactMap { key in
                (try? raw.decode(String.self, forKey: key)).flatMap { OVKVideo.extractMP4URL(from: $0)?.absoluteString }
            }
        } else {
            discoveredMP4 = []
        }
    }
}

struct OVKVideoImage: Decodable, Hashable {
    let url: String?
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey { case url, width, height }

    init(url: String?, width: Int?, height: Int?) {
        self.url = url
        self.width = width
        self.height = height
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        width = c.decodeFlexibleIntIfPresent(.width)
        height = c.decodeFlexibleIntIfPresent(.height)
    }
}

private struct OVKAudioSender: Decodable, Hashable {
    let id: Int?
    enum CodingKeys: String, CodingKey { case id }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleIntIfPresent(.id)
    }
}

/// Обложка альбома/аудиозаписи. На разных OpenVK-инстансах поле может называться
/// `cover`, `photo`, `thumb`, `image` или лежать внутри объекта `album`.
private struct OVKAudioArtwork: Decodable, Hashable {
    let url: String?

    enum CodingKeys: String, CodingKey {
        case url, src, image, photo, cover, thumb
        case photo50 = "photo_50", photo100 = "photo_100", photo200 = "photo_200", photo300 = "photo_300"
        case photo600 = "photo_600", albumArt = "album_art", coverUrl = "cover_url"
    }

    init(from decoder: Decoder) throws {
        // OpenVK может вернуть обложку как строку или как объект с несколькими размерами.
        // Не строим длинную цепочку `??`: Swift иногда не успевает типизировать такие выражения.
        if let single = try? decoder.singleValueContainer(), let value = try? single.decode(String.self) {
            url = value
            return
        }

        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = OVKAudioArtwork.firstString(in: c, keys: [
            .photo600, .photo300, .photo200, .photo100, .photo50,
            .coverUrl, .albumArt, .cover, .image, .photo, .thumb, .src, .url
        ])
    }

    /// Возвращает первую непустую строку из набора ключей. Отдельная функция разгружает
    /// Swift type-checker и делает список fallback-полей читаемым.
    private static func firstString(
        in container: KeyedDecodingContainer<CodingKeys>,
        keys: [CodingKeys]
    ) -> String? {
        for key in keys {
            // `try? decodeIfPresent` уже возвращает Optional со строкой.
            // Поэтому здесь нужен только один `if let`; повторный `let value`
            // ломает компиляцию ошибкой “conditional binding must have Optional type”.
            if let value = try? container.decodeIfPresent(String.self, forKey: key),
               !value.isEmpty {
                return value
            }
        }
        return nil
    }
}

/// Аудиозапись OpenVK. Хранит прямую ссылку `url`, если API её отдал.
///
/// В результатах `Audio.search` OpenVK иногда возвращает `aid` + объект `user`,
/// но не возвращает отдельный `owner_id`. Для кэша это не важно, потому что кэш
/// скачивает файл по `url`; для `Audio.add` owner_id обязателен, поэтому здесь
/// ownerId берётся из `owner_id`, `owner`, `oid` или `user.id`.
struct OVKAudio: Identifiable, Decodable, Hashable {
    let id: Int?
    let ownerId: Int?
    let artist: String?
    let title: String?
    let url: String?
    let duration: Int?
    let uniqueId: String?
    let artworkURLString: String?

    var playbackURL: URL? {
        guard let url, !url.isEmpty else { return nil }
        return URL(string: url)
    }

    var artworkURL: URL? {
        guard let artworkURLString, !artworkURLString.isEmpty else { return nil }
        return URL(string: artworkURLString)
    }

    var stablePlaybackId: String {
        if let ownerId, let id { return "audio_\(ownerId)_\(id)" }
        if let uniqueId { return "audio_\(uniqueId)" }
        if let id { return "audio_\(id)" }
        return url ?? displayTitle
    }

    /// Ключ без префикса нужен для сравнения найденного трека с уже добавленными аудио.
    var mediaKey: String {
        if let ownerId, let id { return "\(ownerId)_\(id)" }
        if let uniqueId { return uniqueId }
        if let id { return "unknown_\(id)" }
        return stablePlaybackId
    }

    var displayTitle: String {
        let name = [artist, title].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: " — ")
        return name.isEmpty ? "Аудиозапись" : name
    }

    enum CodingKeys: String, CodingKey {
        case id, aid, audioId = "audio_id", ownerId = "owner_id", owner, oid, artist, title, url, duration
        case uniqueId = "unique_id"
        case user, album, cover, photo, thumb, image
        case photo50 = "photo_50", photo100 = "photo_100", photo200 = "photo_200", photo300 = "photo_300"
        case photo600 = "photo_600", albumArt = "album_art", coverUrl = "cover_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleIntIfPresent(.id)
            ?? c.decodeFlexibleIntIfPresent(.aid)
            ?? c.decodeFlexibleIntIfPresent(.audioId)
        let sender = (try? c.decodeIfPresent(OVKAudioSender.self, forKey: .user)) ?? nil
        ownerId = c.decodeFlexibleIntIfPresent(.ownerId)
            ?? c.decodeFlexibleIntIfPresent(.owner)
            ?? c.decodeFlexibleIntIfPresent(.oid)
            ?? sender?.id
        artist = try? c.decodeIfPresent(String.self, forKey: .artist)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        duration = c.decodeFlexibleIntIfPresent(.duration)
        uniqueId = try? c.decodeIfPresent(String.self, forKey: .uniqueId)

        // Сначала пробуем плоские поля с URL обложки, затем вложенные объекты.
        // Так код компилируется быстрее и проще расширяется под новые ответы API.
        artworkURLString = OVKAudio.firstArtworkURL(in: c)
    }

    /// Находит первую доступную обложку аудио. Вынесено из init, потому что длинная
    /// цепочка optional fallback иногда вызывает ошибку компилятора
    /// “unable to type-check this expression in reasonable time”.
    private static func firstArtworkURL(in container: KeyedDecodingContainer<CodingKeys>) -> String? {
        let flatKeys: [CodingKeys] = [
            .photo600, .photo300, .photo200, .photo100, .photo50,
            .coverUrl, .albumArt
        ]
        for key in flatKeys {
            // Как и выше, не делаем повторный optional binding: после `if let`
            // переменная `value` уже имеет тип `String`, а не `String?`.
            if let value = try? container.decodeIfPresent(String.self, forKey: key),
               !value.isEmpty {
                return value
            }
        }

        let objectKeys: [CodingKeys] = [.cover, .album, .photo, .thumb, .image]
        for key in objectKeys {
            // `decodeIfPresent` для объекта возвращает уже распакованный `OVKAudioArtwork`.
            // Поэтому `let artwork` второй раз здесь тоже не нужен.
            if let artwork = try? container.decodeIfPresent(OVKAudioArtwork.self, forKey: key),
               let value = artwork.url,
               !value.isEmpty {
                return value
            }
        }

        return nil
    }
}

struct OVKLink: Decodable, Hashable { let url: String?; let title: String?; let description: String? }

struct OVKConversation: Identifiable, Decodable, Hashable {
    let id: Int
    let peerId: Int?
    let title: String?
    let lastMessage: OVKMessage?
}

struct OVKMessage: Identifiable, Decodable, Hashable {
    let id: Int
    let fromId: Int?
    let date: Date?
    let text: String?
}

private struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue; self.intValue = nil }
    init?(intValue: Int) { self.stringValue = String(intValue); self.intValue = intValue }
}

private struct EmptyDecodable: Decodable {}

private extension KeyedDecodingContainer {
    func decodeFlexibleIntIfPresent(_ key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) { return Int(value) ?? Int(Double(value) ?? 0) }
        return nil
    }

    func decodeFlexibleDateIfPresent(_ key: Key) -> Date? {
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Date(timeIntervalSince1970: value) }
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return Date(timeIntervalSince1970: TimeInterval(value)) }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            if let number = Double(value) { return Date(timeIntervalSince1970: number) }
            return ISO8601DateFormatter().date(from: value)
        }
        return nil
    }

    func decodeLossyArrayIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) -> [T]? {
        guard var array = try? nestedUnkeyedContainer(forKey: key) else { return nil }
        var result: [T] = []
        while !array.isAtEnd {
            if let item = try? array.decode(T.self) {
                result.append(item)
            } else {
                _ = try? array.decode(EmptyDecodable.self)
            }
        }
        return result
    }
}

extension DecodingError {
    var readableDescription: String {
        switch self {
        case .typeMismatch(let type, let context): return "несовпадение типа \(type) в \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .valueNotFound(let type, let context): return "не найдено значение \(type) в \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .keyNotFound(let key, let context): return "не найден ключ \(key.stringValue) в \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .dataCorrupted(let context): return "повреждённые данные в \(context.codingPath.map(\.stringValue).joined(separator: ".")): \(context.debugDescription)"
        @unknown default: return localizedDescription
        }
    }
}

// MARK: - Upload targets and photo models

/// Ответ `Audio.getUploadServer`: upload_url для multipart-загрузки аудиофайла.
struct OVKAudioUploadTarget: Decodable {
    let uploadURL: URL?

    enum CodingKeys: String, CodingKey { case uploadURL = "upload_url", uploadUrl = "uploadUrl", url }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .uploadURL))
            ?? (try? c.decodeIfPresent(String.self, forKey: .uploadUrl))
            ?? (try? c.decodeIfPresent(String.self, forKey: .url))
        uploadURL = raw.flatMap { URL(string: $0) }
    }
}

/// Ответ upload-сервера аудио. На разных инстансах набор полей может отличаться,
/// поэтому сохраняем всё, что нужно Audio.save, и фильтруем пустые значения.
struct OVKAudioUploadResult: Decodable {
    let server: String?
    let audio: String?
    let hash: String?
    let file: String?

    private enum Keys: String, CodingKey { case server, audio, hash, file }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        server = (try? c.decode(String.self, forKey: .server)) ?? (try? c.decode(Int.self, forKey: .server)).map(String.init)
        audio = try? c.decode(String.self, forKey: .audio)
        hash = try? c.decode(String.self, forKey: .hash)
        file = try? c.decode(String.self, forKey: .file)
    }

    var saveQuery: [String: String] {
        var query: [String: String] = [:]
        if let server, !server.isEmpty { query["server"] = server }
        if let audio, !audio.isEmpty { query["audio"] = audio }
        if let hash, !hash.isEmpty { query["hash"] = hash }
        if let file, !file.isEmpty { query["file"] = file }
        return query
    }
}

/// Фотоальбом OpenVK. Системный альбом «Фотографии со страницы» создаётся в коде,
/// потому что он должен быть виден всегда, даже если Photos.getAlbums его не вернул.
struct OVKPhotoAlbum: Identifiable, Decodable, Hashable {
    let id: Int?
    let title: String
    let size: Int?
    let thumbURLString: String?
    let systemKind: String?

    var thumbURL: URL? {
        guard let thumbURLString, !thumbURLString.isEmpty else { return nil }
        return URL(string: thumbURLString)
    }

    var isProfilePhotosAlbum: Bool {
        if systemKind == "profile" { return true }
        let lower = title.lowercased()
        return lower.contains("фотографии со страницы") || lower.contains("profile") || id == -7 || id == -6
    }

    /// Для профиля пробуем несколько популярных значений album_id. Обычные альбомы
    /// используют свой числовой id.
    var photoQueryValues: [String?] {
        if isProfilePhotosAlbum { return ["profile", "wall", "-7", "-6", nil] }
        if let id { return [String(id)] }
        return [nil]
    }

    static let profilePhotos = OVKPhotoAlbum(id: nil, title: "Фотографии со страницы", size: nil, thumbURLString: nil, systemKind: "profile")

    enum CodingKeys: String, CodingKey {
        case id, aid, albumId = "album_id", title, size, thumbId = "thumb_id", thumbSrc = "thumb_src", thumbURL = "thumb_url"
        case photo, image, cover
    }

    init(id: Int?, title: String, size: Int?, thumbURLString: String?, systemKind: String?) {
        self.id = id
        self.title = title
        self.size = size
        self.thumbURLString = thumbURLString
        self.systemKind = systemKind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleIntIfPresent(.id) ?? c.decodeFlexibleIntIfPresent(.aid) ?? c.decodeFlexibleIntIfPresent(.albumId)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Альбом"
        size = c.decodeFlexibleIntIfPresent(.size)
        systemKind = nil
        thumbURLString = OVKPhotoAlbum.firstThumbString(in: c)
    }

    private static func firstThumbString(in container: KeyedDecodingContainer<CodingKeys>) -> String? {
        for key in [CodingKeys.thumbURL, .thumbSrc, .photo, .image, .cover] {
            if let value = try? container.decodeIfPresent(String.self, forKey: key), !value.isEmpty { return value }
        }
        return nil
    }
}

/// Ответ `Photos.getUploadServer` / `Photos.getWallUploadServer`.
struct OVKPhotoUploadTarget: Decodable {
    let uploadURL: URL?

    enum CodingKeys: String, CodingKey { case uploadURL = "upload_url", uploadUrl = "uploadUrl", url }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .uploadURL))
            ?? (try? c.decodeIfPresent(String.self, forKey: .uploadUrl))
            ?? (try? c.decodeIfPresent(String.self, forKey: .url))
        uploadURL = raw.flatMap { URL(string: $0) }
    }
}

/// Ответ upload-сервера фото. Поля `photo`, `photos_list`, `server`, `hash` затем
/// передаются в Photos.save или Photos.saveWallPhoto.
struct OVKPhotoUploadResult: Decodable {
    let server: String?
    let photo: String?
    let photosList: String?
    let hash: String?

    enum CodingKeys: String, CodingKey { case server, photo, photosList = "photos_list", hash }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        server = (try? c.decode(String.self, forKey: .server)) ?? (try? c.decode(Int.self, forKey: .server)).map(String.init)
        photo = try? c.decode(String.self, forKey: .photo)
        photosList = try? c.decode(String.self, forKey: .photosList)
        hash = try? c.decode(String.self, forKey: .hash)
    }

    var albumSaveQuery: [String: String] {
        var query: [String: String] = [:]
        if let server, !server.isEmpty { query["server"] = server }
        if let photosList, !photosList.isEmpty { query["photos_list"] = photosList }
        if let photo, !photo.isEmpty { query["photo"] = photo }
        if let hash, !hash.isEmpty { query["hash"] = hash }
        return query
    }

    var wallSaveQuery: [String: String] {
        var query: [String: String] = [:]
        if let server, !server.isEmpty { query["server"] = server }
        if let photo, !photo.isEmpty { query["photo"] = photo }
        if let hash, !hash.isEmpty { query["hash"] = hash }
        return query
    }
}

// MARK: - Media attachment save responses

/// Минимальная ссылка на сохранённое медиа. Методы Photos.saveWallPhoto,
/// Audio.save и некоторые upload-серверы OpenVK возвращают разные имена ID,
/// поэтому декодируем все распространённые варианты в одну модель.
struct OVKMediaIdentity: Decodable, Hashable {
    let accessKey: String?
    let id: Int?
    let ownerId: Int?

    enum CodingKeys: String, CodingKey {
        case accessKey = "access_key"
        case id, aid, vid, pid
        case audioId = "audio_id", videoId = "video_id", photoId = "photo_id"
        case ownerId = "owner_id", owner, oid
    }

    init(id: Int?, ownerId: Int?) {
        accessKey = nil
        self.id = id
        self.ownerId = ownerId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accessKey = try? c.decodeIfPresent(String.self, forKey: .accessKey)
        id = c.decodeFlexibleIntIfPresent(.id)
            ?? c.decodeFlexibleIntIfPresent(.audioId)
            ?? c.decodeFlexibleIntIfPresent(.videoId)
            ?? c.decodeFlexibleIntIfPresent(.photoId)
            ?? c.decodeFlexibleIntIfPresent(.aid)
            ?? c.decodeFlexibleIntIfPresent(.vid)
            ?? c.decodeFlexibleIntIfPresent(.pid)
        ownerId = c.decodeFlexibleIntIfPresent(.ownerId)
            ?? c.decodeFlexibleIntIfPresent(.owner)
            ?? c.decodeFlexibleIntIfPresent(.oid)
    }
}

/// Нормализует одиночный объект, массив и контейнер `items`/`photo`/`video`/`audio`.
/// Это позволяет прикрепить только что загруженный файл, не делая ненадёжный
/// повторный поиск «самого нового» объекта в медиатеке пользователя.
struct OVKMediaSaveResult: Decodable {
    let identity: OVKMediaIdentity?

    enum CodingKeys: String, CodingKey { case items, photo, photos, video, videos, audio, audios }

    init(from decoder: Decoder) throws {
        if let values = try? [OVKMediaIdentity](from: decoder),
           let value = values.first(where: { $0.id != nil }) {
            identity = value
            return
        }
        if let value = try? OVKMediaIdentity(from: decoder), value.id != nil {
            identity = value
            return
        }

        let c = try decoder.container(keyedBy: CodingKeys.self)
        for key in [CodingKeys.items, .photos, .videos, .audios] {
            if let values = try? c.decodeIfPresent([OVKMediaIdentity].self, forKey: key),
               let value = values.first(where: { $0.id != nil }) {
                identity = value
                return
            }
        }
        for key in [CodingKeys.photo, .video, .audio] {
            if let value = try? c.decodeIfPresent(OVKMediaIdentity.self, forKey: key),
               value.id != nil {
                identity = value
                return
            }
        }
        identity = nil
    }
}

// OpenVK for Apple Watch
// Файл: OpenVKWatchModels.swift
// Назначение: компактные и устойчивые модели ответов OpenVK API для watchOS.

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

struct OVKAPIError: Decodable, Error {
    let errorCode: Int?
    let errorMsg: String?

    enum CodingKeys: String, CodingKey {
        case errorCode = "error_code"
        case errorMsg = "error_msg"
    }
}

struct OpenVKErrorEnvelope: Decodable {
    let error: OVKAPIError?
}

/// Принимает распространённые варианты успешного ответа: true, 1, строку или объект.
struct OVKFlexibleResult: Decodable {
    let success: Bool

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let result = try? value.decode(Bool.self) {
            success = result
        } else if let result = try? value.decode(Int.self) {
            success = result != 0
        } else if let result = try? value.decode(String.self) {
            success = ["1", "true", "ok"].contains(result.lowercased())
        } else {
            success = true
        }
    }
}

/// OpenVK-инстансы могут вернуть либо массив, либо объект { count, items }.
struct OVKList<T: Decodable>: Decodable {
    let count: Int?
    let items: [T]?
    let nextFrom: String?

    enum CodingKeys: String, CodingKey {
        case count, items
        case nextFrom = "next_from"
    }

    init(from decoder: Decoder) throws {
        if let array = try? [T](from: decoder) {
            count = array.count
            items = array
            nextFrom = nil
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        count = container.flexibleInt(.count)
        items = container.lossyArray(T.self, forKey: .items)
        nextFrom = (try? container.decodeIfPresent(String.self, forKey: .nextFrom))
            ?? container.flexibleInt(.nextFrom).map(String.init)
    }
}

struct OVKExtendedList<T: Decodable>: Decodable {
    let count: Int?
    let items: [T]?
    let profiles: [OVKUser]?
    let groups: [OVKGroup]?

    enum CodingKeys: String, CodingKey {
        case count, items, profiles, groups
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        count = container.flexibleInt(.count)
        items = container.lossyArray(T.self, forKey: .items)
        profiles = container.lossyArray(OVKUser.self, forKey: .profiles)
        groups = container.lossyArray(OVKGroup.self, forKey: .groups)
    }
}

struct OVKUser: Identifiable, Codable, Hashable {
    let id: Int
    let firstName: String?
    let lastName: String?
    let screenName: String?
    let status: String?
    let photo50: String?
    let photo100: String?
    let photo200: String?

    var displayName: String {
        let value = [firstName, lastName].compactMap { $0 }.joined(separator: " ")
        return value.isEmpty ? "Пользователь #\(id)" : value
    }

    var avatarURL: URL? {
        URL(string: photo200 ?? photo100 ?? photo50 ?? "")
    }

    enum CodingKeys: String, CodingKey {
        case id
        case firstName = "first_name"
        case lastName = "last_name"
        case screenName = "screen_name"
        case status
        case photo50 = "photo_50"
        case photo100 = "photo_100"
        case photo200 = "photo_200"
    }

    init(from decoder: Decoder) throws {
        if let id = try? decoder.singleValueContainer().decode(Int.self) {
            self.id = id
            firstName = nil
            lastName = nil
            screenName = nil
            status = nil
            photo50 = nil
            photo100 = nil
            photo200 = nil
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.flexibleInt(.id) ?? 0
        firstName = try? container.decodeIfPresent(String.self, forKey: .firstName)
        lastName = try? container.decodeIfPresent(String.self, forKey: .lastName)
        screenName = try? container.decodeIfPresent(String.self, forKey: .screenName)
        status = try? container.decodeIfPresent(String.self, forKey: .status)
        photo50 = try? container.decodeIfPresent(String.self, forKey: .photo50)
        photo100 = try? container.decodeIfPresent(String.self, forKey: .photo100)
        photo200 = try? container.decodeIfPresent(String.self, forKey: .photo200)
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

    enum CodingKeys: String, CodingKey {
        case id, name
        case screenName = "screen_name"
        case photo50 = "photo_50"
        case photo100 = "photo_100"
        case photo200 = "photo_200"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.flexibleInt(.id) ?? 0
        name = try? container.decodeIfPresent(String.self, forKey: .name)
        screenName = try? container.decodeIfPresent(String.self, forKey: .screenName)
        photo50 = try? container.decodeIfPresent(String.self, forKey: .photo50)
        photo100 = try? container.decodeIfPresent(String.self, forKey: .photo100)
        photo200 = try? container.decodeIfPresent(String.self, forKey: .photo200)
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
        return ownerId
    }

    enum CodingKeys: String, CodingKey {
        case id
        case ownerId = "owner_id"
        case fromId = "from_id"
        case sourceId = "source_id"
        case postId = "post_id"
        case reply = "reply_to_comment", legacyReply = "reply_to_cid", replyUser = "reply_to_uid"
        case copies = "copy_history"
        case geo, date, text, likes, reposts, comments, attachments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let identifier = container.flexibleInt(.id) ?? container.flexibleInt(.postId) else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: decoder.codingPath, debugDescription: "Нет ID записи"))
        }
        id = identifier
        ownerId = container.flexibleInt(.ownerId) ?? container.flexibleInt(.sourceId)
        fromId = container.flexibleInt(.fromId)
        sourceId = container.flexibleInt(.sourceId)
        replyToID = container.flexibleInt(.reply) ?? container.flexibleInt(.legacyReply)
        replyToUserID = container.flexibleInt(.replyUser)
        copies = container.lossyArray(OVKWallPost.self, forKey: .copies)
        date = container.flexibleDate(.date)
        text = try? container.decodeIfPresent(String.self, forKey: .text)
        likes = try? container.decodeIfPresent(OVKCounters.self, forKey: .likes)
        geo = try? container.decode(PostLocation.self, forKey: .geo)
        reposts = try? container.decodeIfPresent(OVKCounters.self, forKey: .reposts)
        comments = try? container.decodeIfPresent(OVKCounters.self, forKey: .comments)
        attachments = container.lossyArray(OVKAttachment.self, forKey: .attachments)
    }
}

struct OVKAttachment: Decodable, Hashable {
    let type: String?
    var photo: OVKPhoto?
    let video: OVKVideo?
    let audio: OVKAudio?
    let link: OVKLink?
    let doc: OVKDocument?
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

    enum CodingKeys: String, CodingKey {
        case likes, comments, accessKey = "access_key", photo2560 = "photo_2560", caption, id, text, sizes
        case ownerId = "owner_id"
        case photo604 = "photo_604"
        case photo807 = "photo_807"
        case photo1280 = "photo_1280"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.flexibleInt(.id)
        ownerId = container.flexibleInt(.ownerId)
        text = (try? container.decode(String.self, forKey: .text)) ?? (try? container.decode(String.self, forKey: .caption))
        accessKey = try? container.decode(String.self, forKey: .accessKey)
        likes = try? container.decode(OVKCounters.self, forKey: .likes)
        comments = try? container.decode(OVKCounters.self, forKey: .comments)
        photo2560 = try? container.decode(String.self, forKey: .photo2560)
        photo604 = try? container.decodeIfPresent(String.self, forKey: .photo604)
        photo807 = try? container.decodeIfPresent(String.self, forKey: .photo807)
        photo1280 = try? container.decodeIfPresent(String.self, forKey: .photo1280)
        sizes = container.lossyArray(OVKPhotoSize.self, forKey: .sizes)
    }
}

struct OVKPhotoSize: Decodable, Hashable {
    let type: String?
    let url: String?
    let width: Int?
    let height: Int?

    enum CodingKeys: String, CodingKey { case type, url, width, height }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try? container.decodeIfPresent(String.self, forKey: .type)
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        width = container.flexibleInt(.width)
        height = container.flexibleInt(.height)
    }
}

struct OVKAudio: Identifiable, Decodable, Hashable {
    let id: Int?
    let ownerId: Int?
    let artist: String?
    let title: String?
    let url: String?
    let duration: Int?

    var playbackURL: URL? { url.flatMap(URL.init(string:)) }
    var stableId: String {
        if let ownerId, let id { return "\(ownerId)_\(id)" }
        return url ?? displayTitle
    }
    /// Безопасное стабильное имя для локального файла. В ссылке могут быть `/`,
    /// query-параметры и временная подпись, поэтому URL нельзя использовать как имя.
    private var restoredKey: String?
    var offlineCacheKey: String {
        if let restoredKey { return restoredKey }
        if let ownerId, let id { return "audio_\(ownerId)_\(id)" }
        if let id { return "audio_unknown_\(id)" }
        return "audio_\(Self.fnv1a64(stableId))"
    }
    var displayTitle: String {
        let result = [artist, title].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: " — ")
        return result.isEmpty ? "Аудиозапись" : result
    }

    enum CodingKeys: String, CodingKey {
        case id, aid, artist, title, url, duration, owner, oid
        case audioId = "audio_id"
        case ownerId = "owner_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.flexibleInt(.id)
            ?? container.flexibleInt(.aid)
            ?? container.flexibleInt(.audioId)
        ownerId = container.flexibleInt(.ownerId)
            ?? container.flexibleInt(.owner)
            ?? container.flexibleInt(.oid)
        artist = try? container.decodeIfPresent(String.self, forKey: .artist)
        title = try? container.decodeIfPresent(String.self, forKey: .title)
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        duration = container.flexibleInt(.duration)
    }

    /// Нужен для восстановления каталога локальных записей без ответа API.
    init(
        id: Int?,
        ownerId: Int?,
        artist: String?,
        title: String?,
        url: String?,
        duration: Int?,
        cacheKey: String? = nil
    ) {
        restoredKey = cacheKey
        self.id = id
        self.ownerId = ownerId
        self.artist = artist
        self.title = title
        self.url = url
        self.duration = duration
    }

    private static func fnv1a64(_ value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }
}

struct OVKVideo: Identifiable, Decodable, Hashable {
    let id: Int?
    let ownerId: Int?
    let title: String?
    let image: [OVKVideoImage]?
    let photoURLString: String?
    let files: OVKVideoFiles?
    let url: String?
    let player: String?
    let link: String?

    var previewURL: URL? {
        if let value = image?.sorted(by: { ($0.width ?? 0) < ($1.width ?? 0) }).last?.url {
            return URL(string: value)
        }
        return URL(string: photoURLString ?? "")
    }

    var externalPlaybackURL: URL? {
        let candidates = [files?.external, player, link, url].compactMap { $0 }
        for value in candidates {
            let normalized = value.replacingOccurrences(of: "\\/", with: "/")
            if let result = URL(string: normalized), result.scheme?.hasPrefix("http") == true {
                return result
            }
        }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case id, vid, title, image, files, url, player, link, owner, oid
        case videoId = "video_id"
        case ownerId = "owner_id"
        case photo, photo320 = "photo_320", photo640 = "photo_640", photo800 = "photo_800"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.flexibleInt(.id)
            ?? container.flexibleInt(.videoId)
            ?? container.flexibleInt(.vid)
        ownerId = container.flexibleInt(.ownerId)
            ?? container.flexibleInt(.owner)
            ?? container.flexibleInt(.oid)
        title = try? container.decodeIfPresent(String.self, forKey: .title)
        files = try? container.decodeIfPresent(OVKVideoFiles.self, forKey: .files)
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        player = try? container.decodeIfPresent(String.self, forKey: .player)
        link = try? container.decodeIfPresent(String.self, forKey: .link)

        if let values = container.lossyArray(OVKVideoImage.self, forKey: .image) {
            image = values
        } else if let value = try? container.decodeIfPresent(String.self, forKey: .image) {
            image = [OVKVideoImage(url: value, width: nil, height: nil)]
        } else {
            image = nil
        }

        photoURLString =
            (try? container.decodeIfPresent(String.self, forKey: .photo800))
            ?? (try? container.decodeIfPresent(String.self, forKey: .photo640))
            ?? (try? container.decodeIfPresent(String.self, forKey: .photo320))
            ?? (try? container.decodeIfPresent(String.self, forKey: .photo))
    }
}

struct OVKVideoFiles: Decodable, Hashable {
    let external: String?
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
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        width = container.flexibleInt(.width)
        height = container.flexibleInt(.height)
    }
}

struct OVKLink: Decodable, Hashable {
    let url: String?
    let title: String?
    let description: String?
}

struct OVKMessage: Identifiable, Decodable, Hashable {
    let id: Int
    let fromId: Int?
    let peerId: Int?
    let date: Date?
    let text: String?

    enum CodingKeys: String, CodingKey {
        case id, date, text
        case fromId = "from_id"
        case peerId = "peer_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.flexibleInt(.id) ?? Int.random(in: 1...Int.max)
        fromId = container.flexibleInt(.fromId)
        peerId = container.flexibleInt(.peerId)
        date = container.flexibleDate(.date)
        text = try? container.decodeIfPresent(String.self, forKey: .text)
    }
}

private struct OVKPeer: Decodable {
    let id: Int?

    enum CodingKeys: String, CodingKey { case id }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.flexibleInt(.id)
    }
}

private struct OVKChatSettings: Decodable {
    let title: String?
}

private struct OVKConversationPayload: Decodable {
    let peer: OVKPeer?
    let chatSettings: OVKChatSettings?

    enum CodingKeys: String, CodingKey {
        case peer
        case chatSettings = "chat_settings"
    }
}

struct OVKConversation: Identifiable, Decodable, Hashable {
    let id: Int
    let peerId: Int?
    let title: String?
    let lastMessage: OVKMessage?

    enum CodingKeys: String, CodingKey {
        case id, title, conversation, peer
        case peerId = "peer_id"
        case lastMessage = "last_message"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let payload = try? container.decodeIfPresent(OVKConversationPayload.self, forKey: .conversation)
        let directPeer = try? container.decodeIfPresent(OVKPeer.self, forKey: .peer)
        lastMessage = try? container.decodeIfPresent(OVKMessage.self, forKey: .lastMessage)
        peerId = container.flexibleInt(.peerId)
            ?? payload?.peer?.id
            ?? directPeer?.id
            ?? lastMessage?.peerId
        id = container.flexibleInt(.id) ?? peerId ?? Int.random(in: 1...Int.max)
        title = (try? container.decodeIfPresent(String.self, forKey: .title))
            ?? payload?.chatSettings?.title
    }
}

private struct EmptyDecodable: Decodable {}

private extension KeyedDecodingContainer {
    func flexibleInt(_ key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return Int(value) ?? Int(Double(value) ?? 0)
        }
        return nil
    }

    func flexibleDate(_ key: Key) -> Date? {
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return Date(timeIntervalSince1970: value)
        }
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return Date(timeIntervalSince1970: TimeInterval(value))
        }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            if let seconds = Double(value) { return Date(timeIntervalSince1970: seconds) }
            return ISO8601DateFormatter().date(from: value)
        }
        return nil
    }

    func lossyArray<T: Decodable>(_ type: T.Type, forKey key: Key) -> [T]? {
        guard var container = try? nestedUnkeyedContainer(forKey: key) else { return nil }
        var result: [T] = []
        while !container.isAtEnd {
            if let value = try? container.decode(T.self) {
                result.append(value)
            } else {
                _ = try? container.decode(EmptyDecodable.self)
            }
        }
        return result
    }
}

extension DecodingError {
    var watchReadableDescription: String {
        switch self {
        case .typeMismatch(let type, let context):
            return "тип \(type), путь \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .valueNotFound(let type, let context):
            return "нет значения \(type), путь \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .keyNotFound(let key, let context):
            return "нет ключа \(key.stringValue), путь \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .dataCorrupted(let context):
            return "повреждённые данные: \(context.debugDescription)"
        @unknown default:
            return localizedDescription
        }
    }
}

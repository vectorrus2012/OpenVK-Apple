// Общий формат вложений OpenVK для постов и комментариев.
import Foundation

enum ComposerMediaKind: String, CaseIterable, Identifiable {
    case photo = "Фотография"
    case video = "Видеозапись"
    case audio = "Аудиозапись"
    case doc = "Документ"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .photo: return "photo"
        case .video: return "play.rectangle"
        case .audio: return "music.note"
        case .doc: return "doc.text"
        }
    }

    func token(owner: Int, id: Int, key: String? = nil) -> String {
        let base = "\(tokenPrefix)\(owner)_\(id)"
        guard let key, !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return base }
        return base + "_" + key
    }

    var tokenPrefix: String {
        switch self {
        case .photo: return "photo"
        case .video: return "video"
        case .audio: return "audio"
        case .doc: return "doc"
        }
    }
}

struct OVKDocument: Decodable, Hashable {
    let id: Int?
    let ownerID: Int?
    let visiblyPublic: Bool
    let title: String
    let size: Int?
    let ext: String?
    let url: URL?
    let accessKey: String?

    private enum Keys: String, CodingKey {
        case id, did, title, size, ext, url, is_hidden, is_public, is_private
        case owner = "owner_id"
        case accessKey = "access_key"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func int(_ key: Keys) -> Int? {
            (try? c.decode(Int.self, forKey: key)) ?? (try? c.decode(String.self, forKey: key)).flatMap(Int.init)
        }
        func flag(_ key: Keys) -> Bool? {
            (try? c.decode(Bool.self, forKey: key)) ?? int(key).map { $0 == 1 }
        }
        let hidden = flag(.is_hidden)
        let isPublic = flag(.is_public)
        let isPrivate = flag(.is_private)
        // В общем списке не показываем приватные файлы или документы со скрытым автором.
        visiblyPublic = hidden != true && isPublic != false && isPrivate != true &&
            (hidden == false || isPublic == true || isPrivate == false)
        id = int(.id) ?? int(.did)
        // В OpenVK owner_id документа может отличаться от ID текущего пользователя.
        ownerID = int(.owner)
        size = int(.size)
        let name = (try? c.decode(String.self, forKey: .title)) ?? ""
        title = name.isEmpty ? "Документ" : name
        ext = try? c.decode(String.self, forKey: .ext)
        accessKey = try? c.decode(String.self, forKey: .accessKey)
        if let raw = try? c.decode(String.self, forKey: .url), let link = URL(string: raw),
           let scheme = link.scheme?.lowercased(), ["https", "http"].contains(scheme), link.host != nil {
            url = link
        } else { url = nil }
    }

    var subtitle: String {
        let bytes = size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        return [ext?.uppercased(), bytes].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var attachment: ComposerAttachment? {
        guard let id, id > 0, let ownerID else { return nil }
        let token = ComposerMediaKind.doc.token(owner: ownerID, id: id, key: accessKey)
        return ComposerAttachment(token: token, kind: .doc, title: title, subtitle: subtitle, previewURL: nil)
    }
}

/// В форму попадают только ссылки, уже подтверждённые сервером.
struct ComposerAttachment: Identifiable, Hashable {
    let token: String
    let kind: ComposerMediaKind
    let title: String
    let subtitle: String
    let previewURL: URL?
    var id: String { token }
}

struct WallDraft {
    static let limit = 10
    private(set) var items: [ComposerAttachment] = []
    var remaining: Int { Self.limit - items.count }
    var hasVideo: Bool { items.contains { $0.kind == .video } }

    mutating func add(_ item: ComposerAttachment) {
        guard remaining > 0, !items.contains(where: { $0.id == item.id }) else { return }
        items.append(item)
    }

    mutating func remove(_ item: ComposerAttachment) {
        items.removeAll { $0.id == item.id }
    }

    mutating func replace(_ item: ComposerAttachment, with copy: ComposerAttachment) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        if copy.id != item.id && items.contains(where: { $0.id == copy.id }) {
            items.remove(at: index)
        } else {
            items[index] = copy
        }
    }

    func fields(text: String) -> [String: String]? {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty || !items.isEmpty else { return nil }
        var fields: [String: String] = [:]
        if !message.isEmpty { fields["message"] = message }
        if !items.isEmpty { fields["attachments"] = items.map(\.token).joined(separator: ",") }
        return fields
    }
}

// Поля access_key, video и photo встречаются и у объектов, вложенных в ответ библиотеки.
struct LibraryEntry<Value: Decodable>: Decodable {
    let value: Value
    let key: String?
    enum Keys: String, CodingKey { case accessKey = "access_key", photo, video, audio, doc }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        // У аудио поле photo может содержать объект обложки со своим ID.
        // Поддерживаем обёртку только для запрошенного типа вложения.
        let keyForValue: Keys?
        switch Value.self {
        case is OVKAudio.Type: keyForValue = .audio
        case is OVKPhoto.Type: keyForValue = .photo
        case is OVKVideo.Type: keyForValue = .video
        case is OVKDocument.Type: keyForValue = .doc
        default: keyForValue = nil
        }
        let source: Decoder
        if let keyForValue, (try? c.nestedContainer(keyedBy: Keys.self, forKey: keyForValue)) != nil {
            source = try c.superDecoder(forKey: keyForValue)
        } else {
            source = decoder
        }
        value = try Value(from: source)
        let fields = try source.container(keyedBy: Keys.self)
        key = (try? fields.decode(String.self, forKey: .accessKey)) ?? (try? c.decode(String.self, forKey: .accessKey))
    }
}

struct CreatedComment: Decodable {
    let id: Int?
    let accepted: Bool

    enum Keys: String, CodingKey { case id, cid, commentID = "comment_id" }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: Keys.self) {
            func number(_ key: Keys) -> Int? {
                (try? c.decode(Int.self, forKey: key)) ?? (try? c.decode(String.self, forKey: key)).flatMap(Int.init)
            }
            id = number(.commentID) ?? number(.cid) ?? number(.id)
            accepted = (id ?? 0) > 0
        } else {
            let item = try decoder.singleValueContainer()
            let string = try? item.decode(String.self)
            id = (try? item.decode(Int.self)) ?? string.flatMap(Int.init)
            accepted = (id ?? 0) > 0 || (try? item.decode(Bool.self)) == true
                || ["true", "ok"].contains(string?.lowercased() ?? "")
        }
    }
}

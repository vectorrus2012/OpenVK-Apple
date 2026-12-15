// Общие модели запросов и подтверждённых изменений. Проверяются без SwiftUI.
import Foundation

extension OVKWallPost {
    // Номер записи уникален только внутри стены. У гостевой записи from_id
    // определяет профиль автора, но никогда не заменяет владельца стены.
    var timelineID: String { "\(ownerId ?? sourceId ?? 0)_\(id)" }

    func wallOwner(_ context: Int?) -> Int? {
        [ownerId, sourceId, context].compactMap { $0 }.first { $0 != 0 }
    }
}

private extension KeyedDecodingContainer {
    func wallNumber(_ key: Key) -> Int? {
        if let n = try? decode(Int.self, forKey: key) { return n }
        if let value = try? decode(Bool.self, forKey: key) { return value ? 1 : 0 }
        return (try? decode(String.self, forKey: key)).flatMap(Int.init)
    }
}

struct OVKCounters: Decodable, Hashable {
    let count: Int?
    let userLikes: Int?

    init(count: Int?, userLikes: Int? = nil) {
        self.count = count
        self.userLikes = userLikes
    }

    private enum Keys: String, CodingKey { case count, userLikes = "user_likes" }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: Keys.self) {
            count = c.wallNumber(.count)
            userLikes = c.wallNumber(.userLikes)
        } else {
            let value = try decoder.singleValueContainer()
            count = (try? value.decode(Int.self)) ?? (try? value.decode(String.self)).flatMap(Int.init)
            userLikes = nil
        }
    }
}

// При обновлении лайков SwiftUI должен сохранить экран открытой фотографии.
extension OVKAttachment {
    var presentationID: AnyHashable {
        if let target = photo?.wallTarget { return AnyHashable(target) }
        return AnyHashable(self)
    }
}

extension OVKPhoto {
    // Не полагаемся на порядок размеров. Миниатюра в конце массива может быть самой маленькой.
    var bestURL: URL? {
        var variants: [(Int, String?)] = [(604, photo604), (807, photo807), (1280, photo1280), (2560, photo2560)]
        for size in sizes ?? [] {
            variants.append((max(size.width ?? 0, size.height ?? 0), size.url))
        }
        for (_, value) in variants.sorted(by: { $0.0 > $1.0 }) {
            if let value, let url = URL(string: value), let scheme = url.scheme?.lowercased(),
               ["http", "https"].contains(scheme), url.host != nil { return url }
        }
        return nil
    }

    var wallTarget: WallTarget? {
        guard let id, let ownerId, id > 0, ownerId != 0 else { return nil }
        return WallTarget(kind: .photo, owner: ownerId, id: id)
    }
}

struct WallTarget: Hashable {
    enum Kind: String { case post, comment, photo }
    let kind: Kind
    let owner: Int
    let id: Int
    var postID: Int? = nil

    static func post(_ item: OVKWallPost, context: Int?) -> Self? {
        guard item.id > 0, let owner = item.wallOwner(context) else { return nil }
        return Self(kind: .post, owner: owner, id: item.id)
    }

    func comment(_ id: Int) -> Self {
        Self(kind: .comment, owner: owner, id: id, postID: self.id)
    }

    // Не даём владельцу стены права автора гостевой записи или чужого комментария.
    func isMine(userID: Int?, fromID: Int?) -> Bool {
        guard let userID, userID > 0, id > 0, owner != 0 else { return false }
        return kind == .photo ? owner == userID : fromID == userID
    }

    var ids: [String: String] {
        ["owner_id": String(owner), kind.rawValue + "_id": String(id)]
    }

    var likeForm: [String: String] {
        ["type": kind.rawValue, "owner_id": String(owner), "item_id": String(id)]
    }

    func commentForm(_ fields: [String: String], replyingTo: Int?) -> [String: String] {
        var form = fields.merging(ids) { _, value in value }
        if let replyingTo, replyingTo > 0 { form["reply_to_comment"] = String(replyingTo) }
        return form
    }

    func mutation(text: String?) -> (method: String, form: [String: String]) {
        let edit = text != nil
        var form = ids
        // Отсутствие attachments сохраняет вложения, включая видео, пропущенные в getComments.
        if let text { form[kind == .photo ? "caption" : "message"] = text }
        switch kind {
        case .post: return (edit ? "Wall.edit" : "Wall.delete", form)
        case .comment: return (edit ? "Wall.editComment" : "Wall.deleteComment", form)
        case .photo: return (edit ? "Photos.edit" : "Photos.delete", form)
        }
    }
}

/// Likes.add/delete возвращают {likes: N}, где N = 0 тоже означает успех.
struct WallLikeResult: Decodable {
    let count: Int
    private enum Keys: String, CodingKey { case likes, count }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard let n = c.wallNumber(.likes) ?? c.wallNumber(.count), n >= 0 else {
            throw WallActionError.unconfirmed
        }
        count = n
    }
}

struct WallActionResult: Decodable {
    private let ok: Bool
    private let postID: Int?
    private enum Keys: String, CodingKey { case postID = "post_id", success }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: Keys.self) {
            postID = c.wallNumber(.postID)
            ok = c.wallNumber(.success) == 1
        } else {
            postID = nil
            let single = try decoder.singleValueContainer()
            ok = (try? single.decode(Bool.self)) == true || (try? single.decode(Int.self)) == 1
                || (try? single.decode(String.self)) == "1"
        }
    }

    func confirms(_ target: WallTarget) -> Bool {
        if let postID { return target.kind == .post && target.id == postID }
        return ok
    }
}

enum WallActionError: LocalizedError {
    case unconfirmed, unavailable, busy, stillAvailable
    var errorDescription: String? {
        switch self {
        case .unconfirmed: return "Сервер не подтвердил изменение. Обновите страницу для проверки."
        case .unavailable: return "Действие недоступно для этого аккаунта."
        case .busy: return "Дождитесь завершения предыдущего запроса."
        case .stillAvailable: return "После удаления фотография всё ещё доступна на сервере. Обновите альбом."
        }
    }
}

struct WallEvent {
    enum Change {
        case text(String), deleted, likes(OVKCounters), comments(Int), reposts(Int)
    }
    let target: WallTarget
    let change: Change

    // Обновление одной карточки вместо перезагрузки всей ленты со сбросом позиции.
    func apply(to items: inout [OVKWallPost], owner: Int?, parent: WallTarget? = nil) {
        if target.kind == .photo {
            for i in items.indices { updatePhotos(in: &items[i]) }
            return
        }
        guard let i = items.firstIndex(where: { item in
            let address = parent?.comment(item.id) ?? WallTarget.post(item, context: owner)
            return address == target
        }) else { return }
        switch change {
        case .text(let value): items[i].text = value
        case .deleted: items.remove(at: i)
        case .likes(let likes): items[i].likes = likes
        case .reposts(let count): items[i].reposts = OVKCounters(count: count)
        case .comments(let count): items[i].comments = OVKCounters(count: count)
        }
    }

    private func updatePhotos(in item: inout OVKWallPost) {
        guard let files = item.attachments, files.contains(where: { $0.photo?.wallTarget == target }) else { return }
        item.attachments = files.compactMap { attachment in
            guard attachment.photo?.wallTarget == target else { return attachment }
            var value = attachment
            switch change {
            case .deleted: return nil
            case .text(let caption): value.photo?.text = caption
            case .likes(let likes): value.photo?.likes = likes
            case .comments(let count): value.photo?.comments = OVKCounters(count: count)
            default: break
            }
            return value
        }
    }

    func apply(to photos: inout [OVKPhoto]) {
        guard target.kind == .photo else { return }
        switch change {
        case .deleted: photos.removeAll { $0.wallTarget == target }
        case .likes(let likes):
            for i in photos.indices where photos[i].wallTarget == target { photos[i].likes = likes }
        case .comments(let count):
            for i in photos.indices where photos[i].wallTarget == target { photos[i].comments = OVKCounters(count: count) }
        case .text(let caption):
            for i in photos.indices where photos[i].wallTarget == target { photos[i].text = caption }
        default: break
        }
    }
}

/// OpenVK возвращает «lat,lon», другие серверы — пару полей или строку с пробелом.
struct PostLocation: Hashable, Decodable {
    let latitude: Double
    let longitude: Double
    let name: String?

    init?(_ lat: Double, _ lon: Double, name: String? = nil) {
        guard (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        latitude = lat
        longitude = lon
        self.name = name
    }

    private struct Pair: Decodable {
        let latitude: Double?
        let longitude: Double?
        let title: String?
    }
    private enum Keys: String, CodingKey { case coordinates, name, place, lat, lng, long, lon }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let pair = try? c.decode(Pair.self, forKey: .coordinates)
        let place = try? c.decode(Pair.self, forKey: .place)
        let raw = (try? c.decode(String.self, forKey: .coordinates)) ?? ""
        let parts = raw.split { $0 == "," || $0.isWhitespace }.map(String.init)
        func number(_ k: Keys) -> Double? {
            (try? c.decode(Double.self, forKey: k)) ?? (try? c.decode(String.self, forKey: k)).flatMap(Double.init)
        }
        let lat = pair?.latitude ?? number(.lat) ?? (parts.count == 2 ? Double(parts[0]) : nil)
        let lng = number(.lng) ?? number(.lon) ?? number(.long)
        let lon = pair?.longitude ?? lng ?? (parts.count == 2 ? Double(parts[1]) : nil)
        let title = (try? c.decode(String.self, forKey: .name)) ?? place?.title
        guard let lat, let lon, let point = PostLocation(lat, lon, name: title) else {
            throw DecodingError.dataCorruptedError(forKey: .coordinates, in: c, debugDescription: "Недопустимая геометка")
        }
        self = point
    }

    var coordinates: String { "\(latitude),\(longitude)" }
    var mapURL: URL? { URL(string: "https://maps.apple.com/?ll=" + coordinates + "&q=" + coordinates) }

    func fields(title: String) -> [String: String] {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["lat": String(latitude), "long": String(longitude), "place_name": label.isEmpty ? coordinates : label]
    }
}

/// Вертикальный свайп по фото в исходном масштабе. Для быстрого взмаха
/// достаточно короткого пути, но не случайного смещения при касании.
enum PhotoSwipe {
    static func isVertical(_ translation: CGSize) -> Bool {
        abs(translation.height) > 1.4 * abs(translation.width)
    }

    static func pageStep(translation: CGSize, predicted: CGSize, width: CGFloat) -> Int {
        let dx = translation.width
        guard width > 0, abs(dx) > abs(translation.height), abs(dx) >= 24 else { return 0 }
        let flick = predicted.width.sign == dx.sign && abs(predicted.width) >= width * 0.45
        guard abs(dx) >= width * 0.25 || flick else { return 0 }
        return dx < 0 ? 1 : -1
    }

    static func shouldDismiss(translation: CGSize, predicted: CGSize,
                              height: CGFloat, zoom: CGFloat, pinching: Bool) -> Bool {
        guard !pinching, zoom == 1, height > 0, isVertical(translation) else { return false }
        let distance = abs(translation.height)
        let threshold = min(130, max(68, height * 0.16))
        if distance >= threshold { return true }
        return distance >= 42 && isVertical(predicted)
            && predicted.height.sign == translation.height.sign
            && abs(predicted.height) >= 1.5 * threshold
    }
}

// Сохраняем порядок вложений, в том числе при повторяющихся снимках.
// Номер нажатого вложения и номер фото среди остальных снимков могут отличаться.
struct WallGallery: Identifiable {
    let id = UUID()
    let photos: [OVKPhoto]
    let start: Int

    init?(_ attachments: [OVKAttachment], selected: Int) {
        var images = [OVKPhoto]()
        var initial: Int?
        for (index, item) in attachments.enumerated() {
            guard let photo = item.photo, photo.bestURL != nil else { continue }
            if index == selected { initial = images.count }
            images.append(photo)
        }
        guard let initial else { return nil }
        photos = images
        start = initial
    }
}

enum WallLinks {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func webURL(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    // Не интерпретируем пользовательский текст как Markdown и не запускаем произвольные схемы.
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        let range = NSRange(text.startIndex..., in: text)
        for link in detector?.matches(in: text, range: range) ?? [] {
            guard let url = webURL(link.url), let match = Range(link.range, in: text),
                  let span = Range(match, in: result) else { continue }
            result[span].link = url
        }
        return result
    }
}

// После успешного создания передаём файлы только в тот же комментарий.
// Проверяем принадлежность по свежей странице обсуждения выбранного фото.
struct PhotoCommentDelivery {
    let id: Int
    let author: Int
    let server: String
    let fields: [String: String]
    let files: [ComposerAttachment]

    enum Status { case verified, missing, uncertain }

    func status(in comments: [OVKWallPost]) -> Status {
        guard id > 0, author > 0, let item = comments.first(where: { $0.id == id }),
              item.fromId == author else { return .uncertain }
        let existing = item.attachments ?? []
        if existing.isEmpty {
            let text = (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text == (fields["message"] ?? "") ? .missing : .uncertain
        }
        let tokens = Set(existing.compactMap { attachment -> String? in
            if let photo = attachment.photo, let owner = photo.ownerId, let id = photo.id {
                return ComposerMediaKind.photo.token(owner: owner, id: id)
            }
            if let video = attachment.video, let owner = video.ownerId, let id = video.id {
                return ComposerMediaKind.video.token(owner: owner, id: id)
            }
            if let audio = attachment.audio, let owner = audio.ownerId, let id = audio.id {
                return ComposerMediaKind.audio.token(owner: owner, id: id)
            }
            if let doc = attachment.doc, let owner = doc.ownerID, let id = doc.id {
                return ComposerMediaKind.doc.token(owner: owner, id: id)
            }
            return nil
        })
        return files.allSatisfy { file in
            tokens.contains { file.token == $0 || file.token.hasPrefix($0 + "_") }
        } ? .verified : .uncertain
    }
}

// Некоторые серверы возвращают только результат filter=admin. Явный отказ
// в is_admin приоритетнее фильтра, если сервер проигнорировал параметр.
struct ManagedCommunity: Decodable {
    let group: OVKGroup
    let managed: Bool
    private enum Keys: String, CodingKey { case admin = "is_admin" }
    init(from decoder: Decoder) throws {
        group = try OVKGroup(from: decoder)
        let flags = try decoder.container(keyedBy: Keys.self)
        managed = !flags.contains(.admin) || flags.wallNumber(.admin) == 1
    }
}

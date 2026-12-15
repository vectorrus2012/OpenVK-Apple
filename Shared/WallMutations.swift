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
            count = try? decoder.singleValueContainer().decode(Int.self)
            userLikes = nil
        }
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
        case text(String), deleted, likes(OVKCounters), comments(Int)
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
            default: break
            }
            return value
        }
    }

    func apply(to photos: inout [OVKPhoto]) {
        guard target.kind == .photo else { return }
        switch change {
        case .deleted: photos.removeAll { $0.wallTarget == target }
        case .text(let caption):
            for i in photos.indices where photos[i].wallTarget == target { photos[i].text = caption }
        default: break
        }
    }
}

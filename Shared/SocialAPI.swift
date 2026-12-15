import Foundation

// ID стены остаётся знаковым, а group_id получателя всегда положителен.
enum ShareDestination: Hashable {
    case page
    case group(Int, String)
    case chat(Int, String)

    var label: String {
        switch self {
        case .page: return "Моя страница"
        case .group(_, let name), .chat(_, let name): return name
        }
    }

    func request(for target: WallTarget, message: String, key: String?, randomID: Int) throws
        -> (method: String, form: [String: String]) {
        guard target.kind != .comment, target.owner != 0, target.id > 0 else { throw WallActionError.unavailable }
        let prefix = target.kind == .photo ? "photo" : "wall"
        let ref = "\(prefix)\(target.owner)_\(target.id)"
        var fields = ["message": message.trimmingCharacters(in: .whitespacesAndNewlines)]
        switch self {
        case .page: break
        case .group(let id, _):
            guard id > 0 else { throw WallActionError.unavailable }
            fields["group_id"] = String(id)
            fields["as_group"] = "1"
        case .chat(let id, _):
            guard id != 0, randomID > 0 else { throw WallActionError.unavailable }
            fields["peer_id"] = String(id)
            fields["random_id"] = String(randomID)
            let suffix = target.kind == .photo && key?.isEmpty == false ? "_" + (key ?? "") : ""
            fields["attachment"] = ref + suffix
            return ("Messages.send", fields)
        }
        fields["object"] = ref
        return ("Wall.repost", fields)
    }
}

struct RepostReceipt: Decodable {
    let success: Int?
    let post_id: Int?
    let reposts_count: Int?
    var confirmed: Bool { success == 1 && (post_id ?? 0) > 0 }
}

struct SharePeer: Decodable {
    struct Conversation: Decodable {
        struct Peer: Decodable { let id: Int }
        struct Settings: Decodable { let title: String? }
        struct Permission: Decodable {
            let allowed: Bool?
            enum Keys: String, CodingKey { case allowed }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                allowed = (try? c.decode(Bool.self, forKey: .allowed)) ??
                    (try? c.decode(Int.self, forKey: .allowed)).map { $0 == 1 }
            }
        }
        let peer: Peer?
        let chat_settings: Settings?
        let can_write: Permission?
    }
    let conversation: Conversation?
    let peer_id: Int?
    let title: String?
    let peer: Conversation.Peer?
    let chat_settings: Conversation.Settings?

    func destination(in page: OVKExtendedList<SharePeer>) -> ShareDestination? {
        guard conversation?.can_write?.allowed != false,
              let id = conversation?.peer?.id ?? peer?.id ?? peer_id, id != 0 else { return nil }
        let direct = page.profiles?.first { $0.id == id }?.displayName
        let community = page.groups?.first { -$0.id == id }?.title
        let name = conversation?.chat_settings?.title ?? chat_settings?.title ?? title
        return .chat(id, name ?? direct ?? community ?? "Диалог #\(id)")
    }
}

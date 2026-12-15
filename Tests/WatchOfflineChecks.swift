// Запуск с macOS описан в README. Подставляем только транспорт, без Keychain и сети.
// Компилируем вместе с настоящими моделями, протоколом и API-клиентом часов.
import Foundation

enum WatchPhoneRelayError: Error {
    case unavailable(String)
    case invalidReply
}
final class WatchPhoneRelay {
    static let shared = WatchPhoneRelay()
    var isReachable = true
    var replies: [WatchRelayReply] = []
    var sent: [WatchRelayRequest] = []
    func send(_ req: WatchRelayRequest) async throws -> WatchRelayReply {
        sent.append(req)
        guard !replies.isEmpty else { throw WatchPhoneRelayError.unavailable("offline") }
        return replies.removeFirst()
    }
}
@main struct Checks {
    static func main() async throws {
        let scope = "fixture-test-" + UUID().uuidString
        let client = OpenVKWatchClient(
            server: "mock.invalid", useHTTPS: true, accessToken: nil, viaPhone: true, relayID: "abc",
            cacheScope: scope)
        let relay = WatchPhoneRelay.shared
        let imageURL = URL(string: "https://mock.invalid/img")!
        precondition(
            WatchReadCache.imageKey(scope: scope, url: imageURL)
                != WatchReadCache.imageKey(scope: "other", url: imageURL))
        let query = ["count": "25", "extended": "1"]
        let key = WatchReadCache.key(scope: scope, method: "Newsfeed.get", query: query)!
        precondition(
            WatchReadCache.key(scope: scope, method: "Newsfeed.get", query: ["extended": "1", "count": "25"])
                == key)
        precondition(WatchReadCache.key(scope: "other", method: "Newsfeed.get", query: query) != key)
        for method in ["Messages.getHistory", "Likes.add", "Wall.post", "Audio.search"] {
            precondition(WatchReadCache.key(scope: scope, method: method, query: query) == nil)
        }
        let payload = Data(
            #"{"response":{"count":1,"items":[{"source_id":"-43","post_id":1,"from_id":95,"text":"fixture"}]}}"#
                .utf8)
        relay.replies.append(.payload(payload))
        let page: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await client.method(
            "Newsfeed.get", query: query)
        let item = page.response!.items!.first!
        precondition(item.ownerId == -43 && item.authorId == 95 && item.id == 1)
        precondition(relay.sent.last?.sessionID == "abc")
        relay.isReachable = false
        let offline: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await client.method(
            "Newsfeed.get", query: query)
        precondition(offline.response!.items!.first == item && relay.sent.count == 1)
        relay.isReachable = true
        let fallback: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await client.method(
            "Newsfeed.get", query: query)
        precondition(fallback.response!.items!.first == item && relay.sent.count == 2)
        relay.replies.append(.failure("signed out"))
        do {
            let _: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await client.method(
                "Newsfeed.get", query: query)
            fatalError("served stale data after signout")
        } catch OpenVKWatchError.serverText {}
        do {
            let _: OpenVKResponse<OVKFlexibleResult> = try await client.postMethod(
                "Wall.createComment", form: ["message": "fixture"])
            fatalError("write accepted offline")
        } catch WatchPhoneRelayError.unavailable {}
        precondition(relay.sent.count == 4)
        let comment = try JSONDecoder().decode(
            OVKWallPost.self, from: Data(#"{"id":711,"post_id":1,"from_id":95}"#.utf8))
        precondition(comment.id == 711)
        // Вложение без текста, ключи доступа и идентификатор комментария
        // должны пережить пересылку через iPhone без изменений.
        var draft = WallDraft()
        precondition(draft.fields(text: " \n ") == nil)
        precondition(draft.fields(text: " текст ") == ["message": "текст"])
        let media = try JSONDecoder().decode(OVKWallPost.self, from: Data(
            #"{"id":712,"post_id":1,"attachments":[{"type":"doc","doc":{"did":"43","owner_id":"-10","access_key":"k9","title":"note.pdf","url":"https://mock.invalid/doc","size":"2048"}}]}"#.utf8))
        let doc = media.attachments!.first!.doc!
        precondition(doc.title == "note.pdf" && doc.url?.scheme == "https" && doc.size == 2048)
        let bad = try JSONDecoder().decode(OVKDocument.self, from: Data(#"{"url":"file:///tmp/fixture"}"#.utf8))
        precondition(bad.url == nil && bad.attachment == nil)
        for kind in [ComposerMediaKind.photo, .video, .audio] {
            draft.add(ComposerAttachment(token: kind.token(owner: 95, id: 1), kind: kind,
                                         title: kind.rawValue, subtitle: "", previewURL: nil))
        }
        draft.add(doc.attachment!)
        draft.add(doc.attachment!)
        let expected = "photo95_1,video95_1,audio95_1,doc-10_43_k9"
        precondition(draft.fields(text: " ") == ["attachments": expected])
        precondition(draft.hasVideo && draft.remaining == 6)
        var form = draft.fields(text: "  Тест + фото  ")!
        form["post_id"] = "1"
        form["owner_id"] = "-43"
        relay.replies.append(.payload(Data(#"{"response":{"comment_id":"712"}}"#.utf8)))
        let posted: OpenVKResponse<CreatedComment> = try await client.postMethod("Wall.createComment", form: form)
        precondition(posted.response?.id == 712 && posted.response?.accepted == true)
        precondition(relay.sent.last?.usePOST == true && relay.sent.last?.parameters["attachments"] == expected)
        precondition(relay.sent.last?.parameters["message"] == "Тест + фото")
        for (response, accepted) in [("1", true), ("0", false), ("false", false), ("{}", false),
                                     (#"{"cid":5}"#, true), (#"{"comment_id":0}"#, false)] {
            let item = try JSONDecoder().decode(CreatedComment.self, from: Data(response.utf8))
            precondition(item.accepted == accepted)
        }
        draft.remove(doc.attachment!)
        for id in 2...20 {
            draft.add(ComposerAttachment(token: "photo95_\(id)", kind: .photo, title: "", subtitle: "", previewURL: nil))
        }
        precondition(draft.items.count == WallDraft.limit && draft.remaining == 0)
        draft.replace(draft.items[0], with: doc.attachment!)
        precondition(draft.items.first == doc.attachment! && draft.remaining == 0)
        let track = OVKAudio(
            id: nil, ownerId: nil, artist: "a", title: "b", url: "https://mock.invalid/1", duration: 20)
        let restored = OVKAudio(
            id: nil, ownerId: nil, artist: "a", title: "b", url: nil, duration: 20,
            cacheKey: track.offlineCacheKey)
        precondition(track.offlineCacheKey == restored.offlineCacheKey)
        var attempts = 0
        do {
            try await OpenVKWatchNetwork.runWithOneRetry(allowRetry: false) {
                attempts += 1
                throw URLError(.timedOut)
            }
        } catch let error as URLError { precondition(error.code == .timedOut) }
        precondition(attempts == 1)
        let old = Data(#"{"isAuthorized":true,"server":"api.openvk.org","useHTTPS":true}"#.utf8)
        let snap = try JSONDecoder().decode(WatchRelaySessionSnapshot.self, from: old)
        precondition(snap.sessionID == nil)
        print("Проверки офлайн-доступа, авторизации, идентификаторов, вложений и аудио пройдены.")
    }
}

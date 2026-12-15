// Запуск на Mac из корня проекта описан в README. Нет запросов к реальному API.
import Foundation

@main struct WallActionsChecks {
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    static func main() throws {
        let post = try decode(OVKWallPost.self, #"{"id":11,"owner_id":-2,"from_id":41,"text":"Длинная запись","likes":{"count":"2","user_likes":true},"copy_history":[{"id":12,"from_id":42,"text":"Оригинал"}],"attachments":[{"type":"photo","photo":{"owner_id":"41","id":"7","text":"Описание","photo_604":"https://mock.invalid/s","sizes":[{"width":1700,"url":"https://mock.invalid/large"},{"width":75,"url":"https://mock.invalid/small"}]}}]}"#)
        let other = try decode(OVKWallPost.self, #"{"post_id":11,"source_id":42,"from_id":41,"text":"Другая стена"}"#)
        let guest = try decode(OVKWallPost.self, #"{"id":15,"owner_id":41,"from_id":42}"#)
        let comment = try decode(OVKWallPost.self, #"{"id":11,"post_id":11,"owner_id":41,"from_id":42,"reply_to_comment":"9","reply_to_uid":41}"#)
        let target = WallTarget.post(post, context: 41)!
        let address = target.comment(comment.id)
        precondition(post.likes?.userLikes == 1 && post.likes?.count == 2 && post.copies?.first?.id == 12)
        precondition(target.isMine(userID: 41, fromID: post.fromId))
        precondition(!WallTarget.post(guest, context: nil)!.isMine(userID: 41, fromID: guest.fromId))
        precondition(!address.isMine(userID: 41, fromID: comment.fromId))
        precondition(!address.isMine(userID: nil, fromID: nil))
        precondition(target.likeForm == ["owner_id":"-2", "item_id":"11", "type":"post"])
        precondition(address.likeForm["type"] == "comment" && address.likeForm["owner_id"] == "-2")
        precondition(comment.replyToID == 9 && comment.replyToUserID == 41)
        let reply = target.commentForm(["message":"Ответ", "attachments":"photo41_7"], replyingTo: 9)
        precondition(reply["reply_to_comment"] == "9" && reply["owner_id"] == "-2" && reply["attachments"] == "photo41_7")
        precondition(target.commentForm(["message":"Текст"], replyingTo: nil)["reply_to_comment"] == nil)
        let edit = target.mutation(text: "Обновление")
        precondition(edit.method == "Wall.edit" && edit.form == ["owner_id":"-2", "post_id":"11", "message":"Обновление"])
        precondition(address.mutation(text: "Правка").method == "Wall.editComment")
        precondition(address.mutation(text: nil).form == ["owner_id":"-2","comment_id":"11"])
        precondition(address.mutation(text: nil).method == "Wall.deleteComment")
        precondition(target.mutation(text: nil).method == "Wall.delete")
        let photo = post.attachments!.first!.photo!
        let photoAddress = photo.wallTarget!
        precondition(photo.bestURL?.lastPathComponent == "large")
        precondition(photoAddress.isMine(userID: 41, fromID: nil) && !photoAddress.isMine(userID: 42, fromID: 42))
        precondition(photoAddress.mutation(text: "Новое").form == ["owner_id":"41","photo_id":"7","caption":"Новое"])
        precondition(photoAddress.mutation(text: nil).method == "Photos.delete")
        let myPage = try ShareDestination.page.request(for: target, message: "", key: nil, randomID: 1)
        precondition(myPage.method == "Wall.repost" && myPage.form == ["object":"wall-2_11", "message":""])
        let group = try ShareDestination.group(17, "Тест").request(for: target, message: " + тест ", key: nil, randomID: 1)
        precondition(group.form == ["group_id":"17", "as_group":"1", "object":"wall-2_11", "message":"+ тест"])
        let peer = try decode(OVKExtendedList<SharePeer>.self,
            #"{"profiles":[{"id":44,"first_name":"Анна"}],"items":[{"conversation":{"peer":{"id":2000000002},"chat_settings":{"title":"Группа"}}},{"conversation":{"peer":{"id":44}}},{"conversation":{"peer":{"id":12},"can_write":{"allowed":0}}}]}"#)
        let recipients = peer.items!.compactMap { $0.destination(in: peer) }
        precondition(recipients == [.chat(2000000002, "Группа"), .chat(44, "Анна")])
        let chat = try recipients[0].request(for: photoAddress, message: "", key: "key", randomID: 927)
        precondition(chat.method == "Messages.send" && chat.form == ["attachment":"photo41_7_key","message":"","peer_id":"2000000002","random_id":"927"])
        let postToChat = try recipients[1].request(for: target, message: "Открыть", key: nil, randomID: 101)
        precondition(postToChat.form["attachment"] == "wall-2_11")
        let photoToPage = try ShareDestination.page.request(for: photoAddress, message: "", key: "key", randomID: 1)
        precondition(photoToPage.form["object"] == "photo41_7")
        precondition((try? ShareDestination.group(-4,"").request(for: target, message: "", key: nil, randomID: 1)) == nil)
        let receipt = try decode(RepostReceipt.self, #"{"success":1,"post_id":39,"reposts_count":6}"#)
        precondition(receipt.confirmed && receipt.reposts_count == 6)
        let counters = try decode([String: OVKCounters].self, #"{"friends":"953","followers":182}"#)
        precondition(counters["friends"]?.count == 953 && counters["followers"]?.count == 182)
        let city = try decode(OVKWallPost.self, #"{"id":2,"geo":{"coordinates":"56.84,60.61"}}"#)
        precondition(city.geo?.fields(title: " Центр ") == ["lat":"56.84","long":"60.61","place_name":"Центр"])
        let point = try decode(PostLocation.self, #"{"coordinates":{"latitude":-12.5,"longitude":0}}"#)
        precondition(point.mapURL?.scheme == "https" && point.longitude == 0)
        precondition(PostLocation(90.001, 12) == nil && PostLocation(0, -181) == nil)
        let docs = try decode([OVKDocument].self, #"[{"is_hidden":1},{"is_hidden":0,"is_private":true},{"is_hidden":0},{"is_public":true},{}]"#)
        precondition(docs.map(\.visiblyPublic) == [false, false, true, true, false])
        func swipe(_ dx: CGFloat, _ dy: CGFloat, projected: CGFloat? = nil,
                   zoom: CGFloat = 1, pinching: Bool = false) -> Bool {
            PhotoSwipe.shouldDismiss(translation: CGSize(width: dx, height: dy),
                                     predicted: CGSize(width: dx, height: projected ?? dy),
                                     height: 640, zoom: zoom, pinching: pinching)
        }
        func page(_ dx: CGFloat, _ dy: CGFloat, projected: CGFloat? = nil) -> Int {
            PhotoSwipe.pageStep(translation: CGSize(width: dx, height: dy),
                                predicted: CGSize(width: projected ?? dx, height: dy), width: 390)
        }
        precondition(page(-135, 8) == 1 && page(125, -3) == -1)
        precondition(page(-35, 4, projected: -204) == 1)
        precondition(page(4, 145) == 0 && page(-120, 140) == 0 && page(20, 1) == 0)
        precondition(swipe(4, 140) && swipe(10, -140))
        precondition(swipe(1, 49, projected: 230))
        precondition(!swipe(160, 85) && !swipe(140, 150))
        precondition(!swipe(0, 20, projected: 300) && !swipe(0, 50, projected: -300))
        precondition(!swipe(0, 180, zoom: 2.5) && !swipe(0, 180, pinching: true))
        let media = try decode([OVKAttachment].self, #"[{"photo":{"owner_id":41,"id":2,"photo_604":"https://mock.invalid/1"}},{"photo":{"id":3}},{"audio":{"owner_id":41,"id":98}},{"photo":{"owner_id":42,"id":2,"photo_604":"https://mock.invalid/2"}}]"#)
        let selected = WallGallery(media, selected: 3)!
        precondition(selected.start == 1 && selected.photos.map(\.ownerId) == [41, 42])
        precondition(WallGallery(media, selected: 0)?.start == 0)
        precondition(WallGallery(media, selected: 1) == nil && WallGallery(media, selected: 2) == nil)
        let linked = WallLinks.attributed("Привет 🙂 https://openvk.org/path?a=1&b=2, затем http://example.com. test@example.org")
        precondition(linked.runs.compactMap { $0.link?.absoluteString } == ["https://openvk.org/path?a=1&b=2", "http://example.com"])
        precondition(WallLinks.webURL(URL(string: "file:///private/text")) == nil)
        precondition(WallLinks.webURL(URL(string: "javascript:alert(1)")) == nil)
        let groups = try decode([ManagedCommunity].self, #"[{"id":1,"is_admin":1},{"id":2,"is_admin":false},{"id":3,"is_admin":"0"},{"id":4}]"#)
        precondition(groups.map(\.managed) == [true,false,false,true])
        var photoDraft = WallDraft()
        photoDraft.add(ComposerAttachment(token: "photo41_2_key", kind: .photo, title: "", subtitle: "", previewURL: nil))
        let photoFields = photoDraft.fields(text: " ")!
        let photoComment = photoAddress.commentForm(photoFields, replyingTo: nil)
        precondition(photoComment["photo_id"] == String(photoAddress.id) && photoComment["message"] == nil)
        precondition(photoComment["attachments"] == "photo41_2_key" && photoComment["post_id"] == nil)
        let delivered = PhotoCommentDelivery(id: 11, author: 42, server: "mock.invalid", fields: photoFields, files: photoDraft.items)
        precondition(delivered.status(in: [comment]) == .missing)
        precondition(delivered.status(in: [post, guest]) == .uncertain)
        var saved = comment
        saved.text = "Изменено в другом клиенте"
        precondition(delivered.status(in: [saved]) == .uncertain)
        saved.attachments = [media[3]]
        precondition(delivered.status(in: [saved]) == .uncertain)
        saved.attachments = [media[0]]
        precondition(delivered.status(in: [saved]) == .verified)
        var gallery = [photo]
        WallEvent(target: photoAddress, change: .likes(OVKCounters(count: 4, userLikes: 1))).apply(to: &gallery)
        WallEvent(target: photoAddress, change: .comments(7)).apply(to: &gallery)
        precondition(gallery[0].likes?.userLikes == 1 && gallery[0].comments?.count == 7)
        let likes = try decode(WallLikeResult.self, #"{"likes":0}"#)
        precondition(likes.count == 0)
        precondition((try? decode(WallLikeResult.self, #"{"error":1}"#)) == nil)
        let changed = try decode(WallActionResult.self, #"{"post_id":"11"}"#)
        precondition(changed.confirms(target) && !changed.confirms(address))
        let refused = try decode(WallActionResult.self, "0")
        precondition(!refused.confirms(target))
        var posts = [post, other]
        var comments = [comment]
        let presentation = post.attachments!.first!.presentationID
        WallEvent(target: target, change: .reposts(6)).apply(to: &posts, owner: nil)
        precondition(posts[0].reposts?.count == 6 && posts[1] == other)
        let edited = WallEvent(target: target, change: .text("Изменено"))
        edited.apply(to: &posts, owner: nil)
        precondition(posts[0].text == "Изменено" && posts[0].attachments == post.attachments && posts[1] == other)
        WallEvent(target: target, change: .likes(OVKCounters(count: 0, userLikes: 0))).apply(to: &posts, owner: nil)
        precondition(posts[0].likes?.count == 0 && posts[0].likes?.userLikes == 0)
        WallEvent(target: photoAddress, change: .text("Проверка")).apply(to: &posts, owner: nil)
        precondition(posts[0].attachments?.first?.photo?.text == "Проверка")
        precondition(presentation == posts[0].attachments?.first?.presentationID)
        WallEvent(target: photoAddress, change: .deleted).apply(to: &posts, owner: nil)
        precondition(posts[0].attachments?.isEmpty == true)
        let deletion = WallEvent(target: address, change: .deleted)
        deletion.apply(to: &posts, owner: nil)
        deletion.apply(to: &comments, owner: -2, parent: target)
        precondition(comments.isEmpty && posts.count == 2)
        WallEvent(target: target, change: .deleted).apply(to: &posts, owner: nil)
        precondition(posts == [other])
        print("Проверены права автора, лайки, ответы, правки, удаление, фото, свайпы, репосты, файлы и координаты.")
    }
}

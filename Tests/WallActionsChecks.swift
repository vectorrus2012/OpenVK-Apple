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
        let likes = try decode(WallLikeResult.self, #"{"likes":0}"#)
        precondition(likes.count == 0)
        precondition((try? decode(WallLikeResult.self, #"{"error":1}"#)) == nil)
        let changed = try decode(WallActionResult.self, #"{"post_id":"11"}"#)
        precondition(changed.confirms(target) && !changed.confirms(address))
        let refused = try decode(WallActionResult.self, "0")
        precondition(!refused.confirms(target))
        var posts = [post, other]
        var comments = [comment]
        let edited = WallEvent(target: target, change: .text("Изменено"))
        edited.apply(to: &posts, owner: nil)
        precondition(posts[0].text == "Изменено" && posts[0].attachments == post.attachments && posts[1] == other)
        WallEvent(target: target, change: .likes(OVKCounters(count: 0, userLikes: 0))).apply(to: &posts, owner: nil)
        precondition(posts[0].likes?.count == 0 && posts[0].likes?.userLikes == 0)
        WallEvent(target: photoAddress, change: .text("Проверка")).apply(to: &posts, owner: nil)
        precondition(posts[0].attachments?.first?.photo?.text == "Проверка")
        WallEvent(target: photoAddress, change: .deleted).apply(to: &posts, owner: nil)
        precondition(posts[0].attachments?.isEmpty == true)
        let deletion = WallEvent(target: address, change: .deleted)
        deletion.apply(to: &posts, owner: nil)
        deletion.apply(to: &comments, owner: -2, parent: target)
        precondition(comments.isEmpty && posts.count == 2)
        WallEvent(target: target, change: .deleted).apply(to: &posts, owner: nil)
        precondition(posts == [other])
        print("Проверены права автора, лайки, ответы, правки, удаление и выбор размера фото.")
    }
}

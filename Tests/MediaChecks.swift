// Запуск на macOS из README. Файлы создаются во временной папке.
// Подменяем транспорт и сервер. Реальные аккаунты и сеть не используются.
import Foundation
import CoreImage
import ImageIO

enum OpenVKCacheMaintenance {
    static var mediaPickerTemporaryDirectory: URL { FileManager.default.temporaryDirectory }
}

extension JSONDecoder {
    static var ovk: JSONDecoder { JSONDecoder() }
}

struct OpenVKClient {
    var documentUpload = true

    func method<T: Decodable>(_ name: String, query: [String: String] = [:]) async throws -> OpenVKResponse<T> {
        let reply: String
        switch name {
        case "Photos.getOwnerPhotoUploadServer":
            precondition(query["owner_id"] == "7")
            reply = #"{"upload_url":"https://mock.invalid/photo"}"#
        case "Photos.getWallUploadServer": reply = #"{"upload_url":"https://mock.invalid/photo"}"#
        case "Audio.getUploadServer": reply = #"{"upload_url":"https://mock.invalid/audio"}"#
        case "Docs.getWallUploadServer": reply = "0"
        case "Docs.getUploadServer": reply = documentUpload ? #"{"upload_url":"https://mock.invalid/doc"}"# : "0"
        default: fatalError(name)
        }
        return try decode(reply)
    }

    func postMethod<T: Decodable>(_ name: String, form: [String: String]) async throws -> OpenVKResponse<T> {
        switch name {
        case "Photos.saveOwnerPhoto":
            precondition(form == ["hash":"h", "photo":"p"])
            return try decode(#"{"photo_src":"https://mock.invalid/new-avatar"}"#)
        case "Photos.saveWallPhoto":
            precondition(form["server"] == "2" && form["photo"] == "p")
            return try decode(#"[{"id":11,"owner_id":"7","access_key":"K9"}]"#)
        case "Video.save":
            return try decode(#"{"upload_url":"https://mock.invalid/video","video_id":12,"owner_id":7}"#)
        case "Audio.save":
            precondition(form["server"] == "3" && form["audio"] == "a")
            return try decode(#"{"audio":{"aid":13,"owner_id":7}}"#)
        case "Docs.save":
            precondition(form["file"] == "d" && form["title"] == "пример.pdf")
            return try decode(#"{"type":"doc","doc":{"did":14,"owner_id":-50,"title":"пример.pdf","access_key":"KEY"}}"#)
        default: fatalError(name)
        }
    }

    private func decode<T: Decodable>(_ body: String) throws -> OpenVKResponse<T> {
        try JSONDecoder.ovk.decode(OpenVKResponse<T>.self, from: Data(("{\"response\":" + body + "}").utf8))
    }
}

struct OpenVKNetwork {
    static let mediaSession = OpenVKNetwork()

    func upload(for request: URLRequest, fromFile: URL) async throws -> (Data, URLResponse) {
        let url = request.url!
        precondition(url.host == "mock.invalid" && request.httpMethod == "POST")
        let data = try Data(contentsOf: fromFile)
        let header = String(decoding: data.prefix(180), as: UTF8.self)
        let boundary = request.value(forHTTPHeaderField: "Content-Type")!.components(separatedBy: "boundary=")[1]
        precondition(header.hasPrefix("--" + boundary + "\r\nContent-Disposition: form-data"))
        precondition(data.suffix(("\r\n--" + boundary + "--\r\n").utf8.count) == Data(("\r\n--" + boundary + "--\r\n").utf8))
        let reply: String
        switch url.path {
        case "/photo":
            precondition(header.contains("name=\"photo\"") && header.contains("image/jpeg"))
            reply = #"{"server":2,"photo":"p","hash":"h"}"#
        case "/audio":
            precondition(header.contains("name=\"file\""))
            reply = #"{"server":3,"audio":"a","hash":"h"}"#
        case "/video":
            precondition(header.contains("name=\"video_file\"") && data.count > 600000)
            reply = #"{"success":true}"#
        case "/doc":
            precondition(header.contains("name=\"file\"") && header.contains("application/pdf"))
            reply = #"{"file":"d"}"#
        default: fatalError(url.path)
        }
        return (Data(reply.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@main struct MediaChecks {
    static func main() async throws {
        let audioItem = try JSONDecoder().decode(LibraryEntry<OVKAudio>.self, from: Data(
            #"{"id":21,"owner_id":7,"photo":{"id":99,"url":"https://mock.invalid/cover"}}"#.utf8))
        precondition(audioItem.value.id == 21 && audioItem.value.ownerId == 7)
        let videoItem = try JSONDecoder().decode(LibraryEntry<OVKVideo>.self, from: Data(
            #"{"type":"video","video":{"id":14,"owner_id":-2,"access_key":"A42"}}"#.utf8))
        precondition(videoItem.value.id == 14 && videoItem.key == "A42")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source.jpg")
        let sample = CIImage(color: CIColor(red: 0.9, green: 0.15, blue: 0.23))
            .cropped(to: CGRect(x: 0, y: 0, width: 96, height: 64))
        try CIContext().writeJPEGRepresentation(of: sample, to: source, colorSpace: CGColorSpaceCreateDeviceRGB())
        let before = try Data(contentsOf: source)
        let renderer = PhotoRenderer.shared
        let unchanged = try await renderer.export(PhotoEdit(source: source), directory: dir)
        let zero = try await renderer.export(PhotoEdit(source: source, style: .fade, strength: 0), directory: dir)
        precondition(unchanged == source && zero == source)
        let original = try await renderer.preview(PhotoEdit(source: source), maxPixel: 48)
        precondition(original.width == 48 && original.height == 32)
        var copies = Set<URL>()
        for style in PhotoStyle.allCases where style != .original {
            let edit = PhotoEdit(source: source, style: style, strength: 0.65)
            let preview = try await renderer.preview(edit, maxPixel: 48)
            precondition(preview.width == 48 && preview.height == 32)
            let saved = try await renderer.export(edit, directory: dir)
            precondition(saved != source && copies.insert(saved).inserted)
            let data = try Data(contentsOf: saved)
            precondition(data != before && data.starts(with: [0xff, 0xd8]))
            let decoded = CGImageSourceCreateWithData(data as CFData, nil)!
            let image = CGImageSourceCreateImageAtIndex(decoded, 0, nil)!
            precondition(image.width == 96 && image.height == 64)
        }
        let after = try Data(contentsOf: source)
        precondition(before == after && copies.count == 7)
        let video = dir.appendingPathComponent("movie.mp4")
        let audio = dir.appendingPathComponent("track.mp3")
        let doc = dir.appendingPathComponent("пример.pdf")
        for file in [video, audio, doc] { try Data(repeating: 42, count: 600001).write(to: file) }
        let upload = MediaUpload(client: OpenVKClient(), userID: 7)
        try await upload.setAvatar(copies.first!) { true }
        do {
            try await upload.setAvatar(copies.first!) { false }
            fatalError("Нельзя менять фото после смены аккаунта")
        } catch WallActionError.unavailable {}
        var draft = WallDraft()
        for (kind, url) in [(ComposerMediaKind.photo, copies.first!), (.video, video), (.audio, audio), (.doc, doc)] {
            let item = try await upload.upload(url, as: kind)
            draft.add(item)
        }
        precondition(draft.fields(text: "")?["attachments"] == "photo7_11_K9,video7_12,audio7_13,doc-50_14_KEY")
        do {
            let unsupported = MediaUpload(client: OpenVKClient(documentUpload: false), userID: 7)
            _ = try await unsupported.upload(doc, as: .doc)
            fatalError("Загрузка без адреса не должна проходить")
        } catch { precondition(error.localizedDescription.contains("из профиля")) }
        print("Проверены семь фильтров, сохранность оригинала, четыре типа загрузок и сервер без загрузки документов.")
    }
}

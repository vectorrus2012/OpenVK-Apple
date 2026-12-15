// Одна последовательность upload/save для редактора поста и комментариев.
import Foundation
import UniformTypeIdentifiers

struct MediaUpload {
    let client: OpenVKClient
    let userID: Int?

    func upload(_ file: URL, as kind: ComposerMediaKind) async throws -> ComposerAttachment {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? 0) > 0 else { throw ComposerAttachmentError.emptyFile }
        switch kind {
        case .photo: return try await uploadPhoto(fileURL: file)
        case .video: return try await uploadVideo(fileURL: file)
        case .audio: return try await uploadAudio(fileURL: file)
        case .doc: return try await uploadDocument(file)
        }
    }

    private func uploadDocument(_ url: URL) async throws -> ComposerAttachment {
        var destination: URL?
        // Некоторые инстансы возвращают 0 вместо upload_url. Проверяем
        // поддержку до отправки файла, профильная библиотека остаётся доступна.
        for method in ["Docs.getWallUploadServer", "Docs.getUploadServer"] {
            do {
                let response: OpenVKResponse<DocumentUploadTarget> = try await client.method(method)
                if let target = response.response?.url { destination = target; break }
            } catch OpenVKError.api(let api) where api?.errorCode == 3 { continue }
        }
        guard let destination else { throw ComposerAttachmentError.documentsUnavailable }
        let data = try await uploadMultipart(url, filename: url.lastPathComponent,
            mimeType: mimeType(for: url, fallback: "application/octet-stream"),
            fieldName: "file", to: destination)
        struct FileHandleResponse: Decodable { let file: String }
        let file = try JSONDecoder.ovk.decode(FileHandleResponse.self, from: data).file
        guard !file.isEmpty else { throw OpenVKError.invalidResponse }
        let saved: OpenVKResponse<DocumentSaveResult> = try await client.postMethod("Docs.save",
            form: ["file": file, "title": url.lastPathComponent, "tags": ""])
        guard let attachment = saved.response?.document?.attachment else {
            throw ComposerAttachmentError.missingMediaIdentifier
        }
        return attachment
    }

    // Для альбома и стены передаём настоящий тип оригинала или JPEG редактора.
    func uploadImage(_ fileURL: URL, to uploadURL: URL) async throws -> OVKPhotoUploadResult {
        let uploadedData = try await uploadMultipart(
            fileURL,
            filename: usableFilename(fileURL, fallback: "openvk_photo.jpg"),
            mimeType: mimeType(for: fileURL, fallback: "image/jpeg"),
            fieldName: "photo",
            to: uploadURL
        )
        return try JSONDecoder.ovk.decode(OVKPhotoUploadResult.self, from: uploadedData)
    }

    // Для аватара нужен специальный upload-сервер. Проверяем аккаунт повторно
    // между загрузкой файла и изменением профиля.
    func setAvatar(_ file: URL, stillCurrent: @MainActor () -> Bool) async throws {
        guard let userID, userID > 0 else { throw WallActionError.unavailable }
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        let response: OpenVKResponse<OVKPhotoUploadTarget> = try await client.method(
            "Photos.getOwnerPhotoUploadServer", query: ["owner_id": String(userID)])
        guard let url = response.response?.uploadURL else { throw ComposerAttachmentError.missingUploadURL }
        let saved = try await uploadImage(file, to: url)
        guard let photo = saved.photo, let hash = saved.hash, !photo.isEmpty, !hash.isEmpty else {
            throw OpenVKError.invalidResponse
        }
        guard await stillCurrent() else { throw WallActionError.unavailable }
        struct Receipt: Decodable { let photo_src: String }
        let result: OpenVKResponse<Receipt> = try await client.postMethod(
            "Photos.saveOwnerPhoto", form: ["photo": photo, "hash": hash])
        guard result.response?.photo_src.isEmpty == false else { throw WallActionError.unconfirmed }
    }

    private func uploadPhoto(fileURL: URL) async throws -> ComposerAttachment {
        var targetQuery: [String: String] = [:]
        if let userId = userID { targetQuery["owner_id"] = String(userId) }
        let target: OpenVKResponse<OVKPhotoUploadTarget> = try await client.method(
            "Photos.getWallUploadServer",
            query: targetQuery
        )
        guard let uploadURL = target.response?.uploadURL else { throw ComposerAttachmentError.missingUploadURL }

        let uploaded = try await uploadImage(fileURL, to: uploadURL)
        var saveForm = uploaded.wallSaveQuery
        if let userId = userID { saveForm["owner_id"] = String(userId) }
        let saved: OpenVKResponse<OVKMediaSaveResult> = try await client.postMethod(
            "Photos.saveWallPhoto",
            form: saveForm
        )
        return try makeUploadedAttachment(
            identity: saved.response?.identity,
            kind: .photo,
            title: "Фотография",
            previewURL: fileURL
        )
    }

    private func uploadVideo(fileURL: URL) async throws -> ComposerAttachment {
        let filename = usableFilename(fileURL, fallback: "openvk_video.mp4")
        let target: OpenVKResponse<OVKVideoUploadTarget> = try await client.postMethod(
            "Video.save",
            form: ["name": fileURL.deletingPathExtension().lastPathComponent]
        )
        guard let uploadTarget = target.response, let uploadURL = uploadTarget.uploadURL else {
            throw ComposerAttachmentError.missingUploadURL
        }

        let responseData = try await uploadMultipart(
            fileURL,
            filename: filename,
            mimeType: mimeType(for: fileURL, fallback: "video/mp4"),
            fieldName: "video_file",
            to: uploadURL
        )
        let uploadIdentity = (try? JSONDecoder.ovk.decode(OVKMediaSaveResult.self, from: responseData))?.identity
        let identity = uploadIdentity ?? makeIdentity(id: uploadTarget.videoId, ownerId: uploadTarget.ownerId)
        return try makeUploadedAttachment(
            identity: identity,
            kind: .video,
            title: fileURL.deletingPathExtension().lastPathComponent,
            previewURL: nil
        )
    }

    private func uploadAudio(fileURL: URL) async throws -> ComposerAttachment {
        let target: OpenVKResponse<OVKAudioUploadTarget> = try await client.method("Audio.getUploadServer")
        guard let uploadURL = target.response?.uploadURL else { throw ComposerAttachmentError.missingUploadURL }

        let uploadedData = try await uploadMultipart(
            fileURL,
            filename: usableFilename(fileURL, fallback: "openvk_audio.mp3"),
            mimeType: mimeType(for: fileURL, fallback: "application/octet-stream"),
            fieldName: "file",
            to: uploadURL
        )
        let uploaded = try JSONDecoder.ovk.decode(OVKAudioUploadResult.self, from: uploadedData)
        let saved: OpenVKResponse<OVKMediaSaveResult> = try await client.postMethod(
            "Audio.save",
            form: uploaded.saveQuery
        )
        return try makeUploadedAttachment(
            identity: saved.response?.identity,
            kind: .audio,
            title: fileURL.deletingPathExtension().lastPathComponent,
            previewURL: nil
        )
    }

    /// Временный multipart-файл собираем небольшими блоками, чтобы не держать
    /// в памяти две копии большого ролика. Исходный файл только читается.
    private func uploadMultipart(
        _ file: URL, filename: String, mimeType: String, fieldName: String, to uploadURL: URL
    ) async throws -> Data {
        guard let scheme = uploadURL.scheme?.lowercased(), ["https", "http"].contains(scheme),
              uploadURL.host != nil else { throw OpenVKError.invalidURL }
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let safeName = filename.components(separatedBy: CharacterSet(charactersIn: "\"\r\n\\")).joined(separator: "_")
        let header = "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(safeName)\"\r\nContent-Type: \(mimeType)\r\n\r\n"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Data(header.utf8).write(to: temp, options: .withoutOverwriting)
        do {
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: temp)
            defer { try? output.close() }
            try output.seekToEnd()
            while let block = try input.read(upToCount: 256 * 1024), !block.isEmpty {
                try Task.checkCancellation()
                try output.write(contentsOf: block)
            }
            try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        }
        let (data, response) = try await OpenVKNetwork.mediaSession.upload(for: request, fromFile: temp)
        guard let http = response as? HTTPURLResponse else { throw OpenVKError.invalidResponse }
        guard (200...299).contains(http.statusCode) else { throw OpenVKError.http(http.statusCode) }
        if let error = (try? JSONDecoder.ovk.decode(OpenVKErrorEnvelope.self, from: data))?.error {
            throw OpenVKError.api(error)
        }
        return data
    }

    private func makeUploadedAttachment(
        identity: OVKMediaIdentity?,
        kind: ComposerMediaKind,
        title: String,
        previewURL: URL?
    ) throws -> ComposerAttachment {
        guard let id = identity?.id, id > 0 else { throw ComposerAttachmentError.missingMediaIdentifier }
        guard let ownerId = identity?.ownerId ?? userID else {
            throw ComposerAttachmentError.missingOwnerIdentifier
        }
        return ComposerAttachment(
            token: kind.token(owner: ownerId, id: id, key: kind == .audio ? nil : identity?.accessKey),
            kind: kind,
            title: title.isEmpty ? kind.rawValue : title,
            subtitle: "Загружено с устройства",
            previewURL: previewURL
        )
    }

    private func makeIdentity(id: Int?, ownerId: Int?) -> OVKMediaIdentity? {
        guard let id else { return nil }
        return OVKMediaIdentity(id: id, ownerId: ownerId ?? userID)
    }

    private func usableFilename(_ url: URL, fallback: String) -> String {
        url.lastPathComponent.isEmpty ? fallback : url.lastPathComponent
    }

    private func mimeType(for url: URL, fallback: String) -> String {
        guard !url.pathExtension.isEmpty,
              let type = UTType(filenameExtension: url.pathExtension),
              let mime = type.preferredMIMEType else { return fallback }
        return mime
    }
}

private enum ComposerAttachmentError: LocalizedError {
    case documentsUnavailable
    case emptyFile
    case missingUploadURL
    case missingMediaIdentifier
    case missingOwnerIdentifier

    var errorDescription: String? {
        switch self {
        case .documentsUnavailable:
            return "Этот сервер не поддерживает загрузку документов. Выберите документ из профиля."
        case .emptyFile:
            return "выбранный файл пустой"
        case .missingUploadURL:
            return "OpenVK API не вернул upload_url"
        case .missingMediaIdentifier:
            return "файл загружен, но сервер не вернул ID медиа. Откройте медиатеку профиля и выберите его оттуда"
        case .missingOwnerIdentifier:
            return "сервер не вернул owner_id медиа"
        }
    }
}

struct DocumentUploadTarget: Decodable {
    let url: URL?
    init(from decoder: Decoder) throws {
        url = (try? OVKPhotoUploadTarget(from: decoder))?.uploadURL
    }
}

struct DocumentSaveResult: Decodable {
    let document: OVKDocument?
    enum Keys: String, CodingKey { case doc, items }
    init(from decoder: Decoder) throws {
        if let list = try? [OVKDocument](from: decoder) {
            document = list.first
        } else if let c = try? decoder.container(keyedBy: Keys.self), c.contains(.doc) {
            document = try c.decode(OVKDocument.self, forKey: .doc)
        } else if let c = try? decoder.container(keyedBy: Keys.self), c.contains(.items) {
            document = try c.decode([OVKDocument].self, forKey: .items).first
        } else {
            document = try? OVKDocument(from: decoder)
        }
    }
}

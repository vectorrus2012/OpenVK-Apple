// OpenVK for macOS Tahoe
// Файл: ComposerView.swift
// Назначение: создание поста на стене и прикрепление медиа.

import Foundation
import SwiftUI
import UniformTypeIdentifiers

private let composerAttachmentLimit = 10

private enum ComposerMediaKind: String, CaseIterable, Identifiable {
    case photo = "Фото"
    case video = "Видео"
    case audio = "Аудио"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .photo: return "photo"
        case .video: return "play.rectangle"
        case .audio: return "music.note"
        }
    }
}

private enum ComposerDevicePicker: Int, Identifiable {
    case photos
    case videos

    var id: Int { rawValue }
    var mediaKind: MediaPicker.MediaKind { self == .photos ? .images : .videos }
}

/// Готовое серверное вложение для Wall.post. `token` имеет формат VK/OpenVK:
/// `photo<owner_id>_<id>`, `video<owner_id>_<id>` или `audio<owner_id>_<id>`.
private struct ComposerAttachment: Identifiable, Hashable {
    let token: String
    let kind: ComposerMediaKind
    let title: String
    let subtitle: String
    let previewURL: URL?

    var id: String { token }
}

struct ComposerView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    @State private var text = ""
    @State private var attachments: [ComposerAttachment] = []
    @State private var isPosting = false
    @State private var isUploading = false
    @State private var uploadStatus: String?
    @State private var publishError: String?
    @State private var showingProfilePicker = false
    @State private var devicePicker: ComposerDevicePicker?
    @State private var showingAudioImporter = false

    let onPublished: () -> Void

    init(onPublished: @escaping () -> Void = {}) {
        self.onPublished = onPublished
    }

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var remainingAttachmentSlots: Int { max(0, composerAttachmentLimit - attachments.count) }
    private var canPublish: Bool {
        (!trimmedText.isEmpty || !attachments.isEmpty) && !isPosting && !isUploading
    }

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 10) {
                if showErrors, let publishError {
                    Label(publishError, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .padding(.horizontal)
                        .padding(.top)
                }

                TextEditor(text: $text)
                    .padding(10)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
                    .padding(.horizontal)
                    .frame(minHeight: 180)

                attachmentSection
                    .padding(.horizontal)

                if let uploadStatus {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(uploadStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal)
                }

                Spacer(minLength: 8)
            }
            .navigationTitle("Новая запись")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                        .disabled(isPosting || isUploading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isPosting ? "Отправка…" : "Опубликовать") {
                        Task { await post() }
                    }
                    .disabled(!canPublish)
                }
            }
        }
        .sheet(isPresented: $showingProfilePicker) {
            ProfileMediaPicker(
                selected: attachments,
                limit: composerAttachmentLimit
            ) { selected in
                attachments = selected
            }
            .environmentObject(session)
        }
        .sheet(item: $devicePicker) { picker in
            MediaPicker(kind: picker.mediaKind, selectionLimit: remainingAttachmentSlots) { urls in
                Task {
                    await uploadFiles(urls, as: picker == .photos ? .photo : .video)
                }
            } onCancel: {}
        }
        .fileImporter(
            isPresented: $showingAudioImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await uploadFiles(Array(urls.prefix(remainingAttachmentSlots)), as: .audio) }
            case .failure(let error):
                publishError = "Не удалось открыть аудиофайл: \(error.localizedDescription)"
            }
        }
        // macOS sheet вычисляет размер из idealSize корневого View. У TextEditor,
        // ScrollView и Spacer нет устойчивой идеальной высоты, поэтому без рамки
        // AppKit иногда сжимает редактор до одной панели кнопок.
        // min оставляет окно пригодным для работы, ideal задаёт стартовый размер;
        // это не привязывает редактор к размеру главного окна.
        .frame(minWidth: 720, idealWidth: 840, minHeight: 600, idealHeight: 680)
    }

    private var attachmentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Вложения")
                    .font(.headline)
                Spacer()
                Text("\(attachments.count)/\(composerAttachmentLimit)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if attachments.isEmpty {
                Text("Добавьте фото, видео или аудио из профиля либо загрузите файл с устройства.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(spacing: 10) {
                        ForEach(attachments) { attachment in
                            ComposerAttachmentCard(attachment: attachment) {
                                attachments.removeAll { $0.id == attachment.id }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Menu {
                Section("Из профиля") {
                    Button {
                        showingProfilePicker = true
                    } label: {
                        Label("Выбрать медиа", systemImage: "person.crop.rectangle.stack")
                    }
                }
                Section("С устройства") {
                    Button {
                        devicePicker = .photos
                    } label: {
                        Label("Загрузить фото", systemImage: "photo.badge.plus")
                    }
                    Button {
                        devicePicker = .videos
                    } label: {
                        Label("Загрузить видео", systemImage: "video.badge.plus")
                    }
                    Button {
                        showingAudioImporter = true
                    } label: {
                        Label("Загрузить аудио", systemImage: "music.note.list")
                    }
                }
            } label: {
                Label("Добавить вложение", systemImage: "paperclip")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(remainingAttachmentSlots == 0 || isPosting || isUploading)
        }
    }

    private func post() async {
        guard !trimmedText.isEmpty || !attachments.isEmpty else { return }

        isPosting = true
        publishError = nil
        defer { isPosting = false }

        do {
            var form: [String: String] = [:]
            if !trimmedText.isEmpty { form["message"] = trimmedText }
            if !attachments.isEmpty {
                // Wall.post принимает список серверных ссылок, разделённых запятыми.
                // Локальные URL сюда передавать нельзя: файл сначала должен пройти upload/save.
                form["attachments"] = attachments.map(\.token).joined(separator: ",")
            }
            if let userId = session.currentUser?.id { form["owner_id"] = String(userId) }

            let result: OpenVKResponse<OVKFlexibleResult> = try await session.client.postMethod("Wall.post", form: form)
            guard result.response?.success == true else { throw OpenVKError.invalidResponse }

            onPublished()
            dismiss()
        } catch {
            publishError = OpenVKError.describe(error)
        }
    }

    /// Загружает файлы последовательно. Так прогресс и ошибка относятся к конкретному
    /// файлу, а несколько больших видео не занимают все соединения URLSession сразу.
    private func uploadFiles(_ urls: [URL], as kind: ComposerMediaKind) async {
        let accepted = Array(urls.prefix(remainingAttachmentSlots))
        guard !accepted.isEmpty else { return }

        isUploading = true
        publishError = nil
        defer {
            isUploading = false
            uploadStatus = nil
        }

        for (index, url) in accepted.enumerated() {
            uploadStatus = "Загрузка \(kind.rawValue.lowercased()) \(index + 1) из \(accepted.count)…"
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

            do {
                let data = try Data(contentsOf: url)
                guard !data.isEmpty else { throw ComposerAttachmentError.emptyFile }
                let attachment: ComposerAttachment
                switch kind {
                case .photo:
                    attachment = try await uploadPhoto(data: data, fileURL: url)
                case .video:
                    attachment = try await uploadVideo(data: data, fileURL: url)
                case .audio:
                    attachment = try await uploadAudio(data: data, fileURL: url)
                }
                if !attachments.contains(where: { $0.token == attachment.token }) {
                    attachments.append(attachment)
                }
            } catch {
                publishError = "Не удалось прикрепить «\(url.lastPathComponent)»: \(OpenVKError.describe(error))"
                break
            }
        }
    }

    private func uploadPhoto(data: Data, fileURL: URL) async throws -> ComposerAttachment {
        var targetQuery: [String: String] = [:]
        if let userId = session.currentUser?.id { targetQuery["owner_id"] = String(userId) }
        let target: OpenVKResponse<OVKPhotoUploadTarget> = try await session.client.method(
            "Photos.getWallUploadServer",
            query: targetQuery
        )
        guard let uploadURL = target.response?.uploadURL else { throw ComposerAttachmentError.missingUploadURL }

        let uploadedData = try await uploadMultipart(
            data,
            filename: usableFilename(fileURL, fallback: "openvk_photo.jpg"),
            mimeType: mimeType(for: fileURL, fallback: "image/jpeg"),
            fieldName: "photo",
            to: uploadURL
        )
        let uploaded = try JSONDecoder.ovk.decode(OVKPhotoUploadResult.self, from: uploadedData)
        var saveForm = uploaded.wallSaveQuery
        if let userId = session.currentUser?.id { saveForm["owner_id"] = String(userId) }
        let saved: OpenVKResponse<OVKMediaSaveResult> = try await session.client.postMethod(
            "Photos.saveWallPhoto",
            form: saveForm
        )
        return try makeUploadedAttachment(
            identity: saved.response?.identity,
            kind: .photo,
            title: fileURL.deletingPathExtension().lastPathComponent,
            previewURL: nil
        )
    }

    private func uploadVideo(data: Data, fileURL: URL) async throws -> ComposerAttachment {
        let filename = usableFilename(fileURL, fallback: "openvk_video.mp4")
        let target: OpenVKResponse<OVKVideoUploadTarget> = try await session.client.postMethod(
            "Video.save",
            form: ["name": fileURL.deletingPathExtension().lastPathComponent]
        )
        guard let uploadTarget = target.response, let uploadURL = uploadTarget.uploadURL else {
            throw ComposerAttachmentError.missingUploadURL
        }

        let responseData = try await uploadMultipart(
            data,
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

    private func uploadAudio(data: Data, fileURL: URL) async throws -> ComposerAttachment {
        let target: OpenVKResponse<OVKAudioUploadTarget> = try await session.client.method("Audio.getUploadServer")
        guard let uploadURL = target.response?.uploadURL else { throw ComposerAttachmentError.missingUploadURL }

        let uploadedData = try await uploadMultipart(
            data,
            filename: usableFilename(fileURL, fallback: "openvk_audio.mp3"),
            mimeType: mimeType(for: fileURL, fallback: "application/octet-stream"),
            fieldName: "file",
            to: uploadURL
        )
        let uploaded = try JSONDecoder.ovk.decode(OVKAudioUploadResult.self, from: uploadedData)
        let saved: OpenVKResponse<OVKMediaSaveResult> = try await session.client.postMethod(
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

    private func uploadMultipart(
        _ data: Data,
        filename: String,
        mimeType: String,
        fieldName: String,
        to uploadURL: URL
    ) async throws -> Data {
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let safeFilename = filename
            .replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "_")
            .replacingOccurrences(of: "\n", with: "_")
        var body = Data()
        body.appendComposerMultipartLine("--\(boundary)")
        body.appendComposerMultipartLine("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(safeFilename)\"")
        body.appendComposerMultipartLine("Content-Type: \(mimeType)")
        body.appendComposerMultipartLine("")
        body.append(data)
        body.appendComposerMultipartLine("")
        body.appendComposerMultipartLine("--\(boundary)--")

        let (responseData, response) = try await OpenVKNetwork.mediaSession.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse else { throw OpenVKError.invalidResponse }
        guard (200...299).contains(http.statusCode) else { throw OpenVKError.http(http.statusCode) }
        return responseData
    }

    private func makeUploadedAttachment(
        identity: OVKMediaIdentity?,
        kind: ComposerMediaKind,
        title: String,
        previewURL: URL?
    ) throws -> ComposerAttachment {
        guard let id = identity?.id else { throw ComposerAttachmentError.missingMediaIdentifier }
        guard let ownerId = identity?.ownerId ?? session.currentUser?.id else {
            throw ComposerAttachmentError.missingOwnerIdentifier
        }
        return ComposerAttachment(
            token: "\(kind.tokenPrefix)\(ownerId)_\(id)",
            kind: kind,
            title: title.isEmpty ? kind.rawValue : title,
            subtitle: "Загружено с устройства",
            previewURL: previewURL
        )
    }

    private func makeIdentity(id: Int?, ownerId: Int?) -> OVKMediaIdentity? {
        guard let id else { return nil }
        return OVKMediaIdentity(id: id, ownerId: ownerId ?? session.currentUser?.id)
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

private extension ComposerMediaKind {
    var tokenPrefix: String {
        switch self {
        case .photo: return "photo"
        case .video: return "video"
        case .audio: return "audio"
        }
    }
}

private enum ComposerAttachmentError: LocalizedError {
    case emptyFile
    case missingUploadURL
    case missingMediaIdentifier
    case missingOwnerIdentifier

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "выбранный файл пустой"
        case .missingUploadURL:
            return "OpenVK API не вернул upload_url"
        case .missingMediaIdentifier:
            return "файл загружен, но сервер не вернул ID медиа; откройте медиатеку профиля и выберите его оттуда"
        case .missingOwnerIdentifier:
            return "сервер не вернул owner_id медиа"
        }
    }
}

private extension Data {
    mutating func appendComposerMultipartLine(_ line: String) {
        append(Data((line + "\r\n").utf8))
    }
}

private struct ComposerAttachmentCard: View {
    let attachment: ComposerAttachment
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let previewURL = attachment.previewURL {
                        AsyncImage(url: previewURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.secondary.opacity(0.12)
                        }
                    } else {
                        Color.secondary.opacity(0.12)
                            .overlay(Image(systemName: attachment.kind.icon).font(.title2))
                    }
                }
                .frame(width: 112, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 9))

                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.65))
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel("Удалить вложение")
            }

            Text(attachment.title)
                .font(.caption)
                .lineLimit(1)
                .frame(width: 112, alignment: .leading)
            Text(attachment.kind.rawValue)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Выбор уже загруженных фото, видео и аудио текущего пользователя.
private struct ProfileMediaPicker: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    @State private var kind: ComposerMediaKind = .photo
    @State private var selected: [ComposerAttachment]
    @State private var photos: [ComposerAttachment] = []
    @State private var videos: [ComposerAttachment] = []
    @State private var audios: [ComposerAttachment] = []
    @State private var loadedKinds: Set<ComposerMediaKind> = []
    @State private var isLoading = false
    @State private var errorText: String?

    let limit: Int
    let onDone: ([ComposerAttachment]) -> Void

    init(selected: [ComposerAttachment], limit: Int, onDone: @escaping ([ComposerAttachment]) -> Void) {
        _selected = State(initialValue: selected)
        self.limit = limit
        self.onDone = onDone
    }

    private var visibleItems: [ComposerAttachment] {
        switch kind {
        case .photo: return photos
        case .video: return videos
        case .audio: return audios
        }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 10) {
                Picker("Тип медиа", selection: $kind) {
                    ForEach(ComposerMediaKind.allCases) { value in
                        Label(value.rawValue, systemImage: value.icon).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top)

                if isLoading && visibleItems.isEmpty {
                    Spacer()
                    ProgressView("Загрузка медиатеки…")
                    Spacer()
                } else if showErrors, let errorText, visibleItems.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button("Повторить") { Task { await reloadCurrentKind() } }
                    }
                    .padding()
                    Spacer()
                } else if visibleItems.isEmpty {
                    Spacer()
                    Label("В профиле нет \(kind.rawValue.lowercased())", systemImage: kind.icon)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    List(visibleItems) { item in
                        Button { toggle(item) } label: {
                            HStack(spacing: 12) {
                                ProfileMediaThumbnail(item: item)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).lineLimit(2)
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: isSelected(item) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected(item) ? .blue : .secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Медиа из профиля")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово (\(selected.count))") {
                        onDone(selected)
                        dismiss()
                    }
                }
            }
        }
        .task { await loadCurrentKindIfNeeded() }
        .onChange(of: kind) { _ in
            errorText = nil
            Task { await loadCurrentKindIfNeeded() }
        }
        // Вложенный sheet выбора медиатеки имеет ту же проблему с List: список
        // сообщает минимальный, а не полезный размер окна, пока данные загружаются.
        .frame(minWidth: 620, idealWidth: 720, minHeight: 500, idealHeight: 620)
    }

    private func isSelected(_ item: ComposerAttachment) -> Bool {
        selected.contains(where: { $0.token == item.token })
    }

    private func toggle(_ item: ComposerAttachment) {
        if isSelected(item) {
            selected.removeAll { $0.token == item.token }
        } else if selected.count < limit {
            selected.append(item)
        } else {
            errorText = "Можно прикрепить не более \(limit) файлов."
        }
    }

    private func reloadCurrentKind() async {
        loadedKinds.remove(kind)
        await loadCurrentKindIfNeeded()
    }

    private func loadCurrentKindIfNeeded() async {
        guard !loadedKinds.contains(kind), !isLoading else { return }
        isLoading = true
        errorText = nil
        defer { isLoading = false }

        do {
            switch kind {
            case .photo:
                photos = try await loadPhotos()
            case .video:
                videos = try await loadVideos()
            case .audio:
                audios = try await loadAudios()
            }
            loadedKinds.insert(kind)
        } catch {
            errorText = OpenVKError.describe(error)
        }
    }

    private func loadPhotos() async throws -> [ComposerAttachment] {
        var lastError: Error?
        let ownerId = session.currentUser?.id
        let albumValues: [String?] = ["profile", "wall", "-7", "-6", nil]
        for album in albumValues {
            do {
                var query = ["count": "100", "photo_sizes": "1"]
                if let ownerId { query["owner_id"] = String(ownerId) }
                if let album { query["album_id"] = album }
                let response: OpenVKResponse<OVKList<OVKPhoto>> = try await session.client.method("Photos.get", query: query)
                let values = (response.response?.items ?? []).compactMap { photo -> ComposerAttachment? in
                    guard let id = photo.id, let owner = photo.ownerId ?? ownerId else { return nil }
                    return ComposerAttachment(
                        token: "photo\(owner)_\(id)",
                        kind: .photo,
                        title: photo.text?.isEmpty == false ? photo.text! : "Фото #\(id)",
                        subtitle: "Фотография из профиля",
                        previewURL: photo.bestURL
                    )
                }
                if !values.isEmpty || album == nil { return values }
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OpenVKError.invalidResponse
    }

    private func loadVideos() async throws -> [ComposerAttachment] {
        var lastError: Error?
        for method in ["Video.get", "Videos.get"] {
            do {
                var query = ["count": "100"]
                if let ownerId = session.currentUser?.id { query["owner_id"] = String(ownerId) }
                let response: OpenVKResponse<OVKList<OVKVideo>> = try await session.client.method(method, query: query)
                return (response.response?.items ?? []).compactMap { video in
                    guard let id = video.id,
                          let owner = video.ownerId ?? session.currentUser?.id else { return nil }
                    return ComposerAttachment(
                        token: "video\(owner)_\(id)",
                        kind: .video,
                        title: video.title ?? "Видео #\(id)",
                        subtitle: "Видеозапись из профиля",
                        previewURL: video.previewURL
                    )
                }
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OpenVKError.invalidResponse
    }

    private func loadAudios() async throws -> [ComposerAttachment] {
        let response: OpenVKResponse<OVKList<OVKAudio>> = try await session.client.method("Audio.get", query: ["count": "200"])
        return (response.response?.items ?? []).compactMap { audio in
            guard let id = audio.id,
                  let owner = audio.ownerId ?? session.currentUser?.id else { return nil }
            return ComposerAttachment(
                token: "audio\(owner)_\(id)",
                kind: .audio,
                title: audio.displayTitle,
                subtitle: "Аудиозапись из профиля",
                previewURL: audio.artworkURL
            )
        }
    }
}

private struct ProfileMediaThumbnail: View {
    let item: ComposerAttachment

    var body: some View {
        Group {
            if let url = item.previewURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.12)
                }
            } else {
                Color.secondary.opacity(0.12)
                    .overlay(Image(systemName: item.kind.icon))
            }
        }
        .frame(width: 58, height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

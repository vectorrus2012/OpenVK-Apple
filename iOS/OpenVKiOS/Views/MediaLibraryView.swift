// OpenVK iOS 2.0
// Файл: MediaLibraryView.swift
// Назначение: аудио/видео, поиск, кэш, загрузка видео и плееры.

import SwiftUI
import AVKit
import AVFoundation
import WebKit
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// Тип владельца медиатеки. OpenVK использует положительные ID для пользователей
/// и отрицательные owner_id для групп/сообществ.
enum MediaOwner: Hashable {
    case currentUser
    case user(Int, String)
    case group(Int, String)

    var title: String {
        switch self {
        case .currentUser: return "Мои медиа"
        case .user(_, let name): return name
        case .group(_, let name): return name
        }
    }

    var ownerIdQueryValue: String? {
        switch self {
        case .currentUser: return nil
        case .user(let id, _): return String(id)
        case .group(let id, _): return "-\(id)"
        }
    }
}

private enum MediaListMode: String, CaseIterable, Identifiable {
    case owner = "Медиатека"
    case search = "Поиск"
    var id: String { rawValue }
}

struct MediaUnavailableView: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

/// Раздел аудио: загружает треки владельца, умеет искать глобально по OpenVK,
/// добавлять найденные треки в аудио текущего пользователя и кэшировать плейлисты.
struct AudioLibraryView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var audioCache: AudioCacheManager

    let owner: MediaOwner
    @State private var mode: MediaListMode = .owner
    @State private var audios: [OVKAudio] = []
    @State private var searchResults: [OVKAudio] = []
    @State private var myAudioIds: Set<String> = []
    @State private var searchQuery = ""
    @State private var isLoading = false
    @State private var addingIds: Set<String> = []
    @State private var isAudioImporterPresented = false
    @State private var isUploadingAudio = false

    init(owner: MediaOwner = .currentUser) { self.owner = owner }

    private var visibleAudios: [OVKAudio] { mode == .owner ? audios : searchResults }

    var body: some View {
        List {
            if owner == .currentUser {
                Picker("Режим", selection: $mode) {
                    ForEach(MediaListMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            }

            if owner == .currentUser && mode == .owner {
                audioUploadSection
            }

            if mode == .search {
                searchSection
            }

            if isLoading && visibleAudios.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if visibleAudios.isEmpty {
                MediaUnavailableView(
                    title: mode == .search ? "Ничего не найдено" : "Аудио не найдено",
                    systemImage: "music.note",
                    message: mode == .search ? "Введите название трека или исполнителя и нажмите «Найти»." : "У пользователя нет доступных аудиозаписей или API не вернул список."
                )
            } else {
                Section(owner.title) {
                    ForEach(visibleAudios) { audio in
                        AudioLibraryRow(
                            audio: audio,
                            playlist: visibleAudios,
                            canAdd: mode == .search || owner != .currentUser,
                            isAdded: isAudioAlreadyInProfile(audio),
                            isAdding: addingIds.contains(audio.mediaKey),
                            addAction: { Task { await addAudioToProfile(audio) } }
                        )
                    }
                }
            }
        }
        .navigationTitle(owner == .currentUser ? "Аудио" : "Аудио пользователя")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { Task { await audioCache.cachePlaylist(visibleAudios) } } label: {
                        Label("Кэшировать список", systemImage: "arrow.down.circle")
                    }
                    .disabled(visibleAudios.isEmpty || audioCache.isCachingPlaylist)

                    Button { Task { await load() } } label: {
                        Label("Обновить", systemImage: "arrow.clockwise")
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .overlay(alignment: .bottom) {
            if isUploadingAudio {
                ProgressView("Загрузка аудио…")
                    .padding(10)
                    .background(.bar, in: Capsule())
                    .padding(.bottom, 8)
            } else if audioCache.isCachingPlaylist {
                ProgressView("Кэширование аудио…")
                    .padding(10)
                    .background(.bar, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
        // Доступ к аудиофайлам даёт системный document picker. Отдельное разрешение
        // в Info.plist для Files не требуется: пользователь сам выбирает конкретный файл.
        .fileImporter(
            isPresented: $isAudioImporterPresented,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task { await uploadSelectedAudio(from: url) }
            } else if case .failure(let error) = result {
                session.errorText = "Не удалось выбрать аудио: \(OpenVKError.describe(error))"
            }
        }
        .refreshable { await load() }
        .task {
            if audios.isEmpty { await load() }
            await loadMyAudioIds()
        }
        .onChange(of: mode) { newMode in
            if newMode == .owner && audios.isEmpty { Task { await load() } }
        }
    }

    private var audioUploadSection: some View {
        Section {
            Button { isAudioImporterPresented = true } label: {
                Label("Загрузить аудио с устройства", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isUploadingAudio)

            Text("Откроется приложение «Файлы». После выбора трека клиент попробует сценарий Audio.getUploadServer → multipart upload → Audio.save.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var searchSection: some View {
        Section("Глобальный поиск аудио") {
            HStack {
                TextField("Исполнитель или название", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { Task { await searchAudio() } }

                Button("Найти") { Task { await searchAudio() } }
                    .disabled(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Кнопка + добавляет трек в аудиозаписи текущего пользователя, если его там ещё нет.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            var query = ["count": "100"]
            if let ownerId = owner.ownerIdQueryValue { query["owner_id"] = ownerId }
            let response: OpenVKResponse<OVKList<OVKAudio>> = try await session.client.method("Audio.get", query: query)
            audios = response.response?.items ?? []
            if owner == .currentUser { myAudioIds = Set(audios.map(\.mediaKey)) }
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func searchAudio() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let response: OpenVKResponse<OVKList<OVKAudio>> = try await session.client.method("Audio.search", query: ["q": q, "count": "100"])
            searchResults = response.response?.items ?? []
            await loadMyAudioIds()
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func loadMyAudioIds() async {
        do {
            let response: OpenVKResponse<OVKList<OVKAudio>> = try await session.client.method("Audio.get", query: ["count": "200"])
            myAudioIds = Set((response.response?.items ?? []).map(\.mediaKey))
        } catch {
            // Не прерываем экран: отсутствие списка пользователя не должно ломать глобальный поиск.
        }
    }

    /// Загружает выбранный аудиофайл в медиатеку текущего пользователя.
    /// OpenVK-инстансы могут отличаться, но наиболее совместимая схема такая:
    /// 1) Audio.getUploadServer отдаёт upload_url;
    /// 2) файл отправляется multipart-полем `file`;
    /// 3) ответ upload-сервера сохраняется через Audio.save.
    private func uploadSelectedAudio(from fileURL: URL) async {
        guard owner == .currentUser else { return }
        isUploadingAudio = true
        defer { isUploadingAudio = false }

        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: fileURL)
            guard !data.isEmpty else {
                session.errorText = "Выбранный аудиофайл пустой."
                return
            }
            let filename = fileURL.lastPathComponent.isEmpty ? "openvk_audio.mp3" : fileURL.lastPathComponent
            let target: OpenVKResponse<OVKAudioUploadTarget> = try await session.client.method("Audio.getUploadServer")
            guard let uploadURL = target.response?.uploadURL else {
                session.errorText = "API не вернул upload_url для загрузки аудио."
                return
            }
            let uploaded = try await uploadAudioData(data, filename: filename, to: uploadURL)
            let _: OpenVKResponse<OVKFlexibleResult> = try await session.client.method("Audio.save", query: uploaded.saveQuery)
            await load()
            await loadMyAudioIds()
        } catch {
            session.errorText = "Не удалось загрузить аудио: \(OpenVKError.describe(error))"
        }
    }

    /// Multipart-загрузка аудио. Поле `file` выбрано как наиболее совместимое
    /// с VK/OpenVK-подобными upload-серверами.
    private func uploadAudioData(_ data: Data, filename: String, to uploadURL: URL) async throws -> OVKAudioUploadResult {
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.appendMultipartLine("--\(boundary)")
        body.appendMultipartLine("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"")
        body.appendMultipartLine("Content-Type: application/octet-stream")
        body.appendMultipartLine("")
        body.append(data)
        body.appendMultipartLine("")
        body.appendMultipartLine("--\(boundary)--")
        let (responseData, response) = try await OpenVKNetwork.mediaSession.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw OpenVKError.invalidResponse
        }
        return try JSONDecoder.ovk.decode(OVKAudioUploadResult.self, from: responseData)
    }

    private func isAudioAlreadyInProfile(_ audio: OVKAudio) -> Bool {
        myAudioIds.contains(audio.mediaKey)
    }

    private func addAudioToProfile(_ audio: OVKAudio) async {
        guard !isAudioAlreadyInProfile(audio) else { return }
        guard let audioId = audio.id, let ownerId = audio.ownerId else {
            session.errorText = "У аудиозаписи нет owner_id/audio_id для добавления. Кэш может работать по url, но Audio.add требует серверные ID. Обновите поиск/проверьте другой результат."
            return
        }
        addingIds.insert(audio.mediaKey)
        defer { addingIds.remove(audio.mediaKey) }
        do {
            let _: OpenVKResponse<OVKFlexibleResult> = try await session.client.method(
                "Audio.add",
                query: ["owner_id": "\(ownerId)", "audio_id": "\(audioId)"]
            )
            myAudioIds.insert(audio.mediaKey)
            if owner == .currentUser { await load() }
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }
}

struct AudioLibraryRow: View {
    @EnvironmentObject private var audioPlayer: AudioPlaybackManager
    @EnvironmentObject private var audioCache: AudioCacheManager
    let audio: OVKAudio
    /// Очередь текущего списка. Нужна полноэкранному плееру для одиночных нажатий
    /// «предыдущий/следующий трек».
    var playlist: [OVKAudio] = []
    var canAdd = false
    var canCache = true
    var showCacheButton = true
    var isAdded = false
    var isAdding = false
    var addAction: (() -> Void)? = nil

    private var isCurrent: Bool { audioPlayer.isCurrent(audio) }
    private var isPlaying: Bool { isCurrent && audioPlayer.isPlaying }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button { audioPlayer.toggle(audio, preferredURL: audioCache.cachedURL(for: audio), queue: playlist) } label: {
                    Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(audio.displayTitle).font(.headline).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }

                Spacer()

                if canAdd {
                    Button { addAction?() } label: {
                        if isAdding {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                                .font(.title3)
                        }
                    }
                    .disabled(isAdded || isAdding)
                    .buttonStyle(.plain)
                }

                Button {
                    Task {
                        if audioCache.isCached(audio) { audioCache.removeFromCache(audio) }
                        else { _ = await audioCache.cache(audio) }
                    }
                } label: {
                    Image(systemName: audioCache.isCached(audio) ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }

            if isCurrent { AudioSeekBar() }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        if isAdded && canAdd { return "Уже в моих аудио" }
        if audioCache.isCached(audio) { return "В кэше" }
        if let duration = audio.duration, duration > 0 { return formatDuration(duration) }
        return audio.playbackURL == nil ? "Нет прямой ссылки" : "Доступно для воспроизведения"
    }

    private func formatDuration(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
}

/// Общий слайдер перемотки аудио. Используется и в мини-плеере, и в списках.
struct AudioSeekBar: View {
    @EnvironmentObject private var audioPlayer: AudioPlaybackManager
    @State private var draftValue: Double = 0
    @State private var isDragging = false

    var body: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { isDragging ? draftValue : audioPlayer.currentTime },
                    set: { value in draftValue = value; isDragging = true }
                ),
                in: 0...max(audioPlayer.duration, 1),
                onEditingChanged: { editing in
                    if !editing { audioPlayer.seek(to: draftValue); isDragging = false }
                }
            )
            HStack {
                Text(formatTime(isDragging ? draftValue : audioPlayer.currentTime))
                Spacer()
                Text(formatTime(audioPlayer.duration))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let value = Int(seconds.rounded())
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// Раздел видео: показывает видеозаписи владельца, глобальный поиск и загрузку
/// нового ролика в медиатеку текущего пользователя.
///
/// Важное отличие от аудио: чужие видео больше не добавляются кнопкой `+`.
/// Кнопка «Добавить» в этом разделе означает загрузку нового файла в свою медиатеку.
/// Кэширование доступно только для внутренних OpenVK/CDN MP4-файлов; внешние
/// хостинги вроде YouTube открываются через WebView/браузер и не кэшируются.
struct VideoLibraryView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var videoCache: VideoCacheManager
    @AppStorage("ovk.showErrors") private var showErrors = true
    let owner: MediaOwner
    @State private var mode: MediaListMode = .owner
    @State private var videos: [OVKVideo] = []
    @State private var searchResults: [OVKVideo] = []
    @State private var myVideoIds: Set<String> = []
    @State private var searchQuery = ""
    @State private var isLoading = false
    @State private var addingIds: Set<String> = []
    @State private var videoErrorText: String?
    @State private var didInitialLoad = false
    @State private var showingVideoPicker = false
    @State private var isUploadingVideo = false
    // Binding приходит из верхнего бара. Так кнопка «Изменить» в кастомной панели
    // реально меняет внешний вид раздела «Видеозаписи».
    @Binding private var isEditing: Bool

    init(owner: MediaOwner = .currentUser, isEditing: Binding<Bool> = .constant(false)) {
        self.owner = owner
        self._isEditing = isEditing
    }

    private var visibleVideos: [OVKVideo] { mode == .owner ? videos : searchResults }

    var body: some View {
        List {
            if owner == .currentUser {
                Picker("Режим", selection: $mode) {
                    ForEach(MediaListMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            }

            if owner == .currentUser {
                videoUploadControls
            }

            if mode == .search { videoSearchSection }

            if isEditing {
                Section {
                    Label("Режим изменения включён: доступны кнопки кэша и обновления списка.", systemImage: "pencil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if showErrors, let videoErrorText {
                Section {
                    Label(videoErrorText, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if isLoading && visibleVideos.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else if visibleVideos.isEmpty {
                Section {
                    MediaUnavailableView(
                        title: mode == .search ? "Ничего не найдено" : "Видео не найдено",
                        systemImage: "play.rectangle",
                        message: mode == .search ? "Введите название видео и нажмите «Найти»." : "В медиатеке пока нет видео. Нажмите кнопку ниже, чтобы загрузить ролик из галереи устройства."
                    )

                    if owner == .currentUser && mode == .owner {
                        // Дублируем действие загрузки прямо в пустом состоянии. Это исправляет ситуацию,
                        // когда экран выглядит как простой `No videos` и пользователь не видит, как добавить файл.
                        inlineVideoUploadButton
                    }
                }
            } else {
                Section(owner.title) {
                    ForEach(visibleVideos) { video in
                        NavigationLink {
                            VideoPlayerScreen(video: video, preferredURL: video.isInternalMP4Video ? videoCache.cachedURL(for: video) : nil)
                        } label: {
                            VideoRow(
                                video: video,
                                canAdd: false,
                                canCache: video.isInternalMP4Video,
                                showCacheButton: isEditing,
                                isAdded: isVideoAlreadyInProfile(video),
                                isAdding: addingIds.contains(video.mediaKey),
                                addAction: nil
                            )
                        }
                    }
                }
            }
        }
        .navigationTitle(owner == .currentUser ? "Видео" : "Видео пользователя")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    if owner == .currentUser {
                        Button {
                            showingVideoPicker = true
                        } label: {
                            Label("Добавить видео", systemImage: "plus")
                        }
                    }

                    Button { Task { await videoCache.cachePlaylist(visibleVideos.filter { $0.isInternalMP4Video }) } } label: {
                        Label("Кэшировать внутренние MP4", systemImage: "arrow.down.circle")
                    }
                    .disabled(visibleVideos.filter { $0.isInternalMP4Video }.isEmpty || videoCache.isCachingPlaylist)

                    Button { Task { await load() } } label: {
                        Label("Обновить", systemImage: "arrow.clockwise")
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .overlay(alignment: .bottom) {
            if isUploadingVideo {
                ProgressView("Загрузка видео…")
                    .padding(10)
                    .background(.bar, in: Capsule())
                    .padding(.bottom, 8)
            } else if videoCache.isCachingPlaylist {
                ProgressView("Кэширование видео…")
                    .padding(10)
                    .background(.bar, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
        .refreshable { await load() }
        .task {
            guard !didInitialLoad else { return }
            didInitialLoad = true
            await load()
            await loadMyVideoIds()
        }
        .sheet(isPresented: $showingVideoPicker) {
            MediaPicker(kind: .videos, selectionLimit: 1) { urls in
                guard let url = urls.first else { return }
                Task { await uploadSelectedVideoFile(url) }
            } onCancel: {}
        }
    }

    /// Та же кнопка загрузки, но в компактном виде для пустого состояния.
    /// Она нужна, потому что пользователь чаще всего видит пустой список «No videos/Видео не найдено»
    /// и должен иметь возможность сразу выбрать ролик из галереи, не ища действие в меню.
    private var inlineVideoUploadButton: some View {
        Button {
            showingVideoPicker = true
        } label: {
            Label("Добавить видео из галереи", systemImage: "plus.circle.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(isUploadingVideo)
    }

    private var videoUploadControls: some View {
        Section {
            // Кнопка загрузки теперь находится прямо в разделе видео, а не только в toolbar.
            // Кастомный верхний бар скрывает стандартный NavigationBar, поэтому toolbar-кнопка
            // могла быть не видна пользователю.
            Button {
                showingVideoPicker = true
            } label: {
                Label("Добавить видео", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isUploadingVideo)

            if isEditing {
                Button { Task { await videoCache.cachePlaylist(visibleVideos.filter { $0.isInternalMP4Video }) } } label: {
                    Label("Кэшировать все внутренние MP4", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .disabled(visibleVideos.filter { $0.isInternalMP4Video }.isEmpty || videoCache.isCachingPlaylist)

                Button { Task { await load() } } label: {
                    Label("Обновить список", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var videoSearchSection: some View {
        Section("Глобальный поиск видео") {
            HStack {
                TextField("Название видео", text: $searchQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { Task { await searchVideo() } }
                Button("Найти") { Task { await searchVideo() } }
                    .disabled(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Поиск показывает чужие и внешние видео для просмотра. Добавление чужих видео в профиль отключено; загрузка своих роликов доступна через кнопку «Добавить видео» сверху раздела.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            videoErrorText = nil
            var query = ["count": "100"]
            if let ownerId = resolvedOwnerIdForVideoQuery { query["owner_id"] = ownerId }
            let response = try await fetchVideoList(methods: ["Video.get", "Videos.get"], query: query)
            videos = response.items ?? []
            if owner == .currentUser { myVideoIds = Set(videos.map(\.mediaKey)) }
        } catch {
            // Не показываем системный alert при каждом возврате из плеера: вкладка видео остаётся открытой,
            // а причина отображается внутри неё. На части OpenVK-инстансов Video.get может быть отключён.
            videoErrorText = OpenVKError.describe(error)
            videos = []
        }
    }

    private func searchVideo() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            videoErrorText = nil
            let response = try await fetchVideoList(methods: ["Video.search", "Videos.search"], query: ["q": q, "count": "100"])
            searchResults = response.items ?? []
            await loadMyVideoIds()
        } catch {
            videoErrorText = OpenVKError.describe(error)
            searchResults = []
        }
    }

    private func loadMyVideoIds() async {
        do {
            var query = ["count": "200"]
            if let id = session.currentUser?.id { query["owner_id"] = String(id) }
            let response = try await fetchVideoList(methods: ["Video.get", "Videos.get"], query: query)
            myVideoIds = Set((response.items ?? []).map(\.mediaKey))
        } catch {
            // Список моих видео нужен только для отключения кнопки +. Если метод недоступен,
            // не ломаем вкладку видео и не показываем повторяющийся alert.
        }
    }

    /// Для своей медиатеки некоторые OpenVK-инстансы требуют явный owner_id.
    /// Если его не передать, API может вернуть общую ошибку, а список профиля будет пустым.
    private var resolvedOwnerIdForVideoQuery: String? {
        if let ownerId = owner.ownerIdQueryValue { return ownerId }
        if case .currentUser = owner, let id = session.currentUser?.id { return String(id) }
        return nil
    }

    /// Часть инстансов использует `Video.*`, часть — `Videos.*`. Этот helper пробует
    /// несколько имён методов и возвращает первый успешный список, чтобы вкладка «Мои видео»
    /// не падала с общей ошибкой OpenVK API.
    private func fetchVideoList(methods: [String], query: [String: String]) async throws -> OVKList<OVKVideo> {
        var lastError: Error?
        for method in methods {
            do {
                let response: OpenVKResponse<OVKList<OVKVideo>> = try await session.client.method(method, query: query)
                return response.response ?? OVKList(count: 0, items: [], nextFrom: nil)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OpenVKError.invalidResponse
    }

    /// Загрузка нового файла в свою медиатеку. Реализован VK/OpenVK-подобный сценарий:
    /// `Video.save` отдаёт `upload_url`, затем файл отправляется multipart-запросом.
    /// Если конкретный инстанс OpenVK не поддерживает этот метод, пользователь увидит
    /// понятную ошибку API вместо молчаливого отказа.
    /// Загружает видео, выбранное через совместимый с iOS 15.5 `MediaPicker`.
    /// `PHPickerViewController` возвращает временный URL, поэтому читаем файл уже после копирования
    /// во временную папку приложения.
    private func uploadSelectedVideoFile(_ fileURL: URL) async {
        guard owner == .currentUser else { return }
        isUploadingVideo = true
        defer { isUploadingVideo = false }
        do {
            let data = try Data(contentsOf: fileURL)
            guard !data.isEmpty else {
                videoErrorText = "Не удалось прочитать выбранный видеофайл."
                return
            }
            let filename = "openvk_video_\(Int(Date().timeIntervalSince1970)).mp4"
            let saved: OpenVKResponse<OVKVideoUploadTarget> = try await session.client.method("Video.save", query: ["name": filename])
            guard let uploadURL = saved.response?.uploadURL else {
                videoErrorText = "API не вернул upload_url для загрузки видео."
                return
            }
            try await uploadVideoData(data, filename: filename, to: uploadURL)
            await load()
        } catch {
            videoErrorText = "Не удалось загрузить видео: \(OpenVKError.describe(error))"
        }
    }

    /// Минимальная multipart-загрузка видеофайла на upload_url, полученный от OpenVK.
    private func uploadVideoData(_ data: Data, filename: String, to uploadURL: URL) async throws {
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        body.appendMultipartLine("--\(boundary)")
        body.appendMultipartLine("Content-Disposition: form-data; name=\"video_file\"; filename=\"\(filename)\"")
        body.appendMultipartLine("Content-Type: video/mp4")
        body.appendMultipartLine("")
        body.append(data)
        body.appendMultipartLine("")
        body.appendMultipartLine("--\(boundary)--")
        let (_, response) = try await OpenVKNetwork.mediaSession.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw OpenVKError.invalidResponse
        }
    }

    private func isVideoAlreadyInProfile(_ video: OVKVideo) -> Bool { myVideoIds.contains(video.mediaKey) }


}

struct VideoRow: View {
    @EnvironmentObject private var videoCache: VideoCacheManager
    let video: OVKVideo
    var canAdd = false
    var canCache = true
    var showCacheButton = true
    var isAdded = false
    var isAdding = false
    var addAction: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let previewURL = video.previewURL {
                    AsyncImage(url: previewURL) { image in image.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.15) }
                } else { Color.secondary.opacity(0.15) }
                Image(systemName: video.playbackURL != nil || video.externalPlaybackURL != nil ? "play.circle.fill" : "play.slash")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
            }
            .frame(width: 96, height: 58)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(video.title ?? "Видео").font(.headline).lineLimit(2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            if canAdd {
                Button { addAction?() } label: {
                    if isAdding { ProgressView().controlSize(.small) }
                    else { Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle").font(.title3) }
                }
                .buttonStyle(.plain)
                .disabled(isAdded || isAdding)
            }

            if canCache && showCacheButton {
                Button {
                    Task {
                        if videoCache.isCached(video) { videoCache.removeFromCache(video) }
                        else { _ = await videoCache.cache(video) }
                    }
                } label: {
                    Image(systemName: videoCache.isCached(video) ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        if isAdded && canAdd { return "Уже в моих видео" }
        if canCache && videoCache.isCached(video) { return "В кэше" }
        if let duration = video.duration, duration > 0 { return String(format: "%d:%02d", duration / 60, duration % 60) }
        if video.playbackURL != nil { return "Доступно для воспроизведения" }
        if video.externalPlaybackURL != nil { return "Внешний видеохостинг · кэш недоступен" }
        return "Ссылка на видео не найдена"
    }
}

struct VideoPlayerScreen: View {
    let video: OVKVideo
    var preferredURL: URL? = nil

    var body: some View {
        VStack(spacing: 12) {
            if let url = preferredURL ?? video.playbackURL {
                // Прямые MP4 из OpenVK/CDN воспроизводим нативным AVPlayer с перемоткой.
                SeekableVideoPlayerView(url: url)
                    .frame(minHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal)
                videoTitle
            } else if let externalURL = video.externalPlaybackURL {
                // Внешние хостинги вроде YouTube нельзя стабильно проигрывать через AVPlayer.
                // Поэтому сначала показываем встроенный WebView, а кнопка ниже открывает
                // ссылку через universal link: приложение хостинга, если оно установлено,
                // либо браузер Safari.
                ExternalVideoWebView(url: externalURL)
                    .frame(minHeight: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal)
                videoTitle
                Button { UIApplication.shared.open(externalURL) } label: {
                    Label("Открыть видео", systemImage: "safari")
                }
                .buttonStyle(.borderedProminent)
            } else {
                MediaUnavailableView(title: "Видео недоступно", systemImage: "play.slash", message: "API не вернул прямую MP4-ссылку или внешнюю ссылку. Модель ищет их в files, url, player, link, src и external.")
            }
            Spacer()
        }
        .navigationTitle("Видео")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var videoTitle: some View {
        Text(video.title ?? "Видео")
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
    }
}

private extension Data {
    /// Удобный helper для сборки multipart/form-data без сторонних библиотек.
    mutating func appendMultipartLine(_ line: String) {
        append(Data((line + "\r\n").utf8))
    }
}

/// WKWebView для внешних видеохостингов. Он нужен для embed/player-ссылок,
/// которые не являются прямым MP4 и поэтому не открываются через AVPlayer.
struct ExternalVideoWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        return WKWebView(frame: .zero, configuration: configuration)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if webView.url != url {
            webView.load(URLRequest(url: url))
        }
    }
}

// Один AVPlayer и один видеослой для карточки, полного экрана и PiP.
// Перенос слоя сохраняет позицию воспроизведения и выбранный аудиомаршрут.
private final class VideoSurface: UIView {
    weak var videoLayer: AVPlayerLayer?

    func attach(_ layer: AVPlayerLayer) {
        videoLayer = layer
        if layer.superlayer !== self.layer { self.layer.addSublayer(layer) }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard videoLayer?.superlayer === layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer?.frame = bounds
        CATransaction.commit()
    }
}

private struct VideoCanvas: UIViewRepresentable {
    let model: VideoPlayback
    let fullscreen: Bool

    func makeUIView(context: Context) -> VideoSurface {
        let surface = VideoSurface()
        if !fullscreen { model.inline = surface }
        surface.attach(model.layer)
        return surface
    }

    func updateUIView(_ surface: VideoSurface, context: Context) {}
}

private struct VideoRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        picker.prioritizesVideoDevices = true
        return picker
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

@MainActor
private final class VideoPlayback: NSObject, ObservableObject, @MainActor AVPictureInPictureControllerDelegate {
    private let player: AVPlayer
    let layer: AVPlayerLayer
    weak var inline: VideoSurface?
    private var pip: AVPictureInPictureController?
    // Система может выгрузить строку ленты, пока поверх других приложений идёт видео.
    private static var floating: VideoPlayback?
    private static weak var current: VideoPlayback?
    private var observations: [NSKeyValueObservation] = []
    private var clock: Any?
    @Published private(set) var playing = false
    @Published private(set) var muted = false
    @Published private(set) var possible = false
    @Published private(set) var inPip = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var issue: String?

    override init() {
        player = AVPlayer()
        layer = AVPlayerLayer(player: player)
        super.init()
        layer.videoGravity = .resizeAspect
        player.volume = 1
        player.isMuted = false
        if AVPictureInPictureController.isPictureInPictureSupported(),
           let pip = AVPictureInPictureController(playerLayer: layer) {
            self.pip = pip
            pip.delegate = self
            observations.append(pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] value, _ in
                Task { @MainActor in self?.possible = value.isPictureInPicturePossible }
            })
        }
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] value, _ in
            Task { @MainActor in self?.playing = value.timeControlStatus != .paused }
        })
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.4, preferredTimescale: 600),
                                                queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let length = self.player.currentItem?.duration.seconds ?? 0
                self.duration = length.isFinite ? max(length, 0) : 0
                self.elapsed = time.seconds.isFinite ? max(time.seconds, 0) : 0
            }
        }
    }

    deinit {
        if let clock { player.removeTimeObserver(clock) }
    }

    func load(_ url: URL) {
        guard (player.currentItem?.asset as? AVURLAsset)?.url != url else { return }
        player.pause()
        elapsed = 0
        duration = 0
        let item = AVPlayerItem(url: url)
        itemStatus = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard self?.player.currentItem === item, item.status == .failed else { return }
                self?.issue = item.error?.localizedDescription ?? "Не удалось открыть видеозапись."
            }
        }
        player.replaceCurrentItem(with: item)
    }
    private var itemStatus: NSKeyValueObservation?

    func toggle(_ audio: AudioPlaybackManager) {
        if player.timeControlStatus != .paused { player.pause(); return }
        do {
            // Активируем звук по команде пользователя. Прокрутка ленты не прерывает музыку.
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            issue = "Не удалось включить звук. " + error.localizedDescription
            return
        }
        if audio.isPlaying { audio.togglePlayPause() }
        if Self.current !== self { Self.current?.player.pause() }
        Self.current = self
        if duration > 0 && player.currentTime().seconds >= duration - 0.1 { seek(0) }
        player.play()
    }

    func seek(_ seconds: Double) {
        guard duration > 0 else { return }
        player.seek(to: CMTime(seconds: min(duration, max(0, seconds)), preferredTimescale: 600))
    }

    func toggleSound() {
        player.isMuted.toggle()
        muted = player.isMuted
    }

    func togglePip() {
        guard let pip else {
            issue = "На этом устройстве режим «Картинка в картинке» недоступен."
            return
        }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture(); return }
        guard pip.isPictureInPicturePossible else {
            issue = "Запустите видео и дождитесь появления изображения. Если режим недоступен, проверьте настройки «Картинка в картинке» в iOS."
            return
        }
        pip.startPictureInPicture()
    }

    func disappear() {
        if !inPip { player.pause() }
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        inPip = true
        Self.floating = self
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        inPip = false
        if Self.floating === self { Self.floating = nil }
        if (layer.superlayer?.delegate as? UIView)?.window == nil { player.pause() }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        pictureInPictureControllerDidStopPictureInPicture(controller)
        issue = error.localizedDescription
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        completion((layer.superlayer?.delegate as? UIView)?.window != nil)
    }
}

struct SeekableVideoPlayerView: View {
    let url: URL
    @StateObject private var model = VideoPlayback()
    @State private var fullscreen = false

    var body: some View {
        VideoPanel(model: model, fullscreen: $fullscreen, expanded: false)
            .onAppear { model.load(url) }
            .onChange(of: url) { model.load($0) }
            .onDisappear { if !fullscreen { model.disappear() } }
            .fullScreenCover(isPresented: $fullscreen, onDismiss: {
                model.inline?.attach(model.layer)
            }) {
                VideoPanel(model: model, fullscreen: $fullscreen, expanded: true)
                    .statusBarHidden(true)
            }
    }
}

private struct VideoPanel: View {
    @EnvironmentObject private var audio: AudioPlaybackManager
    @ObservedObject var model: VideoPlayback
    @Binding var fullscreen: Bool
    let expanded: Bool
    @State private var scrub: Double?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                VideoCanvas(model: model, fullscreen: expanded)
                if model.inPip {
                    Label("Картинка в картинке", systemImage: "pip")
                        .padding(8).background(Color.black.opacity(0.8), in: Capsule())
                } else if !model.playing {
                    Image(systemName: "play.fill").font(.title)
                        .padding(18).background(Color.black.opacity(0.65), in: Circle())
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if !model.inPip { model.toggle(audio) } }
            .accessibilityHidden(true)
            HStack(spacing: 8) {
                Text(time(scrub ?? model.elapsed))
                Slider(value: Binding(get: { min(scrub ?? model.elapsed, max(model.duration, 1)) },
                                      set: { scrub = $0 }),
                       in: 0...max(model.duration, 1), onEditingChanged: { active in
                    if !active, let value = scrub { model.seek(value); scrub = nil }
                }).disabled(model.duration <= 0).accessibilityLabel("Перемотка")
                Text(time(model.duration))
            }.font(.caption.monospacedDigit()).padding(.horizontal, 12)
            HStack(spacing: 0) {
                control(model.playing ? "pause.fill" : "play.fill", model.playing ? "Пауза" : "Воспроизвести видео") {
                    model.toggle(audio)
                }
                control("gobackward.10", "Назад на 10 секунд") { model.seek(model.elapsed - 10) }
                control("goforward.10", "Вперёд на 10 секунд") { model.seek(model.elapsed + 10) }
                control(model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        model.muted ? "Включить звук" : "Выключить звук") { model.toggleSound() }
                VideoRoutePicker().frame(maxWidth: .infinity).frame(height: 44).accessibilityLabel("AirPlay")
                control(model.inPip ? "pip.exit" : "pip.enter", "Картинка в картинке") { model.togglePip() }
                    .opacity(model.possible || model.inPip ? 1 : 0.55)
                control(expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        expanded ? "Выйти из полного экрана" : "На весь экран") { fullscreen = !expanded }
            }.padding(.horizontal, 3).padding(.bottom, 4)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(.blue)
        .alert("Видео", isPresented: Binding(get: { model.issue != nil && expanded == fullscreen },
                                             set: { if !$0 { model.issue = nil } })) {
            Button("OK") { model.issue = nil }
        } message: { Text(model.issue ?? "") }
    }

    private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func time(_ value: Double) -> String {
        let seconds = Int(value)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Photos

/// Раздел фотографий OpenVK 2.0.
///
/// В OpenVK/VK-подобном API фотографии хранятся в альбомах. Поэтому экран сначала
/// показывает список альбомов, включая системный альбом «Фотографии со страницы»,
/// а после выбора альбома — фотографии внутри него и действия загрузки/создания.
struct PhotoLibraryView: View {
    @EnvironmentObject private var session: SessionStore
    @AppStorage("ovk.showErrors") private var showErrors = true

    @State private var albums: [OVKPhotoAlbum] = []
    @State private var selectedAlbum: OVKPhotoAlbum?
    @State private var photos: [OVKPhoto] = []
    @State private var photoSelection: PhotoSelection?
    @State private var showingPhotoPicker = false
    @State private var isLoadingAlbums = false
    @State private var isLoadingPhotos = false
    @State private var isUploadingPhotos = false
    @State private var errorText: String?
    @State private var isCreateAlbumPresented = false
    @State private var newAlbumTitle = ""

    var body: some View {
        List {
            if showErrors, let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Button { isCreateAlbumPresented = true } label: {
                    Label("Создать альбом", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    showingPhotoPicker = true
                } label: {
                    Label("Добавить фото", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedAlbum == nil || isUploadingPhotos)

                Text("Для выбора фото iOS покажет системный запрос доступа к галерее. Можно выбрать несколько изображений сразу.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Альбомы") {
                if isLoadingAlbums && albums.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    ForEach(albums) { album in
                        Button { selectAlbum(album) } label: {
                            PhotoAlbumRow(album: album, isSelected: selectedAlbum?.id == album.id && selectedAlbum?.systemKind == album.systemKind)
                        }
                    }
                }
            }

            Section(selectedAlbum?.title ?? "Фотографии") {
                if isLoadingPhotos && photos.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if photos.isEmpty {
                    MediaUnavailableView(
                        title: "Фотографий нет",
                        systemImage: "photo",
                        message: selectedAlbum == nil ? "Выберите альбом, чтобы посмотреть фотографии." : "В этом альбоме пока нет доступных фотографий."
                    )
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(photos.indices, id: \.self) { position in
                            Button { photoSelection = PhotoSelection(index: position) } label: {
                                GeometryReader { frame in
                                    WallRemoteImage(url: photos[position].bestURL, maxPixel: 390) { image in
                                        image.resizable().scaledToFill()
                                    }
                                    .frame(width: frame.size.width, height: 104)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .frame(height: 104)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Открыть фотографию \(position + 1)")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Фотографии")
        .photoGallery(photos, selection: $photoSelection)
        .onReceive(session.wallEvents) { event in event.apply(to: &photos) }
        .overlay(alignment: .bottom) {
            if isUploadingPhotos {
                ProgressView("Загрузка фото…")
                    .padding(10)
                    .background(.bar, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
        .refreshable {
            await loadAlbums()
            if let selectedAlbum { await loadPhotos(album: selectedAlbum) }
        }
        .task {
            if albums.isEmpty { await loadAlbums() }
        }
        .importPhotos(isPresented: $showingPhotoPicker, limit: 20) { urls in
            Task { await uploadSelectedPhotoFiles(urls) }
        }
        .alert("Новый альбом", isPresented: $isCreateAlbumPresented) {
            TextField("Название", text: $newAlbumTitle)
            Button("Отмена", role: .cancel) { newAlbumTitle = "" }
            Button("Создать") { Task { await createAlbum() } }
        } message: {
            Text("Альбом будет создан в вашей медиатеке OpenVK.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .openVKClearImagesCache)) { _ in
            albums.removeAll()
            photos.removeAll()
            selectedAlbum = nil
        }
    }

    private func selectAlbum(_ album: OVKPhotoAlbum) {
        selectedAlbum = album
        Task { await loadPhotos(album: album) }
    }

    /// Загружает альбомы пользователя. Системный альбом «Фотографии со страницы»
    /// показывается всегда, даже если API не вернул его в списке.
    private func loadAlbums() async {
        isLoadingAlbums = true
        defer { isLoadingAlbums = false }
        do {
            errorText = nil
            let response: OpenVKResponse<OVKList<OVKPhotoAlbum>> = try await session.client.method("Photos.getAlbums", query: ["need_covers": "1", "photo_sizes": "1", "count": "100"])
            let apiAlbums = response.response?.items ?? []
            let profileAlbum = OVKPhotoAlbum.profilePhotos
            albums = [profileAlbum] + apiAlbums.filter { !$0.isProfilePhotosAlbum }
            if selectedAlbum == nil, let first = albums.first {
                selectedAlbum = first
                await loadPhotos(album: first)
            }
        } catch {
            // Даже при ошибке API оставляем системный альбом, потому что он должен быть
            // доступен у любого профиля, а его загрузка может использовать другой метод.
            errorText = OpenVKError.describe(error)
            albums = [OVKPhotoAlbum.profilePhotos]
            if selectedAlbum == nil { selectedAlbum = albums.first }
        }
    }

    /// Загружает фотографии выбранного альбома. Для «Фотографии со страницы» пробуем
    /// специальные значения album_id, которые обычно используются VK/OpenVK API.
    private func loadPhotos(album: OVKPhotoAlbum) async {
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        do {
            errorText = nil
            let response = try await fetchPhotos(album: album)
            photos = response.items ?? []
        } catch {
            errorText = OpenVKError.describe(error)
            photos = []
        }
    }

    private func fetchPhotos(album: OVKPhotoAlbum) async throws -> OVKList<OVKPhoto> {
        var lastError: Error?
        let albumValues = album.photoQueryValues
        for albumValue in albumValues {
            do {
                var query = ["count": "100", "photo_sizes": "1"]
                if let albumValue { query["album_id"] = albumValue }
                let response: OpenVKResponse<OVKList<OVKPhoto>> = try await session.client.method("Photos.get", query: query)
                return response.response ?? OVKList(count: 0, items: [], nextFrom: nil)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? OpenVKError.invalidResponse
    }

    private func createAlbum() async {
        let title = newAlbumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        newAlbumTitle = ""
        do {
            errorText = nil
            let _: OpenVKResponse<OVKFlexibleResult> = try await session.client.method("Photos.createAlbum", query: ["title": title])
            await loadAlbums()
        } catch {
            errorText = "Не удалось создать альбом: \(OpenVKError.describe(error))"
        }
    }

    /// Загружает фотографии, выбранные через `MediaPicker` на iOS 15.5.
    /// В отличие от `PhotosPickerItem`, здесь уже приходят локальные URL временных файлов.
    private func uploadSelectedPhotoFiles(_ urls: [URL]) async {
        guard let album = selectedAlbum else { return }
        isUploadingPhotos = true
        defer { isUploadingPhotos = false }

        for url in urls {
            do {
                try await uploadPhotoFile(url, to: album)
            } catch {
                errorText = "Не удалось загрузить фото: \(OpenVKError.describe(error))"
            }
        }
        await loadPhotos(album: album)
    }

    /// Загрузка фото отличается для обычных альбомов и системного альбома страницы:
    /// обычные альбомы используют Photos.getUploadServer/Photos.save, а системный
    /// профильный альбом — Photos.getWallUploadServer/Photos.saveWallPhoto.
    private func uploadPhotoFile(_ file: URL, to album: OVKPhotoAlbum) async throws {
        let uploadTarget: OpenVKResponse<OVKPhotoUploadTarget>
        if album.isProfilePhotosAlbum {
            uploadTarget = try await session.client.method("Photos.getWallUploadServer")
        } else if let id = album.id {
            uploadTarget = try await session.client.method("Photos.getUploadServer", query: ["album_id": String(id)])
        } else {
            throw OpenVKError.invalidResponse
        }

        guard let uploadURL = uploadTarget.response?.uploadURL else { throw OpenVKError.invalidResponse }
        let uploader = MediaUpload(client: session.client, userID: session.currentUser?.id)
        let uploaded = try await uploader.uploadImage(file, to: uploadURL)

        if album.isProfilePhotosAlbum {
            let _: OpenVKResponse<OVKFlexibleResult> = try await session.client.method("Photos.saveWallPhoto", query: uploaded.wallSaveQuery)
        } else if let id = album.id {
            var query = uploaded.albumSaveQuery
            query["album_id"] = String(id)
            let _: OpenVKResponse<OVKFlexibleResult> = try await session.client.method("Photos.save", query: query)
        }
    }

}

struct PhotoAlbumRow: View {
    let album: OVKPhotoAlbum
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let url = album.thumbURL {
                    AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.15) }
                } else {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "photo.on.rectangle")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).font(.headline)
                if let size = album.size { Text("\(size) фото").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if isSelected { Image(systemName: "checkmark").foregroundStyle(Color.legacyBlue) }
        }
    }
}

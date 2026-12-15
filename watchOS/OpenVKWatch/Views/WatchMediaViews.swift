// OpenVK for Apple Watch
// Файл: WatchMediaViews.swift
// Назначение: аудио, фото и видео в компактном watchOS-представлении.

import SwiftUI

struct WatchAudioLibraryView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    @EnvironmentObject private var audioCache: WatchAudioCacheManager
    @State private var audios: [OVKAudio] = []
    @State private var searchResults: [OVKAudio] = []
    @State private var query = ""
    @State private var isLoading = false
    @State private var isPreparingAll = false

    private var localQueue: [OVKAudio] {
        audioCache.cachedTracks.compactMap { audioCache.localURL(for: $0) != nil ? $0.audio : nil }
    }

    private var visibleAudios: [OVKAudio] {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? audios
            : searchResults
    }

    var body: some View {
        List {
            Section("Офлайн") {
                if audioPlayer.currentAudio != nil {
                    NavigationLink {
                        WatchNowPlayingView()
                    } label: {
                        Label("Сейчас играет", systemImage: "waveform")
                    }
                }
                NavigationLink {
                    WatchOfflineAudioView()
                } label: {
                    Label(
                        "Загружено: \(audioCache.cachedTracks.count)",
                        systemImage: "arrow.down.circle.fill"
                    )
                }

                Button {
                    Task { await downloadAll() }
                } label: {
                    if isPreparingAll {
                        ProgressView()
                    } else {
                        Label("Загрузить все", systemImage: "square.and.arrow.down")
                    }
                }
                .disabled(isPreparingAll || audioCache.isCachingAll)

                if audioCache.isCachingAll {
                    ProgressView(
                        value: Double(audioCache.bulkCompleted),
                        total: Double(max(audioCache.bulkTotal, 1))
                    )
                    Text("Подготовлено \(audioCache.bulkCompleted) из \(audioCache.bulkTotal)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("Остановить", role: .cancel) {
                        audioCache.cancelCachingAll()
                    }
                }
            }

            Section("Медиатека") {
                TextField("Поиск аудио", text: $query)
                Button("Найти") {
                    Task { await search() }
                }
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if visibleAudios.isEmpty && isLoading {
                ProgressView().progressViewStyle(.circular).frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if visibleAudios.isEmpty {
                Text("Аудиозаписи не найдены")
                    .foregroundStyle(.secondary)
            }

            let playable = session.showingSavedData ? localQueue : visibleAudios
            ForEach(visibleAudios, id: \.offlineCacheKey) { audio in
                WatchAudioRow(audio: audio, queue: session.showingSavedData && audioCache.isCached(audio) ? playable : visibleAudios)
            }
        }
        .navigationTitle("Аудио")
        .refreshable { await load() }
        .task {
            if audios.isEmpty { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKAudio>> =
                try await session.client.method(
                    "Audio.get",
                    query: ["count": "100"]
                )
            audios = result.response?.items ?? []
        } catch {
            audios = localQueue
            if audios.isEmpty {
                session.errorText = OpenVKWatchError.describe(error)
            }
        }
    }

    /// Для команды «Загрузить все» читаем медиатеку страницами. Защита от
    /// серверов, игнорирующих offset, не даёт зациклить запросы.
    private func downloadAll() async {
        isPreparingAll = true
        defer { isPreparingAll = false }
        do {
            let all = try await fetchAllAudios()
            audios = all
            await audioCache.cacheAll(all)
        } catch {
            session.errorText = "Не удалось получить все аудиозаписи: \(OpenVKWatchError.describe(error))"
        }
    }

    private func fetchAllAudios() async throws -> [OVKAudio] {
        let batchSize = 100
        var offset = 0
        var expectedCount: Int?
        var result: [OVKAudio] = []
        var keys = Set<String>()

        while offset < 10_000 {
            let response: OpenVKResponse<OVKList<OVKAudio>> = try await session.client.method(
                "Audio.get",
                query: ["count": String(batchSize), "offset": String(offset)]
            )
            let page = response.response?.items ?? []
            expectedCount = response.response?.count ?? expectedCount
            var inserted = 0
            for audio in page where keys.insert(audio.offlineCacheKey).inserted {
                result.append(audio)
                inserted += 1
            }
            if page.isEmpty
                || page.count < batchSize
                || inserted == 0
                || (expectedCount.map { $0 > page.count && result.count >= $0 } ?? false) {
                break
            }
            offset += page.count
        }
        return result
    }

    private func search() async {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            searchResults = []
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKAudio>> =
                try await session.client.method(
                    "Audio.search",
                    query: ["q": value, "count": "40"]
                )
            searchResults = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

private struct WatchAudioRow: View {
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    @EnvironmentObject private var audioCache: WatchAudioCacheManager
    let audio: OVKAudio
    let queue: [OVKAudio]

    var body: some View {
        HStack(spacing: 5) {
            Button {
                audioPlayer.toggle(
                    audio,
                    queue: queue.map {
                        WatchPlaybackItem(
                            audio: $0,
                            preferredURL: audioCache.cachedURL(for: $0)
                        )
                    }
                )
            } label: {
                HStack(spacing: 7) {
                    Image(
                        systemName: audioPlayer.isCurrent(audio) && audioPlayer.isPlaying
                            ? "pause.circle.fill"
                            : "play.circle.fill"
                    )
                    .font(.title3)
                    .foregroundStyle(Color.openVKBlue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(audio.displayTitle)
                            .font(.caption)
                            .lineLimit(2)
                        if let duration = audio.duration, duration > 0 {
                            Text(String(format: "%d:%02d", duration / 60, duration % 60))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(audio.playbackURL == nil && !audioCache.isCached(audio))

            Spacer(minLength: 2)
            if audioCache.isCached(audio) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Доступно офлайн")
            } else if let progress = audioCache.progressById[audio.offlineCacheKey] {
                ProgressView(value: progress)
                    .frame(width: 20)
                    .accessibilityLabel("Загрузка")
            } else {
                Button {
                    Task { await audioCache.cache(audio) }
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .buttonStyle(.plain)
                .disabled(audio.playbackURL == nil)
                .accessibilityLabel("Загрузить \(audio.displayTitle)")
            }
        }
    }
}

struct WatchOfflineAudioView: View {
    @EnvironmentObject private var audioPlayer: WatchAudioPlayer
    @EnvironmentObject private var audioCache: WatchAudioCacheManager

    var body: some View {
        List {
            if audioPlayer.currentAudio != nil {
                NavigationLink {
                    WatchNowPlayingView()
                } label: {
                    Label("Сейчас играет", systemImage: "waveform")
                }
            }
            if audioCache.cachedTracks.isEmpty {
                Text("Загруженных записей пока нет")
                    .foregroundStyle(.secondary)
            }
            ForEach(audioCache.cachedTracks) { item in
                HStack(spacing: 5) {
                    Button {
                        guard let url = audioCache.localURL(for: item) else { return }
                        let queue = audioCache.cachedTracks.compactMap { cached -> WatchPlaybackItem? in
                            guard let source = audioCache.localURL(for: cached) else { return nil }
                            return WatchPlaybackItem(audio: cached.audio, preferredURL: source)
                        }
                        audioPlayer.toggle(item.audio, preferredURL: url, queue: queue)
                    } label: {
                        Label(
                            item.displayTitle,
                            systemImage: audioPlayer.isCurrent(item.audio) && audioPlayer.isPlaying
                                ? "pause.circle.fill"
                                : "play.circle.fill"
                        )
                        .font(.caption)
                        .lineLimit(2)
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 2)
                    Button(role: .destructive) {
                        if audioPlayer.isCurrent(item.audio) { audioPlayer.stop() }
                        audioCache.remove(item)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Удалить \(item.displayTitle)")
                }
            }
        }
        .navigationTitle("Офлайн")
    }
}

struct WatchPhotosView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @State private var photos: [OVKPhoto] = []
    @State private var photoSelection: PhotoSelection?
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if photos.isEmpty && !isLoading {
                    Text("Фотографии не найдены")
                        .foregroundStyle(.secondary)
                }
                ForEach(photos.indices, id: \.self) { position in
                    let photo = photos[position]
                    if let url = photo.bestURL {
                        Button { photoSelection = PhotoSelection(index: position) } label: {
                            WatchCachedImage(url: url) { image in
                                image.resizable().scaledToFit()
                            } placeholder: { ProgressView().frame(height: 90) }
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Открыть фотографию")
                        if let text = photo.text, !text.isEmpty {
                            Text(text)
                                .font(.caption2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .navigationTitle("Фотографии")
        .photoGallery(photos, selection: $photoSelection)
        .onReceive(session.wallEvents) { event in event.apply(to: &photos) }
        .watchLoading(isLoading && photos.isEmpty)
        .task {
            if photos.isEmpty { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let result: OpenVKResponse<OVKList<OVKPhoto>> =
                try await session.client.method(
                    "Photos.get",
                    query: ["count": "40", "rev": "1"]
                )
            photos = result.response?.items ?? []
        } catch {
            session.errorText = OpenVKWatchError.describe(error)
        }
    }
}

struct WatchVideosView: View {
    @EnvironmentObject private var session: WatchSessionStore
    @State private var videos: [OVKVideo] = []
    @State private var isLoading = false

    var body: some View {
        List {
            if videos.isEmpty && !isLoading {
                Text("Видео не найдены")
                    .foregroundStyle(.secondary)
            }
            ForEach(videos) { video in
                VStack(alignment: .leading, spacing: 5) {
                    if let previewURL = video.previewURL {
                        WatchCachedImage(url: previewURL) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            ProgressView()
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    if let url = video.externalPlaybackURL {
                        Link(destination: url) {
                            Label(
                                video.title ?? "Открыть видео",
                                systemImage: "play.rectangle.fill"
                            )
                            .font(.caption)
                        }
                    } else {
                        Label(video.title ?? "Видео", systemImage: "play.rectangle")
                            .font(.caption)
                    }
                }
            }
        }
        .navigationTitle("Видео")
        .refreshable { await load() }
        .watchLoading(isLoading && videos.isEmpty)
        .task {
            if videos.isEmpty { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        var lastError: Error?

        for method in ["Video.get", "Videos.get"] {
            do {
                let result: OpenVKResponse<OVKList<OVKVideo>> =
                    try await session.client.method(
                        method,
                        query: ["count": "40"]
                    )
                videos = result.response?.items ?? []
                return
            } catch {
                lastError = error
            }
        }

        if let lastError {
            session.errorText = OpenVKWatchError.describe(lastError)
        }
    }
}

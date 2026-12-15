#if !os(watchOS)
import SwiftUI
import UniformTypeIdentifiers

struct AvatarButton: View {
    @Binding var profileReset: UUID
    @State private var visible = false
    var body: some View {
        Button { visible = true } label: {
            Image(systemName: "camera.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                #if os(iOS)
                .foregroundStyle(.white.opacity(0.85))
                #else
                .foregroundStyle(.secondary)
                #endif
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Сменить фотографию профиля")
        .sheet(isPresented: $visible) {
            AvatarEditor { profileReset = UUID() }
        }
    }
}

private struct AvatarEditor: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    let changed: () -> Void
    @State private var picker = false
    #if os(iOS)
    @State private var showFiles = false
    @State private var imported: PhotoBatch?
    @State private var copying = false
    #endif
    @State private var file: URL?
    @State private var preview: CGImage?
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        SocialSheet {
            ScrollView {
                VStack(spacing: 20) {
                    avatar
                    VStack(spacing: 6) {
                        Text(preview == nil ? "Выберите фотографию" : "Новое фото профиля")
                            .font(.headline)
                        Text(preview == nil
                             ? "Перед сохранением можно применить фильтр и проверить результат."
                             : "Фото профиля изменится после сохранения.")
                            .foregroundStyle(Color.secondary).font(.subheadline)
                            .multilineTextAlignment(.center)
                    }
                    VStack(spacing: 10) {
                        #if os(iOS)
                        sourceButton("Из медиатеки", icon: "photo.on.rectangle") { picker = true }
                        sourceButton("Из приложения «Файлы»", icon: "folder") { showFiles = true }
                        if copying { ProgressView("Подготовка фотографии…") }
                        #else
                        sourceButton("Выбрать файл на Mac", icon: "folder") { picker = true }
                        #endif
                    }
                    if let error {
                        Text(showErrors ? error : "Не удалось сменить фото")
                            .font(.callout).foregroundStyle(Color.red)
                    }
                    if sending {
                        ProgressView("Сохранение…")
                    } else if file != nil, preview != nil {
                        Button { Task { await save() } } label: {
                            Text("Установить как фото профиля")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: 380)
                .padding(22)
                .frame(maxWidth: .infinity)
                .disabled(busy)
            }
            .navigationTitle("Фото профиля")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image]) { result in
                Task { await importFile(result) }
            }
            .sheet(item: $imported) { batch in
                PhotoFilterEditor(batch: batch, onDone: selected)
            }
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(busy) } }
            .importPhotos(isPresented: $picker, limit: 1, onDone: selected)
            .task(id: file) {
                guard let file else { return }
                do {
                    let image = try await PhotoRenderer.shared.preview(PhotoEdit(source: file), maxPixel: 640)
                    if !Task.isCancelled { preview = image }
                } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private var busy: Bool {
        #if os(iOS)
        sending || copying
        #else
        sending
        #endif
    }

    private var avatar: some View {
        Group {
            if let preview {
                Image(decorative: preview, scale: 1).resizable().scaledToFill()
            } else if file != nil && error == nil {
                ProgressView()
            } else {
                AsyncImage(url: session.currentUser?.avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.secondary)
                }
            }
        }
        .frame(width: 164, height: 164)
        .clipShape(Circle())
        .accessibilityLabel(preview == nil ? "Текущая фотография" : "Предпросмотр фотографии")
    }

    private func sourceButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 24)
                Text(title).foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(minHeight: 50)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func selected(_ urls: [URL]) {
        guard let url = urls.first else { return }
        preview = nil
        error = nil
        file = url
    }

    #if os(iOS)
    // URL от «Файлов» доступен временно. Редактор и загрузчик используют собственную копию.
    private func importFile(_ result: Result<URL, Error>) async {
        guard !busy else { return }
        copying = true
        defer { copying = false }
        do {
            let url = try result.get()
            let folder = OpenVKCacheMaintenance.mediaPickerTemporaryDirectory
            let local = try await Task.detached(priority: .userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw PhotoRenderError.unreadable
                }
                let destination = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                try FileManager.default.copyItem(at: url, to: destination)
                return destination
            }.value
            imported = PhotoBatch(urls: [local])
        } catch where (error as NSError).code == NSUserCancelledError {
        } catch { self.error = error.localizedDescription }
    }
    #endif

    private func save() async {
        guard !sending, let file, let owner = session.currentUser?.id, owner > 0 else { return }
        let client = session.client
        let host = session.server
        sending = true
        error = nil
        defer { sending = false }
        do {
            let uploader = MediaUpload(client: client, userID: owner)
            try await uploader.setAvatar(file) {
                session.currentUser?.id == owner && session.server == host
            }
            guard session.currentUser?.id == owner, session.server == host else { return }
            await session.loadCurrentUser()
            changed()
            dismiss()
        } catch { self.error = OpenVKError.describe(error) }
    }
}

struct SearchButton: View {
    @State private var visible = false
    var body: some View {
        Button { visible = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                Text("Поиск")
                Spacer()
            }.padding(.horizontal, 12).frame(height: 38)
                #if os(iOS)
                .foregroundStyle(.white.opacity(0.9))
                .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
                #else
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $visible) { ExploreView() }
    }
}

private enum SearchScope: String, CaseIterable {
    case people = "Люди", communities = "Сообщества", news = "Новости", music = "Музыка", video = "Видео"
}

private struct SearchRequest: Hashable {
    let scope: SearchScope
    let text: String
}

private struct ExploreView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ovk.showErrors") private var showErrors = true
    @State private var text = ""
    @State private var scope = SearchScope.people
    @State private var posts: [OVKWallPost] = []
    @State private var authors = WallAuthors()
    @State private var rows: [DirectoryItem] = []
    @State private var cursor: String?
    @State private var offset = 0
    @State private var more = false
    @State private var loading = false
    @State private var error: String?
    @FocusState private var focused: Bool
    private var request: SearchRequest {
        SearchRequest(scope: scope, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        SocialSheet {
            VStack(spacing: 6) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Поиск в OpenVK", text: $text)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit { focused = false }
                    if !text.isEmpty {
                        Button { text = ""; focused = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityLabel("Очистить запрос")
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(SearchScope.allCases, id: \.self) { item in
                            Button { scope = item } label: {
                                Text(item.rawValue).font(.subheadline.weight(.medium))
                                    .foregroundStyle(item == scope ? Color.white : Color.primary)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(item == scope ? Color.accentColor : Color.secondary.opacity(0.1), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal)
                }
                List {
                    ForEach(rows, id: \.self) { DirectoryRow(item: $0) }
                    ForEach(posts, id: \.timelineID) { post in
                        WallPostCard(post: post, author: authors.author(post))
                    }
                    if loading { ProgressView() }
                    else if let error {
                        if showErrors { Text(error).font(.caption) }
                        Button("Повторить поиск") { Task { await fetch(request) } }
                    } else if request.text.isEmpty {
                        Text("Введите имя, название или слова из записи").foregroundStyle(.secondary)
                    } else if rows.isEmpty && posts.isEmpty {
                        Text("Ничего не найдено").foregroundStyle(.secondary)
                    } else if more {
                        Button("Показать ещё") { Task { await fetch(request) } }
                    }
                }
                .listStyle(.plain)
                .wallNavigation(posts: $posts)
            }
            .navigationTitle("Поиск")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
            .onAppear { focused = true }
            .task(id: request) {
                let key = request
                posts = []
                rows = []
                cursor = nil
                offset = 0
                more = false
                authors = WallAuthors()
                error = nil
                loading = !key.text.isEmpty
                guard !key.text.isEmpty else { return }
                do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
                await fetch(key)
            }
        }
    }

    // Не показываем поздний ответ по старой фразе или вкладке.
    private func fetch(_ key: SearchRequest) async {
        guard key == request, !key.text.isEmpty else { return }
        loading = true
        error = nil
        defer { if !Task.isCancelled && key == request { loading = false } }
        let limit = 30
        var query = ["q": key.text, "count": String(limit), "fields": "photo_100,screen_name,status"]
        func list<T: Decodable>(_ method: String, _ map: (T) -> DirectoryItem) async throws {
            query["offset"] = String(offset)
            let result: OpenVKResponse<OVKList<T>> = try await session.client.method(method, query: query)
            guard key == request, !Task.isCancelled else { return }
            guard let page = result.response, let batch = page.items else { throw OpenVKError.invalidResponse }
            var known = Set(rows)
            let fresh = batch.map(map).filter { known.insert($0).inserted }
            rows += fresh
            offset += batch.count
            more = !fresh.isEmpty && (batch.count == limit || offset < (page.count ?? 0))
        }
        do {
            switch key.scope {
            case .people: try await list("Users.search", DirectoryItem.person)
            case .communities: try await list("Groups.search", DirectoryItem.group)
            case .music: try await list("Audio.search", DirectoryItem.audio)
            case .video: try await list("Video.search", DirectoryItem.video)
            case .news:
                query["extended"] = "1"
                query["start_from"] = cursor
                let result: OpenVKResponse<OVKExtendedList<OVKWallPost>> =
                    try await session.client.method("Newsfeed.search", query: query)
                guard key == request, !Task.isCancelled else { return }
                guard let page = result.response, let batch = page.items else { throw OpenVKError.invalidResponse }
                authors.add(page)
                var known = Set(posts.map(\.timelineID))
                let fresh = batch.filter { known.insert($0.timelineID).inserted }
                posts += fresh
                more = !fresh.isEmpty && page.nextFrom?.isEmpty == false && cursor != page.nextFrom
                cursor = page.nextFrom
            }
        } catch {
            if key == request && !Task.isCancelled { self.error = OpenVKError.describe(error) }
        }
    }
}
#endif

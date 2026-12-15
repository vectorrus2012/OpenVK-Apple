// OpenVK iOS 2.0
// Файл: ProfileView.swift
// Назначение: профиль пользователя/группы, стена и переходы в медиа.

import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var session: SessionStore

    var body: some View {
        if let currentUser = session.currentUser {
            UserProfileView(user: currentUser, isCurrentUser: true)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button { Task { await session.loadCurrentUser() } } label: { Image(systemName: "arrow.clockwise") }
                    }
                }
        } else {
            VStack(spacing: 16) {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(Color.ovkBlue)
                    .frame(width: 120, height: 120)
                Text("OpenVK")
                    .font(.title2).bold()
                Button("Обновить профиль") { Task { await session.loadCurrentUser() } }
                Spacer()
            }
            .padding()
        }
    }
}

// Расширенные поля нужны только на странице пользователя. Отсутствие одного
// из них не должно мешать открыть стену старого или закрытого профиля.
private struct ProfileDetails: Decodable {
    let user: OVKUser
    let counters: [String: Int]
    let online: Int?
    let lastSeen: Date?
    let city: String?
    let birthday: String?
    let friendship: Int?

    private enum Keys: String, CodingKey {
        case counters, online, city, bdate
        case lastSeen = "last_seen"
        case friendship = "friend_status"
        case friend = "is_friend"
    }

    init(from decoder: Decoder) throws {
        user = try OVKUser(from: decoder)
        let fields = try decoder.container(keyedBy: Keys.self)
        func number(_ key: Keys) -> Int? {
            if let value = try? fields.decode(Int.self, forKey: key) { return value }
            if let value = try? fields.decode(Bool.self, forKey: key) { return value ? 1 : 0 }
            return (try? fields.decode(String.self, forKey: key)).flatMap(Int.init)
        }
        online = number(.online)
        friendship = number(.friend) == 1 ? 3 : number(.friendship)
        struct Seen: Decodable { let time: Double }
        struct City: Decodable { let title: String }
        lastSeen = (try? fields.decode(Seen.self, forKey: .lastSeen)).flatMap {
            $0.time > 0 ? Date(timeIntervalSince1970: $0.time) : nil
        }
        city = (try? fields.decode(City.self, forKey: .city).title)
            ?? (try? fields.decode(String.self, forKey: .city))
        birthday = try? fields.decode(String.self, forKey: .bdate)
        struct Counter: Decodable {
            let value: Int?
            init(from decoder: Decoder) throws {
                let item = try decoder.singleValueContainer()
                value = (try? item.decode(Int.self)) ?? (try? item.decode(String.self)).flatMap(Int.init)
            }
        }
        counters = (try? fields.decode([String: Counter].self, forKey: .counters))?.compactMapValues(\.value) ?? [:]
    }

    var summary: String {
        var parts: [String] = []
        if let birthday, birthday != "01.01.1970" {
            let pieces = birthday.split(separator: ".").compactMap { Int($0) }
            let calendar = Calendar(identifier: .gregorian)
            if pieces.count == 3,
               let date = calendar.date(from: DateComponents(year: pieces[2], month: pieces[1], day: pieces[0])),
               let age = calendar.dateComponents([.year], from: date, to: Date()).year,
               (1...120).contains(age) {
                parts.append("\(age) " + profilePlural(age, "год", "года", "лет"))
            }
        }
        if let city, !city.isEmpty { parts.append(city) }
        return parts.joined(separator: ", ")
    }

    var presence: String? {
        if online == 1 { return "онлайн" }
        if let lastSeen {
            let relative = RelativeDateTimeFormatter()
            relative.locale = Locale(identifier: "ru_RU")
            return "В сети " + relative.localizedString(for: lastSeen, relativeTo: Date())
        }
        return online == 0 ? "не в сети" : nil
    }
}

private func profilePlural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
    if (11...14).contains(count % 100) { return many }
    switch count % 10 {
    case 1: return one
    case 2...4: return few
    default: return many
    }
}

private enum ProfileSheet: String, Identifiable {
    case info, share, message, post, photo, place, gallery, avatar
    var id: String { rawValue }
}

struct UserProfileView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    let user: OVKUser
    // Корневой профиль уже находится под LegacyTopBar. Вложенный свой профиль
    // сохраняет кнопку возврата, даже если его открыли из собственной записи.
    var isCurrentUser = false

    @State private var details: ProfileDetails?
    @State private var authors = WallAuthors()
    @State private var posts: [OVKWallPost] = []
    @State private var isLoading = false
    @State private var ownerOnly = false
    @State private var wallRequest = UUID()
    @State private var photos: [URL] = []
    @State private var photoCount: Int?
    @State private var photoIndex = 0
    @State private var sheet: ProfileSheet?
    @State private var friendStatus: Int?
    @State private var addingFriend = false
    @State private var hasLoaded = false

    private var person: OVKUser { details?.user ?? user }
    private var own: Bool { isCurrentUser || user.id == session.currentUser?.id }
    private var counts: [String: Int] { details?.counters ?? [:] }
    private var profileURL: URL? {
        let domain = session.server.hasPrefix("api.") ? String(session.server.dropFirst(4)) : session.server
        return URL(string: "\(session.useHTTPS ? "https" : "http")://\(domain)/id\(user.id)")
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isCurrentUser { topBar }
            GeometryReader { proxy in
                let wide = proxy.size.width >= 700
                ScrollView {
                    HStack(alignment: .top, spacing: wide ? 14 : 0) {
                        if wide {
                            VStack(spacing: 12) {
                                avatar(side: 200, round: false)
                                counters(vertical: true)
                            }
                            .frame(width: 200)
                        }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            header(wide: wide)
                                .background(Color(.systemBackground))
                                .cornerRadius(wide ? 7 : 0)
                            if !photos.isEmpty {
                                photoStrip(wide: wide)
                                    .background(Color(.systemBackground))
                                    .cornerRadius(wide ? 7 : 0)
                                    .padding(.top, wide ? 14 : 0)
                            }
                            if own { actions.padding(.top, wide ? 14 : 0) }
                            wallFilters.padding(.top, 10)
                            if isLoading && posts.isEmpty {
                                ProgressView().frame(maxWidth: .infinity).padding()
                            } else if posts.isEmpty {
                                Text("Нет доступных записей").foregroundStyle(.secondary).padding()
                            }
                            ForEach(posts, id: \.timelineID) { post in
                                PostCardView(post: post, author: authors.author(post, owner: .user(person)),
                                             wallOwner: user.id, likeAction: { await toggleLike(post) })
                                    .padding(.horizontal, wide ? 14 : 9)
                                    .background(Color(.systemBackground))
                                    .cornerRadius(wide ? 7 : 0)
                                    .padding(.top, wide ? 10 : 1)
                            }
                        }
                    }
                    .padding(wide ? 14 : 0)
                }
                .refreshable { await reload() }
            }
        }
        .background(Color.legacyBackground)
        .navigationBarHidden(true)
        .wallNavigation()
        .sheet(item: $sheet) { content in sheetContent(content) }
        .task { if !hasLoaded { await reload() } }
    }

    private var topBar: some View {
        ZStack {
            Text(person.firstName ?? person.displayName)
                .font(.headline).lineLimit(1).padding(.horizontal, 55)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.title3.bold()).frame(width: 44, height: 44)
                }.accessibilityLabel("Назад")
                Spacer()
                Button { sheet = .share } label: {
                    Image(systemName: "square.and.arrow.up").font(.title3).frame(width: 44, height: 44)
                }.accessibilityLabel("Поделиться профилем")
            }
        }
        .foregroundStyle(.white)
        .frame(height: 48)
        .background(Color.legacyBlue.ignoresSafeArea(edges: .top))
    }

    private func avatar(side: CGFloat, round: Bool) -> some View {
        Button { sheet = .avatar } label: {
            AsyncImage(url: person.avatarURL ?? user.avatarURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.legacyBlue)
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: round ? side / 2 : 5))
        }
        .disabled(person.avatarURL == nil && user.avatarURL == nil)
        .accessibilityLabel("Фотография профиля")
    }

    private func header(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if !wide { avatar(side: 84, round: true) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(person.displayName).font(wide ? .title2.bold() : .headline)
                    if let presence = details?.presence {
                        Text(presence).font(.caption).foregroundStyle(.secondary)
                    }
                    if let summary = details?.summary, !summary.isEmpty {
                        Text(summary).font(.subheadline).foregroundStyle(.secondary).padding(.top, 4)
                    }
                    if let status = person.status, !status.isEmpty {
                        Text(status).font(.subheadline).lineLimit(2)
                    }
                    if wide, let birthday = details?.birthday, birthday != "01.01.1970" {
                        Text("День рождения  \(birthday)").foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Button { sheet = .info } label: {
                    Image(systemName: "info.circle").font(.title2).frame(width: 34, height: 44)
                }.accessibilityLabel("Показать информацию")
            }
            if !own {
                HStack(spacing: 8) {
                    Button("Личное сообщение") { sheet = .message }
                    Button(friendshipTitle) { Task { await addFriend() } }
                        .disabled(addingFriend || friendStatus == 1 || friendStatus == 3)
                }
                .buttonStyle(ProfileActionStyle())
            }
            if !wide { counters(vertical: false) }
        }
        .padding(10)
    }

    private var friendshipTitle: String {
        if addingFriend { return "Отправка…" }
        switch friendStatus {
        case 1: return "Заявка отправлена"
        case 2: return "Принять заявку"
        case 3: return "У вас в друзьях"
        default: return "Добавить в друзья"
        }
    }

    private func counters(vertical: Bool) -> some View {
        Group {
            if vertical {
                VStack(spacing: 0) { counterLinks(vertical: true) }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { counterLinks(vertical: false) }
                }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func counterLinks(vertical: Bool) -> some View {
        if let n = counts["friends"] {
            NavigationLink {
                PeopleView(mode: .friends, ownerId: user.id).navigationTitle("Друзья").navigationBarHidden(false)
            } label: { counter(n, profilePlural(n, "друг", "друга", "друзей"), vertical) }
        }
        if let n = counts["followers"] {
            NavigationLink {
                PeopleView(mode: .friends, ownerId: user.id, followers: true)
                    .navigationTitle("Подписчики").navigationBarHidden(false)
            } label: { counter(n, profilePlural(n, "подписчик", "подписчика", "подписчиков"), vertical) }
        }
        if let n = counts["groups"] {
            NavigationLink {
                GroupsView(ownerId: user.id).navigationTitle("Группы").navigationBarHidden(false)
            } label: { counter(n, profilePlural(n, "группа", "группы", "групп"), vertical) }
        }
        if let n = photoCount ?? counts["photos"] {
            Button {
                photoIndex = 0
                sheet = .gallery
            } label: { counter(n, "фото", vertical) }
            .disabled(photos.isEmpty)
        }
        NavigationLink {
            AudioLibraryView(owner: .user(user.id, person.displayName)).navigationBarHidden(false)
        } label: { counter(counts["audios"], "аудио", vertical, icon: "music.note") }
        NavigationLink {
            VideoLibraryView(owner: .user(user.id, person.displayName)).navigationBarHidden(false)
        } label: { counter(counts["videos"], "видео", vertical, icon: "play.rectangle") }
    }

    @ViewBuilder private func counter(_ number: Int?, _ title: String, _ vertical: Bool, icon: String = "") -> some View {
        if vertical {
            HStack {
                Text(title.capitalized)
                Spacer()
                if let number { Text(number.formatted()).foregroundStyle(.secondary) }
            }.padding(.vertical, 9)
            Divider()
        } else {
            VStack(spacing: 1) {
                if let number { Text(number.formatted()).font(.headline) }
                else { Image(systemName: icon).foregroundStyle(Color.legacyBlue) }
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            .frame(minWidth: 56, minHeight: 44)
        }
    }

    private func photoStrip(wide: Bool) -> some View {
        VStack(spacing: 6) {
            Divider()
            Button {
                photoIndex = 0
                sheet = .gallery
            } label: {
                HStack {
                    let n = photoCount ?? counts["photos"] ?? photos.count
                    Text("\(n) " + profilePlural(n, "фотография", "фотографии", "фотографий"))
                    Spacer()
                    Image(systemName: "chevron.right")
                }.font(wide ? .headline : .subheadline).foregroundStyle(.secondary)
            }.padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 4) {
                    ForEach(photos.indices, id: \.self) { index in
                        Button {
                            photoIndex = index
                            sheet = .gallery
                        } label: {
                            AsyncImage(url: photos[index]) { image in
                                image.resizable().scaledToFill()
                            } placeholder: { Color(.systemGray5) }
                            .frame(width: wide ? 96 : 60, height: wide ? 96 : 60)
                            .clipped()
                        }
                        .accessibilityLabel("Фотография \(index + 1)")
                    }
                }.padding(.horizontal, 8)
            }.frame(height: wide ? 96 : 60)
        }.padding(.bottom, 10)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button { sheet = .post } label: { Label("Запись", systemImage: "square.and.pencil").frame(maxWidth: .infinity) }
            Divider()
            Button { sheet = .photo } label: { Label("Фото", systemImage: "camera").frame(maxWidth: .infinity) }
            Divider()
            Button { sheet = .place } label: { Label("Место", systemImage: "mappin").frame(maxWidth: .infinity) }
        }
        .font(.subheadline).lineLimit(1).minimumScaleFactor(0.75)
        .foregroundStyle(Color.legacyBlue)
        .frame(height: 46).background(Color(.systemBackground))
    }

    private var wallFilters: some View {
        HStack(spacing: 8) {
            filter("Все записи", owner: false)
            filter(own ? "Мои записи" : "Записи автора", owner: true)
            Spacer()
        }
        .padding(8)
        .background(Color(.systemBackground))
    }

    private func filter(_ title: String, owner: Bool) -> some View {
        Button {
            guard ownerOnly != owner else { return }
            ownerOnly = owner
            posts = []
            Task { await loadWall() }
        } label: {
            Text(title).font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(ownerOnly == owner ? Color(.systemGray5) : Color.clear)
                .cornerRadius(4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(ownerOnly == owner ? .isSelected : [])
    }

    @ViewBuilder private func sheetContent(_ content: ProfileSheet) -> some View {
        switch content {
        case .post, .photo, .place:
            ComposerView(pickPhoto: content == .photo, includePlace: content == .place) {
                Task { await reload() }
            }
        case .message:
            ProfileMessageView(user: person)
        case .share:
            if let url = profileURL { ProfileShare(url: url) }
        case .avatar, .gallery:
            let source = content == .avatar ? [person.avatarURL ?? user.avatarURL].compactMap { $0 } : photos
            NavigationView {
                TabView(selection: content == .avatar ? .constant(0) : $photoIndex) {
                    ForEach(source.indices, id: \.self) { index in
                        AsyncImage(url: source[index]) { phase in
                            if let image = phase.image { image.resizable().scaledToFit() }
                            else if phase.error != nil { Text("Фото недоступно").foregroundStyle(.white) }
                            else { ProgressView().tint(.white) }
                        }.tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .background(Color.black)
                .navigationTitle(content == .avatar ? person.displayName : "\(photoIndex + 1) из \(source.count)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Готово") { sheet = nil } }
            }.navigationViewStyle(.stack)
        case .info:
            NavigationView {
                List {
                    Text(person.displayName).font(.headline)
                    if let handle = person.screenName { Text("@\(handle)") }
                    if let status = person.status, !status.isEmpty { Text(status) }
                    if let city = details?.city, !city.isEmpty { Text("Город  \(city)") }
                    if let birthday = details?.birthday, birthday != "01.01.1970" { Text("День рождения  \(birthday)") }
                    if let url = profileURL { Link("Открыть в браузере", destination: url) }
                    Button("Обновить профиль") { sheet = nil; Task { await reload() } }
                }
                .navigationTitle("Информация")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Готово") { sheet = nil } }
            }.navigationViewStyle(.stack)
        }
    }

    private func reload() async {
        async let profile: Void = loadDetails()
        async let images: Void = loadPhotos()
        await loadWall()
        _ = await (profile, images)
        hasLoaded = !Task.isCancelled
    }

    private func loadDetails() async {
        do {
            let result: OpenVKResponse<[ProfileDetails]> = try await session.client.method(
                "Users.get", query: [
                    "user_ids": String(user.id),
                    "fields": "photo_200,status,screen_name,online,last_seen,bdate,city,counters,friend_status,is_friend"
                ])
            guard let profile = result.response?.first, profile.user.id == user.id else { return }
            details = profile
            if !addingFriend { friendStatus = profile.friendship }
        } catch { if !Task.isCancelled { session.errorText = OpenVKError.describe(error) } }
    }

    private func loadPhotos() async {
        let query = ["owner_id": String(user.id), "count": "50", "photo_sizes": "1"]
        // Не блокируем стену, если альбом закрыт или сервер старой версии.
        for method in ["Photos.getAll", "Photos.get"] {
            guard !Task.isCancelled else { return }
            if let result: OpenVKResponse<OVKList<OVKPhoto>> = try? await session.client.method(method, query: query),
               let page = result.response {
                photos = (page.items ?? []).compactMap(\.bestURL)
                photoCount = page.count
                return
            }
        }
        photos = []
        photoCount = nil
    }

    private func loadWall() async {
        let request = UUID()
        wallRequest = request
        isLoading = true
        defer { if request == wallRequest { isLoading = false } }
        do {
            let result: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await session.client.method(
                "Wall.get",
                query: ["owner_id": String(user.id), "count": "30", "extended": "1",
                        "filter": ownerOnly ? "owner" : "all"])
            guard request == wallRequest else { return }
            authors = WallAuthors()
            authors.add(result.response)
            let items = result.response?.items ?? []
            posts = ownerOnly ? items.filter { $0.authorId == user.id } : items
        } catch {
            if !Task.isCancelled && request == wallRequest { session.errorText = OpenVKError.describe(error) }
        }
    }

    private func addFriend() async {
        guard !own, !addingFriend else { return }
        addingFriend = true
        defer { addingFriend = false }
        do {
            let result: OpenVKResponse<OVKFlexibleResult> = try await session.client.postMethod(
                "Friends.add", form: ["user_id": String(user.id)])
            guard result.response?.success == true else { throw OpenVKError.invalidResponse }
            friendStatus = friendStatus == 2 ? 3 : 1
        } catch { session.errorText = OpenVKError.describe(error) }
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let owner = post.wallOwner(user.id) else { return }
        do {
            let liked = post.likes?.userLikes == 1
            let method = liked ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKCounters> = try await session.client.method(
                method,
                query: ["type": "post", "owner_id": "\(owner)", "item_id": "\(post.id)"]
            )
            await loadWall()
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

}

private struct ProfileActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline).lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(Color.legacyBlue.opacity(!enabled ? 0.6 : configuration.isPressed ? 0.75 : 1))
            .cornerRadius(4)
    }
}

private struct ProfileShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ProfileMessageView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: SessionStore
    let user: OVKUser
    @State private var draft = ""
    @State private var sending = false
    @State private var randomID = Int.random(in: 1...Int(Int32.max))
    @State private var failed = false

    var body: some View {
        NavigationView {
            VStack {
                if failed { Text("Не удалось отправить. Текст сохранён.").foregroundStyle(.secondary) }
                TextEditor(text: $draft).disabled(sending).padding()
            }
            .navigationTitle(user.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(sending) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Отправить") { Task { await send() } }
                        .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(sending)
    }

    private func send() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        do {
            let result: OpenVKResponse<OVKFlexibleResult> = try await session.client.postMethod(
                "Messages.send", form: ["peer_id": String(user.id), "message": draft, "random_id": String(randomID)])
            guard result.response?.success == true else { throw OpenVKError.invalidResponse }
            dismiss()
        } catch {
            failed = true
            session.errorText = OpenVKError.describe(error)
        }
    }
}

struct GroupProfileView: View {
    @EnvironmentObject private var session: SessionStore
    let group: OVKGroup

    @State private var authors = WallAuthors()
    @State private var posts: [OVKWallPost] = []
    @State private var isLoading = false

    var body: some View {
        List {
            ProfileHeaderSection(
                avatarURL: group.avatarURL,
                placeholder: "person.3.fill",
                title: group.title,
                subtitle: group.screenName.map { "@\($0)" },
                status: nil,
                externalURL: openVKURL(path: group.screenName ?? "club\(group.id)")
            )

            Section("Медиа") {
                NavigationLink {
                    AudioLibraryView(owner: .group(group.id, group.title))
                } label: {
                    Label("Аудио группы", systemImage: "music.note.list")
                }

                NavigationLink {
                    VideoLibraryView(owner: .group(group.id, group.title))
                } label: {
                    Label("Видео группы", systemImage: "play.rectangle")
                }
            }

            Section("Записи группы") {
                if isLoading && posts.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if posts.isEmpty {
                    Text("Записей пока нет или стена недоступна")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(posts, id: \.timelineID) { post in
                        PostCardView(
                            post: post,
                            author: authors.author(post, owner: .group(group)),
                            wallOwner: -group.id,
                            likeAction: { await toggleLike(post) }
                        )
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .wallNavigation()
        .refreshable { await loadWall() }
        .task { if posts.isEmpty { await loadWall() } }
    }

    private func loadWall() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let response: OpenVKResponse<OVKExtendedList<OVKWallPost>> = try await session.client.method(
                "Wall.get",
                query: ["owner_id": "-\(group.id)", "count": "30", "extended": "1"]
            )
            authors = WallAuthors()
            authors.add(response.response)
            posts = response.response?.items ?? []
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func toggleLike(_ post: OVKWallPost) async {
        guard let owner = post.wallOwner(-group.id) else { return }
        do {
            let liked = post.likes?.userLikes == 1
            let method = liked ? "Likes.delete" : "Likes.add"
            let _: OpenVKResponse<OVKCounters> = try await session.client.method(
                method,
                query: ["type": "post", "owner_id": "\(owner)", "item_id": "\(post.id)"]
            )
            await loadWall()
        } catch {
            session.errorText = OpenVKError.describe(error)
        }
    }

    private func openVKURL(path: String) -> URL? {
        let scheme = session.client.useHTTPS ? "https" : "http"
        return URL(string: "\(scheme)://\(session.client.server)/\(path)")
    }
}

struct ProfileHeaderSection: View {
    let avatarURL: URL?
    let placeholder: String
    let title: String
    let subtitle: String?
    let status: String?
    let externalURL: URL?

    var body: some View {
        Section {
            VStack(spacing: 12) {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: placeholder)
                        .resizable()
                        .scaledToFit()
                        .padding(18)
                        .foregroundStyle(Color.ovkBlue)
                }
                .frame(width: 104, height: 104)
                .clipShape(Circle())

                VStack(spacing: 4) {
                    Text(title)
                        .font(.title3)
                        .fontWeight(.bold)
                        .multilineTextAlignment(.center)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let status, !status.isEmpty {
                        Text(status).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

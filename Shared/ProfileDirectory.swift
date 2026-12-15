import SwiftUI

enum DirectoryItem: Hashable {
    case person(OVKUser), group(OVKGroup), audio(OVKAudio), video(OVKVideo), file(OVKDocument)
}

struct DirectoryRow: View {
    let item: DirectoryItem
    #if os(watchOS)
    @EnvironmentObject private var player: WatchAudioPlayer
    #endif

    @ViewBuilder var body: some View {
        switch item {
        case .person(let person):
            NavigationLink { WallUserView(user: person) } label: {
                identity(person.displayName, person.avatarURL, "person.crop.circle")
            }
        case .group(let group):
            NavigationLink { WallGroupView(group: group) } label: {
                identity(group.title, group.avatarURL, "person.2.circle")
            }
        case .audio(let audio):
            #if os(watchOS)
            Button { player.toggle(audio) } label: {
                Label(audio.displayTitle, systemImage: player.isCurrent(audio) && player.isPlaying ? "pause.circle" : "play.circle")
            }
            #else
            AudioAttachmentView(audio: audio)
            #endif
        case .video(let video):
            #if os(watchOS)
            if let url = video.externalPlaybackURL { Link(video.title ?? "Видео", destination: url) }
            else { Text(video.title ?? "Видео") }
            #else
            VideoAttachmentView(video: video)
            #endif
        case .file(let doc): WallDocumentView(document: doc)
        }
    }

    private func identity(_ title: String, _ url: URL?, _ icon: String) -> some View {
        HStack {
            #if os(watchOS)
            WatchAvatar(url: url, systemImage: icon, size: 28)
            #else
            AsyncImage(url: url) { image in image.resizable().scaledToFill() }
                placeholder: { Image(systemName: icon).foregroundStyle(.secondary) }
                .frame(width: 40, height: 40).clipShape(Circle())
            #endif
            Text(title).lineLimit(2)
        }
    }
}

private enum ProfileSection: String, CaseIterable {
    case followers, friends, subscriptions, groups, audios, videos, docs
    var description: (String, String) {
        switch self {
        case .followers: return ("Подписчики", "dot.radiowaves.left.and.right")
        case .friends: return ("Друзья", "person")
        case .subscriptions: return ("Подписки на людей", "person.2")
        case .groups: return ("Сообщества", "person.3")
        case .audios: return ("Музыка", "music.note")
        case .videos: return ("Видео", "play.circle")
        case .docs: return ("Публичные файлы", "doc")
        }
    }
}

private struct DirectoryPage {
    var rows: [DirectoryItem] = []
    var total: Int?
    var offset = 0
    var more = true
    var busy = false
    var failure: String?
}

@MainActor
private final class DirectoryData: ObservableObject {
    @Published var pages: [ProfileSection: DirectoryPage] = [:]
    private var userID = 0
    private var loading = false
    private let limit = 50

    func selectUser(_ id: Int) {
        guard id != userID else { return }
        userID = id
        pages = [:]
    }

    func refresh(_ userID: Int, _ session: WallSession) async {
        guard !loading, userID > 0, !pages.values.contains(where: { $0.busy }) else { return }
        loading = true
        defer { loading = false }
        self.userID = userID
        pages = [:]
        struct Profile: Decodable {
            let id: Int
            let counters: [String: OVKCounters]?
        }
        let query = ["user_ids": String(userID), "fields": "counters"]
        let result: OpenVKResponse<[Profile]>? = try? await session.client.method("Users.get", query: query)
        let counts = result?.response?.first(where: { $0.id == userID })?.counters
        for kind in ProfileSection.allCases where kind != .docs && kind != .subscriptions {
            if let total = counts?[kind.rawValue]?.count, total >= 0 {
                var page = pages[kind] ?? DirectoryPage()
                page.total = total
                pages[kind] = page
            }
        }
        // У разных инстансов свой набор counters. Запрашиваем только недостающие.
        for kind in ProfileSection.allCases where pages[kind]?.total == nil {
            if Task.isCancelled { return }
            await load(kind, session)
        }
    }

    func load(_ kind: ProfileSection, _ session: WallSession) async {
        var page = pages[kind] ?? DirectoryPage()
        guard userID > 0, !page.busy, page.more else { return }
        page.busy = true
        page.failure = nil
        pages[kind] = page
        defer { page.busy = false; pages[kind] = page }
        do {
            // Для отфильтрованных файлов и исходящих подписок count не отражает
            // длину списка. Считаем только уникальные доступные элементы.
            repeat {
                try Task.checkCancellation()
                let result = try await fetch(kind, offset: page.offset, session: session)
                var known = Set(page.rows)
                let added = result.rows.filter { known.insert($0).inserted }
                page.rows += added
                page.offset += result.received
                let filtered = kind == .docs || kind == .subscriptions
                if !filtered, let count = result.count, kind != .audios || count > result.received {
                    page.total = count
                }
                let total = kind == .docs ? result.count : page.total
                page.more = result.received > 0 && (total.map { page.offset < $0 } ?? (result.received == limit))
                if result.received > 0 && added.isEmpty && !result.rows.isEmpty {
                    throw WallActionError.unconfirmed
                }
                if !page.more && (filtered || page.total == nil) { page.total = page.rows.count }
                if !filtered && (kind != .audios || page.total != nil) { break }
                pages[kind] = page
            } while page.more
        } catch {
            if Task.isCancelled { return }
            if case WallError.api(let api) = error, [3, 15, 200, 201, 203].contains(api?.errorCode ?? -1) {
                page.failure = "Сервер не предоставляет этот раздел для выбранного профиля."
            } else { page.failure = WallError.describe(error) }
        }
    }

    private struct Batch {
        let rows: [DirectoryItem]
        let received: Int
        let count: Int?
    }

    private func fetch(_ kind: ProfileSection, offset: Int, session: WallSession) async throws -> Batch {
        let uid = String(userID)
        var query = ["count": String(limit), "offset": String(offset)]
        let fields = "photo_100,screen_name,status"
        // В ответе иногда только числовые ID. Загружаем недостающие имена одним запросом.
        func people(_ name: String) async throws -> Batch {
            let response: OpenVKResponse<OVKList<OVKUser>> = try await session.client.method(name, query: query)
            guard let page = response.response, let rows = page.items else { throw WallActionError.unconfirmed }
            let users = rows.filter { $0.id > 0 && $0.id != self.userID }
            let ids = users.filter { $0.firstName == nil && $0.lastName == nil }.map { String($0.id) }
            var names: [Int: OVKUser] = [:]
            if !ids.isEmpty {
                let info: OpenVKResponse<[OVKUser]>? = try? await session.client.method("Users.get",
                    query: ["user_ids": ids.joined(separator: ","), "fields": fields])
                for user in info?.response ?? [] { names[user.id] = user }
            }
            return Batch(rows: users.map { .person(names[$0.id] ?? $0) }, received: rows.count, count: page.count)
        }
        func list<T: Decodable>(_ name: String, _ map: (T) -> DirectoryItem?) async throws -> Batch {
            let response: OpenVKResponse<OVKList<T>> = try await session.client.method(name, query: query)
            guard let page = response.response, let rows = page.items else { throw WallActionError.unconfirmed }
            if page.count == 0 && kind != .subscriptions { return Batch(rows: [], received: 0, count: 0) }
            return Batch(rows: rows.compactMap(map), received: rows.count, count: page.count)
        }
        switch kind {
        case .friends, .followers:
            query["fields"] = fields
            query["user_id"] = uid
            // Friends.get и Users.getFollowers в OpenVK интерпретируют offset как номер страницы.
            query["offset"] = String(offset / limit)
            return try await people(kind == .friends ? "Friends.get" : "Users.getFollowers")
        case .subscriptions:
            query["fields"] = fields
            if userID == session.currentUser?.id {
                query["out"] = "1"
                query["offset"] = String(offset / limit)
                return try await people("Friends.getRequests")
            }
            // Никогда не подставляем собственные исходящие заявки в чужой профиль.
            struct Subscriptions: Decodable { let users: OVKList<OVKUser> }
            query["user_id"] = uid
            query["extended"] = "0"
            let result: OpenVKResponse<Subscriptions> = try await session.client.method("Users.getSubscriptions", query: query)
            guard let users = result.response?.users, let items = users.items else { throw WallActionError.unconfirmed }
            let ids = items.map(\.id).filter { $0 > 0 }
            guard !ids.isEmpty else { return Batch(rows: [], received: 0, count: users.count) }
            query = ["user_ids": ids.map(String.init).joined(separator: ","), "fields": fields]
            return try await list("Users.get", DirectoryItem.person)
        case .groups:
            query["user_id"] = uid
            query["extended"] = "1"
            return try await list("Groups.get", DirectoryItem.group)
        case .audios:
            query["owner_id"] = uid
            return try await list("Audio.get", DirectoryItem.audio)
        case .videos:
            query["owner_id"] = uid
            return try await list("Video.get", DirectoryItem.video)
        case .docs:
            query["owner_id"] = uid
            return try await list("Docs.get") { (doc: OVKDocument) in doc.visiblyPublic ? .file(doc) : nil }
        }
    }
}

struct ProfileDirectory<Details: View>: View {
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var data = DirectoryData()
    let user: OVKUser
    @ViewBuilder let details: () -> Details

    var body: some View {
        SocialSheet {
            List {
                Section { row(.followers) }
                Section {
                    ForEach(ProfileSection.allCases.filter { $0 != .followers }, id: \.self) { kind in row(kind) }
                }
                Section { details() }
            }
            .navigationTitle("Подробнее")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark").accessibilityLabel("Закрыть") }
                }
            }
            .refreshable { await data.refresh(user.id, session) }
        }
        .task(id: user.id) { await data.refresh(user.id, session) }
    }

    private func row(_ kind: ProfileSection) -> some View {
        let page = data.pages[kind]
        return NavigationLink {
            DirectoryList(kind: kind, data: data)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: kind.description.1).foregroundStyle(Color.accentColor).frame(width: 24)
                Text(kind.description.0)
                Spacer(minLength: 0)
                if let total = page?.total {
                    Text(String(total)).monospacedDigit().foregroundStyle(.secondary)
                } else if page?.failure != nil {
                    Text("—").foregroundStyle(.secondary).accessibilityLabel("Данные недоступны")
                } else { ProgressView() }
            }.frame(minHeight: 32)
        }
    }
}

private struct DirectoryList: View {
    @EnvironmentObject private var session: WallSession
    @AppStorage("ovk.showErrors") private var showErrors = true
    let kind: ProfileSection
    @ObservedObject var data: DirectoryData
    var body: some View {
        let page = data.pages[kind] ?? DirectoryPage()
        List {
            ForEach(page.rows, id: \.self) { DirectoryRow(item: $0) }
            if page.busy { ProgressView() }
            else if let failure = page.failure {
                Text(showErrors ? failure : "Раздел недоступен").foregroundStyle(.secondary)
                Button("Повторить") { Task { await data.load(kind, session) } }
            } else if page.more {
                Button("Загрузить ещё") { Task { await data.load(kind, session) } }
            } else if page.rows.isEmpty {
                Text("Нет доступных элементов").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(kind.description.0)
        .refreshable {
            guard data.pages[kind]?.busy != true else { return }
            data.pages[kind] = nil
            await data.load(kind, session)
        }
        .task {
            if page.rows.isEmpty && page.failure == nil { await data.load(kind, session) }
        }
    }
}

struct ProfileInfoButton: View {
    let user: OVKUser
    @State private var presenting = false
    var body: some View {
        Button { presenting = true } label: { Label("Подробнее", systemImage: "info.circle") }
            .sheet(isPresented: $presenting) { ProfileDirectory(user: user) { Text(user.displayName) } }
    }
}


/// Переключатель показываем только в собственном разделе из основного меню.
struct MyPeople<Friends: View>: View {
    @EnvironmentObject private var session: WallSession
    @State private var section = ProfileSection.friends
    @ViewBuilder let friends: () -> Friends

    var body: some View {
        VStack(spacing: 0) {
            Picker("Раздел", selection: $section) {
                Text("Друзья").tag(ProfileSection.friends)
                Text("Подписчики").tag(ProfileSection.followers)
                Text("Подписки").tag(ProfileSection.subscriptions)
            }
            #if os(watchOS)
            .pickerStyle(.navigationLink)
            #else
            .pickerStyle(.segmented).padding(.horizontal)
            #endif
            .padding(.vertical, 6)
            if section == .friends {
                friends()
            } else if let id = session.currentUser?.id {
                PeopleDirectory(user: id, section: section).id("\(session.server):\(id):\(section.rawValue)")
            }
        }
    }
}

private struct PeopleDirectory: View {
    let user: Int
    let section: ProfileSection
    @StateObject private var data = DirectoryData()
    @State private var ready = false

    var body: some View {
        Group {
            if ready { DirectoryList(kind: section, data: data).listStyle(.plain) }
            else { ProgressView() }
        }
        .onAppear {
            data.selectUser(user)
            ready = true
        }
    }
}

struct CommunityDirectory: View {
    let owner: Int?
    @EnvironmentObject private var session: WallSession
    @AppStorage("ovk.pinManagedGroups") private var pinManaged = false
    @State private var query = ""
    @State private var submitted = ""
    @State private var groups = [OVKGroup]()
    @State private var managed = [OVKGroup]()
    @State private var busy = false
    @State private var offset = 0
    @State private var more = false
    @State private var refreshID = UUID()

    // В результаты поиска и в чужой профиль не подставляем группы текущего аккаунта.
    private var pin: Bool { pinManaged && submitted.isEmpty && (owner == nil || owner == session.currentUser?.id) }
    private var request: String {
        "\(session.server)|\(session.currentUser?.id ?? 0)|\(owner ?? 0)|\(pin)|\(refreshID)|\(submitted)"
    }

    var body: some View {
        VStack(spacing: 0) {
            #if !os(watchOS)
            SearchBarView(text: $query, prompt: "Поиск групп", isLoading: busy, onSubmit: submit, onClear: submit)
                .padding(.horizontal).padding(.vertical, 8)
            #endif
            List {
                #if os(watchOS)
                Section {
                    TextField("Поиск групп", text: $query)
                    Button("Найти", action: submit)
                    if !submitted.isEmpty { Button("Сбросить") { query = ""; submit() } }
                }
                #endif
                let pinned = pin ? managed : []
                let ids = Set(pinned.map(\.id))
                let ordinary = groups.filter { !ids.contains($0.id) }
                if !pinned.isEmpty {
                    Section {
                        ForEach(pinned) { row($0) }
                    } header: {
                        Label("Управляю", systemImage: "pin.fill")
                    }
                }
                if !ordinary.isEmpty {
                    Section {
                        ForEach(ordinary) { row($0) }
                    } header: {
                        if !pinned.isEmpty { Text("Остальные сообщества") }
                    }
                }
                if busy { ProgressView() }
                else if more { Button("Загрузить ещё") { Task { await load(reset: false) } } }
                else if ordinary.isEmpty && pinned.isEmpty { Text("Нет сообществ").foregroundStyle(.secondary) }
            }
            #if !os(watchOS)
            .listStyle(.plain)
            #endif
            .refreshable { await load(reset: true) }
        }
        .task(id: request) { await load(reset: true) }
    }

    private func row(_ group: OVKGroup) -> some View {
        NavigationLink {
            WallGroupView(group: group)
        } label: {
            HStack(spacing: 9) {
                #if os(watchOS)
                WatchAvatar(url: group.avatarURL, systemImage: "person.3.fill", size: 30)
                #else
                AsyncImage(url: group.avatarURL) { $0.resizable().scaledToFill() }
                    placeholder: { Image(systemName: "person.3") }
                    .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                #endif
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title).font(.headline).lineLimit(2)
                    if let name = group.screenName { Text("@\(name)").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func submit() {
        submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        refreshID = UUID()
    }

    private func load(reset: Bool) async {
        guard reset || !busy else { return }
        let current = request
        busy = true
        defer { if current == request { busy = false } }
        if reset { groups = []; managed = []; more = false; offset = 0 }
        let limit = 100
        var parameters = ["count": String(limit), "offset": String(offset)]
        if submitted.isEmpty {
            parameters["extended"] = "1"
            if let owner { parameters["user_id"] = String(owner) }
        } else { parameters["q"] = submitted }
        do {
            let result: OpenVKResponse<OVKList<OVKGroup>> = try await session.client.method(
                submitted.isEmpty ? "Groups.get" : "Groups.search", query: parameters)
            guard current == request, !Task.isCancelled else { return }
            let batch = result.response?.items ?? []
            var seen = Set(groups.map(\.id))
            let added = batch.filter { $0.id > 0 && seen.insert($0.id).inserted }
            groups += added
            offset += batch.count
            more = !added.isEmpty && (result.response?.count.map { offset < $0 } ?? (batch.count == limit))

            // У администрируемых групп свой offset. Даже группа за пределами первой
            // страницы обычного списка должна попасть в закреплённый раздел.
            if reset && pin {
                var cursor = 0
                var known = Set<Int>()
                repeat {
                    let response: OpenVKResponse<OVKList<ManagedCommunity>> = try await session.client.method(
                        "Groups.get", query: ["extended":"1", "filter":"admin", "fields":"is_admin,screen_name",
                                              "offset":String(cursor), "count":String(limit)])
                    guard current == request, !Task.isCancelled else { return }
                    let entries = response.response?.items ?? []
                    let unique = entries.filter { $0.group.id > 0 && known.insert($0.group.id).inserted }
                    managed += unique.filter(\.managed).map(\.group)
                    cursor += entries.count
                    if unique.isEmpty || cursor >= (response.response?.count ?? cursor) { break }
                } while !Task.isCancelled
            }
        } catch {
            if current == request && !Task.isCancelled { session.errorText = WallError.describe(error) }
        }
    }
}

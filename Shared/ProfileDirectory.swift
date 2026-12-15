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
            return try await list(kind == .friends ? "Friends.get" : "Users.getFollowers", DirectoryItem.person)
        case .subscriptions:
            query["fields"] = fields
            if userID == session.currentUser?.id {
                query["out"] = "1"
                query["offset"] = String(offset / limit)
                return try await list("Friends.getRequests") { (user: OVKUser) in
                    user.id > 0 && user.id != self.userID ? .person(user) : nil
                }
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

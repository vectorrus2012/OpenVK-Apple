import SwiftUI

/// Один стек на модальное окно. На iPad NavigationView иначе открывает пустую колонку.
struct SocialSheet<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        Group {
            #if os(iOS)
            NavigationView { content() }.navigationViewStyle(.stack)
            #elseif os(macOS)
            NavigationStack { content() }
                .frame(minWidth: 450, idealWidth: 560, minHeight: 420, idealHeight: 580)
            #else
            NavigationStack { content() }
            #endif
        }
        // Явные адаптивные цвета не зависят от подписи кнопки, открывшей окно.
        .foregroundStyle(Color.primary)
        .tint(Color.accentColor)
    }
}

struct RepostButton: View {
    let target: WallTarget
    var count: Int? = nil
    @State private var open = false
    var body: some View {
        ShareActionButton(count: count) { open = true }
            .sheet(isPresented: $open) {
                RepostSheet(target: target, key: nil)
            }
    }
}

/// В просмотрщике окно принадлежит самому просмотрщику, а кнопка только передаёт нажатие.
struct ShareActionButton: View {
    var count: Int? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "arrowshape.turn.up.right")
                #if !os(watchOS)
                if let count { Text(String(count)).monospacedDigit() }
                #endif
            }.frame(minWidth: 34, minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Поделиться")
    }
}

struct RepostSheet: View {
    enum Scope: String, CaseIterable { case page = "Страница", group = "Сообщество", chat = "Чат" }
    @EnvironmentObject private var session: WallSession
    @Environment(\.dismiss) private var dismiss
    let target: WallTarget
    let key: String?
    @State private var scope = Scope.page
    @State private var chosen: ShareDestination?
    @State private var text = ""
    @State private var loading = false
    @State private var sending = false
    @State private var sent = false
    @State private var error: String?
    @State private var options: [ShareDestination] = []
    @State private var offset = 0
    @State private var more = false
    @State private var randomID = Int.random(in: 1...Int(Int32.max))
    @AppStorage("ovk.showErrors") private var showErrors = true

    private var scopeBinding: Binding<Scope> {
        Binding(get: { scope }, set: { newValue in
            guard newValue != scope else { return }
            scope = newValue
            options = []
            chosen = nil
            offset = 0
            error = nil
            more = false
            loading = false
        })
    }

    private var destination: ShareDestination? { scope == .page ? .page : chosen }

    var body: some View {
        SocialSheet {
            List {
                Picker("Куда отправить", selection: scopeBinding) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                #if !os(watchOS)
                .pickerStyle(.segmented)
                #endif
                if scope != .page {
                    Section(scope == .chat ? "Выберите диалог" : "Мои сообщества в управлении") {
                        ForEach(options, id: \.self) { option in
                            Button {
                                chosen = option
                                randomID = Int.random(in: 1...Int(Int32.max))
                            } label: {
                                HStack {
                                    Text(option.label)
                                    Spacer()
                                    if chosen == option { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if loading { ProgressView() }
                        else if more { Button("Показать ещё") { Task { await load(scope) } } }
                        else if options.isEmpty {
                            Text(scope == .chat ? "Нет доступных диалогов" : "Нет сообществ для публикации")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    TextField("Добавить сообщение", text: $text)
                    if let destination {
                        Text(destination.label).font(.subheadline.bold())
                        Button(sending ? "Отправка…" : (scope == .chat ? "Отправить" : "Опубликовать")) {
                            Task { await send(destination) }
                        }.disabled(loading)
                    }
                    if let error {
                        Text(showErrors ? error : "Действие не выполнено").font(.caption).foregroundStyle(.secondary)
                        if chosen == nil && scope != .page {
                            Button("Обновить список") { Task { await load(scope) } }
                        }
                    }
                }
            }
            .disabled(sending || sent)
            .navigationTitle("Поделиться")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(sending)
                }
            }
            .task(id: scope) { if scope != .page { await load(scope) } }
            .alert(scope == .chat ? "Сообщение отправлено" : "Запись опубликована", isPresented: $sent) {
                Button("Готово") { dismiss() }
            }
        }
        .interactiveDismissDisabled(sending)
    }

    private func load(_ source: Scope) async {
        guard !loading, source == scope else { return }
        loading = true
        error = nil
        defer { if scope == source && !Task.isCancelled { loading = false } }
        var query = ["extended": "1", "count": "40", "offset": String(offset)]
        do {
            let batch: [ShareDestination]
            let received: Int
            let total: Int?
            if source == .group {
                query["filter"] = "admin"
                let response: OpenVKResponse<OVKList<OVKGroup>> = try await session.client.method("Groups.get", query: query)
                guard let page = response.response else { throw WallActionError.unconfirmed }
                let groups = page.items ?? []
                batch = groups.filter { $0.id > 0 }.map { .group($0.id, $0.title) }
                received = groups.count
                total = page.count
            } else {
                let response: OpenVKResponse<OVKExtendedList<SharePeer>> =
                    try await session.client.method("Messages.getConversations", query: query)
                guard let page = response.response else { throw WallActionError.unconfirmed }
                batch = (page.items ?? []).compactMap { $0.destination(in: page) }
                received = page.items?.count ?? 0
                total = page.count
            }
            guard scope == source, !Task.isCancelled else { return }
            var seen = Set(options)
            options += batch.filter { seen.insert($0).inserted }
            offset += received
            more = received > 0 && (total.map { offset < $0 } ?? (received == 40))
        } catch { if scope == source && !Task.isCancelled { self.error = WallError.describe(error) } }
    }

    private func send(_ destination: ShareDestination) async {
        guard !sending, !sent, self.destination == destination else { return }
        sending = true
        error = nil
        defer { sending = false }
        do {
            let request = try destination.request(for: target, message: text, key: key, randomID: randomID)
            if case .chat = destination {
                let result: OpenVKResponse<Int> = try await session.client.postMethod(request.method, form: request.form)
                guard (result.response ?? 0) > 0 else { throw WallActionError.unconfirmed }
            } else {
                let result: OpenVKResponse<RepostReceipt> = try await session.client.postMethod(request.method, form: request.form)
                guard let receipt = result.response, receipt.confirmed else { throw WallActionError.unconfirmed }
                if target.kind == .post, let total = receipt.reposts_count {
                    session.wallEvents.send(WallEvent(target: target, change: .reposts(total)))
                }
            }
            sent = true
        } catch { self.error = WallError.describe(error) }
    }
}

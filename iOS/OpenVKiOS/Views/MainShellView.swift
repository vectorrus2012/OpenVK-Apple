// OpenVK iOS 2.0
// Файл: MainShellView.swift
// Назначение: основной shell версии 2.0: боковое меню, верхняя панель и мини-плеер.

import SwiftUI

/// Главные разделы приложения. Версия 2.0 использует не TabView,
/// а боковое меню в стиле старого iOS-клиента VK/OpenVK.
enum AppSection: String, CaseIterable, Identifiable {
    case feed = "Новости"
    case messages = "Сообщения"
    case friends = "Друзья"
    case groups = "Группы"
    case audio = "Аудиозаписи"
    case videos = "Видеозаписи"
    case photos = "Фотографии"
    case profile = "Профиль"
    case settings = "Настройки"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .feed: return "bubble.left"
        case .messages: return "envelope"
        case .friends: return "person"
        case .groups: return "person.2"
        case .audio: return "music.note"
        case .videos: return "film"
        case .photos: return "photo.on.rectangle"
        case .profile: return "person.crop.circle"
        case .settings: return "gearshape"
        }
    }

    var legacyTitle: String {
        switch self {
        case .audio: return "Аудиозаписи"
        case .videos: return "Видеозаписи"
        case .photos: return "Фотографии"
        default: return rawValue
        }
    }
}

struct MainShellView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var audioPlayer: AudioPlaybackManager
    @State private var selection: AppSection = .feed
    @State private var isMenuOpen = false
    @State private var profileReset = UUID()
    // Единый флаг режима редактирования для медиа-разделов.
    // Верхняя кнопка «Изменить» находится в кастомном баре, а сам список — ниже,
    // поэтому состояние хранится в shell и передаётся в нужный экран через Binding.
    @State private var isMediaEditing = false
    @State private var isComposerPresented = false

    var body: some View {
        ZStack(alignment: .leading) {
            // Плеер занимает собственную высоту и не перекрывает последнюю строку List.
            VStack(spacing: 0) {
                NavigationView {
                    VStack(spacing: 0) {
                        LegacyTopBar(
                            title: selection == .profile ? session.currentUser?.firstName ?? selection.legacyTitle : selection.legacyTitle,
                            selection: $selection,
                            isMenuOpen: $isMenuOpen,
                            showsEditButton: selection == .videos,
                            isEditing: isMediaEditing,
                            showsPeopleButton: selection == .groups,
                            showsComposeButton: selection == .feed,
                            onEditTap: { isMediaEditing.toggle() },
                            onComposeTap: { isComposerPresented = true }
                        )

                        screen(for: selection)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.legacyBackground)
                    }
                    .navigationBarHidden(true)
                }
                .navigationViewStyle(.stack)
                .id(selection)
                .id(profileReset)

                if audioPlayer.hasCurrentAudio {
                    MiniAudioPlayerView()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .offset(x: isMenuOpen ? 280 : 0)
            .scaleEffect(isMenuOpen ? 0.96 : 1.0)
            .disabled(isMenuOpen)
            .animation(.easeOut(duration: 0.22), value: isMenuOpen)

            if isMenuOpen {
                Color.black.opacity(0.18)
                    .ignoresSafeArea()
                    .offset(x: 280)
                    .onTapGesture { closeMenu() }
                    .transition(.opacity)
            }

            LegacySideMenu(selection: $selection, isOpen: $isMenuOpen, profileReset: $profileReset)
                .frame(width: 280)
                .offset(x: isMenuOpen ? 0 : -280)
                .animation(.easeOut(duration: 0.22), value: isMenuOpen)
        }
        .background(Color.legacyMenuBackground)
        .onChange(of: selection) { newSection in
            // Режим изменения относится только к видеозаписям.
            // При переходе в другой раздел выключаем его, чтобы верхняя кнопка не
            // оставляла приложение в неочевидном состоянии.
            if newSection != .videos { isMediaEditing = false }
        }
        // Меню теперь открывается не только кнопкой, но и жестом от левого края.
        // Если меню уже открыто, свайп влево закрывает его — поведение ближе к VK App 2.0.
        .simultaneousGesture(sideMenuDragGesture)
    }

    /// Edge-swipe жест для бокового меню.
    /// - Закрытое меню открывается только если жест начался у левого края экрана,
    ///   чтобы горизонтальные свайпы внутри списков не срабатывали случайно.
    /// - Открытое меню закрывается свайпом влево почти из любой точки.
    private var sideMenuDragGesture: some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .global)
            .onEnded { value in
                let startedNearLeftEdge = value.startLocation.x < 28
                let horizontalMove = value.translation.width
                let verticalMove = abs(value.translation.height)

                // Игнорируем почти вертикальные свайпы: они должны оставаться прокруткой списка.
                guard abs(horizontalMove) > verticalMove else { return }

                if !isMenuOpen, startedNearLeftEdge, horizontalMove > 55 {
                    openMenu()
                } else if isMenuOpen, horizontalMove < -55 {
                    closeMenu()
                }
            }
    }

    @ViewBuilder
    private func screen(for section: AppSection) -> some View {
        switch section {
        case .feed: FeedView(composerShown: $isComposerPresented)
        case .messages: ConversationsView()
        case .friends: PeopleView(mode: .friends)
        case .groups: GroupsView()
        case .audio: AudioLibraryView()
        case .videos: VideoLibraryView(isEditing: $isMediaEditing)
        case .photos: PhotoLibraryView()
        case .profile: ProfileView()
        case .settings: SettingsView()
        }
    }

    private func openMenu() { isMenuOpen = true }
    private func closeMenu() { isMenuOpen = false }
}

/// Верхняя синяя панель в духе VK App 2.0: слева меню, по центру title,
/// справа контекстная кнопка. Она заменяет стандартный UINavigationBar.
struct LegacyTopBar: View {
    let title: String
    @Binding var selection: AppSection
    @Binding var isMenuOpen: Bool
    var showsEditButton: Bool = false
    var isEditing: Bool = false
    var showsPeopleButton: Bool = false
    var showsComposeButton: Bool = false
    var onEditTap: () -> Void = {}
    var onComposeTap: () -> Void = {}

    var body: some View {
        ZStack {
            HStack {
                Button { isMenuOpen.toggle() } label: {
                    // В раннем UI-макете здесь была статическая красная «1» из референс-скриншота.
                    // Убираем её: если API не отдаёт реальный счётчик уведомлений, показывать бейдж нельзя.
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 24, weight: .regular))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)

                Spacer()

                if showsEditButton {
                    // Кнопка теперь управляет реальным режимом редактирования списка видео,
                    // а не является декоративной подписью из макета.
                    Button(isEditing ? "Готово" : "Изменить") { onEditTap() }
                        .font(.system(size: 16))
                        .foregroundStyle(.white)
                } else if showsPeopleButton {
                    Image(systemName: "person.2")
                        .font(.system(size: 21))
                        .foregroundStyle(.white)
                } else if showsComposeButton {
                    // Раньше здесь был декоративный Image без action. Теперь верхняя
                    // иконка действительно открывает редактор новой записи.
                    Button(action: onComposeTap) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 20))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                } else {
                    Color.clear.frame(width: 24, height: 24)
                }
            }
            .padding(.horizontal, 14)

            Menu {
                // Быстрый переход по разделам через название в верхнем баре.
                // Это дублирует боковое меню, но экономит один жест/тап при частом переключении.
                ForEach(AppSection.allCases) { section in
                    Button {
                        selection = section
                        isMenuOpen = false
                    } label: {
                        Label(section.rawValue, systemImage: section.icon)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .frame(height: 52)
        .background(Color.legacyBlue)
    }
}

/// Боковое выдвигающееся меню: профиль, поиск и список разделов.
/// По композиции повторяет концепт из приложенных скриншотов.
struct LegacySideMenu: View {
    @EnvironmentObject private var session: SessionStore
    @Binding var selection: AppSection
    @Binding var isOpen: Bool
    @Binding var profileReset: UUID
    @State private var badges = LegacyMenuBadges()
    @State private var didLoadBadges = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Button {
                    profileReset = UUID()
                    selection = .profile
                    withAnimation { isOpen = false }
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: session.currentUser?.avatarURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.currentUser?.displayName ?? "OpenVK")
                                .font(.system(size: 17, weight: .semibold))
                                .lineLimit(1)
                            Text(session.server)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(1)
                        }

                        Spacer()

                        Image(systemName: "camera.fill")
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Открыть свой профиль")

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text("Поиск")
                    Spacer()
                }
                .font(.system(size: 16))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .padding(.horizontal, 16)
            .padding(.top, 54)
            .padding(.bottom, 14)

            ScrollView {
                VStack(spacing: 0) {
                    menuButton(.feed, badge: nil)
                    menuButton(.messages, badge: badges.messagesText)
                    menuButton(.friends, badge: badges.friendsText)
                    menuButton(.groups, badge: badges.groupsText)
                    menuButton(.videos, badge: nil)
                    menuButton(.audio, badge: nil)
                    // Раздел «Фотографии» был добавлен в enum и быстрый верхний переход,
                    // но не был включён в список бокового меню. Держим меню и topbar
                    // синхронизированными, чтобы новый раздел был доступен из обоих мест.
                    menuButton(.photos, badge: nil)
                    menuButton(.profile, badge: nil)
                    menuButton(.settings, badge: nil)
                }
                .padding(.vertical, 8)
            }
        }
        .frame(maxHeight: .infinity)
        .background(Color.legacyMenuBackground.ignoresSafeArea())
        .foregroundStyle(.white)
        .task {
            // Первый UI-pass использовал статические числа из референс-скриншота.
            // Теперь бейджи подтягиваются из OpenVK API и скрываются, если сервер
            // не умеет отдать соответствующий счётчик.
            guard !didLoadBadges else { return }
            didLoadBadges = true
            await loadBadges()
        }
        .onChange(of: isOpen) { opened in
            // При открытии меню мягко обновляем счётчики, чтобы они не зависали
            // после чтения сообщений или изменения списка друзей/групп.
            if opened { Task { await loadBadges() } }
        }
    }

    private func menuButton(_ section: AppSection, badge: String?) -> some View {
        Button {
            if section == .profile { profileReset = UUID() }
            selection = section
            isOpen = false
        } label: {
            HStack(spacing: 16) {
                Image(systemName: section.icon)
                    .font(.system(size: 24, weight: .light))
                    .frame(width: 32)
                    .foregroundStyle(.white.opacity(selection == section ? 0.96 : 0.72))

                Text(section.rawValue)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.white.opacity(selection == section ? 1 : 0.86))

                Spacer()

                if let badge {
                    Text(badge)
                        .font(.system(size: 17, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 27)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 56)
            .background(selection == section ? Color.white.opacity(0.07) : Color.clear)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.045)).frame(height: 1).padding(.leading, 66)
            }
        }
        .buttonStyle(.plain)
    }


    private func loadBadges() async {
        var next = LegacyMenuBadges()

        // Основной вариант: единый метод счётчиков, если он реализован на инстансе.
        if let response: OpenVKResponse<LegacyMenuCounters> = try? await session.client.method("Account.getCounters") {
            next.messages = response.response?.messages
            next.friends = response.response?.friends
            next.groups = response.response?.groups
        }

        // Fallback: если Account.getCounters отсутствует или вернул не все поля,
        // берём total count из соответствующих списочных методов с count=1.
        if next.messages == nil {
            if let response: OpenVKResponse<OVKList<OVKConversation>> = try? await session.client.method("Messages.getConversations", query: ["count": "1"]) {
                next.messages = response.response?.count
            }
        }
        if next.friends == nil {
            if let response: OpenVKResponse<OVKList<OVKUser>> = try? await session.client.method("Friends.get", query: ["count": "1"]) {
                next.friends = response.response?.count
            }
        }
        if next.groups == nil {
            if let response: OpenVKResponse<OVKList<OVKGroup>> = try? await session.client.method("Groups.get", query: ["extended": "0", "count": "1"]) {
                next.groups = response.response?.count
            }
        }

        badges = next
    }
}

/// Состояние бейджей бокового меню. `nil` означает «сервер не отдал значение»,
/// поэтому такой бейдж лучше скрыть, чем показывать фейковое число.
private struct LegacyMenuBadges {
    var messages: Int?
    var friends: Int?
    var groups: Int?

    var messagesText: String? { formatted(messages) }
    var friendsText: String? { formatted(friends) }
    var groupsText: String? { formatted(groups) }

    private func formatted(_ value: Int?) -> String? {
        guard let value, value > 0 else { return nil }
        return value > 999 ? "999+" : String(value)
    }
}

/// Гибкий декодер счётчиков: разные инстансы OpenVK могут назвать одно и то же
/// поле по-разному, например `messages`, `msgs`, `friends`, `groups`.
private struct LegacyMenuCounters: Decodable {
    let messages: Int?
    let friends: Int?
    let groups: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        messages = c.flexibleInt("messages") ?? c.flexibleInt("msgs") ?? c.flexibleInt("dialogs") ?? c.flexibleInt("conversations")
        friends = c.flexibleInt("friends") ?? c.flexibleInt("friend_requests")
        groups = c.flexibleInt("groups") ?? c.flexibleInt("communities")
    }
}

private struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue; self.intValue = nil }
    init?(intValue: Int) { self.stringValue = String(intValue); self.intValue = intValue }
}

private extension KeyedDecodingContainer where Key == AnyCodingKey {
    func flexibleInt(_ name: String) -> Int? {
        guard let key = AnyCodingKey(stringValue: name) else { return nil }
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) { return Int(value) ?? Int(Double(value) ?? 0) }
        return nil
    }
}

extension Color {
    static let legacyBlue = Color(red: 0.365, green: 0.545, blue: 0.741)
    static let legacyMenuBackground = Color(red: 0.196, green: 0.267, blue: 0.341)
    static let legacyBackground = Color(.systemGroupedBackground)
    static let ovkBlue = Color.legacyBlue
}

/// Мини-плеер всегда находится снаружи списков, поэтому остаётся на экране
/// и сохраняет воспроизведение при прокрутке ленты.
struct MiniAudioPlayerView: View {
    @EnvironmentObject private var audioPlayer: AudioPlaybackManager
    @EnvironmentObject private var session: SessionStore
    @AppStorage("ovk.showErrors") private var showErrors = true
    @State private var isAdding = false
    @State private var isAdded = false
    @State private var addMessage: String?
    @State private var isFullScreenPlayerPresented = false

    var body: some View {
        if let audio = audioPlayer.currentAudio {
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    Button { audioPlayer.togglePlayPause() } label: {
                        Image(systemName: audioPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title2)
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(audio.displayTitle)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        if showErrors, let message = audioPlayer.errorText ?? addMessage {
                            Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        } else {
                            Text("\(formatTime(audioPlayer.currentTime)) / \(formatTime(audioPlayer.duration))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    Button { Task { await addCurrentAudioToProfile(audio) } } label: {
                        if isAdding {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                                .font(.title3)
                        }
                    }
                    .disabled(isAdding || isAdded)
                    .buttonStyle(.plain)

                    Button { audioPlayer.stop() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                AudioSeekBar()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .contentShape(Rectangle())
            // Свайп вверх по мини-плееру открывает полноэкранный аудиоплеер в стиле VK App 2.0.
            .gesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        if value.translation.height < -28 { isFullScreenPlayerPresented = true }
                    }
            )
            .onTapGesture { isFullScreenPlayerPresented = true }
            .sheet(isPresented: $isFullScreenPlayerPresented) {
                FullScreenAudioPlayerView(
                    addAction: { Task { await addCurrentAudioToProfile(audio) } },
                    isAdding: isAdding,
                    isAdded: isAdded,
                    addMessage: addMessage
                )
                .environmentObject(audioPlayer)
                .environmentObject(session)
            }
            .onChange(of: audio.stablePlaybackId) { _ in
                isAdded = false
                addMessage = nil
            }
        }
    }

    private func addCurrentAudioToProfile(_ audio: OVKAudio) async {
        guard let audioId = audio.id, let ownerId = audio.ownerId else {
            addMessage = "Нет owner_id/audio_id для добавления."
            return
        }

        isAdding = true
        defer { isAdding = false }

        do {
            let current: OpenVKResponse<OVKList<OVKAudio>> = try await session.client.method("Audio.get", query: ["count": "200"])
            let existingKeys = Set((current.response?.items ?? []).map(\.mediaKey))
            guard !existingKeys.contains(audio.mediaKey) else {
                isAdded = true
                addMessage = "Уже в моих аудио"
                return
            }

            let _: OpenVKResponse<OVKFlexibleResult> = try await session.client.method(
                "Audio.add",
                query: ["owner_id": "\(ownerId)", "audio_id": "\(audioId)"]
            )
            isAdded = true
            addMessage = "Добавлено в мои аудио"
        } catch {
            addMessage = OpenVKError.describe(error)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let value = Int(seconds.rounded())
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}


/// Кнопка управления треком в полноэкранном плеере.
/// Одиночный тап вызывает `tapAction` — переход к предыдущему/следующему треку.
/// Удержание запускает повторяющуюся `holdAction` — перемотку внутри текущего трека.
struct AudioTransportButton: View {
    let systemName: String
    let tapAction: () -> Void
    let holdAction: () -> Void

    @State private var holdTimer: Timer?
    @State private var holdStartedAt: Date?
    @State private var hasTriggeredHold = false

    var body: some View {
        Image(systemName: systemName)
            .contentShape(Rectangle())
            // Используем DragGesture вместо комбинации tap + longPress.
            // Так одиночное нажатие гарантированно переключает трек,
            // а удержание не превращается в дополнительную перемотку/тап при отпускании.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in startPressIfNeeded() }
                    .onEnded { _ in finishPress() }
            )
    }

    private func startPressIfNeeded() {
        guard holdStartedAt == nil else { return }
        holdStartedAt = Date()
        hasTriggeredHold = false

        // Через 0.35 секунды считаем жест удержанием и начинаем повторять holdAction.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard holdStartedAt != nil else { return }
            hasTriggeredHold = true
            holdAction()
            holdTimer?.invalidate()
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: true) { _ in
                holdAction()
            }
        }
    }

    private func finishPress() {
        holdTimer?.invalidate()
        holdTimer = nil
        holdStartedAt = nil

        // Если удержание не успело начаться, это обычный тап — переключаем трек.
        if !hasTriggeredHold { tapAction() }
        hasTriggeredHold = false
    }
}

/// Полноэкранный аудиоплеер. Открывается свайпом вверх по нижнему мини-плееру.
/// Внешне повторяет концепт старого VK iOS: крупная обложка/заглушка, таймлайн,
/// кнопки режима, название трека и крупные кнопки управления.
struct FullScreenAudioPlayerView: View {
    @EnvironmentObject private var audioPlayer: AudioPlaybackManager
    @Environment(\.dismiss) private var dismiss

    let addAction: () -> Void
    let isAdding: Bool
    let isAdded: Bool
    let addMessage: String?

    @State private var volumeValue: Double = 0.65

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                topBar

                if let audio = audioPlayer.currentAudio {
                    VStack(spacing: 12) {
                        artwork(for: audio)
                            .frame(maxWidth: .infinity)
                            .frame(height: 250)
                            .background(Color(.systemGray5))

                        fullSeekBar
                            .padding(.horizontal, 20)

                        HStack(spacing: 42) {
                            Button { audioPlayer.cycleRepeatMode() } label: {
                                repeatIcon
                            }
                            Button(action: addAction) {
                                if isAdding { ProgressView().controlSize(.small) }
                                else { Image(systemName: isAdded ? "checkmark" : "plus") }
                            }
                            .disabled(isAdding || isAdded)
                            Button { audioPlayer.toggleMute() } label: {
                                Image(systemName: audioPlayer.isMuted ? "speaker.slash" : "speaker.wave.2")
                            }
                            Button { audioPlayer.toggleShuffle() } label: {
                                Image(systemName: "shuffle")
                                    .foregroundStyle(audioPlayer.shuffleEnabled ? Color.ovkBlue : Color.secondary)
                            }
                        }
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .padding(.top, 4)

                        VStack(spacing: 3) {
                            Text(audio.title?.isEmpty == false ? audio.title! : "Аудиозапись")
                                .font(.headline)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                            Text(audio.artist?.isEmpty == false ? audio.artist! : "Неизвестный исполнитель")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                            if let addMessage, !addMessage.isEmpty {
                                Text(addMessage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .padding(.top, 3)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 2)

                        HStack(spacing: 36) {
                            AudioTransportButton(
                                systemName: "backward.fill",
                                tapAction: { audioPlayer.playPrevious() },
                                holdAction: { audioPlayer.seekBy(-5) }
                            )
                            Button { audioPlayer.togglePlayPause() } label: {
                                Image(systemName: audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 34, weight: .bold))
                            }
                            AudioTransportButton(
                                systemName: "forward.fill",
                                tapAction: { audioPlayer.playNext() },
                                holdAction: { audioPlayer.seekBy(5) }
                            )
                        }
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.primary)
                        .buttonStyle(.plain)
                        .padding(.top, 8)

                        HStack(spacing: 8) {
                            Button { audioPlayer.toggleMute() } label: {
                                Image(systemName: audioPlayer.isMuted ? "speaker.slash.fill" : "speaker.fill")
                                    .font(.caption)
                                    .foregroundStyle(audioPlayer.isMuted ? Color.ovkBlue : Color.secondary)
                            }
                            .buttonStyle(.plain)

                            Slider(value: $volumeValue, in: 0...1) { editing in
                                // AVPlayer.volume меняется сразу, системную громкость iOS без MPVolumeView менять нельзя.
                                if !editing { audioPlayer.setVolume(Float(volumeValue)) }
                            }
                            .onChange(of: volumeValue) { audioPlayer.setVolume(Float($0)) }
                            .onAppear { volumeValue = Double(audioPlayer.volume) }

                            Button { audioPlayer.toggleMute() } label: {
                                Image(systemName: audioPlayer.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.caption)
                                    .foregroundStyle(audioPlayer.isMuted ? Color.ovkBlue : Color.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 36)
                        .padding(.top, 6)

                        Spacer(minLength: 10)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Нет активного трека")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color(.systemBackground))
            .navigationBarHidden(true)
        }
    }


    private var repeatIcon: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "repeat")
                .foregroundStyle(audioPlayer.repeatMode == .none ? Color.secondary : Color.ovkBlue)
            if audioPlayer.repeatMode == .one {
                Text("1")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 12, height: 12)
                    .background(Color.ovkBlue)
                    .clipShape(Circle())
                    .offset(x: 7, y: -7)
            }
        }
        .accessibilityLabel(audioPlayer.repeatMode == .one ? "Повтор одного трека" : audioPlayer.repeatMode == .all ? "Повтор очереди" : "Повтор выключен")
    }

    private var topBar: some View {
        HStack {
            Button("Готово") { dismiss() }
                .font(.system(size: 17))
            Spacer()
            Text(audioPlayer.queuePositionText)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            // Невидимый элемент выравнивает заголовок по центру как в старом UINavigationBar.
            Text("Готово").opacity(0)
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(Color(.systemBackground))
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private func artwork(for audio: OVKAudio) -> some View {
        if let url = audio.artworkURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                artworkPlaceholder
            }
        } else {
            artworkPlaceholder
        }
    }

    private var artworkPlaceholder: some View {
        ZStack {
            Color(.systemGray5)
            Image(systemName: "music.note")
                .font(.system(size: 76, weight: .regular))
                .foregroundStyle(.white)
        }
    }

    private var fullSeekBar: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(
                get: { audioPlayer.currentTime },
                set: { audioPlayer.seek(to: $0) }
            ), in: 0...max(audioPlayer.duration, 1))
            HStack {
                Text(formatTime(audioPlayer.currentTime))
                Spacer()
                Text("-" + formatTime(max(audioPlayer.duration - audioPlayer.currentTime, 0)))
            }
            .font(.caption2)
            .foregroundStyle(.primary)
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let value = Int(seconds.rounded())
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

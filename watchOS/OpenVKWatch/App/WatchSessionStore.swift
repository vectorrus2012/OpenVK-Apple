// OpenVK for Apple Watch
// Файл: WatchSessionStore.swift
// Назначение: авторизация, текущий пользователь и общие ошибки watchOS-приложения.

import Foundation
import Combine

@MainActor
final class WatchSessionStore: ObservableObject {
    @Published private(set) var server: String
    @Published var useHTTPS: Bool
    @Published private(set) var usePhoneRelay = true
    @Published private(set) var showingSavedData = false
    private var phone: WatchRelaySessionSnapshot?
    private var generation = UUID()
    private let defaults = UserDefaults.standard
    private var profileKey: String { usePhoneRelay ? "ovk.watch.phoneUser" : "ovk.watch.localUser" }
    private var scope: String? {
        guard let id = currentUser?.id, id > 0 else { return nil }
        return "\(usePhoneRelay ? phone?.sessionID ?? "relay" : "local")|\(server.lowercased())|\(useHTTPS)|\(id)"
    }
    @Published private(set) var token: String?
    // Передаём подтверждённые правки только экранам этого сеанса.
    let wallEvents = PassthroughSubject<WallEvent, Never>()
    var pendingWallActions = Set<WallTarget>()
    @Published var currentUser: OVKUser?
    @Published var isLoading = false
    @Published private(set) var isCheckingPhone = false
    @Published private(set) var phoneRelayAuthorized = false
    @Published private(set) var phoneRelayMessage = "Связь с iPhone ещё не проверена."
    @Published var errorText: String? {
        didSet {
            if errorText != nil && !Self.shouldShowErrors {
                errorText = nil
            }
        }
    }

    private let keychainService = "OpenVKWatch"
    private let tokenAccount = "access_token"

    init() {
        server = UserDefaults.standard.string(forKey: "ovk.watch.server") ?? "api.openvk.org"
        useHTTPS = UserDefaults.standard.object(forKey: "ovk.watch.useHTTPS") as? Bool ?? true
        token = WatchKeychainStore.read(service: keychainService, account: tokenAccount)
        usePhoneRelay = UserDefaults.standard.object(forKey: "ovk.watch.usePhoneRelay") as? Bool ?? (token == nil)
        restore()
        WatchPhoneRelay.shared.activate()
    }

    private func restore() {
        defaults.set(usePhoneRelay, forKey: "ovk.watch.usePhoneRelay")
        phone = defaults.data(forKey: "ovk.watch.phone").flatMap {
            try? JSONDecoder().decode(WatchRelaySessionSnapshot.self, from: $0)
        }
        let activePhone = usePhoneRelay ? phone : nil
        server = activePhone?.server ?? defaults.string(forKey: "ovk.watch.server") ?? "api.openvk.org"
        useHTTPS = activePhone?.useHTTPS ?? defaults.object(forKey: "ovk.watch.useHTTPS") as? Bool ?? true
        currentUser = defaults.data(forKey: profileKey).flatMap { try? JSONDecoder().decode(OVKUser.self, from: $0) }
        showingSavedData = currentUser != nil
    }

    func switchConnection(toPhone: Bool) {
        guard toPhone != usePhoneRelay else { return }
        generation = UUID()
        isCheckingPhone = false
        phoneRelayAuthorized = false
        errorText = nil
        usePhoneRelay = toPhone
        restore()
    }

    var isAuthorized: Bool {
        usePhoneRelay ? phoneRelayAuthorized : token?.isEmpty == false
    }

    // Офлайн-доступ не выдаёт токен и не подтверждает авторизацию на сервере.
    var canBrowse: Bool {
        isAuthorized || (usePhoneRelay && phone?.isAuthorized == true && currentUser != nil)
    }

    var client: OpenVKWatchClient {
        let local = defaults.data(forKey: "ovk.watch.localUser").flatMap {
            try? JSONDecoder().decode(OVKUser.self, from: $0)
        }
        let matches = local != nil && local?.id == currentUser?.id
            && server == defaults.string(forKey: "ovk.watch.server")
            && useHTTPS == defaults.bool(forKey: "ovk.watch.useHTTPS")
        let identity = generation
        return OpenVKWatchClient(
            server: server, useHTTPS: useHTTPS, accessToken: !usePhoneRelay || matches ? token : nil,
            viaPhone: usePhoneRelay, relayID: usePhoneRelay ? phone?.sessionID : nil, cacheScope: scope,
            reportSavedData: { [weak self] value in
                guard let self, self.generation == identity else { return }
                self.showingSavedData = value
            }
        )
    }

    func refresh() async {
        if usePhoneRelay { await refreshPhoneSession() }
        else { await loadCurrentUser() }
    }

    private func remember(_ user: OVKUser) {
        currentUser = user
        defaults.set(try? JSONEncoder().encode(user), forKey: profileKey)
    }

    func signIn(
        server rawServer: String,
        username: String,
        password: String,
        code: String?
    ) async {
        let normalizedServer = Self.normalizeServer(rawServer)
        guard !normalizedServer.isEmpty else {
            errorText = "Укажите адрес OpenVK-инстанса."
            return
        }
        guard !username.isEmpty, !password.isEmpty else {
            errorText = "Введите логин и пароль."
            return
        }

        let identity = generation
        isLoading = true
        errorText = nil
        defer { isLoading = false }

        do {
            let authorization = try await OpenVKWatchClient(
                server: normalizedServer,
                useHTTPS: useHTTPS,
                accessToken: nil
            ).authorize(username: username, password: password, code: code)
            guard generation == identity, !usePhoneRelay else { return }
            currentUser = nil
            defaults.removeObject(forKey: profileKey)
            defaults.set(useHTTPS, forKey: "ovk.watch.useHTTPS")
            server = normalizedServer
            token = authorization.accessToken
            UserDefaults.standard.set(normalizedServer, forKey: "ovk.watch.server")
            WatchKeychainStore.save(
                authorization.accessToken,
                service: keychainService,
                account: tokenAccount
            )
            await loadCurrentUser()
        } catch {
            errorText = OpenVKWatchError.describe(error)
        }
    }

    func loadCurrentUser() async {
        guard canBrowse else { return }
        let identity = generation
        do {
            let result: OpenVKResponse<[OVKUser]> = try await client.method(
                "Users.get",
                query: ["fields": "photo_200,screen_name,status"]
            )
            guard generation == identity, let user = result.response?.first else { return }
            remember(user)
        } catch {
            errorText = OpenVKWatchError.describe(error)
        }
    }

    /// Получает состояние iOS-сессии без передачи access_token на часы.
    /// Если iPhone авторизован, дальнейшие client.method автоматически пойдут
    /// через WatchConnectivity и VPN телефона.
    func refreshPhoneSession() async {
        guard usePhoneRelay, !isCheckingPhone else { return }
        let identity = generation
        isCheckingPhone = true
        defer { if generation == identity { isCheckingPhone = false } }
        do {
            let reply = try await WatchPhoneRelay.shared.send(
                WatchRelayRequest(action: .session)
            )
            guard generation == identity, !Task.isCancelled else { return }
            guard reply.success, let snapshot = reply.session else {
                throw WatchPhoneRelayError.unavailable(
                    reply.errorMessage ?? "iPhone не вернул состояние OpenVK."
                )
            }

            if !snapshot.isAuthorized || snapshot != phone {
                currentUser = nil
                defaults.removeObject(forKey: profileKey)
            }
            phone = snapshot
            defaults.set(try? JSONEncoder().encode(snapshot), forKey: "ovk.watch.phone")
            server = snapshot.server
            useHTTPS = snapshot.useHTTPS
            phoneRelayAuthorized = snapshot.isAuthorized
            phoneRelayMessage = snapshot.isAuthorized
                ? "Подключено к OpenVK на iPhone."
                : "Откройте OpenVK на iPhone и войдите в аккаунт."

            if let payload = reply.payload,
               let profile = try? JSONDecoder.openVK.decode(
                   OpenVKResponse<[OVKUser]>.self,
                   from: payload
               ) {
                if let user = profile.response?.first { remember(user) }
            }
            showingSavedData = snapshot.isAuthorized && reply.payload == nil && currentUser != nil
            if snapshot.isAuthorized && currentUser == nil { await loadCurrentUser() }
        } catch {
            guard generation == identity else { return }
            phoneRelayAuthorized = false
            showingSavedData = currentUser != nil
            phoneRelayMessage = OpenVKWatchError.describe(error)
        }
    }

    func signOut() {
        generation = UUID()
        isCheckingPhone = false
        phone = nil
        ["ovk.watch.phone", "ovk.watch.phoneUser", "ovk.watch.localUser"].forEach {
            defaults.removeObject(forKey: $0)
        }
        WatchReadCache.clear()
        showingSavedData = false
        WatchKeychainStore.delete(service: keychainService, account: tokenAccount)
        token = nil
        phoneRelayAuthorized = false
        currentUser = nil
        errorText = nil
    }

    func clearVisibleError() {
        errorText = nil
    }

    static func normalizeServer(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        result = result.replacingOccurrences(of: "https://", with: "")
        result = result.replacingOccurrences(of: "http://", with: "")
        if let slash = result.firstIndex(of: "/") {
            result = String(result[..<slash])
        }
        return result
    }

    private static var shouldShowErrors: Bool {
        UserDefaults.standard.object(forKey: "ovk.watch.showErrors") as? Bool ?? true
    }
}

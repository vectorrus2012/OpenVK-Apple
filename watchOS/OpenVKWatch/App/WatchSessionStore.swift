// OpenVK for Apple Watch
// Файл: WatchSessionStore.swift
// Назначение: авторизация, текущий пользователь и общие ошибки watchOS-приложения.

import Foundation

@MainActor
final class WatchSessionStore: ObservableObject {
    @Published var server: String
    @Published var useHTTPS: Bool {
        didSet { UserDefaults.standard.set(useHTTPS, forKey: "ovk.watch.useHTTPS") }
    }
    @Published private(set) var token: String?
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
        WatchPhoneRelay.shared.activate()
    }

    var isAuthorized: Bool {
        let relayEnabled =
            UserDefaults.standard.object(forKey: "ovk.watch.usePhoneRelay") as? Bool ?? true
        return (token?.isEmpty == false || (relayEnabled && phoneRelayAuthorized))
            && !server.isEmpty
    }

    var client: OpenVKWatchClient {
        OpenVKWatchClient(server: server, useHTTPS: useHTTPS, accessToken: token)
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

        isLoading = true
        errorText = nil
        defer { isLoading = false }

        do {
            let authorization = try await OpenVKWatchClient(
                server: normalizedServer,
                useHTTPS: useHTTPS,
                accessToken: nil
            ).authorize(username: username, password: password, code: code)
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
        guard isAuthorized else { return }
        do {
            let result: OpenVKResponse<[OVKUser]> = try await client.method(
                "Users.get",
                query: ["fields": "photo_200,screen_name,status"]
            )
            currentUser = result.response?.first
        } catch {
            errorText = OpenVKWatchError.describe(error)
        }
    }

    /// Получает состояние iOS-сессии без передачи access_token на часы.
    /// Если iPhone авторизован, дальнейшие client.method автоматически пойдут
    /// через WatchConnectivity и VPN телефона.
    func refreshPhoneSession() async {
        let relayEnabled =
            UserDefaults.standard.object(forKey: "ovk.watch.usePhoneRelay") as? Bool ?? true
        guard relayEnabled else {
            phoneRelayAuthorized = false
            phoneRelayMessage = "Режим через iPhone выключен."
            return
        }

        isCheckingPhone = true
        defer { isCheckingPhone = false }
        do {
            let reply = try await WatchPhoneRelay.shared.send(
                WatchRelayRequest(action: .session)
            )
            guard reply.success, let snapshot = reply.session else {
                throw WatchPhoneRelayError.unavailable(
                    reply.errorMessage ?? "iPhone не вернул состояние OpenVK."
                )
            }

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
                currentUser = profile.response?.first
            }
        } catch {
            phoneRelayAuthorized = false
            phoneRelayMessage = OpenVKWatchError.describe(error)
        }
    }

    func signOut() {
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

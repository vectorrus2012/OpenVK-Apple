// OpenVK iOS 2.0
// Файл: SessionStore.swift
// Назначение: состояние авторизации, текущий пользователь, адрес API и сетевые проверки.

import Foundation
import Combine
import SwiftUI

@MainActor
final class SessionStore: ObservableObject {
    @Published var server: String = UserDefaults.standard.string(forKey: "ovk.server") ?? "api.openvk.org"
    @Published var useHTTPS: Bool = UserDefaults.standard.object(forKey: "ovk.useHTTPS") as? Bool ?? true
    @Published var token: String? = KeychainStore.read(service: "OpenVK", account: "access_token")
    // Передаём подтверждённые правки только экранам этого сеанса.
    let wallEvents = PassthroughSubject<WallEvent, Never>()
    var pendingWallActions = Set<WallTarget>()
    @Published var currentUser: OVKUser?
    @Published var isLoading = false
    @Published var errorText: String? {
        didSet {
            // Большинство экранов пишет ошибку прямо в SessionStore. Отсекаем её
            // здесь, чтобы выключенная настройка работала и для фоновых запросов.
            if errorText != nil && !Self.shouldShowErrors { errorText = nil }
        }
    }
    let connectivity = ConnectivityMonitor.shared

    var isAuthorized: Bool { token?.isEmpty == false && server.isEmpty == false }

    var client: OpenVKClient {
        OpenVKClient(server: server, useHTTPS: useHTTPS, accessToken: token)
    }

    private static var shouldShowErrors: Bool {
        UserDefaults.standard.object(forKey: "ovk.showErrors") as? Bool ?? true
    }

    func signIn(server: String, username: String, password: String, code: String?) async {
        let normalizedServer = Self.normalizeServer(server)

        guard !normalizedServer.isEmpty else {
            errorText = "Укажите адрес сервера OpenVK. Например: api.openvk.org"
            return
        }

        guard connectivity.isConnected else {
            errorText = "Нет подключения к интернету. Проверьте Wi‑Fi или мобильную сеть."
            return
        }

        isLoading = true
        errorText = nil
        defer { isLoading = false }

        do {
            // Не блокируем вход отдельным HEAD/GET к корню сервера: на iOS такие preflight-запросы
            // часто таймаутятся из-за редиректов, TLS или прокси, хотя `/token` отвечает нормально.
            // Сам запрос авторизации ниже уже является реальной проверкой доступности API.
            let auth = try await OpenVKClient(server: normalizedServer, useHTTPS: useHTTPS, accessToken: nil).authorize(username: username, password: password, code: code)
            self.server = normalizedServer
            UserDefaults.standard.set(UUID().uuidString, forKey: "ovk.relaySessionID")
            self.token = auth.accessToken
            UserDefaults.standard.set(normalizedServer, forKey: "ovk.server")
            UserDefaults.standard.set(useHTTPS, forKey: "ovk.useHTTPS")
            KeychainStore.save(auth.accessToken, service: "OpenVK", account: "access_token")
            await loadCurrentUser()
        } catch {
            errorText = Self.describeConnectionError(error)
        }
    }

    func testConnection(server: String) async {
        let normalizedServer = Self.normalizeServer(server)

        guard !normalizedServer.isEmpty else {
            errorText = "Укажите адрес сервера OpenVK. Например: api.openvk.org"
            return
        }

        guard connectivity.isConnected else {
            errorText = "Нет подключения к интернету. Проверьте Wi‑Fi или мобильную сеть."
            return
        }

        isLoading = true
        errorText = nil
        defer { isLoading = false }

        do {
            try await Self.checkServerAvailability(server: normalizedServer, useHTTPS: useHTTPS)
            errorText = "Подключение к \(normalizedServer) успешно проверено."
        } catch {
            errorText = Self.describeConnectionError(error)
        }
    }

    func loadCurrentUser() async {
        guard isAuthorized else { return }
        do {
            let response: OpenVKResponse<[OVKUser]> = try await client.method("Users.get", query: ["fields": "photo_200,screen_name,status"])
            currentUser = response.response?.first
        } catch {
            errorText = OpenVKError.describe(error)
        }
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: "ovk.relaySessionID")
        token = nil
        currentUser = nil
        KeychainStore.delete(service: "OpenVK", account: "access_token")
    }

    private static func checkServerAvailability(server: String, useHTTPS: Bool) async throws {
        let scheme = useHTTPS ? "https" : "http"

        // Проверяем не главную страницу, а `/token`: это ближе к реальному API и обычно быстрее,
        // чем загрузка HTML-страницы OpenVK. HTTP 400/401 здесь допустим: главное, что сервер ответил.
        guard let tokenURL = URL(string: "\(scheme)://\(server)/token") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: tokenURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("OpenVK Legacy/1.2.219 (iOS; SwiftUI)", forHTTPHeaderField: "User-Agent")

        do {
            _ = try await OpenVKNetwork.apiSession.data(for: request)
        } catch {
            guard let rootURL = URL(string: "\(scheme)://\(server)/") else { throw error }
            var fallback = URLRequest(url: rootURL)
            fallback.httpMethod = "GET"
            fallback.timeoutInterval = 12
            fallback.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            fallback.setValue("OpenVK Legacy/1.2.219 (iOS; SwiftUI)", forHTTPHeaderField: "User-Agent")
            _ = try await OpenVKNetwork.apiSession.data(for: fallback)
        }
    }

    private static func describeConnectionError(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "Нет подключения к интернету. Проверьте Wi‑Fi или мобильную сеть."
            case .cannotFindHost, .dnsLookupFailed:
                return "Не удалось найти сервер. Проверьте адрес инстанса OpenVK."
            case .cannotConnectToHost, .timedOut:
                return "Сервер долго не отвечает на iOS-запрос. Проверьте HTTPS/HTTP, DNS/VPN/IPv6 или повторите позже."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid:
                return "Ошибка HTTPS/TLS. Попробуйте включить/выключить HTTPS или проверьте сертификат сервера."
            case .unsupportedURL, .badURL:
                return "Неверный адрес сервера. Введите, например: api.openvk.org"
            default:
                break
            }
        }
        return OpenVKError.describe(error)
    }

    private static func normalizeServer(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let host = url.host {
            return host
        }
        return trimmed
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

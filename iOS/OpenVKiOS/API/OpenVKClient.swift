// OpenVK iOS 2.0
// Файл: OpenVKClient.swift
// Назначение: низкоуровневый клиент OpenVK API: /token и /method/<name>.

import Foundation

struct OpenVKClient {
    let server: String
    let useHTTPS: Bool
    let accessToken: String?

    private var scheme: String { useHTTPS ? "https" : "http" }

    func authorize(username: String, password: String, code: String?) async throws -> OVKAuthorization {
        var components = URLComponents()
        components.scheme = scheme
        components.host = server
        components.path = "/token"
        var items = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "grant_type", value: "password"),
            URLQueryItem(name: "client_name", value: "openvk_legacy_android"),
            URLQueryItem(name: "2fa_supported", value: "1")
        ]
        if let code, !code.isEmpty { items.append(URLQueryItem(name: "code", value: code)) }
        components.queryItems = items
        guard let url = components.url else { throw OpenVKError.invalidURL }
        return try await request(url)
    }

    func method<T: Decodable>(_ name: String, query: [String: String] = [:]) async throws -> OpenVKResponse<T> {
        guard let accessToken, !accessToken.isEmpty else { throw OpenVKError.missingToken }
        var components = URLComponents()
        components.scheme = scheme
        components.host = server
        components.path = "/method/\(name)"
        var items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        items.append(URLQueryItem(name: "access_token", value: accessToken))
        components.queryItems = items
        guard let url = components.url else { throw OpenVKError.invalidURL }
        return try await request(url)
    }

    /// POST-вариант для изменяющих методов вроде Wall.post.
    /// Form-encoding корректно передаёт длинный многострочный текст и Unicode.
    func postMethod<T: Decodable>(_ name: String, form: [String: String] = [:]) async throws -> OpenVKResponse<T> {
        guard let accessToken, !accessToken.isEmpty else { throw OpenVKError.missingToken }
        var components = URLComponents()
        components.scheme = scheme
        components.host = server
        components.path = "/method/\(name)"
        guard let url = components.url else { throw OpenVKError.invalidURL }

        var formComponents = URLComponents()
        formComponents.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "access_token", value: accessToken)]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = formComponents.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        return try await requestAPI(request)
    }

    /// Выполняет метод для Apple Watch и возвращает исходный JSON без повторного
    /// кодирования моделей. Токен добавляется только на iPhone и никогда не
    /// передаётся через WatchConnectivity.
    func relayData(
        for name: String,
        parameters: [String: String],
        usePOST: Bool
    ) async throws -> Data {
        guard let accessToken, !accessToken.isEmpty else {
            throw OpenVKError.missingToken
        }

        var components = URLComponents()
        components.scheme = scheme
        components.host = server
        components.path = "/method/\(name)"
        guard let url = components.url else { throw OpenVKError.invalidURL }

        var request: URLRequest
        if usePOST {
            var formComponents = URLComponents()
            formComponents.queryItems = parameters.map {
                URLQueryItem(name: $0.key, value: $0.value)
            } + [URLQueryItem(name: "access_token", value: accessToken)]
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = formComponents.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
            request.setValue(
                "application/x-www-form-urlencoded; charset=utf-8",
                forHTTPHeaderField: "Content-Type"
            )
        } else {
            components.queryItems = parameters.map {
                URLQueryItem(name: $0.key, value: $0.value)
            } + [URLQueryItem(name: "access_token", value: accessToken)]
            guard let queryURL = components.url else { throw OpenVKError.invalidURL }
            request = URLRequest(url: queryURL)
        }

        request.timeoutInterval = 45
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("OpenVK Watch Relay/1.0 (iPhone)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        return try await OpenVKNetwork.runWithOneRetry(allowRetry: request.httpMethod != "POST") {
            let (data, response) = try await OpenVKNetwork.apiSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw OpenVKError.invalidResponse
            }
            // JSON с ошибкой API возвращаем часам без изменений: watchOS-клиент
            // покажет тот же error_code/error_msg, что и iOS-клиент.
            if !(200...299).contains(http.statusCode),
               (try? JSONDecoder.ovk.decode(OpenVKErrorEnvelope.self, from: data))?.error == nil {
                throw OpenVKError.http(http.statusCode)
            }
            return data
        }
    }

    private func request<T: Decodable>(_ url: URL) async throws -> T {
        try await requestAPI(URLRequest(url: url))
    }

    private func requestAPI<T: Decodable>(_ baseRequest: URLRequest) async throws -> T {
        var request = baseRequest
        request.timeoutInterval = 45
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("OpenVK Legacy/1.2.219 (iOS; SwiftUI)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // На iOS один и тот же OpenVK-инстанс может отвечать медленнее, чем в браузере на Mac:
        // DNS/IPv6/TLS и переключение Wi‑Fi ⇄ LTE обрабатываются строже. Поэтому API-запросы
        // выполняются через отдельную URLSession с waitsForConnectivity и одним мягким retry.
        return try await OpenVKNetwork.runWithOneRetry(allowRetry: request.httpMethod != "POST") {
            let (data, response) = try await OpenVKNetwork.apiSession.data(for: request)
            return try decodeResponse(data: data, response: response)
        }
    }

    private func decodeResponse<T: Decodable>(data: Data, response: URLResponse) throws -> T {
        guard let http = response as? HTTPURLResponse else { throw OpenVKError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            if let apiError = try? JSONDecoder.ovk.decode(OpenVKErrorEnvelope.self, from: data) {
                throw OpenVKError.api(apiError.error)
            }
            throw OpenVKError.http(http.statusCode)
        }
        if let apiError = try? JSONDecoder.ovk.decode(OpenVKErrorEnvelope.self, from: data), apiError.error != nil {
            throw OpenVKError.api(apiError.error)
        }
        do {
            return try JSONDecoder.ovk.decode(T.self, from: data)
        } catch let decodingError as DecodingError {
            let body = String(data: data.prefix(700), encoding: .utf8) ?? "<binary response>"
            throw OpenVKError.decoding("\(decodingError.readableDescription). Фрагмент ответа: \(body)")
        } catch {
            let body = String(data: data.prefix(700), encoding: .utf8) ?? "<binary response>"
            if body.trimmingCharacters(in: .whitespacesAndNewlines).first != "{" {
                throw OpenVKError.serverText(body)
            }
            throw error
        }
    }
}

/// Общие сетевые настройки приложения.
///
/// Важно не использовать везде `URLSession.shared`: на iOS у него короткие стандартные
/// таймауты и нет явного `waitsForConnectivity`. В результате запрос может падать
/// `The request timed out`, хотя в браузере на Mac та же страница уже открылась.
enum OpenVKNetwork {
    static let apiSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 120
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        if #available(iOS 11.0, *) {
            configuration.multipathServiceType = .handover
        }
        return URLSession(configuration: configuration)
    }()

    static let mediaSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 60 * 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        if #available(iOS 11.0, *) {
            configuration.multipathServiceType = .handover
        }
        return URLSession(configuration: configuration)
    }()

    static func runWithOneRetry<T>(allowRetry: Bool = true, _ operation: @escaping () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            // Сервер мог сохранить комментарий до потери ответа. Повтор POST создаст дубль.
            guard allowRetry, isRetryable(error) else { throw error }
            try? await Task.sleep(nanoseconds: 700_000_000)
            return try await operation()
        }
    }

    static func isRetryable(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }
}


extension JSONDecoder {
    static var ovk: JSONDecoder {
        let decoder = JSONDecoder()
        // В моделях ниже почти везде заданы явные CodingKeys.
        // useDefaultKeys важен: с .convertFromSnakeCase Swift иногда не сопоставляет
        // owner_id/aid/video_id с кастомными CodingKeys, из-за чего ownerId становился nil.
        decoder.keyDecodingStrategy = .useDefaultKeys
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

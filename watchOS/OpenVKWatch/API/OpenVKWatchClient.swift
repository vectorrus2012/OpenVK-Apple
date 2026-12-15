// OpenVK for Apple Watch
// Файл: OpenVKWatchClient.swift
// Назначение: сетевой клиент /token и /method, адаптированный для watchOS.

import Foundation
import CryptoKit

struct OpenVKWatchClient {
    let server: String
    let useHTTPS: Bool
    let accessToken: String?
    var viaPhone = false
    var relayID: String?
    var cacheScope: String?
    var reportSavedData: (@MainActor (Bool) -> Void)?

    private var scheme: String { useHTTPS ? "https" : "http" }

    func authorize(username: String, password: String, code: String?) async throws -> OVKAuthorization {
        var components = URLComponents()
        components.scheme = scheme
        components.host = server
        components.path = "/token"
        components.queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "grant_type", value: "password"),
            URLQueryItem(name: "client_name", value: "openvk_legacy_android"),
            URLQueryItem(name: "2fa_supported", value: "1")
        ] + ((code?.isEmpty == false) ? [URLQueryItem(name: "code", value: code)] : [])
        guard let url = components.url else { throw OpenVKWatchError.invalidURL }
        return try await perform(URLRequest(url: url))
    }

    func method<T: Decodable>(
        _ name: String,
        query: [String: String] = [:]
    ) async throws -> OpenVKResponse<T> {
        let key = WatchReadCache.key(scope: cacheScope, method: name, query: query)
        // Пока телефон недоступен, открываем сохранённый раздел сразу, без
        // ожидания таймаута WatchConnectivity. Запись всегда требует связи.
        if viaPhone, let key, !WatchPhoneRelay.shared.isReachable,
           let saved: OpenVKResponse<T> = cached(key) {
            await reportSavedData?(true)
            return saved
        }
        let data: Data
        do {
            if viaPhone {
                do {
                    data = try await relayData(name, parameters: query, usePOST: false)
                } catch {
                    // Прямой резерв только для чтения и подтверждённого совпадения аккаунтов.
                    guard key != nil, accessToken != nil, error is WatchPhoneRelayError,
                          UserDefaults.standard.object(forKey: "ovk.watch.directFallback") as? Bool ?? true
                    else { throw error }
                    data = try await directData(name, query: query)
                }
            } else {
                data = try await directData(name, query: query)
            }
        } catch {
            guard !Task.isCancelled, error is URLError || error is WatchPhoneRelayError,
                  let key, let saved: OpenVKResponse<T> = cached(key) else { throw error }
            await reportSavedData?(true)
            return saved
        }
        let result: OpenVKResponse<T> = try decodePayload(data)
        if let key, result.response != nil {
            WatchReadCache.store(data, key: key)
            await reportSavedData?(false)
        }
        return result
    }

    private func cached<T: Decodable>(_ key: String) -> OpenVKResponse<T>? {
        guard let data = WatchReadCache.read(key) else { return nil }
        return try? decodePayload(data)
    }

    private func directData(_ name: String, query: [String: String]) async throws -> Data {
        guard let accessToken, !accessToken.isEmpty else {
            throw OpenVKWatchError.missingToken
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = server
        components.path = "/method/\(name)"
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "access_token", value: accessToken)]
        guard let url = components.url else { throw OpenVKWatchError.invalidURL }
        return try await performData(URLRequest(url: url))
    }

    func postMethod<T: Decodable>(
        _ name: String,
        form: [String: String] = [:]
    ) async throws -> OpenVKResponse<T> {
        if viaPhone {
            // Не повторяем отправку после таймаута, иначе возможны дубли.
            return try decodePayload(await relayData(name, parameters: form, usePOST: true))
        }
        guard let accessToken, !accessToken.isEmpty else {
            throw OpenVKWatchError.missingToken
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = server
        components.path = "/method/\(name)"
        guard let url = components.url else { throw OpenVKWatchError.invalidURL }

        var bodyComponents = URLComponents()
        bodyComponents.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "access_token", value: accessToken)]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = bodyComponents.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        request.setValue(
            "application/x-www-form-urlencoded; charset=utf-8",
            forHTTPHeaderField: "Content-Type"
        )
        return try await perform(request)
    }

    private func relayData(
        _ name: String,
        parameters: [String: String],
        usePOST: Bool
    ) async throws -> Data {
        var request = WatchRelayRequest(
            action: .apiMethod,
            method: name,
            parameters: parameters,
            usePOST: usePOST
        )
        request.sessionID = relayID
        let reply = try await WatchPhoneRelay.shared.send(request)
        guard reply.success else {
            if reply.transportFailure == false {
                throw OpenVKWatchError.serverText(reply.errorMessage ?? "iPhone отклонил запрос.")
            }
            throw WatchPhoneRelayError.unavailable(
                reply.errorMessage ?? "iPhone не смог выполнить запрос."
            )
        }
        guard let payload = reply.payload else {
            throw WatchPhoneRelayError.invalidReply
        }
        return payload
    }

    private func perform<T: Decodable>(_ baseRequest: URLRequest) async throws -> T {
        try decodePayload(await performData(baseRequest))
    }

    private func performData(_ baseRequest: URLRequest) async throws -> Data {
        var request = baseRequest
        request.timeoutInterval = 35
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("OpenVK Watch/1.0 (watchOS; SwiftUI)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        return try await OpenVKWatchNetwork.runWithOneRetry(allowRetry: request.httpMethod != "POST") {
            let (data, response) = try await OpenVKWatchNetwork.session.data(for: request)
            return try decode(data: data, response: response)
        }
    }

    private func decode(data: Data, response: URLResponse) throws -> Data {
        guard let http = response as? HTTPURLResponse else {
            throw OpenVKWatchError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            if let envelope = try? JSONDecoder.openVK.decode(OpenVKErrorEnvelope.self, from: data) {
                throw OpenVKWatchError.api(envelope.error)
            }
            throw OpenVKWatchError.http(http.statusCode)
        }

        return data
    }

    private func decodePayload<T: Decodable>(_ data: Data) throws -> T {
        if let envelope = try? JSONDecoder.openVK.decode(OpenVKErrorEnvelope.self, from: data),
           envelope.error != nil {
            throw OpenVKWatchError.api(envelope.error)
        }

        do {
            return try JSONDecoder.openVK.decode(T.self, from: data)
        } catch let error as DecodingError {
            let body = String(data: data.prefix(500), encoding: .utf8) ?? "<binary>"
            throw OpenVKWatchError.decoding("\(error.watchReadableDescription). Ответ: \(body)")
        } catch {
            let body = String(data: data.prefix(500), encoding: .utf8) ?? "<binary>"
            if body.trimmingCharacters(in: .whitespacesAndNewlines).first != "{" {
                throw OpenVKWatchError.serverText(body)
            }
            throw error
        }
    }
}

enum OpenVKWatchNetwork {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 90
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: configuration)
    }()

    static func runWithOneRetry<T>(
        allowRetry: Bool = true, _ operation: @escaping () async throws -> T
    ) async throws -> T {
        do {
            return try await operation()
        } catch {
            // Сервер мог сохранить комментарий до потери ответа. Повтор POST создаст дубль.
            guard allowRetry, isRetryable(error) else { throw error }
            try? await Task.sleep(nanoseconds: 600_000_000)
            return try await operation()
        }
    }

    private static func isRetryable(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost,
             .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }
}

extension JSONDecoder {
    static var openVK: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .useDefaultKeys
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

/// Небольшой кэш успешных ответов. Ключи не содержат URL, токенов или текста
/// переписки. Личные сообщения, поиск и операции записи сюда не попадают.
enum WatchReadCache {
    private static let lock = NSLock()
    private static let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenVKRead", isDirectory: true)
    private static let methods: Set<String> = [
        "users.get", "friends.get", "groups.get", "groups.getbyid", "newsfeed.get",
        "wall.get", "wall.getcomments", "wall.getcomment", "docs.get", "audio.get", "photos.getall", "photos.get", "video.get", "videos.get"
    ]

    static func key(scope: String?, method: String, query: [String: String]) -> String? {
        guard let scope, methods.contains(method.lowercased()),
              !query.keys.contains("access_token") else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let bytes = try? encoder.encode([["scope": scope, "method": method.lowercased()], query])
        else { return nil }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func imageKey(scope: String, url: URL) -> String {
        let digest = SHA256.hash(data: Data((scope + "|" + url.absoluteString).utf8))
        return "img-" + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return try? Data(contentsOf: directory.appendingPathComponent(key))
    }

    static func store(_ data: Data, key: String) {
        guard data.count <= 512 * 1024 else { return }
        lock.lock()
        defer { lock.unlock() }
        let files = FileManager.default
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
            // Превью не должны вытеснять записи со стен и списки аудио.
            let images = key.hasPrefix("img-")
            let bucket = urls.filter { $0.lastPathComponent.hasPrefix("img-") == images }
            let limit = images ? 96 : 48
            if bucket.count > limit {
                let dated = bucket.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
                for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(limit) {
                    try? files.removeItem(at: file)
                }
            }
        } catch { /* Недостаток места не должен прерывать показ сетевого ответа. */ }
    }

    static func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: directory)
    }
}

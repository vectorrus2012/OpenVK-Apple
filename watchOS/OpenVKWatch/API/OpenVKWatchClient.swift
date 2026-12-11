// OpenVK for Apple Watch
// Файл: OpenVKWatchClient.swift
// Назначение: сетевой клиент /token и /method, адаптированный для watchOS.

import Foundation

struct OpenVKWatchClient {
    let server: String
    let useHTTPS: Bool
    let accessToken: String?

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
        if shouldUsePhoneRelay {
            do {
                return try await relayMethod(name, parameters: query, usePOST: false)
            } catch {
                guard shouldFallbackToDirectConnection else { throw error }
            }
        }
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
        return try await perform(URLRequest(url: url))
    }

    func postMethod<T: Decodable>(
        _ name: String,
        form: [String: String] = [:]
    ) async throws -> OpenVKResponse<T> {
        if shouldUsePhoneRelay {
            do {
                return try await relayMethod(name, parameters: form, usePOST: true)
            } catch {
                guard shouldFallbackToDirectConnection else { throw error }
            }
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
        request.httpBody = bodyComponents.percentEncodedQuery?.data(using: .utf8)
        request.setValue(
            "application/x-www-form-urlencoded; charset=utf-8",
            forHTTPHeaderField: "Content-Type"
        )
        return try await perform(request)
    }

    private var shouldUsePhoneRelay: Bool {
        UserDefaults.standard.object(forKey: "ovk.watch.usePhoneRelay") as? Bool ?? true
    }

    private var shouldFallbackToDirectConnection: Bool {
        let fallbackEnabled =
            UserDefaults.standard.object(forKey: "ovk.watch.directFallback") as? Bool ?? true
        return fallbackEnabled && accessToken?.isEmpty == false
    }

    private func relayMethod<T: Decodable>(
        _ name: String,
        parameters: [String: String],
        usePOST: Bool
    ) async throws -> OpenVKResponse<T> {
        let reply = try await WatchPhoneRelay.shared.send(
            WatchRelayRequest(
                action: .apiMethod,
                method: name,
                parameters: parameters,
                usePOST: usePOST
            )
        )
        guard reply.success else {
            throw WatchPhoneRelayError.unavailable(
                reply.errorMessage ?? "iPhone не смог выполнить запрос."
            )
        }
        guard let payload = reply.payload else {
            throw WatchPhoneRelayError.invalidReply
        }
        return try decodePayload(payload)
    }

    private func perform<T: Decodable>(_ baseRequest: URLRequest) async throws -> T {
        var request = baseRequest
        request.timeoutInterval = 35
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("OpenVK Watch/1.0 (watchOS; SwiftUI)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        return try await OpenVKWatchNetwork.runWithOneRetry {
            let (data, response) = try await OpenVKWatchNetwork.session.data(for: request)
            return try decode(data: data, response: response)
        }
    }

    private func decode<T: Decodable>(data: Data, response: URLResponse) throws -> T {
        guard let http = response as? HTTPURLResponse else {
            throw OpenVKWatchError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            if let envelope = try? JSONDecoder.openVK.decode(OpenVKErrorEnvelope.self, from: data) {
                throw OpenVKWatchError.api(envelope.error)
            }
            throw OpenVKWatchError.http(http.statusCode)
        }

        return try decodePayload(data)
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
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 90
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: configuration)
    }()

    static func runWithOneRetry<T>(
        _ operation: @escaping () async throws -> T
    ) async throws -> T {
        do {
            return try await operation()
        } catch {
            guard isRetryable(error) else { throw error }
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

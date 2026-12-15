// OpenVK Apple
// Файл: WatchRelayProtocol.swift
// Назначение: общий формат запросов между Apple Watch и iPhone.

import Foundation

enum WatchRelayAction: String, Codable {
    case session
    case apiMethod
    /// iPhone скачивает аудиофайл через свою сеть/VPN и передаёт его часам
    /// отдельной фоновой файловой передачей WatchConnectivity.
    case downloadAudio
}

/// Часы передают только имя метода и параметры. access_token намеренно не входит
/// в сообщение: iPhone читает его из собственного Keychain и не возвращает часам.
struct WatchRelayRequest: Codable {
    let protocolVersion: Int
    let action: WatchRelayAction
    let method: String?
    let parameters: [String: String]
    let usePOST: Bool
    var sessionID: String?

    init(
        action: WatchRelayAction,
        method: String? = nil,
        parameters: [String: String] = [:],
        usePOST: Bool = false
    ) {
        protocolVersion = 1
        self.action = action
        self.method = method
        self.parameters = parameters
        self.usePOST = usePOST
    }
}

struct WatchRelaySessionSnapshot: Codable, Equatable {
    let isAuthorized: Bool
    let server: String
    let useHTTPS: Bool
    // Случайный идентификатор входа. Смену аккаунта можно обнаружить без передачи токена.
    var sessionID: String?
}

struct WatchRelayReply: Codable {
    let success: Bool
    /// Сырой JSON OpenVK API. Благодаря этому часы декодируют ответ теми же
    /// моделями, независимо от того, пришёл он напрямую или через iPhone.
    let payload: Data?
    let session: WatchRelaySessionSnapshot?
    let errorMessage: String?
    // Ошибка аккаунта или прав доступа не должна подменяться старым ответом.
    var transportFailure: Bool?

    static func payload(_ data: Data) -> WatchRelayReply {
        WatchRelayReply(
            success: true,
            payload: data,
            session: nil,
            errorMessage: nil
        )
    }

    static func session(_ snapshot: WatchRelaySessionSnapshot, payload: Data?) -> WatchRelayReply {
        WatchRelayReply(
            success: true,
            payload: payload,
            session: snapshot,
            errorMessage: nil
        )
    }

    static func failure(_ message: String, transport: Bool = false) -> WatchRelayReply {
        WatchRelayReply(
            success: false,
            payload: nil,
            session: nil,
            errorMessage: message,
            transportFailure: transport
        )
    }
}

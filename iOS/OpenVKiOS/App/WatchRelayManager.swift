// OpenVK iOS
// Файл: WatchRelayManager.swift
// Назначение: выполняет запросы Apple Watch на iPhone, чтобы они проходили через VPN iPhone.

import Foundation
import Combine
import WatchConnectivity

final class WatchRelayManager: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchRelayManager()

    @Published private(set) var activationState: WCSessionActivationState = .notActivated
    @Published private(set) var isPaired = false
    @Published private(set) var isWatchAppInstalled = false
    @Published private(set) var isReachable = false
    @Published private(set) var lastError: String?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var isActivated = false
    private let transferLock = NSLock()
    private var pendingTransferFiles: [ObjectIdentifier: URL] = [:]

    private override init() {
        super.init()
    }

    /// Вызывается при старте iOS-приложения. Apple разрешает сообщению с часов
    /// разбудить companion-приложение в фоне, поэтому делегат должен быть готов
    /// как можно раньше.
    func activate() {
        guard WCSession.isSupported(), !isActivated else { return }
        isActivated = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
        try? session.updateApplicationContext([
            "openvkRelayAvailable": true,
            "updatedAt": Date().timeIntervalSince1970
        ])
    }

    func refreshStatus() {
        guard WCSession.isSupported() else { return }
        publishStatus(from: WCSession.default, error: nil)
    }

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        publishStatus(from: session, error: error)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // При переключении активных часов iOS требует повторной активации.
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        publishStatus(from: session, error: nil)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        publishStatus(from: session, error: nil)
    }

    func session(
        _ session: WCSession,
        didFinish fileTransfer: WCSessionFileTransfer,
        error: Error?
    ) {
        let identifier = ObjectIdentifier(fileTransfer)
        let stagedURL = takePendingTransfer(identifier)
        try? FileManager.default.removeItem(at: stagedURL ?? fileTransfer.file.fileURL)
        if let error {
            publishStatus(from: session, error: error)
        }
    }

    func session(
        _ session: WCSession,
        didReceiveMessageData messageData: Data,
        replyHandler: @escaping (Data) -> Void
    ) {
        Task {
            let reply = await makeReply(for: messageData, session: session)
            let data = (try? encoder.encode(reply))
                ?? Data("{\"success\":false,\"errorMessage\":\"Не удалось закодировать ответ iPhone.\"}".utf8)
            replyHandler(data)
        }
    }

    private func makeReply(for data: Data, session: WCSession) async -> WatchRelayReply {
        do {
            let request = try decoder.decode(WatchRelayRequest.self, from: data)
            guard request.protocolVersion == 1 else {
                return .failure("Версии протокола iPhone и Apple Watch не совпадают.")
            }

            let server = UserDefaults.standard.string(forKey: "ovk.server") ?? "api.openvk.org"
            let useHTTPS = UserDefaults.standard.object(forKey: "ovk.useHTTPS") as? Bool ?? true
            let token = WatchKeychainAccess.readAccessToken()
            let sessionID = UserDefaults.standard.string(forKey: "ovk.relaySessionID") ?? UUID().uuidString
            if token?.isEmpty == false {
                UserDefaults.standard.set(sessionID, forKey: "ovk.relaySessionID")
            }
            if let expected = request.sessionID, expected != sessionID || token?.isEmpty != false {
                return .failure("На iPhone сменился аккаунт. Обновите подключение в настройках часов.")
            }
            let snapshot = WatchRelaySessionSnapshot(
                isAuthorized: token?.isEmpty == false,
                server: server,
                useHTTPS: useHTTPS,
                sessionID: sessionID
            )

            let client = OpenVKClient(
                server: server,
                useHTTPS: useHTTPS,
                accessToken: token
            )

            switch request.action {
            case .session:
                guard snapshot.isAuthorized else {
                    return .session(snapshot, payload: nil)
                }
                // Профиль возвращается тем же сырым OpenVKResponse<[OVKUser]>,
                // который watchOS умеет декодировать самостоятельно.
                let profile = try? await client.relayData(
                    for: "Users.get",
                    parameters: ["fields": "photo_200,screen_name,status"],
                    usePOST: false
                )
                return .session(snapshot, payload: profile)

            case .apiMethod:
                guard snapshot.isAuthorized else {
                    return .failure("На iPhone нет активной сессии OpenVK. Сначала войдите в iOS-приложении.")
                }
                guard let method = request.method, !method.isEmpty else {
                    return .failure("Apple Watch не указали метод API.")
                }
                let payload = try await client.relayData(
                    for: method,
                    parameters: request.parameters,
                    usePOST: request.usePOST
                )
                return .payload(payload)

            case .downloadAudio:
                guard snapshot.isAuthorized else {
                    return .failure("На iPhone нет активной сессии OpenVK.")
                }
                try await queueAudioTransfer(
                    parameters: request.parameters,
                    session: session
                )
                return .payload(Data("{}".utf8))
            }
        } catch {
            return .failure(OpenVKError.describe(error), transport: error is URLError)
        }
    }

    private func publishStatus(from session: WCSession, error: Error?) {
        DispatchQueue.main.async {
            self.activationState = session.activationState
            self.isPaired = session.isPaired
            self.isWatchAppInstalled = session.isWatchAppInstalled
            self.isReachable = session.isReachable
            self.lastError = error?.localizedDescription
        }
    }

    /// Скачивание выполняется именно на iPhone, поэтому использует его активный
    /// VPN. В WatchConnectivity передаётся файл, а не большой Data в сообщении.
    private func queueAudioTransfer(
        parameters: [String: String],
        session: WCSession
    ) async throws {
        guard session.isPaired, session.isWatchAppInstalled else {
            throw WatchAudioRelayError.watchUnavailable
        }
        guard let value = parameters["url"],
              let remoteURL = URL(string: value),
              ["http", "https"].contains(remoteURL.scheme?.lowercased() ?? "") else {
            throw WatchAudioRelayError.invalidURL
        }
        guard let cacheKey = parameters["cacheKey"], !cacheKey.isEmpty else {
            throw WatchAudioRelayError.invalidMetadata
        }

        let (temporaryURL, response) = try await OpenVKNetwork.mediaSession.download(from: remoteURL)
        guard let http = response as? HTTPURLResponse else {
            throw WatchAudioRelayError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw WatchAudioRelayError.http(http.statusCode)
        }
        let values = try temporaryURL.resourceValues(forKeys: [.fileSizeKey])
        let size = values.fileSize ?? 0
        guard size > 0 else { throw WatchAudioRelayError.emptyFile }
        guard size <= 250 * 1_024 * 1_024 else {
            throw WatchAudioRelayError.fileTooLarge
        }

        let fileManager = FileManager.default
        let directory = (fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory)
            .appendingPathComponent("OpenVKWatchTransfers", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = Self.safeExtension(parameters["fileExtension"] ?? remoteURL.pathExtension)
        let stagedURL = directory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext)
        try fileManager.moveItem(at: temporaryURL, to: stagedURL)

        var metadata = parameters.reduce(into: [String: Any]()) { result, item in
            result[item.key] = item.value
        }
        metadata["cacheKey"] = cacheKey
        metadata["fileExtension"] = ext
        let transfer = session.transferFile(stagedURL, metadata: metadata)
        rememberPendingTransfer(transfer, fileURL: stagedURL)
    }

    /// NSLock нельзя вызывать непосредственно из async-функции в Swift 6.
    /// Синхронные обёртки оставляют короткую критическую секцию вне async-контекста.
    private func rememberPendingTransfer(_ transfer: WCSessionFileTransfer, fileURL: URL) {
        transferLock.lock()
        pendingTransferFiles[ObjectIdentifier(transfer)] = fileURL
        transferLock.unlock()
    }

    private func takePendingTransfer(_ identifier: ObjectIdentifier) -> URL? {
        transferLock.lock()
        defer { transferLock.unlock() }
        return pendingTransferFiles.removeValue(forKey: identifier)
    }

    private static func safeExtension(_ value: String) -> String {
        let filtered = value.lowercased().filter { $0.isLetter || $0.isNumber }
        return filtered.isEmpty ? "mp3" : String(filtered.prefix(8))
    }
}

private enum WatchAudioRelayError: LocalizedError {
    case watchUnavailable
    case invalidURL
    case invalidMetadata
    case invalidResponse
    case http(Int)
    case emptyFile
    case fileTooLarge

    var errorDescription: String? {
        switch self {
        case .watchUnavailable: return "Apple Watch не связаны с iPhone или приложение не установлено."
        case .invalidURL: return "OpenVK вернул некорректную ссылку аудиофайла."
        case .invalidMetadata: return "Часы не передали идентификатор аудиофайла."
        case .invalidResponse: return "Медиасервер не вернул HTTP-ответ."
        case .http(let code): return "Медиасервер вернул HTTP \(code)."
        case .emptyFile: return "Медиасервер вернул пустой файл."
        case .fileTooLarge: return "Аудиофайл больше допустимых 250 МБ."
        }
    }
}

/// Отдельная обёртка не раскрывает детали Keychain остальному relay-коду.
private enum WatchKeychainAccess {
    static func readAccessToken() -> String? {
        KeychainStore.read(service: "OpenVK", account: "access_token")
    }
}

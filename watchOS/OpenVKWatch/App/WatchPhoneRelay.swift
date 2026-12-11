// OpenVK for Apple Watch
// Файл: WatchPhoneRelay.swift
// Назначение: отправляет API-запросы companion-приложению на iPhone через WatchConnectivity.

import Foundation
import WatchConnectivity

enum WatchPhoneRelayError: LocalizedError {
    case unsupported
    case notActivated
    case unavailable(String)
    case invalidReply

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return "WatchConnectivity недоступен на этом устройстве."
        case .notActivated:
            return "Связь с iPhone ещё не активирована. Откройте OpenVK на iPhone и повторите."
        case .unavailable(let message):
            return "iPhone недоступен: \(message)"
        case .invalidReply:
            return "iPhone вернул повреждённый ответ."
        }
    }
}

final class WatchPhoneRelay: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchPhoneRelay()

    @Published private(set) var activationState: WCSessionActivationState = .notActivated
    @Published private(set) var isReachable = false
    @Published private(set) var lastError: String?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var didRequestActivation = false

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported(), !didRequestActivation else { return }
        didRequestActivation = true
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    /// sendMessageData с часов может разбудить companion-приложение iPhone.
    /// Поэтому не отклоняем запрос только из-за временного isReachable == false:
    /// реальную ошибку вернёт errorHandler WatchConnectivity.
    func send(_ request: WatchRelayRequest) async throws -> WatchRelayReply {
        guard WCSession.isSupported() else {
            throw WatchPhoneRelayError.unsupported
        }
        activate()

        for _ in 0..<12 where WCSession.default.activationState != .activated {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard WCSession.default.activationState == .activated else {
            throw WatchPhoneRelayError.notActivated
        }

        let requestData = try encoder.encode(request)
        return try await withCheckedThrowingContinuation { continuation in
            WCSession.default.sendMessageData(
                requestData,
                replyHandler: { [decoder] data in
                    do {
                        continuation.resume(returning: try decoder.decode(WatchRelayReply.self, from: data))
                    } catch {
                        continuation.resume(throwing: WatchPhoneRelayError.invalidReply)
                    }
                },
                errorHandler: { error in
                    continuation.resume(
                        throwing: WatchPhoneRelayError.unavailable(error.localizedDescription)
                    )
                }
            )
        }
    }

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        DispatchQueue.main.async {
            self.activationState = activationState
            self.isReachable = session.isReachable
            self.lastError = error?.localizedDescription
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isReachable = session.isReachable
        }
    }

    /// WCSession удаляет временный `fileURL` после выхода из delegate callback.
    /// Поэтому сначала синхронно копируем файл в собственный staging-каталог,
    /// а уже затем передаём его MainActor-менеджеру офлайн-кэша.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        do {
            let fileManager = FileManager.default
            let directory = fileManager.temporaryDirectory
                .appendingPathComponent("OpenVKIncomingAudio", isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let ext = file.fileURL.pathExtension.isEmpty ? "mp3" : file.fileURL.pathExtension
            let stagingURL = directory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)
            try fileManager.copyItem(at: file.fileURL, to: stagingURL)
            let metadata = file.metadata
            Task { @MainActor in
                WatchAudioCacheManager.shared.receiveTransferredFile(
                    at: stagingURL,
                    metadata: metadata
                )
            }
        } catch {
            DispatchQueue.main.async {
                self.lastError = "Не удалось принять аудиофайл с iPhone: \(error.localizedDescription)"
                WatchAudioCacheManager.shared.errorText = self.lastError
            }
        }
    }
}

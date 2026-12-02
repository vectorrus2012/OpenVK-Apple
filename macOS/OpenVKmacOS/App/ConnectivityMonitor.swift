// OpenVK for macOS Tahoe
// Файл: ConnectivityMonitor.swift
// Назначение: мониторинг подключения через Network.framework.

import Foundation
import Network

@MainActor
final class ConnectivityMonitor: ObservableObject {
    static let shared = ConnectivityMonitor()

    @Published private(set) var isConnected = true
    @Published private(set) var connectionDescription = "Проверка подключения..."

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "org.openvk.ios.connectivity")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.isConnected = path.status == .satisfied
                self?.connectionDescription = Self.describe(path)
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    private static func describe(_ path: NWPath) -> String {
        guard path.status == .satisfied else {
            return "Нет подключения к интернету"
        }

        if path.usesInterfaceType(.wifi) {
            return "Подключено через Wi‑Fi"
        }
        if path.usesInterfaceType(.cellular) {
            return "Подключено через мобильную сеть"
        }
        if path.usesInterfaceType(.wiredEthernet) {
            return "Подключено через Ethernet"
        }
        return "Подключено к интернету"
    }
}

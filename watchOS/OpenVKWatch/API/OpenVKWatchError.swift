// OpenVK for Apple Watch
// Файл: OpenVKWatchError.swift
// Назначение: понятное описание сетевых и API-ошибок на маленьком экране часов.

import Foundation

enum OpenVKWatchError: Error {
    case invalidURL
    case invalidResponse
    case missingToken
    case http(Int)
    case api(OVKAPIError?)
    case decoding(String)
    case serverText(String)

    static func describe(_ error: Error) -> String {
        switch error {
        case OpenVKWatchError.invalidURL:
            return "Неверный адрес сервера."
        case OpenVKWatchError.invalidResponse:
            return "Сервер вернул некорректный ответ."
        case OpenVKWatchError.missingToken:
            return "Нет токена доступа. Войдите снова."
        case OpenVKWatchError.http(let code):
            return "HTTP ошибка \(code)."
        case OpenVKWatchError.api(let value):
            return value?.errorMsg ?? "Ошибка OpenVK API \(value?.errorCode ?? 0)."
        case OpenVKWatchError.decoding(let value):
            return "Не удалось прочитать ответ: \(value)"
        case OpenVKWatchError.serverText(let value):
            return "Сервер вернул не JSON: \(value)"
        default:
            guard let urlError = error as? URLError else {
                return error.localizedDescription
            }
            switch urlError.code {
            case .cancelled:
                return "Запрос отменён системой watchOS или закрытием экрана."
            case .timedOut:
                return "Сервер не ответил вовремя. Проверьте Wi‑Fi/LTE часов и адрес инстанса."
            case .notConnectedToInternet, .networkConnectionLost:
                return "Нет подключения к интернету."
            case .cannotFindHost, .dnsLookupFailed:
                return "Сервер не найден. Проверьте адрес и DNS."
            case .secureConnectionFailed, .serverCertificateUntrusted:
                return "Ошибка HTTPS/TLS сертификата сервера."
            default:
                return urlError.localizedDescription
            }
        }
    }
}

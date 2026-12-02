// OpenVK for macOS Tahoe
// Файл: OpenVKError.swift
// Назначение: человеческие сообщения для сетевых, API и JSON-ошибок.

import Foundation

struct OpenVKErrorEnvelope: Decodable { let error: OVKAPIError? }
struct OVKAPIError: Decodable, Error {
    let errorCode: Int?
    let errorMsg: String?

    enum CodingKeys: String, CodingKey {
        case errorCode = "error_code"
        case errorMsg = "error_msg"
    }
}

enum OpenVKError: Error {
    case invalidURL
    case invalidResponse
    case missingToken
    case http(Int)
    case api(OVKAPIError?)
    case decoding(String)
    case serverText(String)

    static func describe(_ error: Error) -> String {
        if error is CancellationError {
            return cancellationDescription(for: error)
        }

        switch error {
        case OpenVKError.invalidURL: return "Неверный адрес сервера."
        case OpenVKError.invalidResponse: return "Сервер вернул некорректный ответ."
        case OpenVKError.missingToken: return "Нет токена доступа. Войдите снова."
        case OpenVKError.http(let code): return "HTTP ошибка: \(code)."
        case OpenVKError.api(let api):
            if let message = api?.errorMsg, !message.isEmpty { return message }
            if let code = api?.errorCode { return "Ошибка OpenVK API, код: \(code)." }
            return "Ошибка OpenVK API."
        case OpenVKError.decoding(let message): return "Не удалось прочитать ответ OpenVK: \(message)"
        case OpenVKError.serverText(let text): return "Сервер вернул не JSON: \(text)"
        default:
            if let urlError = error as? URLError {
                switch urlError.code {
                case .cancelled:
                    return cancellationDescription(for: error)
                case .timedOut:
                    return "The request timed out: сервер не ответил за время ожидания. На macOS это часто связано с DNS/IPv6/TLS, VPN, Wi‑Fi или слишком медленным ответом инстанса."
                case .notConnectedToInternet, .networkConnectionLost:
                    return "Потеряно подключение к интернету."
                case .cannotFindHost, .dnsLookupFailed:
                    return "Не удалось найти сервер. Проверьте адрес инстанса и DNS/VPN."
                case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid:
                    return "Ошибка HTTPS/TLS. Проверьте сертификат сервера или попробуйте HTTP, если инстанс его поддерживает."
                default:
                    return urlError.localizedDescription
                }
            }
            return error.localizedDescription
        }
    }

    /// Подробно объясняет `CancellationError` и `NSURLErrorCancelled (-999)`.
    /// Адрес очищается от query, user/password и fragment, чтобы сообщение об ошибке
    /// никогда не раскрыло access_token, пароль или другие параметры API.
    private static func cancellationDescription(for error: Error) -> String {
        let nsError = error as NSError
        let swiftTaskWasCancelled = withUnsafeCurrentTask { task in
            task?.isCancelled ?? false
        }
        let cancellationType = error is CancellationError
            ? "Swift.CancellationError"
            : "URLError.cancelled / NSURLErrorCancelled"
        let requestLine: String
        if let url = failingURL(from: nsError) {
            requestLine = "\n• Запрос: \(sanitizedURLDescription(url))"
        } else {
            requestLine = "\n• Запрос: URL отсутствует в NSError.userInfo"
        }

        return """
        Запрос был отменён локально до получения итогового HTTP-ответа. Это не ошибка OpenVK API и не код, возвращённый сервером.

        Технические данные:
        • Тип: \(cancellationType)
        • NSError: domain=\(nsError.domain), code=\(nsError.code)
        • Текущая Swift Task помечена cancelled: \(swiftTaskWasCancelled ? "да" : "нет")\(requestLine)
        • HTTP-статус: отсутствует, потому что запрос не завершился

        Как интерпретировать:
        • «Task cancelled: да» — родительскую async-задачу отменил SwiftUI/Swift Concurrency; часто это происходит при закрытии или смене экрана с `.task`.
        • «Task cancelled: нет» — вероятнее всего отменена сама URLSessionTask: новый запрос заменил старый, был вызван `cancel()`, сменился ресурс AsyncImage/WKWebView или сессия была инвалидирована.

        Что проверить в коде:
        1. Не запускается ли `load()` одновременно из `.task`, `.refreshable` и кнопки обновления.
        2. Не исчезает ли View до завершения запроса, автоматически отменяя `.task`.
        3. Нет ли явных `cancel()`, `invalidateAndCancel()` или замены URL во время загрузки.
        4. Если действие было запущено пользователем и результат нужен, повторите его; автоматическую отмену старого фонового запроса обычно можно безопасно игнорировать.
        """
    }

    private static func failingURL(from error: NSError) -> URL? {
        if let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL {
            return url
        }
        if let url = error.userInfo["NSErrorFailingURLKey"] as? URL {
            return url
        }
        if let string = error.userInfo["NSErrorFailingURLStringKey"] as? String {
            return URL(string: string)
        }
        return nil
    }

    private static func sanitizedURLDescription(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return "<не удалось безопасно разобрать URL>"
        }
        let hadQuery = components.query != nil
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        let value = components.string ?? "<не удалось безопасно разобрать URL>"
        return hadQuery ? "\(value) (параметры запроса скрыты)" : value
    }
}

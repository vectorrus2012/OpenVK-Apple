# Миграция OpenVK iOS → macOS Tahoe

## Цель проекта

Исходная iOS 15.5-версия перенесена в отдельное нативное приложение для macOS 26 с сохранением сетевой логики, моделей, ленты, профилей, сообщений и медиатеки.

## Изменённые платформенные части

- Xcode target переключён с `iphoneos` на `macosx`.
- Deployment target установлен в `26.0`.
- `ARCHS` явно содержит `arm64 x86_64`; `ONLY_ACTIVE_ARCH = NO` для Debug и Release.
- Product переименован в `OpenVK.app`, target/scheme — `OpenVKmacOS`.
- iOS `Info.plist` заменён на macOS-набор ключей.
- Добавлены sandbox entitlements для исходящих сетевых запросов и файлов, выбранных пользователем.
- Основной shell заменён на `NavigationSplitView` с системным sidebar.
- `PHPickerViewController` заменён на SwiftUI `fileImporter` с security-scoped доступом.
- `UIApplication.shared.open` заменён на `NSWorkspace.shared.open`.
- WebView переведён с `UIViewRepresentable` на `NSViewRepresentable`.
- Удалена настройка `AVAudioSession`, не существующая на macOS.
- iOS-only модификаторы навигации, клавиатуры и системные UIColor заменены на macOS-совместимые аналоги.
- Добавлены shared scheme и macOS AppIcon во всех требуемых размерах.

## Поведение медиазагрузки

Выбранные фото и видео копируются во временную директорию sandbox-контейнера, пока security-scoped URL ещё доступен. После этого существующий multipart upload получает обычный локальный URL. Это предотвращает потерю доступа после закрытия системного диалога.

## Сохранённые ограничения

- Доступность OpenVK API и upload-методов зависит от конкретного инстанса.
- Внешние видеохостинги не кэшируются как MP4 и открываются через WebView/браузер.
- Для распространения требуется пользовательский Developer ID или Mac App Store certificate и нотаризация.

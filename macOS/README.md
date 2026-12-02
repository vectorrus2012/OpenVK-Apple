# OpenVK для macOS Tahoe

Нативный SwiftUI-клиент OpenVK для **macOS Tahoe 26**. Это отдельная macOS-цель, а не Mac Catalyst: интерфейс использует системные окна, `NavigationSplitView`, AppKit/WebKit-интеграцию и файловые панели macOS.

Release-конфигурация настроена как Universal Binary:

- Apple Silicon: `arm64`;
- Intel: `x86_64`;
- deployment target: `macOS 26.0`;
- SDK: `macosx`;
- bundle identifier: `org.openvk.macos`.

## Возможности

- авторизация на выбранном OpenVK-инстансе через `/token`;
- новости, публикация записей, лайки и вложения;
- сообщения, друзья, поиск людей и групп;
- профили пользователей и сообществ;
- аудио: очередь, пауза, перемотка, громкость, repeat, shuffle и локальный кэш;
- видео: нативный AVPlayer для MP4, WebView/браузер для внешних хостингов и кэш прямых MP4;
- фотографии и альбомы;
- загрузка аудио, видео и нескольких фото через системную панель macOS;
- светлая и тёмная тема;
- хранение токена в Keychain;
- App Sandbox с разрешениями только на исходящие соединения и выбранные пользователем файлы.

## Создание новой записи

Редактор отправляет `Wall.post` как HTTP POST с `application/x-www-form-urlencoded`, поэтому корректно передаёт длинный текст, Unicode и переносы строк. Ответ сервера принимается в распространённых вариантах: `post_id`, число, `true`, строка или служебный объект. После успеха редактор закрывается, а лента автоматически обновляется. Ошибка API показывается прямо внутри редактора.

Поддержка конкретных методов загрузки (`Video.save`, `Audio.getUploadServer`, `Photos.*`) зависит от OpenVK-инстанса. Ошибки сервера показываются в интерфейсе и не должны приводить к падению приложения.

## Открытие в Xcode

1. Установите Xcode с SDK macOS 26 или новее.
2. Откройте `OpenVKmacOS.xcodeproj`.
3. Выберите scheme **OpenVKmacOS** и destination **My Mac**.
4. Для локального запуска Xcode может выполнить ad-hoc подпись автоматически. Для распространения выберите свою Team в **Signing & Capabilities**.
5. Нажмите **Run** или выберите **Product → Archive**.

Проект не содержит сертификатов, provisioning profiles, токенов или учётных данных.

## Universal Release из командной строки

Из каталога проекта:

```bash
xcodebuild \
  -project OpenVKmacOS.xcodeproj \
  -scheme OpenVKmacOS \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath ./DerivedData \
  ARCHS='arm64 x86_64' \
  ONLY_ACTIVE_ARCH=NO \
  build
```

Проверка архитектур:

```bash
lipo -archs DerivedData/Build/Products/Release/OpenVK.app/Contents/MacOS/OpenVK
```

Ожидаемый результат:

```text
x86_64 arm64
```

## Создание `.xcarchive`

```bash
xcodebuild \
  -project OpenVKmacOS.xcodeproj \
  -scheme OpenVKmacOS \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath ./build/OpenVK-macOS.xcarchive \
  ARCHS='arm64 x86_64' \
  ONLY_ACTIVE_ARCH=NO \
  archive
```

Для локальной проверки без Apple Developer Team можно добавить `CODE_SIGNING_ALLOWED=NO`, но такой архив нельзя распространять как подписанный релиз. Для публикации в Developer ID или Mac App Store выполните обычную подпись/нотаризацию в Xcode Organizer со своими сертификатами.

## Основные macOS-адаптации

- iOS target заменён на нативный `macosx` target;
- `UIKit`, `UIApplication`, `UIViewRepresentable` и `PHPickerViewController` заменены на AppKit/macOS API;
- главный интерфейс перенесён на `NavigationSplitView`;
- фото и видео выбираются через security-scoped `fileImporter` и копируются во временный каталог контейнера до upload;
- аудиофайлы выбираются через системный document picker;
- внешние ссылки открываются через `NSWorkspace`;
- WebKit-обёртка использует `NSViewRepresentable`;
- удалена iOS-only настройка `AVAudioSession`;
- iPhone-ключи удалены из `Info.plist`;
- добавлены macOS App Sandbox entitlements, shared scheme и полный набор размеров AppIcon;
- добавлены поясняющие комментарии в изменённый платформенный код.

## Структура

- `OpenVKmacOS/App` — точка входа, сессия, Keychain, сеть, аудиоплеер и кэш;
- `OpenVKmacOS/API` — OpenVK API-клиент и обработка ошибок;
- `OpenVKmacOS/Models` — устойчивые `Decodable`-модели;
- `OpenVKmacOS/Views` — интерфейс, профили и медиатека;
- `OpenVKmacOS/Resources` — `Info.plist`, entitlements и asset catalog;
- `BUILD_VERIFICATION.md` — точные результаты проверки перед выдачей.

## Лицензия

AGPL-3.0. См. `COPYING`.

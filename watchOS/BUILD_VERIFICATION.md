# Проверка сборки OpenVK для Apple Watch

Дата проверки: 11 декабря 2026 года.

## Окружение

- Xcode 27.2 (build 27B52);
- watchOS SDK 27.2;
- минимальная версия приложения: watchOS 10.0;
- сборка выполнялась без подписи и provisioning profile.

## Режим приложения

Приложение является watchOS target с companion-приложением iPhone:

- `WKApplication = YES`;
- `WKCompanionAppBundleIdentifier = org.openvk.ios`;
- `WKRunsIndependentlyOfCompanionApp = YES`;
- `WKWatchOnly` отсутствует;
- bundle ID часов — `org.openvk.ios.watchkitapp`.

iOS target содержит фазу `Embed Watch Content`; собранный пакет расположен
внутри `OpenVKiOS.app/Watch/OpenVKWatch.app`. Это устраняет ошибку
`MIInstallerErrorDomain Code 138` и позволяет использовать WatchConnectivity.

## Совместная сборка iPhone + Apple Watch

Проверена Release-сборка iOS-приложения со встроенным Watch target:

```bash
xcodebuild \
  -workspace OpenVK-Apple.xcworkspace \
  -scheme OpenVKiOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /private/tmp/openvk-phone-relay-final-ios \
  -jobs 1 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  build
```

Результат: сборка завершилась успешно. В `OpenVKiOS.app/Watch` присутствует
`OpenVKWatch.app`; в его собранном `Info.plist` есть companion ID и независимый
режим, а `WKWatchOnly` отсутствует. Это проверяет компиляцию relay-кода на обеих
сторонах и правильное встраивание Watch-приложения.

После добавления офлайн-аудио повторно проверены:

- Release-сборка `OpenVKiOS` со встроенным `OpenVKWatch`;
- отдельная Release-сборка scheme `OpenVKWatch` для generic watchOS Device;
- компиляция загрузки через VPN iPhone, `WCSessionFile`, локального каталога,
  одиночной и массовой загрузки, удаления и автономного экрана воспроизведения.

Обе сборки завершились успешно без code signing.

После добавления полного аудиоплеера Release-сборка `OpenVKWatch` дополнительно
проверила компиляцию:

- `AVAudioSession.playback` + `longFormAudio` и фоновый режим `audio`;
- перемотку `AVPlayer`, очередь и автоматический переход к следующей записи;
- управление громкостью через Digital Crown;
- `MPNowPlayingInfoCenter` и `MPRemoteCommandCenter` для системных/AirPods-команд;
- отслеживание Bluetooth-маршрута и аудиопрерываний.

После этих изменений успешно завершились Release-сборки `OpenVKWatch` и
`OpenVKiOS` со встроенным Watch target, а также Debug-сборка для generic watchOS
Simulator (`arm64 + x86_64`). В собранном Watch `Info.plist` подтверждён
`UIBackgroundModes = [audio]`.

## Реальное устройство

Проверена Release-сборка из общей workspace:

```bash
xcodebuild \
  -workspace OpenVK-Apple.xcworkspace \
  -scheme OpenVKWatch \
  -configuration Release \
  -destination 'generic/platform=watchOS' \
  -derivedDataPath /private/tmp/openvk-apple-watch-workspace \
  -jobs 1 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  build
```

Результат: сборка завершилась успешно. Mach-O содержит архитектуры:

- `arm64`;
- `arm64_32`.

## Симулятор

Проверена Debug-сборка для общего watchOS Simulator:

```bash
xcodebuild \
  -workspace OpenVK-Apple.xcworkspace \
  -scheme OpenVKWatch \
  -configuration Debug \
  -destination 'generic/platform=watchOS Simulator' \
  -derivedDataPath /private/tmp/openvk-apple-watch-simulator \
  -jobs 1 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  build
```

Результат: сборка завершилась успешно. Симуляторный Mach-O содержит:

- `arm64`;
- `x86_64`.

## Что не проверено автоматически

- вход в конкретный OpenVK-инстанс без пользовательского логина и пароля;
- доступность отдельных методов API на конкретном сервере;
- установка и сетевое поведение на физических Apple Watch;
- прохождение реального API-запроса через пользовательский VPN iPhone;
- реальная передача аудиофайла между физическими iPhone и Apple Watch;
- фактическое продолжение звука с погашенным экраном и автоматический выбор
  конкретной модели AirPods — эти сценарии требуют физических часов/наушников;
- подпись, архивирование и публикация в App Store Connect.

Для этих проверок в Xcode нужно выбрать собственную Team, физические часы или
парный watchOS Simulator и выполнить вход в тестовый аккаунт OpenVK.

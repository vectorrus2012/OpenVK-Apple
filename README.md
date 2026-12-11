# OpenVK Apple

Нативные клиенты OpenVK для iOS, macOS и Apple Watch, написанные на Swift и SwiftUI.

Это единый репозиторий с тремя самостоятельными Xcode-проектами:

- `iOS/OpenVKiOS.xcodeproj` — iOS 15.5 и новее;
- `macOS/OpenVKmacOS.xcodeproj` — нативный macOS Tahoe 26, universal `arm64 + x86_64`;
- `watchOS/OpenVKWatch.xcodeproj` — watchOS 10+ companion-клиент, также встроенный
  в iOS target для установки и связи через WatchConnectivity.

Для одновременной работы со всеми тремя версиями можно открыть
`OpenVK-Apple.xcworkspace`. Общие по назначению файлы пока находятся в каждом
проекте отдельно: это позволяет собирать платформы независимо, но изменения
сетевых моделей и API-клиента при необходимости следует синхронизировать.

## Возможности

- авторизация на выбранном OpenVK-инстансе;
- лента, профили, группы, друзья и сообщения;
- создание записей на стене;
- прикрепление фото, видео и аудио из профиля;
- загрузка вложений с устройства;
- аудио- и видеоплееры, локальный медиакэш;
- фотографии и альбомы;
- воспроизведение внешних видео через WebKit/браузер;
- подробная диагностика сетевых ошибок;
- настройка показа или скрытия сообщений об ошибках;
- выполнение запросов Apple Watch через companion-приложение iPhone и его VPN;
- офлайн-аудио на Apple Watch: загрузка одной записи или всей медиатеки,
  локальное воспроизведение и передача файлов через VPN iPhone;
- полноценный Watch-плеер: перемотка, очередь, Digital Crown, фон и AirPods;
- раздельная очистка всего кэша, аудио, видео, фото, внешнего видео,
  сообщений в памяти и временных файлов загрузки.

Очистка кэша не удаляет аккаунт, токен, настройки и сообщения с сервера.
Данные фото и сообщений при необходимости загружаются заново.

Поддержка отдельных методов загрузки зависит от конкретного OpenVK-инстанса.

## Структура

```text
OpenVK-Apple/
├── OpenVK-Apple.xcworkspace
├── Shared/
│   └── WatchRelayProtocol.swift
├── iOS/
│   ├── OpenVKiOS.xcodeproj
│   ├── OpenVKiOS/
│   ├── project.yml
│   ├── README.md
│   └── MIGRATION_NOTES.md
├── macOS/
│   ├── OpenVKmacOS.xcodeproj
│   ├── OpenVKmacOS/
│   ├── README.md
│   ├── MIGRATION_NOTES.md
│   └── BUILD_VERIFICATION.md
├── watchOS/
│   ├── OpenVKWatch.xcodeproj
│   ├── OpenVKWatch/
│   ├── project.yml
│   ├── README.md
│   └── BUILD_VERIFICATION.md
├── LICENSE
└── .gitignore
```

## Открытие в Xcode

1. Установите Xcode с нужными iOS/macOS/watchOS SDK.
2. Откройте `OpenVK-Apple.xcworkspace` либо отдельный `.xcodeproj`.
3. Выберите scheme `OpenVKiOS`, `OpenVKmacOS` или `OpenVKWatch`.
4. Укажите свою Team в Signing & Capabilities для запуска на реальном устройстве
   или распространения приложения.

Проект не содержит сертификатов, provisioning profiles, паролей или токенов.
Токен авторизации приложения сохраняется в системном Keychain во время работы.

## Проверка сборки

### iOS

```bash
xcodebuild \
  -project iOS/OpenVKiOS.xcodeproj \
  -scheme OpenVKiOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

### macOS universal

```bash
xcodebuild \
  -project macOS/OpenVKmacOS.xcodeproj \
  -scheme OpenVKmacOS \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  ARCHS='arm64 x86_64' \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  build
```

### Apple Watch

```bash
xcodebuild \
  -project watchOS/OpenVKWatch.xcodeproj \
  -scheme OpenVKWatch \
  -configuration Release \
  -destination 'generic/platform=watchOS' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

## Публикация на GitHub

Папка уже инициализирована как локальный Git-репозиторий с веткой `main`.
Перед первым коммитом укажите имя и почту автора либо войдите через GitHub Desktop:

```bash
git config user.name "Ваше имя"
git config user.email "ваша-почта@example.com"
git add .
git commit -m "Initial OpenVK Apple project"
```

После создания пустого репозитория на GitHub:

```bash
git remote add origin https://github.com/USERNAME/OpenVK-Apple.git
git push -u origin main
```

Не добавляйте в репозиторий токены, пароли, `.env`, сборки `.app`/`.ipa`,
архивы `.xcarchive` и каталог `DerivedData`.

## Лицензия

Проект распространяется на условиях GNU Affero General Public License v3.0.
Полный текст находится в файле `LICENSE`.


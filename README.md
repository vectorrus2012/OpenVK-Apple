# OpenVK Apple

Нативные клиенты OpenVK для iOS, macOS и Apple Watch, написанные на Swift и SwiftUI.

Это единый репозиторий с тремя самостоятельными Xcode-проектами:

- `iOS/OpenVKiOS.xcodeproj` — iOS 15.5 и новее;
- `macOS/OpenVKmacOS.xcodeproj` — нативный macOS Tahoe 26, universal `arm64 + x86_64`;
- `watchOS/OpenVKWatch.xcodeproj` — watchOS 10+ companion-клиент, также встроенный
  в iOS target для установки и связи через WatchConnectivity.

Для одновременной работы со всеми тремя версиями можно открыть
`OpenVK-Apple.xcworkspace`. Сохраняйте папку `Shared` рядом с папками платформ.
Она содержит общий экран комментариев, редактор записей, загрузчик медиа, фильтры и протокол обмена между телефоном и часами.

## Возможности

- авторизация на выбранном OpenVK-инстансе;
- лента, профили, группы, друзья и сообщения;
- создание записей на стене;
- фото, видео, аудио и документы в комментариях и записях
- выбор вложений из профиля и загрузка с устройства
- фильтры для фотографий с предпросмотром на iOS и macOS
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

## Профили и обсуждения

Нажатие на аватар или имя в записи и комментарии открывает автора. Счётчик
комментариев открывает обсуждение этой записи. Гостевой пост может принадлежать
другой стене. В запросах используются идентификаторы стены и записи, даже если
автором выступает другой человек.

На iPhone и iPad профиль показывает данные, доступные через API инстанса.
В ленте фотографий можно открыть до 50 последних снимков. На своей странице
действия «Запись», «Фото» и «Место» открывают редактор поста. Место вводится
вручную и добавляется к тексту. У чужого профиля доступны личное сообщение
и заявка в друзья. Фильтр «Записи автора» исключает гостевые записи.

В [инструкции для Apple Watch](watchOS/README.md) описаны выбор подключения,
офлайн-кэш и управление плеером.

## Вложения и фильтры

1. Откройте комментарии под записью и нажмите **+**. В редакторе записи нажмите **Прикрепить**.
2. Выберите **Фотография**, **Видеозапись**, **Аудиозапись** или **Документ**. Отметьте файлы из профиля или нажмите **Загрузить с устройства**. На iPhone и iPad фото и видео выбираются в медиатеке, аудио и документы в «Файлах». На Mac открывается системная панель выбора файлов.
3. При выборе фотографий с устройства открывается редактор. Для фото из профиля нажмите значок ползунков рядом со снимком. Выберите фильтр на ленте миниатюр и настройте интенсивность. Стрелки сверху переключают кадры серии. Нажмите **Готово** в редакторе для загрузки. При добавлении фото в альбом редактор работает так же.
4. Нажмите **Готово** в списке вложений. Файлы появятся над полем ввода. Чтобы убрать вложение, нажмите крестик. Можно смешивать типы, добавлять до 10 вложений и отправлять комментарий без текста. Сервер может устанавливать собственный лимит.
5. Нажмите стрелку отправки. При ошибке текст и выбранные вложения останутся в открытом обсуждении. На Apple Watch доступен выбор из профиля. Для отправки требуется связь с сервером напрямую или через iPhone.

**Когда файл попадает на сервер.** Загрузка начинается после подтверждения в системном окне выбора или в редакторе фотографии, до отправки комментария. Отмена черновика не удаляет уже загруженные файлы с сервера. Выбор из профиля без обработки использует существующую ссылку.

**Оригиналы и копии.** «Оригинал» и интенсивность 0% сохраняют исходный файл без перекодирования. Фильтры «Хром», «Дымка», «Ретро», «Кино», «Нуар», «Моно» и «Сепия» применяются локально через Core Image. Обработанный снимок сохраняется отдельной копией JPEG с длинной стороной до 4096 пикселей. Для снимков из профиля размер зависит от доступной через API версии. Временные копии можно очистить в настройках.

**Совместимость с инстансами.** Для загрузки документов необходимы `Docs.getWallUploadServer` или `Docs.getUploadServer` и `Docs.save`. Если сервер не выдаёт адрес загрузки, выберите документ из профиля через `Docs.get`. Поддержка загрузки аудио и видео тоже зависит от сервера. Если в списке комментариев отсутствует видео, приложение уточняет содержимое только что отправленного комментария через `Wall.getComment`. Для других комментариев на iOS и macOS доступно контекстное меню **Проверить вложения**.

## Структура

```text
OpenVK-Apple/
├── OpenVK-Apple.xcworkspace
├── Shared/
│   ├── AttachmentPicker.swift
│   ├── MediaUpload.swift
│   ├── PhotoFilters.swift
│   ├── WallDiscussion.swift
│   ├── WallMedia.swift
│   ├── WallPostEditor.swift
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
├── Tests/
│   ├── MediaChecks.swift
│   └── WatchOfflineChecks.swift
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

## Проверка без подключения к OpenVK

Выполните из корня репозитория на Mac. Проверка использует тестовые ответы,
временную папку для кэша и настоящий клиент watchOS с подменённым транспортом.

```bash
check_dir="$(mktemp -d)"
xcrun swiftc -swift-version 5 -parse-as-library \
  watchOS/OpenVKWatch/Models/OpenVKWatchModels.swift \
  watchOS/OpenVKWatch/API/OpenVKWatchClient.swift \
  watchOS/OpenVKWatch/API/OpenVKWatchError.swift \
  Shared/WatchRelayProtocol.swift Shared/WallMedia.swift Tests/WatchOfflineChecks.swift \
  -o "$check_dir/WatchOfflineChecks"
CFFIXED_USER_HOME="$check_dir" "$check_dir/WatchOfflineChecks"
```

Проверка загрузок и фильтров использует тестовые ответы и временные файлы.
Она проверяет все четыре загрузки, обработку отказа сервера, экспорт каждого
фильтра и побайтовую сохранность оригинала. Публикаций в OpenVK нет.

```bash
check_dir="$(mktemp -d)"
xcrun swiftc -swift-version 5 -parse-as-library \
  macOS/OpenVKmacOS/Models/OpenVKModels.swift macOS/OpenVKmacOS/API/OpenVKError.swift \
  macOS/OpenVKmacOS/Views/MediaPicker.swift Shared/WallMedia.swift \
  Shared/PhotoFilters.swift Shared/MediaUpload.swift Tests/MediaChecks.swift \
  -o "$check_dir/MediaChecks"
"$check_dir/MediaChecks"
```

Для проверки интерфейса откройте одну и ту же гостевую запись в ленте и на
стене, затем сравните обсуждения. Проверьте переходы в профиль из шапки меню
и по имени автора комментария. В iOS прокрутите аудиозаписи до конца при
активном мини-плеере. Последний трек должен быть доступен без оттягивания списка.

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


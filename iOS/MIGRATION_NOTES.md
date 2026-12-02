# Migration notes

## Media upload patch

Добавлены возможности, которых не было в предыдущем iOS-порте:

- раздел `Фотографии` в `AppSection` и боковом меню;
- экран `PhotoLibraryView` в `MediaLibraryView.swift`;
- модели `OVKPhotoAlbum`, `OVKPhotoUploadTarget`, `OVKPhotoUploadResult`;
- загрузка аудио через document picker и `Audio.getUploadServer`/`Audio.save`;
- загрузка фото через `PhotosPicker` и методы `Photos.*`;
- обновлено описание разрешений в `Info.plist`.

Все новые участки кода снабжены комментариями, потому что upload-сценарии OpenVK зависят от инстанса и могут отличаться от VK-подобной схемы.

## Patch: sidebar photos and visible video upload

- Added `.photos` to the actual `LegacySideMenu` list. Previously it existed in `AppSection` and topbar quick navigation but was missing from the side drawer list.
- Added an inline `PhotosPicker` upload button to the empty state of `VideoLibraryView`, so users can upload a video even when the API returns an empty list.
- Added comments around these changes to explain why actions are duplicated outside the hidden standard toolbar.

## iOS 15.5 compatibility patch

- Removed iOS 16-only `PhotosPickerItem` state from video/photo upload views.
- Added `MediaPicker.swift`, a SwiftUI wrapper around `PHPickerViewController`.
- Replaced `PhotosPicker` upload actions with buttons that present `MediaPicker` via `.sheet`.
- Replaced `NavigationStack` with `NavigationView` for iOS 15.5 builds.
- Added `CompatibilityModifiers.swift` for `.scrollContentBackground(.hidden)` fallback.
- Changed project deployment target to iOS 15.5.

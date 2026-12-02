# Проверка сборки

Дата проверки: 7 ноября 2026 года.

Среда:

- Xcode 27.2 (27B52);
- macOS SDK 27.2;
- deployment target проекта: macOS 26.0;
- конфигурация: Release;
- destination: `generic/platform=macOS`.

Выполненные проверки:

1. `plutil` проверяет `Info.plist`, entitlements и `project.pbxproj` без ошибок.
2. Xcode Release build успешно компилирует весь target одновременно для `arm64` и `x86_64`.
3. `lipo -archs` для исполняемого файла возвращает `x86_64 arm64`.
4. `file` определяет исполняемый файл как Mach-O universal binary с двумя архитектурами.
5. Создан unsigned `.xcarchive`; копия `.app` подписана ad-hoc только для локальной проверки.
6. `codesign --verify --deep --strict` успешно проверяет локальную ad-hoc подпись.
7. После исправления `Wall.post` повторно выполнена Universal Release-сборка.
8. Fixture-проверка подтвердила декодирование ответов `123`, `true`, `{"post_id":456}` и `"ok"`.

Важно: ad-hoc подпись не является Developer ID-подписью и не заменяет notarization. Для распространения пересоберите/экспортируйте архив со своим Apple Developer certificate.

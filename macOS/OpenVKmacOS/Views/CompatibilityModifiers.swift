// OpenVK for macOS Tahoe
// Файл: CompatibilityModifiers.swift
// Назначение: единая точка для небольших платформенных модификаторов SwiftUI.

import SwiftUI

extension View {
    /// На macOS 26 `scrollContentBackground` доступен напрямую; обёртка сохранена,
    /// чтобы экраны не зависели от платформенного имени API.
    @ViewBuilder
    func compatibleScrollContentBackgroundHidden() -> some View {
        self.scrollContentBackground(.hidden)
    }
}

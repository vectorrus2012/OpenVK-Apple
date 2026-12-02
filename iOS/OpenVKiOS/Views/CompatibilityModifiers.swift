// OpenVK iOS 2.0
// Файл: CompatibilityModifiers.swift
// Назначение: небольшие обёртки для API, которые появились только в iOS 16.

import SwiftUI

extension View {
    /// Скрывает фон содержимого List/Form на iOS 16+, а на iOS 15 оставляет экран без изменений.
    /// Это позволяет собирать проект с minimum deployment target iOS 15.5.
    @ViewBuilder
    func compatibleScrollContentBackgroundHidden() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}

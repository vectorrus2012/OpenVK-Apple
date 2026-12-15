import SwiftUI

struct ComposerView: View {
    var onPublished: () -> Void = {}

    var body: some View {
        // Без явной высоты AppKit иногда сжимает лист до одной панели кнопок.
        WallPostEditor(onPublished: onPublished)
            .frame(minWidth: 720, idealWidth: 840, minHeight: 600, idealHeight: 680)
    }
}

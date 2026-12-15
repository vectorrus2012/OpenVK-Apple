import SwiftUI

struct ComposerView: View {
    var pickPhoto = false
    var includePlace = false
    var onPublished: () -> Void = {}

    var body: some View {
        NavigationView {
            WallPostEditor(pickPhoto: pickPhoto, includePlace: includePlace, onPublished: onPublished)
        }
        .navigationViewStyle(.stack)
    }
}

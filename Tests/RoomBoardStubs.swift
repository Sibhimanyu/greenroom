import SwiftUI

/// `RoomBoardTests` compiles the annotation controller. Its old toolbar and the app's colour are never shown there.
enum Brand {
    static let green = Color.green
    /// For the mic level and the code placeholder (RoomLightTests).
    static let live = Color.red
    static let line = Color.gray
    static let quietDeep = Color.gray
}

struct AnnotationToolbarView: View {
    @ObservedObject var model: ScreenAnnotationModel
    var onWhiteboard: () -> Void
    let onDone: () -> Void
    var body: some View { EmptyView() }
}

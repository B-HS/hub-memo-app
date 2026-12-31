import SwiftUI

/// A picture of Lucide in the color of the text around it.
struct Icon: View {
    let name: IconName
    var size: Double = 16

    init(_ name: IconName, size: Double = 16) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(name.rawValue).renderingMode(.template).resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

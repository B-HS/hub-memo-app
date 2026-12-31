import MemoKit
import SwiftUI

/// The color or the picture over a memo. A picture of another site is left out, because the app shows none of others.
struct CoverView: View {
    let cover: PageCover
    @Environment(\.shellWidth) private var width

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch cover {
                case .color(let name): Rectangle().fill((OptionColor(rawValue: name) ?? .gray).paint.faded(0.24))
                case .file(let id, let offset): WithFile(id) { CoverPicture(file: $0, offset: offset) }.id(id)
                case .address: EmptyView()
                }
            }
            .frame(height: (width == .phone ? 112 : 176) - 1)
            .frame(maxWidth: .infinity)
            .clipped()
            Hairline()
        }
        .accessibilityHidden(true)
    }
}

extension PageCover {
    /// Whether the app shows anything of it.
    var isShown: Bool { if case .address = self { false } else { true } }
}

/// The part of a picture that stands over a memo.
private struct CoverPicture: View {
    let file: OpenFile
    let offset: Double
    @State private var picture: CGImage?

    var body: some View {
        GeometryReader { room in
            Rectangle().fill(.muted.faded(0.3))
            if let picture {
                let size = CGSize(width: picture.width, height: picture.height)
                let scale = max(room.size.width / size.width, room.size.height / size.height)
                Image(decorative: picture, scale: 1).resizable().interpolation(.high)
                    .frame(width: size.width * scale, height: size.height * scale)
                    .offset(x: (room.size.width - size.width * scale) / 2, y: (room.size.height - size.height * scale) * offset)
            }
        }
        .task(id: file.url) { if let url = file.url { picture = await MediaReader.picture(url) ?? picture } }
    }
}

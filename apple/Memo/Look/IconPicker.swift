import ImageIO
import MemoKit
import SwiftUI
import UniformTypeIdentifiers

/// Gives a page an icon, or takes it away.
struct PageIconDialog: View {
    let page: MemoPage
    @Commands private var commands
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if page.icon == nil {
            DialogFrame(words("icon.title"), description: description) { picker }
        } else {
            DialogFrame(words("icon.title"), description: description) { picker } footer: {
                BoxButton(words("icon.remove"), look: .outline) { choose(nil) }
            }
        }
    }

    private var description: String { words("icon.description", ["name": .text(words.name(of: page))]) }
    private var picker: some View { IconPicker(icon: page.icon) { choose($0) }.frame(height: 384).padding(16) }

    private func choose(_ icon: PageIcon?) {
        commands.setIcon(page, icon)
        dismiss()
    }
}

/// Emoji, symbols and own pictures for a page. The field takes every other emoji from the keyboard of the system.
struct IconPicker: View {
    private enum Kind { case emoji, symbol, picture }

    let icon: PageIcon?
    let onChange: (PageIcon) -> Void
    @State private var kind: Kind
    @State private var color: OptionColor?
    @State private var typed = ""
    @State private var isPicking = false
    @State private var isBusy = false
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    init(icon: PageIcon?, onChange: @escaping (PageIcon) -> Void) {
        self.icon = icon
        self.onChange = onChange
        switch icon {
        case .symbol(_, let color):
            _kind = State(initialValue: .symbol)
            _color = State(initialValue: color)
        case .picture: _kind = State(initialValue: .picture)
        default: _kind = State(initialValue: .emoji)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Segments(
                label: words("icon.kind"),
                options: [(.emoji, .text(words("icon.emoji"))), (.symbol, .text(words("icon.symbolKind"))), (.picture, .text(words("icon.picture")))], value: kind
            ) { kind = $0 }
            ThinScroll {
                VStack(alignment: .leading, spacing: 12) {
                    switch kind {
                    case .emoji: emoji
                    case .symbol: symbols
                    case .picture: pictures
                    }
                }
            }
        }
    }

    private func grid(@ViewBuilder _ cells: () -> some View) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36, maximum: 36), spacing: 0)], alignment: .leading, spacing: 0, content: cells)
    }

    private func cell(_ label: String, isOn: Bool, _ next: PageIcon, @ViewBuilder _ picture: @escaping () -> some View) -> some View {
        Button { onChange(next) } label: {
            Hovering { isHovered in
                picture().frame(width: 36, height: 36).background(isOn ? .ink.faded(0.08) : isHovered ? .muted.faded(0.6) : Tone.clear, in: .rect(cornerRadius: 2))
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.ink)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func heading(_ text: String) -> some View { Text(verbatim: text).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk) }

    // MARK: - Emoji

    /// Emoji that show in color by themselves, by their places in Unicode.
    private static let groups: [(name: String, places: [ClosedRange<UInt32>])] = [
        ("objects", [0x1F4A1...0x1F4A1, 0x1F4BB...0x1F4DD, 0x1F4E3...0x1F4E9, 0x1F4F0...0x1F4F2, 0x1F4F7...0x1F4FB, 0x1F511...0x1F517, 0x1F525...0x1F52E]),
        ("faces", [0x1F600...0x1F64F]), ("nature", [0x1F400...0x1F43E, 0x1F330...0x1F335, 0x1F337...0x1F343]),
        ("food", [0x1F345...0x1F37C, 0x1F950...0x1F96F]), ("activities", [0x1F380...0x1F393, 0x1F3A0...0x1F3C6]),
        ("places", [0x1F3E0...0x1F3F0, 0x1F680...0x1F6A5]),
    ]

    @ViewBuilder private var emoji: some View {
        TextBox(label: words("icon.typed"), text: $typed, placeholder: words("icon.typed")).onChange(of: typed) { _, text in
            typed = ""
            if let letter = text.trimmingCharacters(in: .whitespaces).first, Self.isPicture(letter) { onChange(.emoji(String(letter))) }
        }
        ForEach(Self.groups, id: \.name) { group in
            VStack(alignment: .leading, spacing: 4) {
                heading(words("icon.group.\(group.name)"))
                grid {
                    ForEach(group.places.flatMap { $0.compactMap(Unicode.Scalar.init) }.map(String.init), id: \.self) { value in
                        cell(value, isOn: icon == .emoji(value), .emoji(value)) { Text(verbatim: value).font(.system(size: 18)) }
                    }
                }
            }
        }
    }

    private static func isPicture(_ letter: Character) -> Bool {
        letter.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x20E3 }
            || (letter.unicodeScalars.first?.properties.isEmoji == true && letter.unicodeScalars.first!.value > 0x2000)
    }

    // MARK: - Symbols

    @ViewBuilder private var symbols: some View {
        ColorRow(label: words("icon.color"), noneLabel: words("style.none"), value: color) { next in
            color = next
            if case .symbol(let name, _)? = icon { onChange(.symbol(name: name, color: next)) }
        }
        grid {
            ForEach(PageIcon.symbols, id: \.key) { name, _ in
                let isOn = if case .symbol(let chosen, _)? = icon { chosen == name } else { false }
                cell(words("icon.symbol.\(name)"), isOn: isOn, .symbol(name: name, color: color)) {
                    PageIconView(icon: .symbol(name: name, color: color), size: 16)
                }
            }
        }
    }

    // MARK: - Pictures

    /// Every picture that is an icon somewhere, with the page that got it last.
    private var used: [(data: Data, page: MemoPage)] {
        var known: Set<Data> = []
        return store.pages.values.sorted { $0.updatedAt > $1.updatedAt }.compactMap { page in
            guard case .picture(let data)? = page.icon, known.insert(data).inserted else { return nil }
            return (data, page)
        }
    }

    @ViewBuilder private var pictures: some View {
        VStack(alignment: .leading, spacing: 8) {
            BoxButton(words("icon.pictureChoose"), icon: .imageUp, look: .outline, size: .sm, isBusy: isBusy) { isPicking = true }
            Text(verbatim: words("icon.pictureHint")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
        }
        .picturePicker(isPresented: $isPicking) { file in Task { await take(file) } }
        let used = used
        if !used.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                heading(words("icon.pictureUsed"))
                grid {
                    ForEach(used, id: \.data) { data, page in
                        cell(words("icon.pictureOf", ["name": .text(words.name(of: page))]), isOn: icon == .picture(data), .picture(data)) {
                            PageIconView(icon: .picture(data), size: 24)
                        }
                    }
                }
            }
        }
    }

    private func take(_ file: NewFile?) async {
        isBusy = true
        defer { isBusy = false }
        guard let file, let data = await SmallPicture.make(of: file.content) else { return toasts.fail(words("icon.pictureFailed")) }
        onChange(.picture(data))
    }
}

/// Makes an icon of a picture: the square in its middle, small enough to go along with every list.
nonisolated enum SmallPicture {
    /// What the hub takes. A list has the icon of every page in it, so they have to be small.
    private static let maxBytes = 8192
    private static let sides = [128, 96, 64, 48, 32]

    @concurrent static func make(of content: NewFile.Content) async -> Data? {
        let source: CGImageSource? = switch content {
        case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil)
        case .data(let data): CGImageSourceCreateWithData(data as CFData, nil)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1024,
        ]
        guard let source, let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let cut = min(picture.width, picture.height)
        let square = picture.cropping(to: CGRect(x: (picture.width - cut) / 2, y: (picture.height - cut) / 2, width: cut, height: cut)) ?? picture
        let isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(picture.alphaInfo)
        for side in sides {
            guard let small = draw(square, min(side, cut)) else { continue }
            for type in isOpaque ? [UTType.png, .jpeg] : [.png] {
                if let data = DrawingInk.encode(small, as: type, quality: 0.85), data.count <= maxBytes { return data }
            }
        }
        return nil
    }

    private static func draw(_ picture: CGImage, _ side: Int) -> CGImage? {
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        context?.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context?.makeImage()
    }
}

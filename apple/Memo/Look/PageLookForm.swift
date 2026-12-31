import MemoKit
import PhotosUI
import SwiftUI

/// How a memo looks. Everything shows at once.
struct PageLookForm: View {
    let pageId: String
    /// Whoever can only read a memo still chooses how it is shown on the own device.
    let isEditable: Bool
    @State private var isPicking = false
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if let page = store.pages[pageId] {
            ThinScroll {
                VStack(spacing: 0) {
                    if isEditable {
                        shared(page)
                        Hairline()
                    }
                    own
                }
            }
            .frame(width: 320)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            .picturePicker(isPresented: $isPicking) { file in Task { await putCover(page, file) } }
        }
    }

    // MARK: - For everybody

    private func shared(_ page: MemoPage) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text(verbatim: words("icon.title")).text(.xs, .medium).foregroundStyle(.ink)
                Spacer(minLength: 0)
                Button {
                    dismiss()
                    navigator.dialog = .pageIcon(page)
                } label: {
                    HStack(spacing: 6) {
                        PageIconView(icon: page.icon)
                        Text(verbatim: words("icon.choose"))
                    }
                }
                .buttonStyle(BoxButtonStyle(look: .outline, size: .sm))
            }
            cover(page)
            FormField(words("look.font")) {
                Segments(
                    label: words("look.font"), options: PageFont.allCases.map { ($0, .text(words("look.fontOf.\($0.rawValue)"))) },
                    value: page.style?.font ?? .standard
                ) { commands.changeStyle(page, ["font": $0 == .standard ? .null : .string($0.rawValue)]) }
            }
            FormField(words("look.paper")) {
                OptionBox(
                    label: words("look.paper"), options: PagePaper.allCases.map { ($0, words("look.paperOf.\($0.rawValue)")) }, value: page.style?.paper ?? .none
                ) { commands.changeStyle(page, ["paper": $0 == .none ? .null : .string($0.rawValue)]) }
            }
            SwitchField(words("look.small"), isOn: page.style?.isSmall ?? false) { commands.changeStyle(page, ["isSmall": $0 ? true : .null]) }
            SwitchField(words("look.wide"), isOn: page.style?.isWide ?? false) { commands.changeStyle(page, ["isWide": $0 ? true : .null]) }
        }
        .padding(16)
    }

    private func cover(_ page: MemoPage) -> some View {
        let color: OptionColor? = if case .color(let name)? = page.cover { OptionColor(rawValue: name) } else { nil }
        return VStack(alignment: .leading, spacing: 10) {
            ColorRow(label: words("look.cover"), noneLabel: words("look.coverNone"), value: color) { color in
                commands.setCover(page, color.map { .color($0.rawValue) })
            }
            HStack(spacing: 6) {
                BoxButton(words("look.coverPicture"), icon: .imageUp, look: .outline, size: .sm) { isPicking = true }
                if page.cover != nil { BoxButton(words("look.coverRemove"), look: .ghost, size: .sm) { commands.setCover(page, nil) } }
            }
            if case .file(let id, let offset)? = page.cover {
                LabeledSlider(
                    label: words("look.coverPlace"), value: (offset * 100).rounded(), display: "\(Int((offset * 100).rounded()))%", range: 0...100, step: 5
                ) { commands.setCover(page, .file(id: id, offset: $0 / 100)) }
            }
        }
    }

    /// Puts a picture of the device over a memo. It goes to the hub in the background.
    private func putCover(_ page: MemoPage, _ file: NewFile?) async {
        guard let file, file.info.kind == .image else { return toasts.fail(words("look.coverRefused")) }
        do {
            let added = try await store.files.add([file], pageId: page.isOwn ? nil : page.id)
            if let id = added.first?.id { commands.setCover(page, .file(id: id, offset: 0.5)) }
        } catch {
            toasts.fail(words("look.coverTooLarge"))
        }
    }

    // MARK: - On this device

    private var own: some View {
        let look = session.looks[pageId]
        return VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: words("look.here")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
            LabeledSlider(
                label: words("look.zoom"), value: look.zoom, display: "\(Int(look.zoom))%", range: DeviceLook.zooms, step: DeviceLook.zoomStep
            ) { session.looks[pageId].zoom = $0 }
            if look.zoom != 100 { BoxButton(words("look.zoomReset"), look: .outline, size: .sm) { session.looks[pageId].zoom = 100 } }
            FormField(words("look.theme")) {
                Segments(label: words("look.theme"), options: Theme.allCases.map { ($0, .text(words("look.themeOf.\($0.rawValue)"))) }, value: look.theme) {
                    session.looks[pageId].theme = $0
                }
            }
            Button {
                dismiss()
                navigator.open(.settings(.general, webhookId: nil))
            } label: {
                Text(verbatim: words("settingsPage.allMemosLook")).text(.xxs, lineHeight: 16).foregroundStyle(.ink).underline()
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lets the user take one picture of this device. On a phone it comes from the library of photos.
private struct PicturePicker: ViewModifier {
    @Binding var isPresented: Bool
    let onPick: (NewFile?) -> Void
    #if os(iOS)
        @State private var items: [PhotosPickerItem] = []
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .photosPicker(isPresented: $isPresented, selection: $items, maxSelectionCount: 1, matching: .images, preferredItemEncoding: .compatible)
                .onChange(of: items) {
                    guard !items.isEmpty else { return }
                    let chosen = items
                    items = []
                    Task { onPick(await PickedMedia.load(chosen).first) }
                }
        #else
            content.fileImporter(isPresented: $isPresented, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                Task {
                    let isOpened = url.startAccessingSecurityScopedResource()
                    defer { if isOpened { url.stopAccessingSecurityScopedResource() } }
                    // What the store reads later has to be there after the access ends.
                    guard let copy = PickedMedia.copy(url, nil, .image) else { return onPick(nil) }
                    onPick(try? await MediaReader.read(copy))
                }
            }
        #endif
    }
}

extension View {
    func picturePicker(isPresented: Binding<Bool>, onPick: @escaping (NewFile?) -> Void) -> some View {
        modifier(PicturePicker(isPresented: isPresented, onPick: onPick))
    }
}

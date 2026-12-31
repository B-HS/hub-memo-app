import MemoKit
import SwiftUI

/// Writes something down without choosing where. The hub puts it below the last quick note or makes a new one.
struct QuickNoteDialog: View {
    private static let shownNotes = 3

    @State private var note: QuickNote
    /// The address, when nothing else was pasted.
    @State private var pastedURL: String?
    @State private var found: [MemoPage] = []
    @State private var hasFailed = false
    @State private var isBusy = false
    @FocusState private var isFocused: Bool
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(note: QuickNote) { _note = State(initialValue: note) }

    private var text: String { note.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogFrame(words("quickNote"), description: words("quickNoteDescription")) {
            VStack(alignment: .leading, spacing: 12) {
                if let url = note.url { page(url) }
                FormField(words("quickNoteText"), error: hasFailed ? words("quickNoteFailed") : nil) {
                    TextArea(label: words("quickNoteText"), text: $note.text, hasError: hasFailed).focused($isFocused)
                }
                if !found.isEmpty { known }
            }
            .padding(16)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(words("quickNoteSubmit"), isBusy: isBusy, action: submit).keyboardShortcut(.return, modifiers: .command)
                .disabled(text.isEmpty && note.url == nil)
        }
        .onAppear { isFocused = true }
        .onChange(of: note.text) {
            hasFailed = false
            if !text.contains(where: \.isWhitespace), let url = URL(string: text), ["http", "https"].contains(url.scheme), url.host() != nil { pastedURL = text }
        }
        .task(id: note.url ?? pastedURL) {
            guard let url = note.url ?? pastedURL else { return found = [] }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            found = (try? await session.hub.findQuickNotes(about: url)) ?? []
        }
    }

    private func page(_ url: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !note.title.isEmpty { Text(verbatim: note.title).text(.xs, .medium, lineHeight: 20).foregroundStyle(.ink).lineLimit(1) }
            HStack(spacing: 6) {
                Icon(.link2, size: 12)
                Text(verbatim: URL(string: url)?.host() ?? url).text(.xxs, lineHeight: 16).lineLimit(1)
            }
            .foregroundStyle(.mutedInk)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.muted.faded(0.2))
        .overlay { Rectangle().strokeBorder(.border) }
    }

    private var known: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: words("quickNoteFound")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading).background(.muted.faded(0.3))
            ForEach(found.prefix(Self.shownNotes)) { page in
                Hairline()
                Button {
                    dismiss()
                    navigator.open(.page(page.id, in: .all))
                } label: {
                    Hovering { isHovered in
                        HStack(spacing: 8) {
                            Icon(.fileText, size: 14).foregroundStyle(.mutedInk)
                            Text(verbatim: words.name(of: page)).text(.xs, lineHeight: 20).foregroundStyle(.ink).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(isHovered ? .muted.faded(0.4) : Tone.clear)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
    }

    private func submit() {
        guard !isBusy, !text.isEmpty || note.url != nil else { return }
        var written = note
        written.text = text
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let page = try await session.hub.write(written)
                Task { await store.sync() }
                dismiss()
                toasts.offer(words("quickNoteWritten"), words("quickNoteOpen")) { navigator.open(.page(page.id, in: .all)) }
            } catch {
                hasFailed = true
            }
        }
    }
}

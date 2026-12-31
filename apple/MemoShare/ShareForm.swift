import MemoKit
import SwiftUI

/// Lets the user look at what goes into the memos, and add to it.
struct ShareForm: View {
    let items: [NSExtensionItem]
    let onClose: (_ isDone: Bool) -> Void
    @State private var handoff: Handoff?
    @State private var text = ""
    @State private var isBusy = false
    /// Says that it waits for the app.
    @State private var isWaiting = false
    @FocusState private var isWriting: Bool

    private let words = Words(WidgetSnapshot.read().flatMap { Language(rawValue: $0.language) } ?? .preferred)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(verbatim: words("app.share.title")).text(.xs, .semibold).foregroundStyle(.ink).padding(.horizontal, 14)
                Spacer(minLength: 0)
            }
            .frame(height: 39)
            line
            if isWaiting { note(words("app.share.waits")) } else if let handoff { form(handoff) } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            line
            HStack(spacing: 0) {
                button(words("cancel"), isStrong: false) {
                    handoff?.remove()
                    onClose(false)
                }
                .disabled(isBusy)
                button(words("app.share.save"), isStrong: true, action: save).disabled(isBusy || handoff == nil || isEmpty)
            }
            .frame(height: 44)
        }
        .background(.card)
        .task {
            let read = await ShareReader.read(items)
            text = read.text
            handoff = read
            isWriting = true
        }
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && handoff?.url == nil && handoff?.files.isEmpty != false }
    private var line: some View { Rectangle().fill(.border).frame(height: 1) }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func form(_ handoff: Handoff) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextEditor(text: $text).font(.memo(14)).foregroundStyle(.ink).scrollContentBackground(.hidden).padding(.horizontal, 9).padding(.vertical, 8)
                .focused($isWriting).accessibilityLabel(words("quickNoteText")).disabled(isBusy)
            if let url = handoff.url {
                line
                row(.link2, handoff.title.isEmpty ? url : handoff.title)
            }
            ForEach(handoff.files, id: \.self) { name in
                line
                row(.paperclip, name)
            }
        }
    }

    private func row(_ icon: IconName, _ name: String) -> some View {
        HStack(spacing: 8) {
            Icon(icon, size: 14).foregroundStyle(.mutedInk)
            Text(verbatim: name).text(.xs).foregroundStyle(.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 35)
    }

    private func button(_ label: String, isStrong: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: label).text(.xs, .medium).foregroundStyle(isStrong ? Tone.onStrong : .ink).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(isStrong ? Tone.strong : .card).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// Keeps it on the device first. Without files it goes to the hub at once, and the app does the rest when it is opened.
    private func save() {
        guard var handoff, !isBusy else { return }
        handoff.text = text
        let kept = handoff
        isBusy = true
        Task {
            do { try kept.write() } catch { return isBusy = false }
            if kept.files.isEmpty {
                let hub = HubClient(session: HubClient.makeSession(cookies: AppGroup.cookies))
                if (try? await hub.write(QuickNote(id: kept.id, text: kept.text, url: kept.url, title: kept.title))) != nil {
                    kept.remove()
                    return onClose(true)
                }
            }
            isWaiting = true
            try? await Task.sleep(for: .seconds(1.6))
            onClose(true)
        }
    }
}

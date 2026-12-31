import MemoKit
import SwiftUI
import UniformTypeIdentifiers

/// Takes a comment. An `@` finds the people who see the page.
struct CommentBox: View {
    private static let limit = 6

    let label: String
    let placeholder: String
    let submitLabel: String
    /// Who can be called with an `@`.
    var people: [MemoPerson] = []
    /// The page whose owner keeps the files that go along. `nil` where none can.
    var filesPageId: String?
    var isAutoFocused = false
    /// Something else goes along, so that nothing has to be written.
    var canBeEmpty = false
    var onCancel: (() -> Void)?
    /// Returns whether the hub has it. What was written stays otherwise.
    let onSubmit: (String) async -> Bool

    private struct Added: Identifiable {
        let id = UUID()
        let file: NewFile
    }

    @State private var text: String
    @State private var selection: TextSelection?
    @State private var kept: [CommentText.File]
    @State private var added: [Added] = []
    /// Those who are called in what was written before. Some of them may not see the page anymore.
    private let called: [MemoPerson]
    @State private var isBusy = false
    @State private var isPicking = false
    @State private var anchor = CGRect.zero
    @State private var id = UUID()
    @State private var choices = ChoiceState()
    @Environment(Floating.self) private var floating
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    init(
        _ label: String, placeholder: String, submitLabel: String, people: [MemoPerson] = [], filesPageId: String? = nil, text: String = "",
        isAutoFocused: Bool = false, canBeEmpty: Bool = false, onCancel: (() -> Void)? = nil, onSubmit: @escaping (String) async -> Bool
    ) {
        (self.label, self.placeholder, self.submitLabel, self.people, self.filesPageId) = (label, placeholder, submitLabel, people, filesPageId)
        (self.isAutoFocused, self.canBeEmpty, self.onCancel, self.onSubmit) = (isAutoFocused, canBeEmpty, onCancel, onSubmit)
        let split = CommentText.splitFiles(text)
        let decoded = CommentText.decode(split.text)
        called = decoded.people
        _text = State(initialValue: decoded.text)
        _kept = State(initialValue: split.files)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextArea(
                label: label, text: $text, placeholder: placeholder, lines: 3, maxLines: 10, isAutoFocused: isAutoFocused, selection: $selection, onKey: take
            )
            .background(.card)
            .allowsHitTesting(!isBusy)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { anchor = $0 }
            .onChange(of: text) {
                if text.count > CommentText.maxLength { text = String(text.prefix(CommentText.maxLength)) }
                choices.isClosed = false
                showPeople()
            }
            .onChange(of: selection) { showPeople() }
            .onDisappear { floating.hide(id) }
            if !kept.isEmpty || !added.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(kept) { file in chip(file.name) { kept.removeAll { $0.id == file.id } } }
                    ForEach(added) { file in chip(file.file.info.name) { added.removeAll { $0.id == file.id } } }
                }
            }
            HStack(spacing: 8) {
                if filesPageId != nil {
                    IconButton(words("comment.fileAdd"), .paperclip, size: .sm) { isPicking = true }.foregroundStyle(.mutedInk).disabled(isBusy)
                        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item], allowsMultipleSelection: true) { if case .success(let urls) = $0 { add(urls) } }
                }
                Spacer(minLength: 0)
                if let onCancel { BoxButton(words("cancel"), look: .ghost, size: .sm, action: onCancel).disabled(isBusy) }
                BoxButton(submitLabel, isBusy: isBusy, action: submit).disabled(isEmpty)
            }
        }
    }

    private var isEmpty: Bool { text.allSatisfy(\.isWhitespace) && kept.isEmpty && added.isEmpty && !canBeEmpty }

    private func chip(_ name: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: name).text(.xxs).lineLimit(1).padding(.leading, 8)
            IconButton(words("comment.fileRemove", ["name": .text(name)]), .x, size: .xs, action: onRemove).disabled(isBusy)
        }
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border) }
    }

    private func submit() {
        guard !isEmpty, !isBusy else { return }
        isBusy = true
        floating.hide(id)
        Task {
            if let files = await sendFiles() {
                let written = CommentText.encode(text.trimmingCharacters(in: .whitespacesAndNewlines), callable + called)
                if await onSubmit(CommentText.join(written, files)) { (text, kept, added) = ("", [], []) }
            }
            isBusy = false
        }
    }

    // MARK: - Files

    private func add(_ urls: [URL]) {
        Task {
            let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { for url in opened { url.stopAccessingSecurityScopedResource() } }
            for url in urls {
                guard let file = try? await MediaReader.read(url) else { continue }
                if (file.info.sizeBytes ?? 0) > 0 { added.append(Added(file: file)) } else { toasts.fail(words("fileEmpty")) }
            }
        }
    }

    /// Returns all files once the hub has them, or `nil` when it does not take one.
    private func sendFiles() async -> [CommentText.File]? {
        guard !added.isEmpty else { return kept }
        if let sent = try? await store.files.add(added.map(\.file), pageId: filesPageId) {
            var hasAll = true
            for file in sent where await !store.files.waitForArrival(file.id) { hasAll = false }
            if hasAll { return kept + zip(sent, added).map { CommentText.File(id: $0.id, name: $1.file.info.name) } }
        }
        toasts.fail(words("fileRefusedLarge"))
        return nil
    }

    // MARK: - People

    private var callable: [MemoPerson] {
        people.isEmpty ? [] : people + [MemoPerson(id: CommentText.everybody, name: words("comment.everybody"), image: nil)]
    }

    /// The text before the caret. While something is chosen nobody is looked for.
    private var before: Substring? {
        guard let selection, case .selection(let range) = selection.indices else { return text[...] }
        guard range.isEmpty, range.lowerBound <= text.endIndex else { return nil }
        return text[..<range.lowerBound]
    }

    private func showPeople() {
        let query = before.flatMap { CommentText.query(in: String($0)) }
        let found = query.map { CommentText.people(callable, like: $0) }?.prefix(Self.limit) ?? []
        let isFinished = found.count == 1 && found.first?.name == query
        let old = choices.choices.map(\.id)
        choices.choices = isFinished ? [] : found.map { person in
            CursorChoice(id: person.id, label: person.name, icon: person.id == CommentText.everybody ? .users : .user) { call(person) }
        }
        if choices.choices.map(\.id) != old { choices.active = 0 }
        guard !choices.choices.isEmpty, !choices.isClosed else { return floating.hide(id) }
        floating.show(
            FloatingItem(
                id: id, kind: .choices(anchor: anchor), content: AnyView(ChoiceBox(state: choices, label: words("comment.people")) { $0.run() }), onDismiss: {}))
    }

    private func call(_ person: MemoPerson) {
        guard let before, let query = CommentText.query(in: String(before)) else { return }
        let start = before.dropLast(query.count + 1)
        let written = "\(start)@\(person.name) "
        text = written + text[before.endIndex...].drop { $0 == " " }
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: written.count))
        floating.hide(id)
    }

    private func take(_ press: KeyPress) -> KeyPress.Result {
        if press.key == .return, press.modifiers.contains(.command) {
            submit()
            return .handled
        }
        let isChoosing = !choices.choices.isEmpty && !choices.isClosed
        guard isChoosing else {
            guard press.key == .escape, let onCancel else { return .ignored }
            onCancel()
            return .handled
        }
        switch press.key {
        case .upArrow: choices.step(-1)
        case .downArrow: choices.step(1)
        case .return, .tab: choices.choices[min(choices.active, choices.choices.count - 1)].run()
        case .escape:
            choices.isClosed = true
            floating.hide(id)
        default: return .ignored
        }
        return .handled
    }
}

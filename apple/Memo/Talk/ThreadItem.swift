import MemoKit
import SwiftUI

/// One conversation: what it is about, what was said, and a box for an answer.
struct ThreadItem: View {
    let page: MemoPage
    let thread: MemoThread
    let threads: PageThreads
    let isActive: Bool
    /// What it is about, in the words of the text.
    let placeText: String?
    /// The text is still there.
    let hasText: Bool
    let onOpen: () -> Void
    @State private var editingId: String?
    @State private var isAnswering = false
    @State private var busyKey: String?
    @TalkTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.people) private var people
    @Environment(\.words) private var words

    private var me: String { session.account.id }
    private var canTalk: Bool { page.allows(.commenter) }
    private var canManage: Bool { page.allows(.manager) }
    private var filesPageId: String? { page.isEditable ? page.id : nil }
    private var isMine: Bool { thread.author?.id == me }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            head
            if let suggestion = thread.suggestion { ChangeView(suggestion) }
            if thread.suggestion != nil, thread.comments.isEmpty {
                HStack(spacing: 8) {
                    Text(verbatim: thread.author?.name ?? words("database.somebody")).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
                    MemoTime(moment: thread.createdAt)
                }
            }
            ForEach(thread.comments, content: comment)
            if thread.isWaiting, page.isEditable || isMine {
                HStack(spacing: 8) {
                    if page.isEditable { BoxButton(words("comment.accept"), size: .sm, isBusy: busyKey == "accepted") { answer(.accepted) }.disabled(busyKey != nil) }
                    BoxButton(words(page.isEditable ? "comment.reject" : "comment.withdraw"), look: .outline, size: .sm, isBusy: busyKey == "rejected") { answer(.rejected) }
                        .disabled(busyKey != nil)
                }
            }
            if let outcome = thread.outcome { Text(verbatim: words("comment.\(outcome.rawValue)")).text(.xxs).foregroundStyle(.mutedInk) }
            reply
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isActive ? Tone.ink.faded(0.05) : .card)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func run(_ key: String, _ work: @escaping () async throws -> Void) {
        guard busyKey == nil else { return }
        busyKey = key
        Task {
            _ = await tools.run(work)
            busyKey = nil
        }
    }

    private func answer(_ outcome: MemoThread.Outcome) {
        guard busyKey == nil else { return }
        busyKey = outcome.rawValue
        Task {
            await tools.answer(thread, outcome, in: threads)
            busyKey = nil
        }
    }

    // MARK: - What it is about

    private var place: String {
        if let suggestion = thread.suggestion { return words("comment.suggested.\(suggestion.type.rawValue)") }
        return placeText ?? words(thread.propertyId != nil ? "comment.onProperty" : thread.blockId == nil ? "comment.onPage" : "comment.onBlock")
    }

    private var head: some View {
        HStack(alignment: .top, spacing: 4) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: place).lineLimit(2).multilineTextAlignment(.leading)
                    if !hasText { Text(verbatim: words("comment.textGone")) }
                }
                .text(.xxs, lineHeight: 16)
                .foregroundStyle(.mutedInk)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(.signal).frame(width: 2) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
            if canTalk, !thread.isWaiting, thread.outcome != .accepted {
                let isResolved = thread.state == .resolved
                IconButton(words(isResolved ? "comment.reopen" : "comment.resolve"), isResolved ? .rotateCcw : .check, size: .xs) {
                    run("resolve") { try await threads.settle(thread.id, isResolved: !isResolved) }
                }
                .foregroundStyle(.mutedInk)
                .disabled(busyKey != nil)
            }
            menu(words("comment.threadMenu"), threadActions)
        }
    }

    private func menu(_ label: String, _ actions: [MenuAction]) -> some View {
        BoxMenu { MenuRows(actions: actions) } label: { isOpen in
            Hovering { isHovered in
                Icon(.ellipsis, size: 14).foregroundStyle(isOpen || isHovered ? Tone.ink : .mutedInk).frame(width: 24, height: 24)
                    .background(isOpen || isHovered ? Tone.muted : .clear, in: .rect(cornerRadius: 2)).contentShape(.rect)
            }
        }
        .accessibilityLabel(label)
    }

    private var threadActions: [MenuAction] {
        var actions = [
            MenuAction("link", words("comment.copyLink"), .link2) {
                Clipboard.copy(MemoRoute.page(PagePlace(pageId: page.id, threadId: thread.id)).url.absoluteString)
                toasts.show(Toast(text: words("comment.linkCopied"), kind: .success))
            }
        ]
        if canTalk, isMine || canManage {
            actions.append(MenuAction("remove", words("comment.removeThread"), .trash2, isDestructive: true) { run("remove") { try await threads.remove(thread.id) } })
        }
        return actions
    }

    // MARK: - What was said

    private func comment(_ comment: MemoThread.Comment) -> some View {
        let name = comment.author?.name ?? words("database.somebody")
        let isOwn = comment.author?.id == me
        var actions: [MenuAction] = []
        if isOwn { actions.append(MenuAction("edit", words("comment.edit"), .penLine) { editingId = comment.id }) }
        if isOwn || canManage {
            actions.append(MenuAction("remove", words("comment.remove"), .trash2, isDestructive: true) { run(comment.id) { try await threads.removeComment(comment.id, of: thread.id) } })
        }
        return HStack(alignment: .top, spacing: 10) {
            Avatar(name: name, address: comment.author?.image, size: 24)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: name).text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1)
                    MemoTime(moment: comment.createdAt)
                    if comment.editedAt != nil { Text(verbatim: words("comment.edited")).text(.xxs).foregroundStyle(.mutedInk).fixedSize() }
                    Spacer(minLength: 0)
                    if canTalk, !actions.isEmpty, editingId != comment.id { menu(words("comment.menu", ["name": .text(name)]), actions) }
                }
                .frame(minHeight: 24)
                if editingId == comment.id {
                    CommentBox(
                        words("comment.edit"), placeholder: words("comment.placeholder"), submitLabel: words("comment.save"), people: people, filesPageId: filesPageId,
                        text: comment.text, isAutoFocused: true, onCancel: { editingId = nil }
                    ) { next in
                        let isDone = next == comment.text ? true : await tools.run { try await threads.change(comment.id, to: next) }
                        if isDone { editingId = nil }
                        return isDone
                    }
                } else {
                    CommentWords(text: comment.text)
                    ReactionBar(reactions: comment.reactions, me: me, isEditable: canTalk && thread.state == .open) { emoji, isGiven in
                        Task { _ = await tools.run { try await threads.react(to: comment.id, emoji, isGiven: isGiven) } }
                    }
                }
            }
        }
    }

    @ViewBuilder private var reply: some View {
        if canTalk, thread.state == .open {
            if isAnswering {
                CommentBox(
                    words("comment.reply"), placeholder: words(people.isEmpty ? "comment.placeholder" : "comment.placeholderPeople"), submitLabel: words("comment.reply"),
                    people: people, filesPageId: filesPageId, isAutoFocused: true, onCancel: { isAnswering = false }
                ) { text in
                    let isDone = await tools.run { try await threads.reply(to: thread.id, text) }
                    if isDone { isAnswering = false }
                    return isDone
                }
            } else {
                BoxButton(words("comment.reply"), look: .ghost, size: .xs) { isAnswering = true }.foregroundStyle(.mutedInk).padding(.leading, -8)
            }
        }
    }
}

/// The words of a comment. Whoever is called in it stands out, a link to another memo opens here, and files stand below.
private struct CommentWords: View {
    let text: String

    var body: some View {
        let (words, files) = CommentText.splitFiles(text)
        VStack(alignment: .leading, spacing: 6) {
            if !words.isEmpty {
                // Pictures from elsewhere would tell their server who reads the comment.
                let shown = words.replacing(/!\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }.replacing(/([^\n])\n(?!\n)/) { "\($0.output.1)  \n" }
                MarkdownView(markdown: shown) { link in
                    guard link.path().hasPrefix("/app/u/") else { return nil }
                    var look = AttributeContainer()
                    look.font = .memo(TextSize.xs.rawValue, .medium)
                    look.backgroundColor = Tone.muted.color
                    return look
                }
                .opensMemos()
            }
            if !files.isEmpty { FlowLayout(spacing: 8, lineSpacing: 8) { ForEach(files) { CommentFileView(file: $0) } } }
        }
    }
}

/// A file of a comment: a picture as it is, and any other one by its name. A press saves it.
private struct CommentFileView: View {
    let file: CommentText.File
    @FileCommands private var actions
    @Environment(\.words) private var words

    var body: some View {
        WithFile(file.id) { opened in
            Button { actions.download(file.id, file.name) } label: {
                if let picture = picture(opened) {
                    Image(platform: picture).resizable().scaledToFit().frame(maxWidth: 240, maxHeight: 160).overlay { Rectangle().strokeBorder(.border) }
                } else {
                    HStack(spacing: 8) {
                        Icon(.paperclip, size: 12).foregroundStyle(.mutedInk)
                        Text(verbatim: file.name).text(.xxs, lineHeight: 16).foregroundStyle(.ink).lineLimit(1)
                        if opened.status == .gone {
                            Text(verbatim: words("comment.fileGone")).text(.xxs).foregroundStyle(.mutedInk)
                        } else if let size = opened.info?.sizeBytes {
                            Text(verbatim: FileSize.format(size)).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk).fixedSize()
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(.card)
                    .overlay { Rectangle().strokeBorder(.border) }
                }
            }
            .buttonStyle(.plain)
            .disabled(!opened.isShown)
            .accessibilityLabel(words("comment.fileSave", ["name": .text(file.name)]))
        }
    }

    private func picture(_ file: OpenFile) -> PlatformImage? {
        guard let info = file.info, info.kind == .image || info.kind == .drawing || info.kind == .scan, let thumbnail = file.thumbnail else { return nil }
        return PictureAddress.read(thumbnail).flatMap(PlatformImage.init(data:))
    }
}

/// What people gave a comment, and a button to give something.
private struct ReactionBar: View {
    private static let emoji = ["👍", "❤️", "😄", "🎉", "👀", "✅"]

    let reactions: [MemoThread.Reaction]
    /// The user, whose own reactions a press takes back.
    let me: String
    let isEditable: Bool
    let onReact: (String, Bool) -> Void
    @State private var isOpen = false
    @Environment(\.words) private var words

    private func isMine(_ reaction: MemoThread.Reaction) -> Bool { reaction.people.contains { $0?.id == me } }

    var body: some View {
        if !reactions.isEmpty || isEditable {
            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(reactions, id: \.emoji) { reaction in
                    let isMine = isMine(reaction)
                    Button { onReact(reaction.emoji, !isMine) } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: reaction.emoji).text(.xs)
                            Text(reaction.people.count, format: .number).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.ink)
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                        .background(isMine ? Tone.muted : .clear)
                        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(isMine ? Tone.ink : .border) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(isEditable)
                    .help(reaction.people.map { $0?.name ?? words("database.somebody") }.joined(separator: ", "))
                    .accessibilityLabel(words("comment.reactionOf", ["emoji": .text(reaction.emoji), "count": .count(reaction.people.count)]))
                    .accessibilityAddTraits(isMine ? .isSelected : [])
                }
                if isEditable {
                    IconButton(words("comment.react"), .smilePlus, size: .xs) { isOpen = true }
                        .foregroundStyle(.mutedInk)
                        .box(isPresented: $isOpen) {
                            HStack(spacing: 0) {
                                ForEach(Self.emoji, id: \.self) { emoji in
                                    let isGiven = reactions.contains { $0.emoji == emoji && isMine($0) }
                                    Button {
                                        isOpen = false
                                        onReact(emoji, !isGiven)
                                    } label: {
                                        Hovering { Text(verbatim: emoji).text(.base).frame(width: 32, height: 32).background($0 || isGiven ? Tone.muted : .clear).contentShape(.rect) }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(4)
                        }
                }
            }
        }
    }
}

/// What somebody wants to change: what is there now, and what should be there.
struct ChangeView: View {
    let before: String?
    let after: String?

    init(before: String?, after: String?) { (self.before, self.after) = (before, after) }

    init(_ suggestion: MemoThread.Suggestion) {
        before = suggestion.type == .insert ? nil : suggestion.before
        after = suggestion.type == .delete ? nil : suggestion.text ?? suggestion.markdown
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let before, !before.isEmpty { line(before, .destructive, .mutedInk).strikethrough() }
            if let after, !after.isEmpty { line(after, .success, .ink) }
        }
    }

    private func line(_ text: String, _ tone: Tone, _ ink: Tone) -> some View {
        Text(verbatim: text).text(.xs, lineHeight: 19).foregroundStyle(ink)
            .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.faded(0.1))
            .overlay(alignment: .leading) { Rectangle().fill(tone).frame(width: 2) }
    }
}

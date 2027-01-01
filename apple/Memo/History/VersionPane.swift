import MemoCore
import MemoKit
import SwiftUI

/// An earlier state of a memo beside its history, with what it changed in the one before.
struct VersionPane: View {
    let page: MemoPage
    let view: ListView
    let versionId: String
    @State private var isChangedOnly = false
    @State private var showsAuthors = Sample.showsAuthors
    @State private var isRestoring = false
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var list: MemoRoute { .page(PagePlace(pageId: page.id, view: view, history: .list)) }
    private var isNarrow: Bool { width == .phone }

    var body: some View {
        let history = store.history(of: page.id)
        let version = history.version(versionId)
        let comparison: VersionComparison? = if case .ready(let found)? = history.comparisons[versionId] { found } else { nil }

        MemoPane {
            if !width.hasList { BarIconButton(words("historyBack"), .chevronLeft, line: .trailing) { navigator.goUp(to: list) } }
        } trail: {
            HStack(spacing: 6) {
                Button { navigator.open(page.route(in: view)) } label: {
                    Text(verbatim: words.name(of: page)).text(.xs).foregroundStyle(.mutedInk).lineLimit(1)
                }
                .buttonStyle(.plain)
                Icon(.chevronRight, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: version.map { Self.brief($0.createdAt, beside: Moment.now) } ?? "").text(.xs, .semibold).monospacedDigit().foregroundStyle(.ink)
                    .lineLimit(1).fixedSize()
            }
        } end: {
            if !isNarrow { switches(history, comparison) }
            if let version {
                BarMenu(words("versionActions"), .ellipsis) { MenuRows(actions: commands.versionActions(version, of: page.id, next: list)) }
            }
            if !isNarrow { restoreButton(version) }
        } status: {
            Text(verbatim: words("versionRestoreHint")).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
        } actions: {
            if isNarrow { restoreButton(version) }
        } content: {
            VStack(spacing: 0) {
                if let version { heading(version, history, comparison) }
                content(history, version, comparison)
            }
        }
        .task(id: versionId) { await history.compare(versionId) }
        .task(id: "\(showsAuthors) \(versionId) \(version == nil)") { if showsAuthors { await history.findAuthors(of: versionId) } }
    }

    /// The time alone when both are of the same day.
    private static func brief(_ time: String, beside other: String) -> String {
        Moment.day(time) == Moment.day(other) ? Moment.read(time).map(Moment.time) ?? "" : Moment.whole(time)
    }

    private func restoreButton(_ version: MemoVersion?) -> some View {
        BarButton(words("versionRestore"), icon: .rotateCcw, look: .strong, line: .none, isBusy: isRestoring) {
            isRestoring = true
            Task {
                if await commands.restoreVersion(versionId, of: page.id) { navigator.open(page.route(in: view)) }
                isRestoring = false
            }
        }
        .disabled(version == nil)
    }

    // MARK: - What is compared

    private func heading(_ version: MemoVersion, _ history: PageHistory, _ comparison: VersionComparison?) -> some View {
        let earlier = history.entries.versionBefore(versionId)
        let isCompared = earlier != nil && !showsAuthors
        let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(spacing: 0) {
            layout {
                Text(
                    verbatim: isCompared
                        ? words("versionCompared", ["time": .text(Self.brief(earlier?.createdAt ?? "", beside: version.createdAt))]) : words.name(of: version)
                )
                .text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1)
                if isCompared, !isNarrow, let comparison { Text(verbatim: changes(comparison)).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
                if isNarrow { HStack(spacing: 20) { switches(history, comparison) } } else { Spacer(minLength: 0) }
            }
            .padding(.leading, Hand.side)
            .padding(.vertical, isNarrow ? 12 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: isNarrow ? nil : BarHeight.section - 1)
            Hairline()
        }
        .background(.card)
    }

    private func changes(_ comparison: VersionComparison) -> String {
        if comparison.lineCount > 0 {
            return words("versionChanges", ["added": .count(comparison.addedLines), "removed": .count(comparison.removedLines)])
        }
        return words(comparison.formerTitle == nil ? "versionUnchanged" : "versionTitleChanged")
    }

    /// The versions of a memo that only one person has are all theirs.
    @ViewBuilder private func switches(_ history: PageHistory, _ comparison: VersionComparison?) -> some View {
        if Set(history.entries.versions.compactMap(\.userName)).count > 1 {
            smallSwitch("versionAuthors", isOn: showsAuthors) { showsAuthors = $0 }
        }
        if !showsAuthors, let comparison, comparison.lineCount > 0 {
            smallSwitch("versionChangedOnly", isOn: isChangedOnly) { isChangedOnly = $0 }
        }
    }

    private func smallSwitch(_ key: String, isOn: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: words(key)).text(.xxs).foregroundStyle(.mutedInk).fixedSize()
            BoxSwitch(label: words(key), isOn: isOn, onChange: onChange)
        }
        .padding(.horizontal, Hand.side)
    }

    // MARK: - The text

    @ViewBuilder private func content(_ history: PageHistory, _ version: MemoVersion?, _ comparison: VersionComparison?) -> some View {
        if version == nil, history.hasFailed {
            failure { await history.refresh() }
        } else if version == nil, !history.lacks(versionId) {
            top { EmptyBox(words("versionUnknownTitle"), description: words("versionUnknownDescription"), icon: .history) }
        } else if showsAuthors {
            switch history.authors[versionId] {
            case .ready(let authored)?:
                text(authored.body, key: "authors") {
                    if let comparison { names(comparison) }
                    AuthorList(names: authored.authors)
                }
            case .outdated?: top { outdated }
            case .failed?: failure { await history.findAuthors(of: versionId) }
            default: RowSkeleton(count: 4)
            }
        } else {
            switch history.comparisons[versionId] {
            case .ready(let found)?: text(isChangedOnly ? found.changed : found.body, key: "changes \(isChangedOnly)") { names(found) }
            case .outdated?: top { outdated }
            case .failed?: failure { await history.compare(versionId) }
            default: RowSkeleton(count: 4)
            }
        }
    }

    private func text(_ body: MemoCore.Body, key: String, @ViewBuilder head: @escaping () -> some View) -> some View {
        ViewedText(core: body, page: page, label: words("versionLabel")) { VStack(alignment: .leading, spacing: 16, content: head) }.id("\(versionId) \(key)")
    }

    private func names(_ comparison: VersionComparison) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let former = comparison.formerTitle {
                Text(verbatim: former.isEmpty ? words("nameless") : former).text(.sm, lineHeight: 24).strikethrough().foregroundStyle(.mutedInk)
            }
            Text(verbatim: comparison.title.isEmpty ? words("nameless") : comparison.title).text(isNarrow ? .xl : .xxl, .semibold).foregroundStyle(.ink)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func top(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content()
            Spacer(minLength: 0)
        }
    }

    private var outdated: some View { NoticeBox(words("bodyOutdated")).padding(24) }

    private func failure(_ retry: @escaping () async -> Void) -> some View {
        top {
            EmptyBox(words("historyFailed"), description: words("historyFailedDescription"), icon: .cloudOff) {
                BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await retry() } }
            }
        }
    }
}

/// Which color is whose.
private struct AuthorList: View {
    let names: [String]
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            VStack(alignment: .leading, spacing: 8) {
                FlowLayout(spacing: 16, lineSpacing: 6) {
                    ForEach(Array(names.enumerated()), id: \.element) { index, name in
                        HStack(spacing: 8) {
                            Rectangle().fill(Tone.people[index % Tone.people.count]).frame(width: 10, height: 10)
                            Text(verbatim: name).text(.xs).foregroundStyle(.ink).lineLimit(1)
                        }
                    }
                }
                Text(verbatim: words("versionAuthorsHint")).text(.xxs, lineHeight: 16.5).foregroundStyle(.mutedInk)
            }
            .padding(.vertical, 10)
            Hairline()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(words("versionAuthors"))
    }
}

/// A text that is only read, such as an earlier state of a memo, with something above it. Nothing in it is folded.
struct ViewedText<Head: View>: View {
    let core: MemoCore.Body
    let page: MemoPage
    let label: String
    @ViewBuilder let head: () -> Head
    @State private var editor: BodyEditor?
    @Environment(MemoStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        ZStack {
            if let editor {
                PageText(
                    editor: editor, layout: PageLayout(isNarrow: width == .phone), shortcuts: store.settings.shortcuts, label: label,
                    parts: PageParts(head: AnyView(head())))
                    .background { InlineHost(editor: editor) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { open() }
        .onDisappear {
            editor?.close()
            editor = nil
        }
        .onChange(of: scheme) { editor?.styler = styler }
        .onChange(of: ArtRoom.shared.arrivals) { editor?.refreshFormulas() }
    }

    private var styler: LineStyler { LineStyler.of(page, scale: 1, store: store, words: words, isDark: scheme == .dark) }

    private func open() {
        guard editor == nil else { return }
        let next = BodyEditor(body: MemoBody(viewing: core, of: page.id), styler: styler, isUnfolded: true)
        next.isEditable = false
        editor = next
    }
}

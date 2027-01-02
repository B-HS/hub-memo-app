import MemoKit
import SwiftUI
import UniformTypeIdentifiers

/// Brings memos in from elsewhere, and takes all of them along.
struct TransferSettings: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        SettingButton(words("transfer.import"), hint: words("transfer.settingsImport"), action: words("settingsPage.start")) { navigator.dialog = .importMemos }
        SettingButton(words("transfer.export"), hint: words("transfer.settingsExport"), action: words("settingsPage.start")) { navigator.dialog = .export(nil) }
    }
}

/// Tells when an import has ended or stopped while the user did something else, and when one is left from before.
struct ImportNews: ViewModifier {
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    func body(content: Content) -> some View {
        content
            .task { if session.imports.restore() { tell("leftNews") } }
            .onChange(of: session.imports.status) { _, status in
                if status == .done { tell("finishedNews") }
                if status == .waiting, session.imports.failure != nil { tell("stoppedNews") }
            }
    }

    private func tell(_ news: String) {
        if case .importMemos = navigator.dialog { return }
        toasts.offer(words("transfer.\(news)"), words("transfer.show")) { navigator.dialog = .importMemos }
    }
}

/// Lists what an import or an export has left out, so that nobody finds out later.
private struct LeftList: View {
    let title: String
    let items: [(name: String, reason: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).text(.xs, .medium).monospacedDigit().foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            BoundedScroll(256) {
                LazyVStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { index in
                        if index > 0 { Hairline() }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: items[index].name).text(.xs, .medium).foregroundStyle(.ink)
                            Text(verbatim: items[index].reason).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .overlay { Rectangle().strokeBorder(.border) }
        }
    }
}

private struct Note: View {
    let text: String
    var tone = Tone.mutedInk

    var body: some View { Text(verbatim: text).text(.xs, lineHeight: 19.5).monospacedDigit().foregroundStyle(tone) }
}

/// Brings memos in from other applications. It goes on after the dialog is closed.
struct ImportDialog: View {
    private static let types: [UTType] = [.zip, .plainText, .html, .commaSeparatedText, .pdf, .rtf, .rtfd] + ["md", "markdown", "enex", "docx"].compactMap { UTType(filenameExtension: $0) }
    private static let endings: Set = ["zip", "md", "markdown", "txt", "html", "htm", "enex", "csv", "docx", "pdf"]
    private static let sources = ["files", "documents", "notion", "evernote"]

    @State private var isPicking = false
    @State private var isTargeted = false
    @State private var files: [ChosenFile] = []
    @State private var isPreparing = false
    #if os(macOS)
        @State private var notes = AppleNotes()
    #endif
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var imports: ImportRoom { session.imports }

    var body: some View {
        DialogFrame(words("transfer.import"), description: words("transfer.importDescription")) {
            BoundedScroll(480) { VStack(alignment: .leading, spacing: 12) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                .overlay {
                    if isTargeted, imports.status == .idle, !isChoosingNotes {
                        Text(verbatim: words("transfer.drop")).text(.xs, .medium).foregroundStyle(.ink).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.popover.faded(0.92)).overlay { Rectangle().strokeBorder(.ink) }
                    }
                }
        } footer: {
            BoxButton(words(imports.status == .idle ? "cancel" : "close"), look: .ghost, size: .sm, action: dismiss)
            actions
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: Self.types, allowsMultipleSelection: true) { if case .success(let urls) = $0 { choose(urls) } }
        .dropDestination(for: URL.self) { urls, _ in
            guard imports.status == .idle, !isChoosingNotes else { return false }
            choose(urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .onDisappear {
            imports.dismiss()
            forget()
            #if os(macOS)
                notes.leave()
            #endif
        }
        #if os(macOS) && DEBUG
            .task {
                guard let folder = Sample.appleNotes else { return }
                while !session.store.isComplete { try? await Task.sleep(for: .milliseconds(50)) }
                readNotes(folder)
            }
        #endif
    }

    /// Whether the folders of Apple Notes show instead of the files.
    private var isChoosingNotes: Bool {
        #if os(macOS)
            notes.library != nil
        #else
            false
        #endif
    }

    private var canBegin: Bool {
        #if os(macOS)
            if notes.library != nil { return notes.count > 0 && notes.hasRoom }
        #endif
        return !files.isEmpty
    }

    @ViewBuilder private var content: some View {
        switch imports.status {
        case .idle where isPreparing, .reading: RowSkeleton(count: 3).accessibilityLabel(words("transfer.reading"))
        #if os(macOS)
            case .idle where isChoosingNotes: AppleNotesChoice(notes: notes)
        #endif
        case .idle: choice
        case .sending:
            LabeledProgress(
                label: imports.fileName.map { words("transfer.sendingFile", ["name": .text($0)]) } ?? words("transfer.importing"), value: Double(imports.doneCount),
                total: Double(imports.count ?? 0), text: words("transfer.progress", ["done": .count(imports.doneCount), "count": .count(imports.count ?? 0)]))
            Note(text: words("app.importGoesOn"))
        case .waiting:
            Note(text: words("transfer.stopped.\(imports.failure?.rawValue ?? "paused")"), tone: .ink)
            Note(text: words("transfer.stoppedAt", ["count": .count(imports.importedCount)]))
            left
        case .done:
            Note(text: words("transfer.imported", ["count": .count(imports.importedCount)]), tone: .ink)
            left
        }
    }

    @ViewBuilder private var left: some View {
        if !imports.left.isEmpty {
            LeftList(
                title: words("transfer.left", ["count": .count(imports.left.count)]),
                items: imports.left.map { ($0.name, reason($0)) })
        }
    }

    /// The web app has no words for what only this app can read.
    private func reason(_ left: ImportLeft) -> String {
        let own = "app.importReason.\(left.reason.rawValue)"
        return words(words.has(own) ? own : "transfer.importReason.\(left.reason.rawValue)", ["count": .count(left.count ?? 0)])
    }

    @ViewBuilder private var choice: some View {
        Button { isPicking = true } label: {
            Hovering { isHovered in
                VStack(spacing: 8) {
                    Icon(.fileUp, size: 20).foregroundStyle(.mutedInk)
                    Text(verbatim: words("transfer.choose")).text(.xs, .medium).foregroundStyle(.ink)
                    Text(verbatim: words("transfer.types")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 96)
                .background(isHovered ? Tone.muted.faded(0.4) : .clear)
                .overlay { Rectangle().strokeBorder(.border) }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        if files.isEmpty {
            #if os(macOS)
                AppleNotesButton { readNotes() }
            #endif
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Self.sources.map { words("transfer.source.\($0)") } + [words("app.richText")], id: \.self) { source in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "•").text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk)
                        Note(text: source, tone: .ink)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            BoundedScroll(192) {
                LazyVStack(spacing: 0) {
                    ForEach(files, id: \.self) { file in
                        if file != files.first { Hairline() }
                        HStack(spacing: 8) {
                            Text(verbatim: file.path).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(verbatim: FileSize.format(file.size)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.mutedInk)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: BarHeight.section - 1)
                    }
                }
            }
            .overlay { Rectangle().strokeBorder(.border) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("transfer.chosen"))
        }
    }

    @ViewBuilder private var actions: some View {
        switch imports.status {
        case .idle: BoxButton(words("transfer.import"), size: .sm, isBusy: isPreparing, action: begin).disabled(!canBegin)
        case .reading, .sending: BoxButton(words("transfer.pause"), look: .outline, size: .sm) { imports.pause() }
        case .waiting:
            BoxButton(words("transfer.discard"), look: .outline, size: .sm) { imports.discard() }
            BoxButton(words("transfer.resume"), size: .sm) { imports.resume() }
        case .done:
            if let folderId = imports.folderId {
                BoxButton(words("transfer.openFolder"), size: .sm) {
                    navigator.open(.list(.pages(.folder(folderId))))
                    dismiss()
                }
            }
        }
    }

    /// Copies what was chosen, because this app may read it only for a moment.
    private func choose(_ urls: [URL]) {
        forget()
        let folder = FileManager.default.temporaryDirectory.appending(path: "chosen-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            files = try urls.enumerated().flatMap { index, url -> [ChosenFile] in
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                if RichTextFile.endings.contains(url.pathExtension.lowercased()) { return try RichTextFile.open(url, into: folder) }
                guard Self.endings.contains(url.pathExtension.lowercased()) else { return [] }
                let copy = folder.appending(path: String(index))
                try FileManager.default.copyItem(at: url, to: copy)
                let values = try copy.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                return [ChosenFile(path: url.lastPathComponent, url: copy, modifiedAt: values.contentModificationDate, size: values.fileSize ?? 0)]
            }
        } catch {
            toasts.fail(words("transfer.importReason.unreadable"))
        }
    }

    private func forget() {
        if let folder = files.first?.url.deletingLastPathComponent() { try? FileManager.default.removeItem(at: folder) }
        files = []
    }

    #if os(macOS)
        private func readNotes(_ folder: URL? = nil) {
            isPreparing = true
            Task {
                defer { isPreparing = false }
                do { if try await notes.open(folder, for: session, words: words) { forget() } } catch {
                    let failure = error as? AppleNotes.Failure ?? .unreadable
                    toasts.fail(words(failure == .needsConnection ? "transfer.needsConnection" : "app.notes.\(failure.rawValue)"))
                }
            }
        }

        private func beginNotes() {
            isPreparing = true
            Task {
                defer { isPreparing = false }
                do { try await notes.begin(imports, words: words) } catch {
                    Log.error("Apple 메모를 가져오지 못했다", error)
                    toasts.fail(words("transfer.stopped.failed"))
                }
            }
        }
    #endif

    /// The hub has to know the folder that the memos go into, so what waits on this device goes first.
    private func begin() {
        #if os(macOS)
            if notes.library != nil { return beginNotes() }
        #endif
        isPreparing = true
        Task {
            defer { isPreparing = false }
            do { try await session.store.sendEverything() } catch { return toasts.fail(words("transfer.needsConnection")) }
            do {
                try await imports.begin(files, memoParentId: session.store.pages.notesFolder?.id, name: words("transfer.folderName"))
                forget()
            } catch {
                toasts.fail(words("transfer.stopped.failed"))
            }
        }
    }
}

/// Makes an archive that opens without the app.
struct ExportDialog: View {
    let root: MemoPage?
    @State private var format = ExportFormat.markdown
    @State private var plan: ExportPlan?
    @State private var work: ExportWork?
    @State private var includesLocked = false
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var status: ExportWork.Status { work?.status ?? .idle }
    private var count: Int { plan?.count ?? 0 }

    private var description: String {
        let count = ["count": WordValue.count(count)]
        return root.map { words("transfer.exportSome", count.merging(["name": .text(words.name(of: $0))]) { $1 }) } ?? words("transfer.exportAll", count)
    }

    var body: some View {
        DialogFrame(words("transfer.export"), description: description) {
            VStack(alignment: .leading, spacing: 16) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            if case .running = status { BoxButton(words("cancel"), look: .ghost, size: .sm) { work?.stop() } } else {
                BoxButton(words(isDone ? "close" : "cancel"), look: .ghost, size: .sm, action: dismiss)
            }
            if !isDone { BoxButton(words("transfer.exportSubmit"), size: .sm, isBusy: work?.isBusy == true, action: start).disabled(count == 0) }
        }
        .onAppear { work = ExportWork(hub: session.hub) }
        .onChange(of: session.store.pages.count, initial: true) {
            guard case .idle = status else { return }
            plan = ExportPlan(session.store.pages, Array(session.store.sources.values), root: root, name: words.name)
        }
        .onDisappear { if work?.isBusy == true { work?.stop() } }
    }

    /// The locked memos that are open now.
    private var openableIds: [String] { (plan?.lockedIds ?? []).filter { session.store.vault.isOpen(session.store.pages[$0]?.encryption) } }

    private var isDone: Bool { if case .done = status { true } else { false } }

    @ViewBuilder private var content: some View {
        switch status {
        case .preparing: RowSkeleton(count: 2).accessibilityLabel(words("transfer.preparing"))
        case .running(let done):
            LabeledProgress(
                label: words("transfer.exporting"), value: Double(done), total: Double(count),
                text: words("transfer.progress", ["done": .count(done), "count": .count(count)]))
            Note(text: words("transfer.staysOpen"))
        case .done(let count, let left):
            Note(text: words("transfer.exported", ["count": .count(count)]), tone: .ink)
            if !left.isEmpty {
                LeftList(title: words("transfer.left", ["count": .count(left.count)]), items: left.map { ($0.name, words("transfer.exportReason.\($0.reason.rawValue)")) })
            }
        case .idle, .failed:
            VStack(alignment: .leading, spacing: 6) {
                FormField(words("transfer.format")) {
                    Segments(
                        label: words("transfer.format"), options: ExportFormat.allCases.map { ($0, .text(words("transfer.formatName.\($0.rawValue)"))) }, value: format, fillsWidth: true
                    ) { format = $0 }
                }
                Text(verbatim: words("transfer.formatHint.\(format.rawValue)")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
            }
            if let plan, !plan.lockedIds.isEmpty {
                if openableIds.isEmpty { Note(text: words("transfer.lockedLeft", ["count": .count(plan.lockedIds.count)])) } else {
                    SwitchField(words("transfer.lockedInclude", ["count": .count(openableIds.count)]), hint: words("transfer.lockedWarning"), isOn: includesLocked) { includesLocked = $0 }
                }
            }
            if case .failed(let failure) = status { Note(text: words("transfer.exportFailed.\(failure.rawValue)"), tone: .destructive) }
        }
    }

    private func start() {
        guard let plan, let work else { return }
        let name = root.map { words.name(of: $0) } ?? words("transfer.everything")
        // A locked memo becomes one that anybody can read, so it only goes along when the user has said so.
        let lockedIds = includesLocked ? openableIds : []
        work.start(plan, as: format, language: words.language.rawValue) { [store = session.store, words] in
            try await store.sendEverything()
            var opened: [String: OpenedMemo] = [:]
            for id in lockedIds { opened[id] = try await store.openForExport(id, name: words.name) }
            return opened
        } take: { archive in
            try FileSaver.save(archive, "\(ArchiveName.safe(name)).zip")
        }
    }
}

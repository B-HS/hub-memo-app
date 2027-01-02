#if os(macOS)
    import AppKit
    import MemoKit
    import SwiftUI

    /// What the user lets this app read of Apple Notes, for as long as the dialog is open.
    @MainActor @Observable final class AppleNotes {
        enum Failure: String, Error { case wrongFolder, blocked, unreadable, needsConnection }

        private(set) var library: NotesLibrary?
        /// How many bytes the files of the user may still take up.
        private(set) var room: Int?
        var chosenIds: Set<String> = []
        @ObservationIgnored private var root: URL?
        @ObservationIgnored private var isLeft = false

        var folders: [NotesLibrary.Folder] { library?.folders ?? [] }
        private var chosen: [NotesLibrary.Folder] { folders.filter { chosenIds.contains($0.id) } }
        var count: Int { chosen.reduce(0) { $0 + $1.count } }
        var size: Int { chosen.reduce(0) { $0 + $1.size } }
        var hasRoom: Bool { room.map { size <= $0 } ?? true }

        /// What the user should know before it begins, for the folders that are chosen.
        func notes(_ words: Words) -> [String] {
            let facts: [(name: String, count: KeyPath<NotesLibrary.Folder, Int>)] = [
                ("known", \.knownCount), ("locked", \.lockedCount), ("distant", \.distantCount), ("missingFiles", \.missingFileCount),
            ]
            return facts.compactMap { fact in
                let count = chosen.reduce(0) { $0 + $1[keyPath: fact.count] }
                return count == 0 ? nil : words("app.notes.\(fact.name)", ["count": .count(count)])
            }
        }

        /// The folders below one, which are chosen together with it.
        func family(of folder: NotesLibrary.Folder) -> [NotesLibrary.Folder] {
            guard let index = folders.firstIndex(of: folder) else { return [] }
            return [folder] + folders[(index + 1)...].prefix { $0.depth > folder.depth }
        }

        /// Asks for the folder in the panel of the system. The system lets an app read nothing of another one before that.
        private static func ask(_ words: Words) -> URL? {
            // In the sandbox, the home folder is one of the app's own.
            guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
            let panel = NSOpenPanel()
            panel.directoryURL = URL(filePath: String(cString: home)).appending(path: "Library/Group Containers/\(NotesLibrary.folderName)", directoryHint: .isDirectory)
            (panel.canChooseDirectories, panel.canChooseFiles) = (true, false)
            (panel.message, panel.prompt) = (words("app.notes.panel"), words("app.notes.allow"))
            return panel.runModal() == .OK ? panel.url : nil
        }

        /// Reads which notes there are. Returns `false` when the user has changed their mind.
        func open(_ folder: URL? = nil, for session: MemoSession, words: Words) async throws -> Bool {
            guard let folder = folder ?? Self.ask(words) else { return false }
            forget()
            let isScoped = folder.startAccessingSecurityScopedResource()
            do {
                let inside = folder.appending(path: NotesLibrary.folderName, directoryHint: .isDirectory)
                guard let root = [folder, inside].first(where: NotesLibrary.isLibrary) else {
                    throw folder.lastPathComponent == NotesLibrary.folderName ? Failure.blocked : .wrongFolder
                }
                // Only what the app knows of can be left alone.
                do { try await session.store.sendEverything() } catch { throw Failure.needsConnection }
                guard session.store.isComplete else { throw Failure.needsConnection }
                let (known, userId, name) = (Set(session.store.pages.keys), session.store.userId, words("app.notes.defaultFolder"))
                do {
                    library = try await Task.detached { try NotesLibrary.open(root, userId: userId, notesName: name) { known.contains($0) } }.value
                } catch {
                    Log.error("Apple 메모를 읽지 못했다", error)
                    throw Failure.unreadable
                }
                room = await session.imports.readRoom()
                chosenIds = Set(folders.map(\.id))
                if isScoped { self.root = folder }
                if isLeft { forget() }
                return !isLeft
            } catch {
                if isScoped { folder.stopAccessingSecurityScopedResource() }
                throw error
            }
        }

        func begin(_ imports: ImportRoom, words: Words) async throws {
            guard let library else { return }
            // From here on it goes on without the dialog.
            let (root, chosenIds) = (root, chosenIds)
            (self.library, self.root) = (nil, nil)
            defer {
                library.close()
                root?.stopAccessingSecurityScopedResource()
            }
            try await imports.begin(library, chosenIds, name: words("app.notes.folderName")) { url in
                (try? Data(contentsOf: url)).flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
            }
        }

        /// The dialog is gone.
        func leave() {
            isLeft = true
            forget()
        }

        private func forget() {
            library?.close()
            root?.stopAccessingSecurityScopedResource()
            (library, root, room, chosenIds) = (nil, nil, nil, [])
        }
    }

    /// Leads to the notes of the other application.
    struct AppleNotesButton: View {
        let action: () -> Void
        @Environment(\.words) private var words

        var body: some View {
            Button(action: action) {
                Hovering { isHovered in
                    HStack(spacing: 12) {
                        Icon(.notebookPen, size: 20).foregroundStyle(.mutedInk)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: words("app.notes.title")).text(.xs, .medium).foregroundStyle(.ink)
                            Text(verbatim: words("app.notes.hint")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(isHovered ? Tone.muted.faded(0.4) : .clear)
                    .overlay { Rectangle().strokeBorder(.border) }
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// The folders of Apple Notes, of which the user chooses those that come along.
    struct AppleNotesChoice: View {
        let notes: AppleNotes
        @Environment(\.words) private var words

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: words("app.notes.folders")).text(.xs, .medium).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                BoundedScroll(256) {
                    LazyVStack(spacing: 0) {
                        ForEach(notes.folders) { folder in
                            if folder != notes.folders.first { Hairline() }
                            row(folder)
                        }
                    }
                }
                .overlay { Rectangle().strokeBorder(.border) }
            }
            VStack(alignment: .leading, spacing: 6) {
                let size = FileSize.format(notes.size)
                line(notes.count == 0 ? words("app.notes.nothingNew") : words("app.notes.chosen", ["count": .count(notes.count), "size": .text(size)]), .ink)
                if !notes.hasRoom { line(words("app.notes.noRoom", ["size": .text(size), "room": .text(FileSize.format(notes.room ?? 0))]), .destructive) }
                ForEach(notes.notes(words), id: \.self) { line($0, .mutedInk) }
            }
        }

        private func line(_ text: String, _ tone: Tone) -> some View {
            Text(verbatim: text).text(.xs, lineHeight: 19.5).monospacedDigit().foregroundStyle(tone).fixedSize(horizontal: false, vertical: true)
        }

        private func row(_ folder: NotesLibrary.Folder) -> some View {
            let family = notes.family(of: folder)
            let chosen = family.count { notes.chosenIds.contains($0.id) }
            let isOn: Bool? = chosen == 0 ? false : chosen == family.count ? true : nil
            func choose(_ isOn: Bool) { if isOn { notes.chosenIds.formUnion(family.map(\.id)) } else { notes.chosenIds.subtract(family.map(\.id)) } }
            return HStack(spacing: 8) {
                Checkbox(label: folder.name, isOn: isOn, onChange: choose)
                Text(verbatim: folder.name).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(verbatim: String(family.reduce(0) { $0 + $1.count })).text(.xs).monospacedDigit().foregroundStyle(.mutedInk)
            }
            .padding(.leading, 12 + Double(folder.depth) * 16)
            .padding(.trailing, 12)
            .frame(height: BarHeight.section - 1)
            .contentShape(.rect)
            .onTapGesture { choose(isOn != true) }
        }
    }
#endif

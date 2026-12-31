import AVFoundation
import MemoCore
import MemoKit
import SwiftUI

/// Plays one sound.
@Observable final class SoundPlayer {
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    @ObservationIgnored private let player: AVPlayer
    @ObservationIgnored private var observer: Any?

    init(_ asset: AVURLAsset, duration: Double?) {
        player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        self.duration = duration ?? 0
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 5), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.follow(time.seconds) }
        }
        if duration == nil { Task { [weak self] in if let found = try? await asset.load(.duration).seconds, found.isFinite { self?.duration = found } } }
    }

    isolated deinit { if let observer { player.removeTimeObserver(observer) } }

    private func follow(_ seconds: Double) {
        guard seconds.isFinite else { return }
        time = seconds
        isPlaying = player.timeControlStatus != .paused
        if duration > 0, seconds >= duration - 0.05, !isPlaying { time = duration }
    }

    func toggle() {
        guard !isPlaying else { return pause() }
        if duration > 0, time >= duration - 0.1 { player.seek(to: .zero) }
        #if os(iOS)
            // A recording that goes on would lose its microphone.
            if AVAudioSession.sharedInstance().category != .playAndRecord { try? AVAudioSession.sharedInstance().setCategory(.playback) }
        #endif
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func play(from seconds: Double) {
        seek(to: seconds)
        if !isPlaying { toggle() }
    }
}

/// A sound in the text with its player and what was heard in it.
struct AudioBlock: View {
    let model: BlockModel
    @State private var player: SoundPlayer?
    @State private var isRenaming = false
    @State private var isReading = false
    /// The minutes of a meeting are offered once.
    @State private var isMeetingOver = false
    @FileCommands private var actions
    @RecordTools private var records
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        if let fileId = model.attributes["fileId"].string {
            // A new recording has no file yet.
            if let recording = own(fileId), !recording.place.goesOn { card(fileId, nil) } else { WithFile(fileId) { file in card(fileId, file) }.id(fileId) }
        }
    }

    private func own(_ fileId: String) -> Recording? {
        guard let recording = session.recorder.recording, recording.place.blockFileId == fileId else { return nil }
        return recording
    }

    private func name(_ file: OpenFile?) -> String {
        [model.attributes["caption"].string ?? "", file?.info?.name ?? ""].first { !$0.isEmpty } ?? words("blockCard.audio")
    }

    private var isLocked: Bool { model.editor.flatMap { store.pages[$0.body.pageId] }?.isLocked ?? false }

    private func card(_ fileId: String, _ file: OpenFile?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Icon(.mic, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: name(file)).text(.xs, lineHeight: 20).foregroundStyle(.ink).lineLimit(1)
                Spacer(minLength: 0)
                if let recording = own(fileId) { RecordedTime(recording: recording).padding(.trailing, 12) } else {
                    FileMenu(words("fileMenu", ["name": .text(name(file))]), actions: menu(fileId, file))
                }
            }
            .padding(.leading, 12)
            .frame(height: 32)
            if let file {
                if let player {
                    Hairline()
                    SoundControls(player: player, name: name(file))
                }
                if file.status != .loading, file.status != .ready {
                    Hairline()
                    FileNote(file: file).padding(.horizontal, 12).padding(.vertical, 6)
                }
                if file.isShown, !isLocked { transcript(fileId, file) }
            }
        }
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border) }
        .frame(maxWidth: 448, alignment: .leading)
        .padding(.vertical, 2)
        .onChange(of: file?.url, initial: true) { _, url in
            player = url.map { SoundPlayer(session.hub.asset($0), duration: file?.info?.durationMs.map { Double($0) / 1000 }) }
        }
        .onAppear {
            guard session.recorder.finishedMeetingId == fileId else { return }
            session.recorder.finishedMeetingId = nil
            (isReading, isMeetingOver) = (true, true)
        }
        .onDisappear { player?.pause() }
        .dialog(isPresented: $isRenaming) {
            PromptDialog(title: words("rename"), label: words("fileName"), text: name(file), confirmLabel: words("renameSubmit"), maxLength: 255) { next in
                model.set(["caption": .string(next)])
                if file?.status == .ready, !isLocked { actions.rename(fileId, next) }
            }
        }
    }

    @ViewBuilder private func transcript(_ fileId: String, _ file: OpenFile) -> some View {
        Hairline()
        Button { isReading.toggle() } label: {
            Hovering { isHovered in
                HStack(spacing: 6) {
                    Icon(.captions, size: 14)
                    Text(verbatim: words("transcript")).text(.xxs)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.mutedInk)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(isHovered ? Tone.muted : .clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        if isReading { TranscriptView(fileId: fileId, name: name(file), model: model, asksForMinutes: $isMeetingOver) { player?.play(from: $0) } }
    }

    private func menu(_ fileId: String, _ file: OpenFile?) -> [MenuAction] {
        var menu: [MenuAction] = []
        if model.isEditable, session.recorder.recording == nil, let file, file.isShown, file.status != .refused, let pageId = model.editor?.body.pageId {
            menu.append(
                MenuAction("record", words("recordGoOn"), .plus) {
                    player?.pause()
                    Task { _ = await records.start(RecordingPlace(pageId: pageId, blockFileId: fileId, name: name(file), goesOn: true)) }
                })
        }
        if model.isEditable { menu.append(MenuAction("rename", words("rename"), .pencilLine) { isRenaming = true }) }
        if let file, file.isShown {
            menu.append(MenuAction("download", words("fileDownload"), .download) { actions.download(fileId, file.info?.name ?? name(file)) })
        }
        if model.isEditable { menu.append(MenuAction("remove", words("remove"), .trash2, isDestructive: true) { model.remove() }) }
        return menu
    }
}

/// Plays, stops and goes to another place of a sound.
private struct SoundControls: View {
    let player: SoundPlayer
    let name: String

    var body: some View {
        HStack(spacing: 10) {
            Button { player.toggle() } label: {
                Icon(player.isPlaying ? .pause : .play, size: 14).foregroundStyle(.ink).frame(width: 40, height: 40).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(player.isPlaying ? .isSelected : [])
            Text(verbatim: SoundTime.format(player.time)).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk)
            GeometryReader { room in
                let share = player.duration > 0 ? min(player.time / player.duration, 1) : 0
                ZStack(alignment: .leading) {
                    Rectangle().fill(.border).frame(height: 2)
                    Rectangle().fill(.ink).frame(width: room.size.width * share, height: 2)
                    Rectangle().fill(.ink).frame(width: 2, height: 12).offset(x: (room.size.width - 2) * share)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { player.seek(to: min(max($0.location.x / max(room.size.width, 1), 0), 1) * player.duration) })
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(SoundTime.format(player.time))
            .accessibilityAdjustableAction { player.seek(to: min(max(player.time + ($0 == .increment ? 5 : -5), 0), player.duration)) }
            Text(verbatim: SoundTime.format(player.duration)).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk)
        }
        .padding(.trailing, 12)
        .frame(height: 40)
    }
}

/// What was heard in a sound. A press on a line plays the sound from there.
private struct TranscriptView: View {
    private enum Asked: Identifiable {
        case summary, minutes
        var id: Self { self }
    }

    let fileId: String
    let name: String
    let model: BlockModel
    @Binding var asksForMinutes: Bool
    let onSeek: (Double) -> Void
    @State private var asked: Asked?
    @State private var parts: [SpokenPart]?
    @State private var hasFailed = false
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            if let parts {
                if parts.isEmpty {
                    Text(verbatim: words("transcriptEmpty")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).padding(.horizontal, 12).padding(.vertical, 10)
                } else {
                    lines(parts)
                    Hairline()
                    HStack(spacing: 4) {
                        BoxButton(words("askCopy"), icon: .copy, look: .ghost, size: .xs) {
                            Clipboard.copy(parts.map(\.text).joined(separator: "\n"))
                            toasts.show(Toast(text: words("transcriptCopied"), kind: .success))
                        }
                        if model.isEditable {
                            BoxButton(words("transcriptInsert"), icon: .textCursorInput, look: .ghost, size: .xs) {
                                model.editor?.insertBelow(
                                    model.key, parts.map { ["type": "paragraph", "content": [["type": "text", "text": .string($0.text)]]] })
                            }
                            BoxButton(words("soundSummarize"), icon: .sparkles, look: .ghost, size: .xs) { asked = .summary }
                            BoxButton(words("meeting"), icon: .users, look: .ghost, size: .xs) { asked = .minutes }
                        }
                    }
                    .padding(4)
                }
            } else if hasFailed {
                HStack(spacing: 8) {
                    Text(verbatim: words("transcriptLoadFailed")).text(.xs).foregroundStyle(.mutedInk)
                    BoxButton(words("retry"), look: .outline, size: .xs) { Task { await load() } }
                }
                .padding(12)
            } else {
                RowSkeleton(count: 3)
            }
        }
        .task(id: session.recorder.heardCount) { await load() }
        .dialog(item: $asked) { kind in
            if let parts, let editor = model.editor {
                let writer = store.markdownWriter(words)
                let question = kind == .summary ? SoundQuestion.summary : .minutes(notes: WritingTarget.whole(editor.root, writer))
                AIAnswerDialog(
                    title: words(kind == .summary ? "soundSummary" : "meeting"), description: words(kind == .summary ? "soundSummaryDescription" : "minutesDescription"),
                    messages: question.messages(about: parts, name: name)
                ) { text in
                    [AIAnswerAction(id: "insert", label: words("soundSummaryInsert")) { insert(text) }]
                }
            }
        }
    }

    /// What is still on its way to the hub is read here.
    private func load() async {
        hasFailed = false
        do { parts = if let kept = session.recorder.unsent.all[fileId] { kept } else { try await session.hub.readTranscript(fileId) } } catch { hasFailed = true }
        guard asksForMinutes, parts?.isEmpty == false else { return }
        asksForMinutes = false
        asked = .minutes
    }

    private func insert(_ answer: String) {
        guard let blocks = readMarkdown(text: answer).flatMap({ JSON(stored: $0).array }) else { return }
        model.editor?.insertBelow(model.key, blocks)
    }

    private func lines(_ parts: [SpokenPart]) -> some View {
        ThinScroll {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    let time = SoundTime.format(part.startMs / 1000)
                    Button { onSeek(part.startMs / 1000) } label: {
                        Hovering { isHovered in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(verbatim: time).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk).frame(width: 40, alignment: .leading)
                                Text(verbatim: part.text).text(.xs, lineHeight: 20).foregroundStyle(.ink).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(isHovered ? Tone.muted.faded(0.6) : .clear)
                            .contentShape(.rect)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(words("transcriptPlay", ["time": .text(time), "text": .text(part.text)]))
                }
            }
            .padding(.vertical, 4)
        }
        .frame(height: min(256, Double(parts.count) * 28 + 8))
    }
}

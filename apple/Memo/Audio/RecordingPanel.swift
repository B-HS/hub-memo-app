import MemoKit
import SwiftUI

/// Begins recordings and says why one could not.
@propertyWrapper struct RecordTools: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    struct Tools {
        let recorder: Recorder
        let toasts: Toasts
        let words: Words

        private static let meetingLevel = 2.0

        func start(_ place: RecordingPlace) async -> Bool {
            do {
                try await recorder.start(place)
                return true
            } catch {
                let reason =
                    switch error {
                    case .busy: "recordRunning"
                    case .refused: "app.record.refused"
                    case .missing: "recordMissing"
                    }
                toasts.fail(words(reason))
                return false
            }
        }

        /// Records into a new sound at the caret. It stands in the text from the beginning, so that the user can write below it.
        func insert(into editor: BodyEditor, isMeeting: Bool = false) async {
            let fileId = UUID().uuidString.lowercased()
            let name = "\(words(isMeeting ? "meeting" : "recording")) \(Moment.whole(Date.now.ISO8601Format()))"
            guard await start(RecordingPlace(pageId: editor.body.pageId, blockFileId: fileId, name: name, isMeeting: isMeeting)) else { return }
            let sound: JSON = ["type": "audio", "attrs": ["fileId": .string(fileId), "caption": .string(name)]]
            let title: JSON = ["type": "heading", "attrs": ["level": .number(Self.meetingLevel)], "content": [["type": "text", "text": .string(name)]]]
            editor.insertBlocks(isMeeting ? [title, sound] : [sound])
        }
    }

    var wrappedValue: Tools { Tools(recorder: session.recorder, toasts: toasts, words: words) }
}

/// How long the recording is, with a light that blinks as long as it goes on.
struct RecordedTime: View {
    let recording: Recording

    var body: some View {
        TimelineView(.periodic(from: recording.startedAt, by: recording.status == .recording ? 0.5 : 60)) { moment in
            let isDim = Int(moment.date.timeIntervalSince(recording.startedAt) * 2) % 2 == 1
            HStack(spacing: 6) {
                Circle().fill(recording.status == .recording ? .destructive : .mutedInk).frame(width: 8, height: 8).opacity(recording.status == .recording && isDim ? 0.5 : 1)
                    .accessibilityHidden(true)
                Text(verbatim: SoundTime.format(recording.ms / 1000)).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.ink)
            }
            .fixedSize()
        }
    }
}

/// Shows the running recording above every screen, so that it can be ended from anywhere.
struct RecordingPanel: ViewModifier {
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var recorder: Recorder { session.recorder }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: width == .phone ? .bottom : .bottomTrailing) {
                if let recording = recorder.recording {
                    RecordingBox(recording: recording).frame(maxWidth: width == .phone ? .infinity : 384).padding(.horizontal, 12).padding(.bottom, 64)
                }
            }
            .task { recorder.sendHeard() }
            .onChange(of: recorder.news.count) {
                guard scenePhase != .background else { return }
                switch recorder.news.last {
                case .saved: toasts.show(Toast(text: words("recordSaved"), kind: .success))
                case .apart: toasts.fail(words("recordApart"))
                case .kept: toasts.fail(words("app.record.kept"))
                case .deaf: toasts.fail(words("recordDeaf"))
                }
            }
    }
}

private struct RecordingBox: View {
    let recording: Recording
    @State private var isAskingToListen = false
    @State private var isAskingToDiscard = false
    @AppStorage(DeviceKey.agreesToListening) private var hasAgreed = false
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    private var recorder: Recorder { session.recorder }
    private var page: MemoPage? { store.pages[recording.place.pageId] }
    private var isSaving: Bool { recording.status == .saving }
    /// The hub would get what was heard in a locked memo as plain text.
    private var canWriteDown: Bool { page?.isLocked == false && SpeechListener.recognizer(for: words.language) != nil }
    private var lastWords: String? { recording.hearing.isEmpty ? recording.heard.last?.text : recording.hearing }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                RecordedTime(recording: recording).padding(.leading, 12)
                Button { if let page { navigator.open(page.route()) } } label: {
                    Hovering { isHovered in
                        Text(verbatim: page.map(words.name(of:)) ?? "").text(.xxs).foregroundStyle(isHovered ? .ink : .mutedInk).lineLimit(1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                if canWriteDown {
                    BarIconButton(words(recording.isListening ? "recordListenStop" : "recordListen"), .captions, isActive: recording.isListening) { Task { await toggleListening() } }
                        .disabled(isSaving)
                }
                BarIconButton(words(recording.status == .paused ? "recordResume" : "recordPause"), recording.status == .paused ? .play : .pause) {
                    if recording.status == .paused { recorder.resume() } else { recorder.pause() }
                }
                .disabled(isSaving)
                BarIconButton(words("recordDiscard"), .trash2) { isAskingToDiscard = true }.disabled(isSaving)
                BarButton(words("recordFinish"), icon: .check, look: .strong, line: .none, isBusy: isSaving) { Background.finish { await recorder.finish() } }
            }
            .frame(height: 40)
            if recording.isListening {
                Hairline()
                Text(verbatim: lastWords ?? words("recordHearing")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).lineLimit(2).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border) }
        .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("recording"))
        .task { if recording.place.isMeeting, canWriteDown, !recording.isListening { await toggleListening() } }
        .dialog(isPresented: $isAskingToListen) {
            ConfirmDialog(
                title: words("recordListenTitle"), description: words(recording.place.isMeeting ? "app.record.meetingListen" : "app.record.listen"),
                confirmLabel: words("recordListen"), isDestructive: false
            ) {
                hasAgreed = true
                Task { await listen() }
            }
        }
        .dialog(isPresented: $isAskingToDiscard) {
            ConfirmDialog(
                title: words("recordDiscardTitle"), description: words(recording.place.goesOn ? "recordDiscardAdded" : "recordDiscardDescription"),
                confirmLabel: words("recordDiscard"), onConfirm: recorder.discard)
        }
    }

    /// Asks first where the sound leaves the device.
    private func toggleListening() async {
        if recording.isListening { return recorder.stopListening() }
        let isLocal = SpeechListener.recognizer(for: words.language)?.supportsOnDeviceRecognition == true
        if isLocal || hasAgreed { await listen() } else { isAskingToListen = true }
    }

    private func listen() async {
        if await SpeechListener.ask() { recorder.listen(in: words.language) } else { toasts.fail(words("app.record.listenRefused")) }
    }
}

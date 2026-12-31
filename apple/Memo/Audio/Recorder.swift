import AVFoundation
import MemoKit
import SwiftUI

/// Where a recording goes.
struct RecordingPlace {
    let pageId: String
    /// What stands in the text until the recording has a file. It is the sound itself when that goes on.
    let blockFileId: String
    let name: String
    /// Whether the sound goes on that stands there.
    var goesOn = false
    /// What is said becomes the minutes of a meeting.
    var isMeeting = false
}

struct Recording {
    enum Status { case recording, paused, saving }

    let place: RecordingPlace
    var status = Status.recording
    /// What was recorded before the last pause.
    var keptMs = 0.0
    var startedAt = Date.now
    var isListening = false
    /// What is being said now.
    var hearing = ""
    var heard: [SpokenPart] = []

    /// How long it is by now.
    var ms: Double { keptMs + (status == .recording ? Date.now.timeIntervalSince(startedAt) * 1000 : 0) }
}

/// Records apart from the screens, so that the user can go on writing, also in another memo.
@Observable final class Recorder {
    enum Refusal: Error { case busy, refused, missing }
    /// `apart` means that a sound could not go on, so that the new part stands on its own.
    enum News { case saved, apart, kept, deaf }

    private(set) var recording: Recording?
    /// What there is to tell the user, and how often there was something.
    private(set) var news: (count: Int, last: News) = (0, .saved)
    /// Counts the texts that were heard, for whoever shows one.
    private(set) var heardCount = 0
    /// The sound of a meeting that is over and has no minutes yet.
    var finishedMeetingId: String?

    @ObservationIgnored private let store: MemoStore
    @ObservationIgnored private let hub: HubClient
    @ObservationIgnored let unsent: UnsentTranscripts
    @ObservationIgnored private var capture: SoundCapture?
    @ObservationIgnored private var listener: SpeechListener?
    /// Keeps the text open, so that the sound finds its place although the user looks at something else.
    @ObservationIgnored private var body: MemoBody?
    @ObservationIgnored private var language: Language?
    @ObservationIgnored private var isStarting = false

    init(hub: HubClient, store: MemoStore, defaults: UserDefaults) {
        (self.hub, self.store) = (hub, store)
        unsent = UnsentTranscripts(defaults)
    }

    private func tell(_ last: News) { news = (news.count + 1, last) }

    func start(_ place: RecordingPlace) async throws(Refusal) {
        guard recording == nil, !isStarting else { throw .busy }
        isStarting = true
        defer { isStarting = false }
        guard await AVAudioApplication.requestRecordPermission() else { throw .refused }
        do {
            let capture = try SoundCapture()
            try capture.start()
            capture.onInterruption = { [weak self] in self?.pause() }
            self.capture = capture
        } catch {
            Log.error("녹음을 시작하지 못했다", error)
            throw .missing
        }
        body = store.openBody(place.pageId)
        recording = Recording(place: place)
    }

    func pause() {
        guard recording?.status == .recording else { return }
        stopHearing()
        capture?.pause()
        stopClock()
        recording?.status = .paused
    }

    /// Reads the time first, because nothing may be read of what is being changed.
    private func stopClock() {
        guard let ms = recording?.ms else { return }
        recording?.keptMs = ms
    }

    func resume() {
        guard recording?.status == .paused else { return }
        do { try capture?.resume() } catch { return Log.error("녹음을 이어 가지 못했다", error) }
        recording?.startedAt = .now
        recording?.status = .recording
        hearOn()
    }

    // MARK: - Writing down

    /// Writes down what is said from now on.
    func listen(in language: Language) {
        guard recording?.isListening == false else { return }
        self.language = language
        recording?.isListening = true
        if recording?.status == .recording { hearOn() }
    }

    func stopListening() {
        stopHearing()
        language = nil
        recording?.isListening = false
    }

    private func hearOn() {
        guard let language, let capture, let recognizer = SpeechListener.recognizer(for: language) else { return }
        listener = SpeechListener(
            recognizer, writer: capture.writer, getMs: { [weak self] in self?.recording?.ms ?? 0 }, onPart: { [weak self] in self?.recording?.heard.append($0) },
            onHearing: { [weak self] in self?.recording?.hearing = $0 }
        ) { [weak self] in
            self?.stopListening()
            self?.tell(.deaf)
        }
    }

    private func stopHearing() {
        listener?.stop()
        listener = nil
    }

    // MARK: - Ending

    func finish() async {
        guard let capture, let status = recording?.status, status != .saving else { return }
        stopHearing()
        stopClock()
        recording?.status = .saving
        capture.stop()
        guard let recording else { return }
        do {
            tell(try await save(recording, capture.url))
            capture.discard()
        } catch {
            Log.error("녹음을 메모에 넣지 못했다", error)
            try? FileSaver.save(capture.url, "\(recording.place.name).m4a")
            tell(.kept)
        }
        end()
    }

    /// Throws the recording away. A sound that went on stays as it was.
    func discard() {
        guard let capture, let recording, recording.status != .saving else { return }
        stopHearing()
        capture.stop()
        capture.discard()
        if !recording.place.goesOn { body?.removeSound(recording.place.blockFileId) }
        end()
    }

    private func end() {
        if let body { store.closeBody(body) }
        (capture, body, language, recording) = (nil, nil, nil, nil)
    }

    private func save(_ recording: Recording, _ url: URL) async throws -> News {
        let place = recording.place
        var (whole, shift, former): (URL, Double, [SpokenPart]) = (url, 0, [])
        var isJoined = false
        if place.goesOn, let earlier = try? await store.files.readContent(place.blockFileId), let joined = try? await SoundJoiner.join([earlier, url]) {
            (whole, shift, isJoined) = (joined.url, joined.lastStartMs, true)
            former = (try? await hub.readTranscript(place.blockFileId)) ?? []
        }
        defer { if isJoined { try? FileManager.default.removeItem(at: whole) } }

        var file = try await MediaReader.read(whole, kind: .audio)
        (file.info.name, file.info.mimeType) = ("\(place.name).m4a", "audio/mp4")
        let page = store.pages[place.pageId]
        guard let fileId = try await store.addFiles([file], to: place.pageId, of: page?.isOwn == false ? page?.id : nil).first?.id else { throw CocoaError(.fileWriteUnknown) }
        if place.isMeeting, !recording.heard.isEmpty { finishedMeetingId = fileId }

        let isApart = place.goesOn && !isJoined
        if isApart || body?.changeSound(place.blockFileId, to: fileId) != true { body?.addSound(fileId, name: place.name) }
        let heard = former + recording.heard.map { $0.shifted(by: shift) }
        if !heard.isEmpty {
            unsent.add(heard, of: fileId)
            sendHeard()
        }
        return isApart ? .apart : .saved
    }

    /// Sends what was heard and is still only on this device.
    func sendHeard() { unsent.send(to: hub, files: store.files) { [weak self] _ in self?.heardCount += 1 } }
}

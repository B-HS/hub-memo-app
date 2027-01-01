import MemoKit
@preconcurrency import Speech

/// Writes down what is said, until it is stopped.
final class SpeechListener {
    /// How long nothing more is heard before a sentence counts as said.
    private static let silence = Duration.seconds(2)
    /// Apple's servers take no more than a minute at once.
    private static let longest = Duration.seconds(50)
    private static let shortest = Duration.seconds(2)
    private static let maxFailures = 3

    private let recognizer: SFSpeechRecognizer
    private let writer: SoundWriter
    /// Where the recording is now.
    private let getMs: () -> Double
    private let onPart: (SpokenPart) -> Void
    /// What is being said, which may still change.
    private let onHearing: (String) -> Void
    private let onFailure: () -> Void

    private var task: SFSpeechRecognitionTask?
    /// Counts up with every start, so that what is late from an earlier one does not count.
    private var round = 0
    private var begunAt = ContinuousClock.now
    private var failureCount = 0
    private var hearing = ""
    private var startMs: Double?
    private var lastMs = 0.0
    private var waiting: Task<Void, Never>?

    init(
        _ recognizer: SFSpeechRecognizer, writer: SoundWriter, getMs: @escaping () -> Double, onPart: @escaping (SpokenPart) -> Void,
        onHearing: @escaping (String) -> Void, onFailure: @escaping () -> Void
    ) {
        (self.recognizer, self.writer, self.getMs) = (recognizer, writer, getMs)
        (self.onPart, self.onHearing, self.onFailure) = (onPart, onHearing, onFailure)
        begin()
    }

    static func recognizer(for language: Language) -> SFSpeechRecognizer? {
        let name =
            switch language {
            case .ko: "ko-KR"
            case .ja: "ja-JP"
            case .en: "en-US"
            }
        return SFSpeechRecognizer(locale: Locale(identifier: name))
    }

    nonisolated static func ask() async -> Bool {
        await withCheckedContinuation { answer in SFSpeechRecognizer.requestAuthorization { answer.resume(returning: $0 == .authorized) } }
    }

    /// The system answers on whatever thread it likes.
    nonisolated private static func listen(
        to request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer, _ onNews: @escaping @MainActor @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let isOver = error != nil || result?.isFinal == true
            Task { @MainActor in onNews(text, isOver) }
        }
    }

    private func begin() {
        round += 1
        begunAt = .now
        let round = round
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        writer.send(to: request)
        task?.cancel()
        task = Self.listen(to: request, with: recognizer) { [weak self] text, isOver in
            guard let self, self.round == round else { return }
            hear(text, isOver: isOver)
        }
    }

    private func hear(_ text: String?, isOver: Bool) {
        if let text, !text.isEmpty {
            // On the device a new sentence can begin without the one before it.
            if text.count * 2 < hearing.count, !hearing.hasPrefix(text) { write() }
            if startMs == nil { startMs = getMs() }
            if text != hearing { lastMs = getMs() }
            hearing = text
            onHearing(text)
            waitForSilence()
        }
        guard isOver else {
            if !recognizer.supportsOnDeviceRecognition, begunAt.duration(to: .now) > Self.longest { beginAgain() }
            return
        }
        write()
        failureCount = begunAt.duration(to: .now) < Self.shortest ? failureCount + 1 : 0
        if failureCount < Self.maxFailures { begin() } else {
            stop()
            onFailure()
        }
    }

    private func waitForSilence() {
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: Self.silence)
            if !Task.isCancelled { self?.beginAgain() }
        }
    }

    private func beginAgain() {
        write()
        begin()
    }

    private func write() {
        waiting?.cancel()
        let text = hearing.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { onPart(SpokenPart(startMs: min(startMs ?? lastMs, lastMs).rounded(), endMs: lastMs.rounded(), text: text)) }
        (hearing, startMs) = ("", nil)
        onHearing("")
    }

    /// What is being said counts as said.
    func stop() {
        round += 1
        write()
        writer.send(to: nil)
        task?.cancel()
        task = nil
    }
}

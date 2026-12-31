@preconcurrency import AVFoundation
import MemoKit
@preconcurrency import Speech

/// Writes what the microphone hears into a file, and gives it to whoever writes down speech. It gets the sound on a thread of the system.
nonisolated final class SoundWriter: @unchecked Sendable {
    /// Every recording has the same form, so that one can follow another.
    private static var settings: [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000]
    }

    private let lock = NSLock()
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var request: SFSpeechAudioBufferRecognitionRequest?

    init(_ url: URL) throws { file = try AVAudioFile(forWriting: url, settings: Self.settings) }

    /// Made here and not where it is used, because a closure of the main thread must not run on another one.
    var tap: AVAudioNodeTapBlock { { [self] buffer, _ in take(buffer) } }

    func send(to request: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { self.request = request } }

    /// Ends the file. Without this it cannot be played.
    func close() {
        lock.withLock {
            request = nil
            file?.close()
            file = nil
        }
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            request?.append(buffer)
            guard let file, let sound = convert(buffer, to: file.processingFormat) else { return }
            do { try file.write(from: sound) } catch { Log.error("녹음을 적지 못했다", error) }
        }
    }

    /// The microphone can change while it records, and each has its own form.
    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.downmix = buffer.format.channelCount == 2
        }
        let length = (Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length) + 1024) else { return nil }
        // The converter asks for the sound at once, on this thread.
        nonisolated(unsafe) var isTaken = false
        nonisolated(unsafe) let sound = buffer
        converter.convert(to: result, error: nil) { _, status in
            guard !isTaken else {
                status.pointee = .noDataNow
                return nil
            }
            isTaken = true
            status.pointee = .haveData
            return sound
        }
        return result.frameLength > 0 ? result : nil
    }
}

/// Listens to the microphone.
final class SoundCapture {
    enum Failure: Error { case noMicrophone }

    let url: URL
    let writer: SoundWriter
    /// The system has taken the microphone, as for a call.
    var onInterruption: () -> Void = {}
    private let engine = AVAudioEngine()
    private var observers: [any NSObjectProtocol] = []

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        writer = try SoundWriter(url)
    }

    func start() throws {
        #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, options: [.defaultToSpeaker])
            try session.setActive(true)
        #endif
        try listen()
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.listenAgain() }
            })
        #if os(iOS)
            observers.append(
                center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] news in
                    let kind = (news.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                    if kind == .began { MainActor.assumeIsolated { self?.onInterruption() } }
                })
        #endif
    }

    private func listen() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: writer.tap)
        engine.prepare()
        try engine.start()
    }

    /// Another microphone was connected or the one in use was taken away.
    private func listenAgain() {
        guard !isPaused else { return }
        do { try listen() } catch { onInterruption() }
    }

    private var isPaused = false

    func pause() {
        isPaused = true
        engine.pause()
    }

    func resume() throws {
        #if os(iOS)
            try AVAudioSession.sharedInstance().setActive(true)
        #endif
        try listen()
        isPaused = false
    }

    /// Ends the recording. The file stays until somebody has taken it.
    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        writer.close()
        #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(.soloAmbient)
        #endif
    }

    func discard() { try? FileManager.default.removeItem(at: url) }
}

/// Puts recordings behind each other into one file.
nonisolated enum SoundJoiner {
    enum Failure: Error { case unreadable }

    /// Returns the file and where the last recording begins, in thousandths of a second.
    @concurrent static func join(_ urls: [URL]) async throws -> (url: URL, lastStartMs: Double) {
        let whole = AVMutableComposition()
        guard let track = whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.unreadable }
        var end = CMTime.zero
        var lastStart = CMTime.zero
        for url in urls {
            guard let part = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first else { throw Failure.unreadable }
            let range = try await part.load(.timeRange)
            try track.insertTimeRange(range, of: part, at: end)
            lastStart = end
            end = end + range.duration
        }
        guard let export = AVAssetExportSession(asset: whole, presetName: AVAssetExportPresetAppleM4A) else { throw Failure.unreadable }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        try await export.export(to: url, as: .m4a)
        return (url, (lastStart.seconds * 1000).rounded())
    }
}

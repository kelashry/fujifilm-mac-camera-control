import AVFoundation
import CameraCore
import Speech

/// Listens for one phrase, "take picture". Speech is recognised on this Mac and never sent anywhere,
/// which also means it works without internet. When off, the microphone is closed.
@MainActor
final class Voice: ObservableObject {
    enum State: Equatable { case off, starting, listening, failed(String) }
    @Published private(set) var state: State = .off
    var onCommand: (() -> Void)?

    private let ear = Ear()
    private var round = 0, quickFailures = 0
    private var startedAt = Date.distantPast, lastCommand = Date.distantPast
    private var changes: NSObjectProtocol?

    var isOn: Bool { state == .starting || state == .listening }

    func toggle() { isOn ? stop() : start() }

    func start() {
        guard !isOn else { return }
        state = .starting; quickFailures = 0; round += 1
        let mine = round
        Task {
            guard await Permission.microphone() else {
                return stopIf(mine, "Voice needs the microphone. Allow it in System Settings, Privacy & Security, Microphone.")
            }
            guard await Permission.speech() else {
                return stopIf(
                    mine, "Voice needs speech recognition. Allow it in System Settings, Privacy & Security, Speech Recognition.")
            }
            guard mine == round, isOn else { return }
            listen()
        }
    }

    func stop() { end(.off) }

    private func stopIf(_ mine: Int, _ why: String) { if mine == round { end(.failed(why)) } }

    private func end(_ new: State) {
        if isOn { note("Voice off") }
        round += 1; ear.close(); state = new
        if let changes { NotificationCenter.default.removeObserver(changes) }
        changes = nil
    }

    private func listen() {
        round += 1
        let mine = round
        startedAt = Date()
        do {
            try ear.open { [weak self] text, ended, error in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.heard(text, ended: ended, error: error, mine) } }
            }
        } catch {
            return end(
                .failed((error as? Ear.Problem)?.rawValue ?? "The microphone couldn't start. Check that one is connected."))
        }
        if state != .listening { note("Voice on") }
        state = .listening
        if changes == nil {  // for example, headphones plugged in
            changes = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.again(after: 0.5) }
            }
        }
    }

    private func again(after seconds: Double) {
        guard isOn else { return }
        round += 1; ear.close()
        let mine = round
        Task {
            try? await Task.sleep(for: .seconds(seconds)); if mine == round, isOn { listen() }
        }
    }

    private func heard(_ text: String, ended: Bool, error: String?, _ mine: Int) {
        guard mine == round, isOn else { return }
        if VoicePhrase.heard(in: text) {
            if Date().timeIntervalSince(lastCommand) > 1.5 { lastCommand = Date(); note("Voice command heard"); onCommand?() }
            return again(after: 0.1)  // start fresh, so the same words can't count twice
        }
        if ended || error != nil {
            // Silence ends a listening round after a while, which is normal. Ending at once, repeatedly, is not.
            quickFailures = Date().timeIntervalSince(startedAt) < 1 ? quickFailures + 1 : 0
            if quickFailures >= 5 {
                note("Voice stopped: \(error ?? "ended early")");
                return end(.failed("Voice stopped working. Turn on Dictation in System Settings, Keyboard, then try again."))
            }
            return again(after: 0.3)
        }
        if text.count > 240 { again(after: 0.1) }
    }
}

/// The microphone and recogniser. Kept off the main thread's rules because audio arrives on its own thread.
private final class Ear: @unchecked Sendable {
    enum Problem: String, Error {
        case offline = "This Mac can't recognise speech offline yet. Turn on Dictation in System Settings, Keyboard."
        case noMicrophone = "No microphone was found."
    }
    private var engine: AVAudioEngine?, request: SFSpeechAudioBufferRecognitionRequest?, task: SFSpeechRecognitionTask?
    private let recogniser = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    func open(_ heard: @escaping (String, Bool, String?) -> Void) throws {
        close()
        guard let recogniser, recogniser.supportsOnDeviceRecognition else { throw Problem.offline }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = ["take picture"]
        let engine = AVAudioEngine(), format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw Problem.noMicrophone }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare(); try engine.start()
        self.engine = engine; self.request = request
        task = recogniser.recognitionTask(with: request) { result, error in
            heard(
                result?.bestTranscription.formattedString ?? "", result?.isFinal ?? false,
                error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" })
        }
    }

    func close() {
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
        request?.endAudio(); request = nil
        task?.cancel(); task = nil
    }
}

private enum Permission {
    static func microphone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
    static func speech() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }
}

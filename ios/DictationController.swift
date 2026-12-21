import AVFoundation
import Combine
import Foundation
import UIKit
import UniformTypeIdentifiers

private actor OfflineTranscription {
    private let recognizer = Recognizer(resources: Bundle.main.bundleURL)

    func transcribe(_ url: URL, directory: URL, language: DictationLanguage,
                    simplifyPunctuation: Bool) -> Result<String, Error> {
        defer { try? FileManager.default.removeItem(at: directory) }
        return Result {
            try recognizer.transcribe(url, language: language, simplifyPunctuation: simplifyPunctuation)
        }
    }
}

@MainActor
final class DictationController: ObservableObject {
    enum Phase {
        case idle, requestingPermission, recording, transcribing
    }

    private struct Recording {
        let recorder: AVAudioRecorder
        let directory: URL
        let language: DictationLanguage
        let simplifyPunctuation: Bool
    }

    static let shared = DictationController()

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var transcript = ""
    @Published private(set) var status = ""
    @Published private(set) var needsMicrophonePermission = false

    @Published var language = UserDefaults.standard.string(forKey: "dictationLanguage")
        .flatMap(DictationLanguage.init(rawValue:)) ?? .uzbek {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "dictationLanguage") }
    }
    @Published var simplifyPunctuation = UserDefaults.standard.bool(forKey: "simplifyPunctuation") {
        didSet { UserDefaults.standard.set(simplifyPunctuation, forKey: "simplifyPunctuation") }
    }

    private let transcriber = OfflineTranscription()
    private var isActive = false
    private var startRequested = false
    private var recording: Recording?
    private var speechPause: SpeechPause?
    private var meteringTask: Task<Void, Never>?

    private init() {}

    func setActive(_ active: Bool) {
        isActive = active
        startWhenActive()
    }

    func enteredBackground() {
        setActive(false)
        if phase == .recording { stopRecording() }
    }

    func requestRecording() {
        guard phase == .idle else { return }
        startRequested = true
        startWhenActive()
    }

    private func startWhenActive() {
        guard startRequested, isActive, phase == .idle else { return }
        startRequested = false
        status = ""
        needsMicrophonePermission = false
        phase = .requestingPermission
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                phase = .idle
                needsMicrophonePermission = true
                status = "Diktovka uchun mikrofon ruxsati kerak."
                return
            }
            guard isActive else {
                phase = .idle
                startRequested = true
                return
            }
            startRecording()
        }
    }

    private func startRecording() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diktovka-" + UUID().uuidString)
        let session = AVAudioSession.sharedInstance()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: directory.appendingPathComponent("speech.wav"), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: SpeechPause.maximumDuration) else { throw DictationError.audio }
            recording = Recording(recorder: recorder, directory: directory, language: language,
                                  simplifyPunctuation: simplifyPunctuation)
            speechPause = SpeechPause(startedAt: ProcessInfo.processInfo.systemUptime)
            phase = .recording
            meteringTask = Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .milliseconds(100))
                    } catch {
                        return
                    }
                    guard let self else { return }
                    self.checkRecording()
                }
            }
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? FileManager.default.removeItem(at: directory)
            phase = .idle
            status = "Mikrofondan yozib bo‘lmadi."
        }
    }

    private func checkRecording() {
        guard let recorder = recording?.recorder else { return }
        recorder.updateMeters()
        if !recorder.isRecording || speechPause?.shouldStop(
            level: recorder.averagePower(forChannel: 0), at: ProcessInfo.processInfo.systemUptime
        ) == true {
            stopRecording()
        }
    }

    func stopRecording() {
        guard let recording else { return }
        self.recording = nil
        meteringTask?.cancel()
        meteringTask = nil
        speechPause = nil
        recording.recorder.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        phase = .transcribing

        let url = recording.recorder.url
        let directory = recording.directory
        let language = recording.language
        let simplifyPunctuation = recording.simplifyPunctuation
        Task(priority: .userInitiated) { [weak self, transcriber] in
            let result = await transcriber.transcribe(url, directory: directory, language: language,
                                                      simplifyPunctuation: simplifyPunctuation)
            self?.finishTranscription(result)
        }
    }

    private func finishTranscription(_ result: Result<String, Error>) {
        phase = .idle
        switch result {
        case .success(let text) where text.isEmpty:
            status = "Nutq aniqlanmadi."
        case .success(let text):
            transcript = text
            copyTranscript()
        case .failure(let error):
            status = error.localizedDescription
        }
    }

    func copyTranscript() {
        guard !transcript.isEmpty else { return }
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: transcript]], options: [.localOnly: true])
        status = "Matn nusxalandi."
    }
}

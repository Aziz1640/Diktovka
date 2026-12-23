#if DIKTOVKA_TTS
import AppKit
import AVFoundation

final class UzbekReadAloud: NSObject, AVAudioPlayerDelegate {
    private let worker = DispatchQueue(label: "diktovka.uzbek-speech", qos: .userInitiated)
    private let resources = Bundle.main.resourceURL!.appendingPathComponent("UzbekSpeech")

    // The model is opened and used only on the serial worker.
    private var model: UzbekSpeech?
    private var pending: Progress?
    private var player: AVAudioPlayer?

    var isActive: Bool { pending != nil || player?.isPlaying == true }

    func prompt(initialText: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "O‘zbekcha ovoz chiqarib o‘qish"
        alert.informativeText = "Lotin yoki kirill yozuvidagi matnni kiriting. Ovozni yaratish uchun internet kerak emas."
        alert.addButton(withTitle: "O‘qish")
        alert.addButton(withTitle: "Bekor qilish").keyEquivalent = "\u{1b}"

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 410, height: 135))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let editor = NSTextView(frame: scroll.contentView.bounds)
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.textContainer?.widthTracksTextView = true
        editor.isRichText = false
        editor.font = .systemFont(ofSize: NSFont.systemFontSize)
        editor.textContainerInset = NSSize(width: 5, height: 5)
        editor.string = initialText
        scroll.documentView = editor
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = editor
        editor.selectAll(nil)
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        alert.window.orderOut(nil)
        guard response == .alertFirstButtonReturn else { return nil }
        return editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func read(_ text: String, status: @escaping (String, String) -> Void, finished: @escaping () -> Void) {
        stop()
        let progress = Progress(totalUnitCount: 1)
        pending = progress
        onPlaybackFinished = finished
        status("Ovoz tayyorlanyapti…", "waveform")
        worker.async { [self] in
            let result = Result {
                if progress.isCancelled { throw CancellationError() }
                if model == nil { model = try UzbekSpeech(resources: resources) }
                guard let model else { throw UzbekSpeechError.unavailable }
                return try model.wav(for: text, progress: progress)
            }
            DispatchQueue.main.async { [self] in
                guard pending === progress else { return }
                pending = nil
                do {
                    let player = try AVAudioPlayer(data: result.get())
                    player.delegate = self
                    guard player.play() else { throw UzbekSpeechError.playback }
                    self.player = player
                    status("Matn o‘qilyapti…", "speaker.wave.2")
                } catch {
                    onPlaybackFinished = nil
                    status(error.localizedDescription, "exclamationmark.circle")
                    let alert = NSAlert()
                    alert.messageText = "Matnni o‘qib bo‘lmadi"
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: "Yopish")
                    alert.runModal()
                }
            }
        }
    }

    private var onPlaybackFinished: (() -> Void)?

    func stop() {
        pending?.cancel()
        pending = nil
        player?.stop()
        player = nil
        onPlaybackFinished = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard self.player === player else { return }
        self.player = nil
        let finished = onPlaybackFinished
        onPlaybackFinished = nil
        finished?()
    }
}
#endif

import AppKit
import AVFoundation
import Carbon

final class F8Shortcut {
    private static let signature: OSType = 0x444B5456
    private var handler: EventHandlerRef?
    private var shortcut: EventHotKeyRef?
    private let action: (Bool) -> Void

    init(action: @escaping (Bool) -> Void) {
        self.action = action
    }

    func install() -> Bool {
        if shortcut != nil { return true }
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(
                event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
            ) == noErr, identifier.signature == F8Shortcut.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let instance = Unmanaged<F8Shortcut>.fromOpaque(data).takeUnretainedValue()
            instance.action(GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }

        let result = RegisterEventHotKey(
            UInt32(kVK_F8), 0, EventHotKeyID(signature: Self.signature, id: 1),
            target, OptionBits(kEventHotKeyExclusive), &shortcut
        )
        if result != noErr, let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
        return result == noErr
    }

    deinit {
        if let shortcut { UnregisterEventHotKey(shortcut) }
        if let handler { RemoveEventHandler(handler) }
    }
}

struct InsertionTarget {
    let pid: pid_t
    let element: AXUIElement?
    let window: AXUIElement?

    init?() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        pid = app.processIdentifier
        let accessibilityApp = Self.accessibilityApp(pid)
        element = Self.elementAttribute(accessibilityApp, kAXFocusedUIElementAttribute)
        window = Self.elementAttribute(accessibilityApp, kAXFocusedWindowAttribute)
        if let element, Self.attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
            return nil
        }
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func accessibilityApp(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        return app
    }

    private static func elementAttribute(_ app: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(app, name),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func matchesFocus() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        let app = Self.accessibilityApp(pid)
        if let window {
            guard let focusedWindow = Self.elementAttribute(app, kAXFocusedWindowAttribute),
                  CFEqual(window, focusedWindow) else { return false }
        }
        let focused = Self.elementAttribute(app, kAXFocusedUIElementAttribute)
        if let focused, Self.attribute(focused, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole {
            return false
        }
        if let element {
            guard let focused else { return false }
            return CFEqual(element, focused)
        }
        return true
    }
}

final class TextInsertion {
    private var clipboardVersion: Int?
    private var restoration: (() -> Void)?

    func insert(_ text: String, target: InsertionTarget) -> Bool {
        guard AXIsProcessTrusted(), target.matchesFocus() else { return false }
        if let element = target.element,
           AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
            return true
        }

        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            return false
        }
        restoreClipboard()
        let clipboard = NSPasteboard.general
        let snapshot = (clipboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        guard target.matchesFocus() else { return false }
        clipboard.clearContents()
        guard clipboard.setString(text, forType: .string) else {
            clipboard.writeObjects(snapshot)
            return false
        }
        let version = clipboard.changeCount
        clipboardVersion = version
        restoration = {
            guard clipboard.changeCount == version else { return }
            clipboard.clearContents()
            if !snapshot.isEmpty { clipboard.writeObjects(snapshot) }
        }

        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(target.pid)
        up.postToPid(target.pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(750)) { [weak self] in
            if self?.clipboardVersion == version { self?.restoreClipboard() }
        }
        return true
    }

    func restoreClipboard() {
        restoration?()
        restoration = nil
        clipboardVersion = nil
    }
}

final class DictationApp: NSObject, NSApplicationDelegate, NSMenuDelegate, AVAudioRecorderDelegate {
    private struct Recording {
        let recorder: AVAudioRecorder
        let directory: URL
        let target: InsertionTarget
        let language: DictationLanguage
    }

    private let worker = DispatchQueue(label: "diktovka.tinyasr", qos: .userInitiated)
    private let recognizer = Recognizer(resources: Bundle.main.resourceURL!)
    private let insertion = TextInsertion()
    private lazy var shortcut = F8Shortcut { [weak self] down in self?.handleF8(down) }
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let summary = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let settings = NSMenu(title: "Til")
    private let copy = NSMenuItem(title: "Oxirgi matnni nusxalash", action: #selector(copyTranscript), keyEquivalent: "")
    private var recording: Recording?
    private var processing = false
    private var shortcutAvailable = false
    private var keyDown = false
    private var pendingTranscript: String?
    private var language = UserDefaults.standard.string(forKey: "dictationLanguage")
        .flatMap(DictationLanguage.init(rawValue:)) ?? .uzbek

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        summary.isEnabled = false
        menu.addItem(summary)
        menu.addItem(.separator())

        let languages = NSMenuItem(title: "Nutq tili", action: nil, keyEquivalent: "")
        languages.submenu = settings
        for language in DictationLanguage.allCases {
            let item = NSMenuItem(title: language.title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.representedObject = language.rawValue
            item.target = self
            settings.addItem(item)
        }
        menu.addItem(languages)

        let mic = NSMenuItem(title: "Mikrofon ruxsati", action: #selector(requestMicrophone), keyEquivalent: "")
        mic.target = self
        menu.addItem(mic)
        let ax = NSMenuItem(title: "Accessibility ruxsati", action: #selector(requestAccessibility), keyEquivalent: "")
        ax.target = self
        menu.addItem(ax)
        copy.target = self
        menu.addItem(copy)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Diktovkani yopish", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu

        shortcutAvailable = shortcut.install()
        updateStatus(readiness)
        if !UserDefaults.standard.bool(forKey: "didRequestMicrophone") {
            UserDefaults.standard.set(true, forKey: "didRequestMicrophone")
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                requestMicrophone()
            }
        }
    }

    private var readiness: String {
        if !shortcutAvailable { return "F8 band. Uni ishlatayotgan ilovani yoping." }
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { return "Mikrofon ruxsati kerak" }
        if !AXIsProcessTrusted() { return "Accessibility ruxsati kerak" }
        return "F8 ni bosib turib gapiring"
    }

    func menuWillOpen(_ menu: NSMenu) {
        for item in settings.items {
            item.state = (item.representedObject as? String == language.rawValue) ? .on : .off
        }
        copy.isEnabled = pendingTranscript != nil
        if !shortcutAvailable {
            shortcutAvailable = shortcut.install()
            if recording == nil, !processing { updateStatus(readiness) }
        }
        if !AXIsProcessTrusted() || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
            || summary.title.contains("ruxsati kerak") {
            if recording == nil, !processing { updateStatus(readiness) }
        }
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String, let chosen = DictationLanguage(rawValue: code) else { return }
        language = chosen
        UserDefaults.standard.set(code, forKey: "dictationLanguage")
        if recording == nil, !processing { updateStatus(readiness) }
    }

    @objc private func requestMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    if let self { self.updateStatus(self.readiness) }
                }
            }
        case .authorized: updateStatus(readiness)
        default:
            openSettings("Privacy_Microphone")
        }
    }

    @objc private func requestAccessibility() {
        if AXIsProcessTrusted() {
            updateStatus(readiness)
        } else {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            openSettings("Privacy_Accessibility")
        }
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func copyTranscript() {
        guard let pendingTranscript else { return }
        insertion.restoreClipboard()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pendingTranscript, forType: .string)
        self.pendingTranscript = nil
        updateStatus("Matn nusxalandi")
    }

    private func updateStatus(_ message: String, symbol: String = "mic", recording: Bool = false) {
        summary.title = message
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: message)
        statusItem.button?.contentTintColor = recording ? .systemRed : nil
        statusItem.button?.toolTip = "Diktovka · \(message)"
    }

    private func handleF8(_ down: Bool) {
        if down {
            guard !keyDown else { return }
            keyDown = true
            startRecording()
        } else {
            keyDown = false
            finishRecording()
        }
    }

    private func startRecording() {
        guard recording == nil, !processing else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, AXIsProcessTrusted() else {
            updateStatus(readiness, symbol: "mic.slash")
            NSSound.beep()
            return
        }
        guard let target = InsertionTarget() else {
            updateStatus("Matn maydonini tanlang")
            NSSound.beep()
            return
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diktovka-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                   attributes: [.posixPermissions: 0o700])
            let recorder = try AVAudioRecorder(url: directory.appendingPathComponent("speech.wav"), settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false
            ])
            recorder.delegate = self
            guard recorder.record(forDuration: 300) else { throw DictationError.audio }
            recording = Recording(recorder: recorder, directory: directory, target: target, language: language)
            updateStatus("Tinglayapti…", symbol: "mic.fill", recording: true)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            updateStatus("Mikrofondan yozib bo‘lmadi", symbol: "mic.slash")
            NSSound.beep()
        }
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        guard recording?.recorder === recorder else { return }
        let message = flag ? "F8 ni qo‘yib yuboring" : "Mikrofondan yozib bo‘lmadi"
        updateStatus(message, symbol: "mic.slash")
    }

    private func finishRecording() {
        guard let recording else { return }
        self.recording = nil
        recording.recorder.stop()
        processing = true
        updateStatus("Matnga aylantiryapti…", symbol: "waveform")
        let url = recording.recorder.url
        let language = recording.language
        let target = recording.target
        let directory = recording.directory
        worker.async { [weak self, recognizer] in
            let result = Result { try recognizer.transcribe(url, language: language) }
            try? FileManager.default.removeItem(at: directory)
            DispatchQueue.main.async { [weak self] in
                self?.finishTranscription(result, target: target)
            }
        }
    }

    private func finishTranscription(_ result: Result<String, Error>, target: InsertionTarget) {
        processing = false
        switch result {
        case .success(let text) where text.isEmpty:
            updateStatus("Nutq aniqlanmadi")
        case .success(let text):
            if insertion.insert(text, target: target) {
                updateStatus(readiness)
            } else {
                pendingTranscript = text
                updateStatus("Matn tayyor. Menyudan nusxalang.", symbol: "exclamationmark.circle")
                NSSound.beep()
            }
        case .failure(let error):
            updateStatus(error.localizedDescription, symbol: "exclamationmark.circle")
            NSSound.beep()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let recording {
            recording.recorder.stop()
            try? FileManager.default.removeItem(at: recording.directory)
        }
        worker.sync {}
        insertion.restoreClipboard()
    }
}

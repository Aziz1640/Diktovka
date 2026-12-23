import AppKit
import AVFoundation
import Carbon
#if DIKTOVKA_UPDATES
import Sparkle
#endif

struct InsertionTarget {
    let pid: pid_t
    let window: AXUIElement?

    init?() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        pid = app.processIdentifier
        let accessibilityApp = Self.accessibilityApp(pid)
        window = Self.elementAttribute(accessibilityApp, kAXFocusedWindowAttribute)
        if Self.hasSecureFocus(accessibilityApp) {
            return nil
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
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

    private static func hasSecureFocus(_ app: AXUIElement) -> Bool {
        guard let focused = elementAttribute(app, kAXFocusedUIElementAttribute) else { return false }
        return attribute(focused, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
    }

    func matchesFocus() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        let app = Self.accessibilityApp(pid)
        if let window {
            guard let focusedWindow = Self.elementAttribute(app, kAXFocusedWindowAttribute),
                  CFEqual(window, focusedWindow) else { return false }
        }
        return !Self.hasSecureFocus(app)
    }
}

final class TextInsertion {
    private var clipboardVersion: Int?
    private var restoration: (() -> Void)?

    func insert(_ text: String, target: InsertionTarget) -> Bool {
        guard AXIsProcessTrusted(), target.matchesFocus() else { return false }
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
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

        guard target.matchesFocus() else {
            restoreClipboard()
            return false
        }
        // Send the normal paste shortcut through the same session path as keyboard input.
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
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
        let simplifyPunctuation: Bool
    }

    private let worker = DispatchQueue(label: "diktovka.tinyasr", qos: .userInitiated)
    private let recognizer = Recognizer(resources: Bundle.main.resourceURL!)
    private let insertion = TextInsertion()
    private lazy var shortcut = GlobalShortcut { [weak self] down in self?.handleShortcut(down) }
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let summary = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let settings = NSMenu(title: "Til")
    private let shortcuts = NSMenu(title: "Tugma")
    private let shortcutMenuItem = NSMenuItem(title: "Tugma", action: nil, keyEquivalent: "")
    private var selectedShortcut = UserDefaults.standard.data(forKey: "dictationShortcut")
        .flatMap { try? JSONDecoder().decode(DictationShortcut.self, from: $0) } ?? DictationShortcut.presets[0]
    private let copy = NSMenuItem(title: "Oxirgi matnni nusxalash", action: #selector(copyTranscript), keyEquivalent: "")
    private let punctuationItem = NSMenuItem(title: "Vergul va yakuniy nuqtani olib tashlash",
                                             action: #selector(togglePunctuation), keyEquivalent: "")
    #if DIKTOVKA_UPDATES
    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: self, userDriverDelegate: self
    )
    private var scheduledUpdatePending = false
    private lazy var checkForUpdatesItem = NSMenuItem(
        title: "Yangilanishlarni tekshirish…", action: #selector(checkForUpdates), keyEquivalent: ""
    )
    #endif
    #if DIKTOVKA_TTS
    private let readAloud = UzbekReadAloud()
    private var editingReadAloud = false
    private let readAloudItem = NSMenuItem(title: "O‘zbekcha ovoz chiqarib o‘qish…",
                                          action: #selector(readUzbekText), keyEquivalent: "")
    private let stopReadingItem = NSMenuItem(title: "O‘qishni to‘xtatish",
                                            action: #selector(stopReading), keyEquivalent: "")
    #endif
    private var recording: Recording?
    private var processing = false
    private var shortcutAvailable = false
    private var keyDown = false
    private var openSetupOnRelease = false
    private var microphonePromptPending = false
    private var lastTranscript: String?
    private var language = UserDefaults.standard.string(forKey: "dictationLanguage")
        .flatMap(DictationLanguage.init(rawValue:)) ?? .uzbek
    private var simplifyPunctuation = UserDefaults.standard.bool(forKey: "simplifyPunctuation")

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

        shortcutMenuItem.submenu = shortcuts
        shortcuts.autoenablesItems = false
        for preset in DictationShortcut.presets {
            let item = NSMenuItem(title: preset.label, action: #selector(selectShortcut(_:)), keyEquivalent: "")
            item.representedObject = preset
            item.target = self
            shortcuts.addItem(item)
        }
        shortcuts.addItem(.separator())
        let custom = NSMenuItem(title: "Boshqa tugmani tanlash…", action: #selector(captureShortcut), keyEquivalent: "")
        custom.target = self
        shortcuts.addItem(custom)
        menu.addItem(shortcutMenuItem)
        updateShortcutMenu()

        punctuationItem.target = self
        menu.addItem(punctuationItem)
        let permissions = NSMenuItem(title: "Ruxsatlarni sozlash", action: #selector(setUpPermissions), keyEquivalent: "")
        permissions.target = self
        menu.addItem(permissions)
        copy.target = self
        menu.addItem(copy)
        #if DIKTOVKA_TTS
        readAloudItem.target = self
        stopReadingItem.target = self
        menu.addItem(readAloudItem)
        menu.addItem(stopReadingItem)
        #endif
        #if DIKTOVKA_UPDATES
        _ = updaterController
        checkForUpdatesItem.target = self
        menu.addItem(checkForUpdatesItem)
        #endif
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Diktovkani yopish", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        statusItem.menu = menu

        shortcutAvailable = shortcut.install(selectedShortcut)
        updateStatus(readiness)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let defaults = UserDefaults.standard
        let firstLaunchOfBuild = build != defaults.string(forKey: "permissionSetupBuild")
        defaults.set(build, forKey: "permissionSetupBuild")
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        if microphone == .notDetermined || (firstLaunchOfBuild && microphone == .authorized && !AXIsProcessTrusted()) {
            setUpPermissions()
        }
    }

    private var readiness: String {
        if !shortcutAvailable { return "\(selectedShortcut.label) band. Menyudan boshqa tugma tanlang." }
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { return "Mikrofon ruxsati kerak" }
        if !AXIsProcessTrusted() { return "Accessibility ruxsati kerak" }
        return "\(selectedShortcut.label) ni bosib turib gapiring"
    }

    func menuWillOpen(_ menu: NSMenu) {
        for item in settings.items {
            item.state = (item.representedObject as? String == language.rawValue) ? .on : .off
        }
        punctuationItem.state = simplifyPunctuation ? .on : .off
        copy.isEnabled = lastTranscript != nil
        #if DIKTOVKA_TTS
        readAloudItem.isEnabled = recording == nil && !processing
        stopReadingItem.isEnabled = readAloud.isActive
        #endif
        #if DIKTOVKA_UPDATES
        checkForUpdatesItem.isEnabled = recording == nil && !processing && updaterController.updater.canCheckForUpdates
        #endif
        #if DIKTOVKA_TTS
        if readAloud.isActive { return }
        #endif
        if !shortcutAvailable {
            shortcutAvailable = shortcut.install(selectedShortcut)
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

    @objc private func togglePunctuation() {
        simplifyPunctuation.toggle()
        UserDefaults.standard.set(simplifyPunctuation, forKey: "simplifyPunctuation")
    }

    private func updateShortcutMenu() {
        shortcutMenuItem.title = "Tugma · \(selectedShortcut.label)"
        for item in shortcuts.items {
            let preset = item.representedObject as? DictationShortcut
            item.state = preset?.matches(selectedShortcut) == true ? .on : .off
        }
    }

    @objc private func selectShortcut(_ sender: NSMenuItem) {
        guard let selection = sender.representedObject as? DictationShortcut else { return }
        changeShortcut(to: selection)
    }

    private func changeShortcut(to selection: DictationShortcut) {
        guard recording == nil, !processing else { return }
        shortcut.uninstall()
        keyDown = false
        openSetupOnRelease = false
        shortcutAvailable = shortcut.install(selection)
        if shortcutAvailable {
            selectedShortcut = selection
            if let data = try? JSONEncoder().encode(selection) {
                UserDefaults.standard.set(data, forKey: "dictationShortcut")
            }
            updateShortcutMenu()
            updateStatus(readiness)
        } else {
            shortcutAvailable = shortcut.install(selectedShortcut)
            updateStatus("\(selection.label) ni ulab bo‘lmadi. Boshqa tugma tanlang.",
                         symbol: "exclamationmark.circle")
        }
    }

    @objc private func captureShortcut() {
        guard recording == nil, !processing else { return }
        shortcut.uninstall()
        keyDown = false
        openSetupOnRelease = false

        let alert = NSAlert()
        alert.messageText = "Diktovka tugmasini tanlang"
        alert.informativeText = "Funksiya tugmasini yoki ⌃, ⌥, ⌘ qatnashgan kombinatsiyani bosib qo‘yib yuboring."
        alert.addButton(withTitle: "Bekor qilish").keyEquivalent = "\u{1b}"

        var pending: DictationShortcut?
        var captured: DictationShortcut?
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            if event.type == .keyDown {
                if event.keyCode == UInt16(kVK_Escape),
                   event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty {
                    return event
                }
                if !event.isARepeat {
                    pending = DictationShortcut(event: event)
                    if pending == nil { NSSound.beep() }
                }
            } else if let pending, pending.keyCode == UInt32(event.keyCode) {
                captured = pending
                NSApp.stopModal()
            }
            return nil
        }
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        alert.window.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let captured {
            changeShortcut(to: captured)
        } else {
            shortcutAvailable = shortcut.install(selectedShortcut)
            updateStatus(readiness)
        }
    }

    @objc private func setUpPermissions() {
        guard recording == nil, !processing, !microphonePromptPending else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            microphonePromptPending = true
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.microphonePromptPending = false
                    if granted {
                        self.setUpAccessibility()
                    } else {
                        self.updateStatus(self.readiness)
                    }
                }
            }
        case .authorized:
            setUpAccessibility()
        default:
            openSettings("Privacy_Microphone")
        }
    }

    private func setUpAccessibility() {
        updateStatus(readiness)
        if !AXIsProcessTrusted() {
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
        guard let lastTranscript else { return }
        insertion.restoreClipboard()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastTranscript, forType: .string)
        updateStatus("Matn nusxalandi")
    }

    #if DIKTOVKA_TTS
    @objc private func readUzbekText() {
        guard recording == nil, !processing, !editingReadAloud else { return }
        editingReadAloud = true
        let enteredText = readAloud.prompt(initialText: lastTranscript ?? "")
        editingReadAloud = false
        guard let text = enteredText else { return }
        readAloud.read(text, status: { [weak self] message, symbol in
            self?.updateStatus(message, symbol: symbol)
        }, finished: { [weak self] in
            self?.updateStatus("Matn o‘qib bo‘lindi")
        })
    }

    @objc private func stopReading() {
        readAloud.stop()
        updateStatus("O‘qish to‘xtatildi")
    }
    #endif

    private func updateStatus(_ message: String, symbol: String = "mic", recording: Bool = false) {
        summary.title = message
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: message)
        statusItem.button?.contentTintColor = recording ? .systemRed : nil
        statusItem.button?.toolTip = "Diktovka · \(message)"
    }

    private func handleShortcut(_ down: Bool) {
        if down {
            guard !keyDown else { return }
            keyDown = true
            startRecording()
        } else {
            keyDown = false
            if openSetupOnRelease {
                openSetupOnRelease = false
                setUpPermissions()
            } else {
                finishRecording()
            }
            #if DIKTOVKA_UPDATES
            presentScheduledUpdateWhenReady()
            #endif
        }
    }

    private func startRecording() {
        guard recording == nil, !processing else { return }
        #if DIKTOVKA_TTS
        guard !editingReadAloud else { return }
        #endif
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, AXIsProcessTrusted() else {
            openSetupOnRelease = true
            updateStatus(readiness, symbol: "mic.slash")
            return
        }
        guard let target = InsertionTarget() else {
            updateStatus("Matn maydonini tanlang")
            NSSound.beep()
            return
        }

        #if DIKTOVKA_TTS
        readAloud.stop()
        #endif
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
            recording = Recording(recorder: recorder, directory: directory, target: target, language: language,
                                  simplifyPunctuation: simplifyPunctuation)
            updateStatus("Tinglayapti…", symbol: "mic.fill", recording: true)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            updateStatus("Mikrofondan yozib bo‘lmadi", symbol: "mic.slash")
            NSSound.beep()
        }
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        guard recording?.recorder === recorder else { return }
        let message = flag ? "\(selectedShortcut.label) ni qo‘yib yuboring" : "Mikrofondan yozib bo‘lmadi"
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
        let simplifyPunctuation = recording.simplifyPunctuation
        let target = recording.target
        let directory = recording.directory
        worker.async { [weak self, recognizer] in
            let result = Result {
                try recognizer.transcribe(url, language: language, simplifyPunctuation: simplifyPunctuation)
            }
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
            lastTranscript = text
            if insertion.insert(text, target: target) {
                updateStatus("Matn tayyor · ⌘V yuborildi")
            } else {
                updateStatus("Matn tayyor. Menyudan nusxalang.", symbol: "exclamationmark.circle")
                NSSound.beep()
            }
        case .failure(let error):
            updateStatus(error.localizedDescription, symbol: "exclamationmark.circle")
            NSSound.beep()
        }
        #if DIKTOVKA_UPDATES
        presentScheduledUpdateWhenReady()
        #endif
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

#if DIKTOVKA_UPDATES
extension DictationApp: SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        scheduledUpdatePending = true
        presentScheduledUpdateWhenReady()
    }

    func standardUserDriverWillFinishUpdateSession() {
        scheduledUpdatePending = false
    }

    private func presentScheduledUpdateWhenReady() {
        guard scheduledUpdatePending, !keyDown, recording == nil, !processing else { return }
        // Leave time for the receiving app to process the dictation paste before activation.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(800)) { [weak self] in
            guard let self, self.scheduledUpdatePending, !self.keyDown,
                  self.recording == nil, !self.processing else { return }
            self.checkForUpdates()
        }
    }

    @objc private func checkForUpdates() {
        guard recording == nil, !processing, updaterController.updater.canCheckForUpdates else { return }
        scheduledUpdatePending = false
        NSApp.activate(ignoringOtherApps: true)
        updaterController.checkForUpdates(nil)
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock invocation: @escaping () -> Void) -> Bool {
        guard recording != nil || processing else { return false }
        finishRecording()
        worker.async {
            DispatchQueue.main.async { invocation() }
        }
        return true
    }
}
#endif

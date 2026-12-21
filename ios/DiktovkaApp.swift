import AppIntents
import SwiftUI

@main
@MainActor
struct DiktovkaApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var dictation = DictationController.shared

    var body: some Scene {
        WindowGroup {
            DictationView(dictation: dictation)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .background {
                        dictation.enteredBackground()
                    } else {
                        dictation.setActive(phase == .active)
                    }
                }
        }
    }
}

struct StartDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Diktovkani boshlash"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DictationController.shared.requestRecording()
        return .result()
    }
}

struct DiktovkaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: ["Start dictation with \(.applicationName)"],
            shortTitle: "Diktovkani boshlash",
            systemImageName: "mic.fill"
        )
    }
}

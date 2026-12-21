import AppKit

let arguments = CommandLine.arguments
if arguments.count > 1 {
    do {
        let recognizer = Recognizer(resources: Bundle.main.resourceURL!)
        switch arguments[1] {
        case "--check-models":
            for language in DictationLanguage.allCases {
                guard try recognizer.supportedLanguages(for: language).contains(language.modelLanguage) else {
                    throw DictationError.model(language.rawValue)
                }
                print("\(language.rawValue) OK")
            }
        case "--transcribe" where arguments.count == 4:
            guard let language = DictationLanguage(rawValue: arguments[2]) else {
                throw DictationError.model(arguments[2])
            }
            print(try recognizer.transcribe(URL(fileURLWithPath: arguments[3]), language: language))
        default:
            fputs("Usage: Diktovka [--check-models | --transcribe LANGUAGE WAV]\n", stderr)
            exit(64)
        }
    } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(1)
    }
} else {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let delegate = DictationApp()
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}

import Foundation

struct SpeechPause {
    static let maximumDuration: TimeInterval = 300

    let startedAt: TimeInterval
    private var lastSpeechAt: TimeInterval?

    init(startedAt: TimeInterval) {
        self.startedAt = startedAt
    }

    mutating func shouldStop(level: Float, at now: TimeInterval) -> Bool {
        if now - startedAt >= Self.maximumDuration { return true }
        if level >= -42 {
            lastSpeechAt = now
            return false
        }
        if let lastSpeechAt { return now - lastSpeechAt >= 1.5 }
        return now - startedAt >= 12
    }
}

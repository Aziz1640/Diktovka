#if DIKTOVKA_TTS
import AVFoundation
import Foundation
import JavaScriptCore

enum UzbekSpeechError: LocalizedError {
    case unavailable, noSpeech, tooLong, generation, playback

    var errorDescription: String? {
        switch self {
        case .unavailable: return "O‘zbekcha ovoz modelini ochib bo‘lmadi."
        case .noSpeech: return "O‘qish uchun o‘zbekcha matn kiriting."
        case .tooLong: return "Matn juda uzun. Uni qismlarga bo‘lib o‘qing."
        case .generation: return "Matnni ovozga aylantirib bo‘lmadi."
        case .playback: return "Tayyor ovozni ijro etib bo‘lmadi."
        }
    }
}

final class UzbekSpeech {
    static let maximumCharacters = 2_000
    private static let sampleRate = 24_000

    private let frontend: JSValue
    private let engine: OpaquePointer

    init(resources: URL) throws {
        let source = try String(contentsOf: resources.appendingPathComponent("uz-frontend.mjs"), encoding: .utf8)
        // The pinned module has only export declarations. JSContext evaluates a classic script.
        let classicModule = source.replacingOccurrences(of: "(?m)^export ", with: "", options: .regularExpression)
        guard let context = JSContext(),
              let frontend = context.evaluateScript(
                "(() => {\n" + classicModule + "\nreturn { splitSentences, phonemize };\n})()"
              ), context.exception == nil, frontend.isObject else {
            throw UzbekSpeechError.unavailable
        }
        let model = resources.appendingPathComponent("ovoz-tts-v1.onnx")
        guard let engine = diktovka_tts_open(model.path) else { throw UzbekSpeechError.unavailable }
        self.frontend = frontend
        self.engine = engine
    }

    deinit {
        diktovka_tts_close(engine)
    }

    func wav(for text: String, progress: Progress) throws -> Data {
        guard text.count <= Self.maximumCharacters else { throw UzbekSpeechError.tooLong }
        let standardText = UzbekSpelling.standardLatin(text.precomposedStringWithCanonicalMapping)
        guard standardText.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }),
              let sentences = frontend.invokeMethod("splitSentences", withArguments: [standardText])?.toArray() as? [String],
              !sentences.isEmpty else { throw UzbekSpeechError.noSpeech }

        var pcm = Data()
        for sentence in sentences where sentence.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) {
            if progress.isCancelled { throw CancellationError() }
            if !pcm.isEmpty { pcm.append(Data(count: Self.sampleRate / 4 * 2)) }
            try appendSentence(sentence, pcm: &pcm, progress: progress)
        }
        guard !pcm.isEmpty else { throw UzbekSpeechError.noSpeech }

        var wav = Data("RIFF".utf8)
        wav.appendInteger(UInt32(36 + pcm.count))
        wav.append(Data("WAVEfmt ".utf8))
        wav.appendInteger(UInt32(16))
        wav.appendInteger(UInt16(1))
        wav.appendInteger(UInt16(1))
        wav.appendInteger(UInt32(Self.sampleRate))
        wav.appendInteger(UInt32(Self.sampleRate * 2))
        wav.appendInteger(UInt16(2))
        wav.appendInteger(UInt16(16))
        wav.append(Data("data".utf8))
        wav.appendInteger(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }

    private func appendSentence(_ sentence: String, pcm: inout Data, progress: Progress) throws {
        if progress.isCancelled { throw CancellationError() }
        guard let result = frontend.invokeMethod("phonemize", withArguments: [sentence]),
              let ids = result.forProperty("ids")?.toArray() as? [NSNumber],
              let stress = result.forProperty("stress")?.toArray() as? [NSNumber],
              ids.count == stress.count, !ids.isEmpty else { throw UzbekSpeechError.generation }
        if ids.count > 512 {
            let middle = sentence.index(sentence.startIndex, offsetBy: sentence.count / 2)
            guard let split = sentence[..<middle].lastIndex(where: \.isWhitespace)
                    ?? sentence[middle...].firstIndex(where: \.isWhitespace),
                  split != sentence.startIndex else { throw UzbekSpeechError.tooLong }
            let tail = sentence[sentence.index(after: split)...].trimmingCharacters(in: .whitespaces)
            guard !tail.isEmpty else { throw UzbekSpeechError.tooLong }
            try appendSentence(String(sentence[..<split]), pcm: &pcm, progress: progress)
            pcm.append(Data(count: Self.sampleRate / 10 * 2))
            try appendSentence(tail, pcm: &pcm, progress: progress)
            return
        }

        var sampleCount = 0
        let tokens = ids.map(\.int64Value)
        let accents = stress.map(\.int64Value)
        guard let samples = diktovka_tts_generate(engine, tokens, accents, tokens.count, &sampleCount) else {
            throw UzbekSpeechError.generation
        }
        defer { free(samples) }
        guard pcm.count / 2 + sampleCount <= Self.sampleRate * 360 else { throw UzbekSpeechError.tooLong }
        let converted = UnsafeBufferPointer(start: samples, count: sampleCount).map { sample -> Int16 in
            let finite = sample.isFinite ? sample : 0
            return Int16((max(-1, min(1, finite)) * 32_767).rounded()).littleEndian
        }
        pcm.append(converted.withUnsafeBytes { Data($0) })
    }
}

private extension Data {
    mutating func appendInteger<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
#endif

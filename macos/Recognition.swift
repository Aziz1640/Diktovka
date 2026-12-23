import AVFoundation
import Foundation

enum DictationLanguage: String, CaseIterable {
    case uzbek = "uz-Latn"
    case uzbekRevised = "uz-Latn-2026"
    case uzbekCyrillic = "uz-Cyrl"
    case russian = "ru"
    case english = "en"

    var title: String {
        switch self {
        case .uzbek: return "O‘zbekcha (lotin)"
        case .uzbekRevised: return "O‘zbekcha (yangi lotin)"
        case .uzbekCyrillic: return "O‘zbekcha (kirill)"
        case .russian: return "Русский"
        case .english: return "English"
        }
    }

    var modelLanguage: String {
        self == .uzbekRevised ? Self.uzbek.rawValue : rawValue
    }

    var model: String {
        switch self {
        case .uzbek, .uzbekRevised, .uzbekCyrillic: return "uz.tzf"
        case .russian, .english: return "en-ru-uk.tzf"
        }
    }
}

enum DictationError: LocalizedError {
    case asset(String)
    case model(String)
    case audio
    case decoding

    var errorDescription: String? {
        switch self {
        case .asset(let name): return "Model fayli ochilmadi: \(name)"
        case .model(let detail): return "TinyASR: \(detail)"
        case .audio: return "16 kHz mono audio o‘qilmadi."
        case .decoding: return "Matnni aniqlashda xato yuz berdi."
        }
    }
}

final class Recognizer {
    private struct Word: Decodable {
        let text: String
        let join: Bool?
    }

    private let resources: URL
    private var loadedName: String?
    private var models: OpaquePointer?

    init(resources: URL) {
        self.resources = resources
    }

    deinit {
        if let models { tinyasr_free(models) }
    }

    private func unpack(_ name: String) throws -> Data {
        let path = resources.appendingPathComponent(name + ".gz").path
        guard let file = gzopen(path, "rb") else { throw DictationError.asset(name) }
        defer { gzclose(file) }
        var output = Data()
        var chunk = [UInt8](repeating: 0, count: 256 * 1024)

        while true {
            let count = gzread(file, &chunk, UInt32(chunk.count))
            guard count >= 0 else { throw DictationError.asset(name) }
            if count == 0 { return output }
            output.append(contentsOf: chunk.prefix(Int(count)))
        }
    }

    private func load(_ name: String) throws -> OpaquePointer {
        if loadedName == name, let models { return models }
        let model = try unpack(name)
        let vad = try unpack("silero_vad.onnx")
        var error = [CChar](repeating: 0, count: 512)
        let loaded = model.withUnsafeBytes { modelBytes in
            vad.withUnsafeBytes { vadBytes in
                tinyasr_load(
                    modelBytes.bindMemory(to: UInt8.self).baseAddress, modelBytes.count,
                    vadBytes.bindMemory(to: UInt8.self).baseAddress, vadBytes.count,
                    &error, 512
                )
            }
        }
        guard let loaded else { throw DictationError.model(String(cString: error)) }
        if let models { tinyasr_free(models) }
        tinyasr_set_threads(loaded, UInt32(min(4, ProcessInfo.processInfo.activeProcessorCount)))
        models = loaded
        loadedName = name
        return loaded
    }

    func supportedLanguages(for language: DictationLanguage) throws -> [String] {
        let model = try load(language.model)
        return (0..<tinyasr_lang_count(model)).compactMap {
            tinyasr_lang(model, $0).map { String(cString: $0) }
        }
    }

    func transcribe(_ url: URL, language: DictationLanguage, simplifyPunctuation: Bool = false) throws -> String {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard format.sampleRate == 16_000, format.channelCount == 1, file.length <= 16_000 * 310 else {
            throw DictationError.audio
        }
        guard file.length >= 1_600 else { return "" }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000),
              let samples = buffer.floatChannelData?[0] else {
            throw DictationError.audio
        }
        let model = try load(language.model)
        guard try supportedLanguages(for: language).contains(language.modelLanguage),
              let transcription = tinyasr_file_new(model, language.modelLanguage, 4) else {
            throw DictationError.decoding
        }
        defer { tinyasr_file_free(transcription) }

        var result = ""
        let decoder = JSONDecoder()
        func drainTranscription() throws {
            while let json = tinyasr_file_next(transcription) {
                let words = try decoder.decode([Word].self, from: Data(String(cString: json).utf8))
                for word in words where !word.text.isEmpty {
                    if !result.isEmpty, word.join != true { result += " " }
                    result += word.text
                }
            }
        }

        let end = file.length
        while file.framePosition < end {
            try file.read(into: buffer)
            guard buffer.frameLength > 0 else { throw DictationError.audio }
            tinyasr_file_push(transcription, samples, Int(buffer.frameLength))
            try drainTranscription()
        }
        tinyasr_file_finish(transcription)
        try drainTranscription()
        let text = simplifyPunctuation ? Self.simplifiedPunctuation(in: result)
            : result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard language == .uzbek else { return text }
        // The model uses the revised Uzbek alphabet. This mode uses the 1995 Latin spellings.
        return UzbekSpelling.standardLatin(text)
    }

    static func simplifiedPunctuation(in transcript: String) -> String {
        var text = transcript.replacingOccurrences(of: ",", with: "")
        while let last = text.last, last == "." || last.isWhitespace {
            text.removeLast()
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

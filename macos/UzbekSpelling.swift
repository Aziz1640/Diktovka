import Foundation

enum UzbekSpelling {
    static func standardLatin(_ text: String) -> String {
        let spellings = ["ç": "ch", "Ç": "Ch", "ş": "sh", "Ş": "Sh",
                         "ö": "o‘", "Ö": "O‘", "ğ": "g‘", "Ğ": "G‘"]
        return spellings.reduce(text) { text, pair in
            text.replacingOccurrences(of: pair.key, with: pair.value)
        }
    }
}

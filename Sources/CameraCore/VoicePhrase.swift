import Foundation

/// The one spoken command: "take picture". "Take a picture" counts too, since people say it without thinking.
public enum VoicePhrase {
    public static func heard(in transcript: String) -> Bool {
        let words = transcript.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0 == "'") }.map(String.init)
        for (i, word) in words.enumerated() where word == "take" {
            var next = i + 1
            if next < words.count, ["a", "the"].contains(words[next]) { next += 1 }
            guard next < words.count, ["picture", "pictures"].contains(words[next]) else { continue }
            if i > 0, ["don't", "dont", "not", "never", "didn't", "can't", "won't"].contains(words[i - 1]) { continue }
            return true
        }
        return false
    }
}

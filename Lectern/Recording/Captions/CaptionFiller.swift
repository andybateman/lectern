//
//  CaptionFiller.swift
//  Lectern
//
//  Ums and uhs, which the English model writes down and captions leave out.
//  They stay in the recognised speech for anything that wants to cut them.
//

import Foundation

nonisolated enum CaptionFiller {
    private static let keys: Set<String> = [
        "um", "umm", "uh", "uhm", "er", "erm", "ah", "eh", "hmm", "mm", "mhm"
    ]

    static func isFiller(_ key: String) -> Bool {
        keys.contains(key)
    }

    /// Takes the fillers out of recognised speech. A filler the script has is
    /// meant, as is "mm" after a number. Where a filler ended a sentence, the
    /// word before takes over its full stop.
    static func removing(
        from spoken: [CaptionSpokenWord],
        scriptKeys: Set<String>
    ) -> (words: [CaptionSpokenWord], fillers: [CaptionSpokenWord]) {
        var words: [CaptionSpokenWord] = []
        var fillers: [CaptionSpokenWord] = []

        for word in spoken {
            let isMillimetres = word.key == "mm" && words.last?.key.contains(where: \.isNumber) == true
            guard isFiller(word.key), !scriptKeys.contains(word.key), !isMillimetres else {
                words.append(word)
                continue
            }
            fillers.append(word)

            if CaptionText.punctuationFlags(for: word.text).endsSentence,
               let mark = word.text.last,
               let last = words.indices.last,
               !CaptionText.punctuationFlags(for: words[last].text).endsSentence {
                if words[last].text.last == "," {
                    words[last].text.removeLast()
                }
                words[last].text.append(mark)
            }
        }
        return (words, fillers)
    }
}

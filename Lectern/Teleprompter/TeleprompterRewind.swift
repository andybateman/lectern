//
//  TeleprompterRewind.swift
//  Lectern
//

import Foundation

/// One request to go back and say a line again. Every view showing the page
/// gets the same one.
final class TeleprompterRewind {
    private let report: (String?) -> Void
    private var charOffset: Int?

    /// - Parameter report: Told the first words of the sentence gone back to.
    init(report: @escaping (String?) -> Void) {
        self.report = report
    }

    /// Moves voice tracking back. The first view to ask settles the place, so
    /// that a second one does not go back a sentence further.
    ///
    /// - Returns: Where a view that scrolls by itself has to move to, or nil
    ///   when voice tracking moves it.
    func goBack(
        words: [String],
        from current: Int,
        pageWasDone: Bool,
        listeningMode: ListeningMode,
        speechRecognizer: SpeechRecognizer
    ) -> Int? {
        let target: Int
        if let charOffset {
            target = charOffset
        } else {
            let sentence = TeleprompterSentence.lastRead(in: words, charOffset: current)
            target = sentence.charOffset
            charOffset = target
            report(sentence.opening)
        }

        guard listeningMode == .wordTracking else { return target }

        speechRecognizer.jumpTo(charOffset: target)
        // Listening stops at the end of a page.
        if pageWasDone {
            speechRecognizer.resume()
        }
        return nil
    }
}

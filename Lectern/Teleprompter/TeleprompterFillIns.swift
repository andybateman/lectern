//
//  TeleprompterFillIns.swift
//  Lectern
//
//  Words typed before a take for placeholders such as [NAME]. The page on disk
//  keeps its brackets; the words are put in where the page is shown, and in the
//  script saved with a take.
//

import Combine
import Foundation

nonisolated enum TeleprompterFillIns {
    struct Filled: Equatable, Sendable {
        var text: String
        /// The words of `splitTextIntoWords(text)` that were typed in.
        var filledWordIndices: Set<Int> = []
    }

    /// The different placeholders of a page, in the order they first appear.
    static func labels(in text: String) -> [String] {
        var seen = Set<String>()
        return TeleprompterBrackets.placeholders(in: text)
            .map(\.label)
            .filter { seen.insert($0).inserted }
    }

    /// `text` with every placeholder that has a value replaced by it.
    static func apply(values: [String: String], to text: String) -> Filled {
        var result = ""
        var indices = Set<Int>()
        var copied = text.startIndex

        for placeholder in TeleprompterBrackets.placeholders(in: text) {
            let value = cleaned(values[placeholder.label] ?? "")
            guard let first = value.first else { continue }

            result += text[copied..<placeholder.range.lowerBound]
            // Counted on the text as far as the value, which keeps punctuation
            // written against the brackets in the same word.
            let start = splitTextIntoWords(result + String(first)).count - 1
            result += value
            let end = splitTextIntoWords(result).count - 1
            indices.formUnion(start...max(start, end))
            copied = placeholder.range.upperBound
        }

        result += text[copied...]
        return Filled(text: result, filledWordIndices: indices)
    }

    /// A value as one line of plain words: no brackets, which would make it a
    /// placeholder again, and no line break marks.
    private static func cleaned(_ value: String) -> String {
        value
            .filter { $0 != "[" && $0 != "]" && !TeleprompterLineBreak.markers.contains($0) }
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}

/// The part of `UserDefaults` the fill-ins need.
nonisolated protocol TeleprompterFillInStorage {
    func dictionary(forKey defaultName: String) -> [String: Any]?
    func set(_ value: Any?, forKey defaultName: String)
}

nonisolated extension UserDefaults: TeleprompterFillInStorage {}

/// The typed values, kept by label so that a page used again still has them.
@MainActor
final class TeleprompterFillInStore: ObservableObject {
    static let shared = TeleprompterFillInStore()
    static let key = "prompterFillIns"

    @Published private(set) var values: [String: String]
    private let storage: TeleprompterFillInStorage

    init(storage: TeleprompterFillInStorage = UserDefaults.standard) {
        self.storage = storage
        values = (storage.dictionary(forKey: Self.key) as? [String: String]) ?? [:]
    }

    func set(_ value: String, for label: String) {
        values[label] = value.isEmpty ? nil : value
        storage.set(values, forKey: Self.key)
    }

    func clear(_ labels: [String]) {
        for label in labels {
            values[label] = nil
        }
        storage.set(values, forKey: Self.key)
    }
}

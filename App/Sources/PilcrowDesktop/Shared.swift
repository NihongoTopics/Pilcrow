import AnkiCore
import Foundation

extension FormatItem: CaseIterable {
    static let allCases: [FormatItem] = [.bold, .italic, .underline, .highlight, .superscript, .subscript]
}

/// The study window's answers (Pilcrow/ReviewView.swift), without SwiftUI's keys.
enum Answer: Int, CaseIterable, Identifiable {
    case notYet = 1, hard, good, easy, discard

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .notYet: "Not Yet"
        case .hard: "Hard"
        case .good: "Good"
        case .easy: "Easy"
        case .discard: "Discard"
        }
    }

    /// Anki's rating; none for Discard.
    var rating: Rating? { Rating(rawValue: rawValue) }
}

extension ReviewModel {
    func give(_ answer: Answer) async {
        if let rating = answer.rating { await self.answer(rating) } else { await discard() }
    }
}

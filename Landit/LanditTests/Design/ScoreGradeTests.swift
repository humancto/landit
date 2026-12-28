import SwiftUI
import Testing
@testable import Landit

@Suite("ScoreGrade")
struct ScoreGradeTests {
    @Test(arguments: [
        (100, "A"), (90, "A"), (89, "B"), (80, "B"), (79, "C"), (70, "C"),
        (69, "D"), (60, "D"), (59, "F"), (0, "F"),
        // Out of range behaves exactly like the old private helpers.
        (101, "F"), (-1, "F"),
    ])
    func letterBoundaries(score: Int, expected: String) {
        #expect(ScoreGrade.letter(score) == expected)
    }

    @Test func colorBoundaries() {
        #expect(ScoreGrade.color(100) == Color.landitGreen)
        #expect(ScoreGrade.color(80) == Color.landitGreen)
        #expect(ScoreGrade.color(79) == Color.landitYellow)
        #expect(ScoreGrade.color(60) == Color.landitYellow)
        #expect(ScoreGrade.color(59) == Color.landitRed)
        #expect(ScoreGrade.color(0) == Color.landitRed)
        #expect(ScoreGrade.color(101) == Color.landitRed)
        #expect(ScoreGrade.color(-1) == Color.landitRed)
    }
}

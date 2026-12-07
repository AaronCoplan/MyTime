import Foundation
import Testing
@testable import MyTimeUI

@MainActor
@Suite struct QuitHoldTests {
    @Test func theFirstAnswerIsTheOnlyOne() {
        var answers: [Bool] = []
        let hold = QuitHold(deadline: 60) { answers.append($0) }
        hold.answer(finished: true)
        hold.answer(finished: false)
        #expect(answers == [true])
    }

    @Test func theDeadlineAnswersWhenNothingElseDoes() async throws {
        var answers: [Bool] = []
        let hold = QuitHold(deadline: 0.05) { answers.append($0) }
        let giveUp = Date().addingTimeInterval(5)
        while answers.isEmpty, Date() < giveUp { try await Task.sleep(for: .milliseconds(10)) }
        #expect(answers == [false])
        // A late report from the work changes nothing.
        hold.answer(finished: true)
        #expect(answers == [false])
    }

    /// While AppKit waits for the answer it runs the run loop from inside whatever asked to quit.
    /// If that was a main-actor job, as this test is, no other main-actor job runs in that loop,
    /// so a deadline kept in a task would never come. The timer does.
    @Test func theDeadlineComesWhileAMainActorJobHoldsTheRunLoop() {
        var answers: [Bool] = []
        var aTaskRan = false
        let hold = QuitHold(deadline: 0.05) { answers.append($0) }
        Task { @MainActor in aTaskRan = true }

        let giveUp = Date().addingTimeInterval(5)
        while answers.isEmpty, Date() < giveUp {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        #expect(answers == [false])
        #expect(!aTaskRan, "main-actor tasks ran in the nested loop, so this no longer shows what it is meant to")
        withExtendedLifetime(hold) {}
    }
}

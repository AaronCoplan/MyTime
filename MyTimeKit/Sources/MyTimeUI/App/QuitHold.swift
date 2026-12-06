import Foundation

/// One answer to "may the app quit now?": given when the work it waits for reports back, or when
/// the deadline passes, whichever comes first.
///
/// The deadline is a run-loop timer in the common modes, not a task. While AppKit waits for the
/// answer it runs the run loop itself, and if quitting was started from inside a main-actor job,
/// no other main-actor job runs until that one returns: a deadline kept in a task would never
/// come, and the app would never quit. A timer fires in that loop regardless.
@MainActor
final class QuitHold {
    private var timer: Timer?
    private var reply: ((Bool) -> Void)?

    /// `reply` is called once, with whether the work finished before `deadline` seconds passed.
    init(deadline: TimeInterval, reply: @escaping (Bool) -> Void) {
        self.reply = reply
        let timer = Timer(timeInterval: deadline, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.answer(finished: false) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The work reported back. Ignored after the first answer.
    func answer(finished: Bool) {
        guard let reply else { return }
        self.reply = nil
        timer?.invalidate()
        timer = nil
        reply(finished)
    }
}

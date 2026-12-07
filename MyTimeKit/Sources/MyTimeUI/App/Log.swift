import Foundation
import os

/// Notes about what the app shell is doing, for development. They go to the unified log, and to
/// standard error as well when the app is launched with `-MyTimeDebugLog YES`.
/// Only shell events are logged, never anything the user has recorded.
enum Log {
    private static let logger = Logger(subsystem: "io.github.aaroncoplan.MyTime", category: "shell")
    private static let echo = UserDefaults.standard.bool(forKey: "MyTimeDebugLog")

    static func note(_ message: @autoclosure () -> String) {
        let text = message()
        logger.debug("\(text, privacy: .public)")
        if echo {
            FileHandle.standardError.write(Data((text + "\n").utf8))
        }
    }
}

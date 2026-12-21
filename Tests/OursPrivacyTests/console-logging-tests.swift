import Foundation
import XCTest
@testable import OursPrivacyKit

private final class MessageCounter: OursPrivacyLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0

    func addMessage(message: OursPrivacyLogMessage) {
        lock.lock()
        total += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return total
    }
}

final class ConsoleLoggingTests: XCTestCase {
    private func standardOutput(during body: () -> Void) -> String {
        fflush(stdout)
        let pipe = Pipe()
        let original = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        body()
        fflush(stdout)
        dup2(original, STDOUT_FILENO)
        close(original)
        pipe.fileHandleForWriting.closeFile()
        return String(bytes: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    private func outputFromEnablingLogging() -> String {
        let op = OursPrivacy(token: "console-\(UUID().uuidString)", trackAutomaticEvents: false)
        defer { OursPrivacyPersistence.deleteUserDefaultsData(instanceName: op.name) }
        return standardOutput {
            op.setLoggingEnabled(true)
            op.setLoggingEnabled(false)
        }
    }

    func testEnablingLoggingPrintsToTheConsoleWithoutARegisteredLogger() {
        let previous = OursPrivacyLogger.replaceLoggers(with: [])
        defer { OursPrivacyLogger.replaceLoggers(with: previous) }
        XCTAssertTrue(outputFromEnablingLogging().contains("OursPrivacyLogging Enabled"))
    }

    func testARegisteredLoggerReplacesTheConsole() {
        let counter = MessageCounter()
        let previous = OursPrivacyLogger.replaceLoggers(with: [counter])
        defer { OursPrivacyLogger.replaceLoggers(with: previous) }
        XCTAssertFalse(outputFromEnablingLogging().contains("OursPrivacyLogging"))
        XCTAssertEqual(counter.count, 2)
    }
}

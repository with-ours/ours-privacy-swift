import Foundation
import XCTest
@testable import OursPrivacyKit

private final class LogPrivacyProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "sdk-log-privacy.test"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let route = url.pathComponents.dropFirst().first ?? ""
        if route == "offline" {
            client?.urlProtocol(self, didFailWithError: NSError(
                domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet,
                userInfo: [NSURLErrorFailingURLStringErrorKey: url.absoluteString,
                           NSLocalizedDescriptionKey: "could not reach \(url.absoluteString)"]))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: Int(route) ?? 200, httpVersion: nil,
                                             headerFields: ["X-Trace": "secret-response-header"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"success":true,"visitor_id":"secret-visitor"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class CapturingLogger: OursPrivacyLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []

    func addMessage(message: OursPrivacyLogMessage) {
        lock.lock()
        messages.append(message.text)
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return messages.joined(separator: "\n")
    }
}

/// Queued events can carry health information, so no log level may print
/// payloads, identifiers, URLs, headers or raw error text.
final class LogPrivacyTests: XCTestCase {
    private func logsFromFlush(route: String) -> (logs: String, token: String) {
        XCTAssertTrue(URLProtocol.registerClass(LogPrivacyProtocol.self))
        defer { URLProtocol.unregisterClass(LogPrivacyProtocol.self) }
        let token = "secret-token-\(UUID().uuidString)"
        let logger = CapturingLogger()
        OursPrivacyLogger.addLogging(logger)
        let op = OursPrivacy(token: token, trackAutomaticEvents: false)
        defer { OursPrivacyPersistence.deleteUserDefaultsData(instanceName: op.name) }
        op.serverURL = "https://sdk-log-privacy.test/\(route)"
        op.setLoggingEnabled(true)
        defer { op.setLoggingEnabled(false) }
        op.setVisitorId("secret-visitor")
        op.track(event: "booking", properties: ["diagnosis": "secret-diagnosis"],
                 userProperties: OursPrivacyUserProperties(email: "secret-email@example.com"))
        op.trackingQueue.sync {}
        op.flushInstance.flushQueue(op.oursprivacyPersistence.loadEntitiesInBatch(type: .events), type: .events,
                                    headers: ["Authorization": "secret-header"],
                                    queryItems: [URLQueryItem(name: "key", value: "secret-query")])
        return (logger.text, token)
    }

    func testUploadLogsNeverContainEventDataIdentifiersOrURLs() {
        for route in ["200", "500", "offline"] {
            let (logs, token) = logsFromFlush(route: route)
            XCTAssertTrue(logs.contains("/ingest"), "\(route): expected the upload to be logged")
            for secret in ["secret", token, "sdk-log-privacy.test", "visitor_id"] {
                XCTAssertFalse(logs.contains(secret), "\(route): logs contain \(secret)")
            }
        }
    }

    /// Apps put URLs and names in event names too, and an opted-out visitor's
    /// events must leave no trace at all.
    func testTrackingNeverLogsTheEventNameAndIsSilentAfterOptOut() {
        let logger = CapturingLogger()
        let previous = OursPrivacyLogger.replaceLoggers(with: [logger])
        defer { OursPrivacyLogger.replaceLoggers(with: previous) }
        let op = OursPrivacy(token: "log-names-\(UUID().uuidString)", trackAutomaticEvents: false)
        defer { OursPrivacyPersistence.deleteUserDefaultsData(instanceName: op.name) }
        op.setLoggingEnabled(true)
        defer { op.setLoggingEnabled(false) }

        op.track(event: "https://example.com/patients/secret-name")
        op.trackingQueue.sync {}
        XCTAssertTrue(logger.text.contains("Tracking an event"))
        XCTAssertFalse(logger.text.contains("secret-name"))

        op.optOutTracking()
        op.trackingQueue.sync {}
        let before = logger.text
        op.track(event: "https://example.com/patients/secret-name")
        op.trackingQueue.sync {}
        XCTAssertEqual(logger.text, before)
    }

    func testFailedUploadLogsSayWhy() {
        XCTAssertTrue(logsFromFlush(route: "500").logs.contains("500"))
        XCTAssertTrue(logsFromFlush(route: "offline").logs.contains("\(NSURLErrorDomain) \(NSURLErrorNotConnectedToInternet)"))
    }

    func testLoggedErrorsKeepOnlyTheDomainAndCode() {
        let error: Error = NSError(domain: "storage", code: 7,
                                   userInfo: [NSLocalizedDescriptionKey: "secret-diagnosis"])
        XCTAssertEqual(error.logSummary, "storage 7")
    }

    /// Interpolating these into a log message prints whatever they carry.
    func testSourcesNeverLogRawErrorsPayloadsOrURLs() throws {
        let sources = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OursPrivacy")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let raw = #"\\\((error|reason|result|requestData|data|url|response|httpResponse|properties|visitorId|apiToken)\)"#
        var checked = 0
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                where line.contains("OursPrivacyLogger.") && line.contains("message:") {
                checked += 1
                XCTAssertNil(line.range(of: raw, options: .regularExpression), "\(file.lastPathComponent): \(line)")
            }
        }
        XCTAssertGreaterThan(checked, 10, "source scan found nothing in \(sources.path)")
    }
}

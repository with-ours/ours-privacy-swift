import XCTest
@testable import OursPrivacyKit

/// The ingest API stores at most 400 characters of `visitor_id`, so a longer
/// ID is ignored with a warning on every path that sets one.
final class VisitorIdLengthTests: XCTestCase {
    private let longest = String(repeating: "v", count: 400)
    private let tooLong = String(repeating: "v", count: 401)
    private var instances: [OursPrivacy] = []

    override func tearDown() {
        for op in instances {
            op.setLoggingEnabled(false)
            OursPrivacyPersistence.deleteUserDefaultsData(instanceName: op.name)
        }
        instances.removeAll()
        super.tearDown()
    }

    private func makeInstance(logger: RecordingPrivacyLogger) -> OursPrivacy {
        let op = OursPrivacy(token: "visitor-id-length-\(UUID().uuidString)")
        instances.append(op)
        OursPrivacyLogger.addLogging(logger)
        op.setLoggingEnabled(true)
        return op
    }

    private func lengthWarnings(_ logger: RecordingPrivacyLogger) -> [String] {
        logger.capturedWarnings.filter { $0.contains("longer than 400") }
    }

    func testPC14_setVisitorIdIgnoresIdOver400CharactersWithWarning() {
        let logger = RecordingPrivacyLogger()
        let op = makeInstance(logger: logger)
        op.setVisitorId("kept-visitor")

        op.setVisitorId(tooLong)
        op.trackingQueue.sync {}

        XCTAssertEqual(op.getVisitorId(), "kept-visitor")
        XCTAssertEqual(lengthWarnings(logger).count, 1)
        XCTAssertFalse(logger.capturedText.contains(tooLong), "the warning must not echo the ID")

        op.setVisitorId(longest)
        op.trackingQueue.sync {}
        XCTAssertEqual(op.getVisitorId(), longest)
        XCTAssertEqual(lengthWarnings(logger).count, 1)
    }

    func testPC14_initVisitorIdOver400CharactersIsIgnoredWithWarning() async {
        let logger = RecordingPrivacyLogger()
        let op = makeInstance(logger: logger)
        let generated = op.getVisitorId()

        await op.initialize(options: OursPrivacyInitOptions(visitorId: tooLong))
        op.track(event: "after-init")
        op.trackingQueue.sync {}

        XCTAssertEqual(op.getVisitorId(), generated)
        XCTAssertEqual(lengthWarnings(logger).count, 1)
        let event = op.oursprivacyPersistence.loadEntitiesInBatch(type: .events)
            .first { $0["event"] as? String == "after-init" }
        XCTAssertEqual(event?["visitor_id"] as? String, generated)
    }

    func testPC14_deepLinkVisitorIdOver400CharactersIsIgnoredWithWarning() {
        let logger = RecordingPrivacyLogger()
        let op = makeInstance(logger: logger)
        let generated = op.getVisitorId()

        op.trackDeepLink("https://app.example.test/?ours_visitor_id=\(tooLong)&utm_source=campaign")
        op.trackingQueue.sync {}

        XCTAssertEqual(op.getVisitorId(), generated)
        XCTAssertEqual(lengthWarnings(logger).count, 1)
        let opened = op.oursprivacyPersistence.loadEntitiesInBatch(type: .events)
            .first { $0["event"] as? String == "$deep_link_opened" }
        XCTAssertEqual(opened?["visitor_id"] as? String, generated)
    }
}

import XCTest
@testable import OursPrivacyKit

/// `optedOutByDefault` is a soft default: it opts the visitor out for the
/// current launch without touching the configured identity or defaults, and
/// it is recomputed on every launch. Only an explicit `optOutTracking()` or
/// `optInTracking()` is stored.
final class ConsentDefaultContractTests: XCTestCase {
    private var names: [String] = []

    override func tearDown() {
        for name in names {
            OursPrivacyPersistence.deleteUserDefaultsData(instanceName: name)
        }
        names.removeAll()
        super.tearDown()
    }

    private func makeName() -> String {
        let name = "consent-default-\(UUID().uuidString)"
        names.append(name)
        return name
    }

    /// A fresh instance over the same stored state, as on the next app launch.
    private func launch(_ name: String, options: OursPrivacyInitOptions) async -> OursPrivacy {
        let op = OursPrivacy(token: name)
        await op.initialize(options: options)
        op.trackingQueue.sync {}
        return op
    }

    private func queuedEvents(_ op: OursPrivacy) -> [InternalProperties] {
        op.trackingQueue.sync {}
        return op.oursprivacyPersistence.loadEntitiesInBatch(type: .events)
    }

    func testPC01_defaultOptOutKeepsConfiguredVisitorIdAndDefaults() async {
        let name = makeName()
        let op = await launch(name, options: OursPrivacyInitOptions(
            visitorId: "configured-visitor",
            defaultEventProperties: ["plan": "pro"],
            defaultUserCustomProperties: ["tier": "gold"],
            defaultUserConsentProperties: ["analytics": true],
            optedOutByDefault: true))

        XCTAssertTrue(op.hasOptedOutTracking())
        XCTAssertEqual(op.getVisitorId(), "configured-visitor")
        op.track(event: "before-consent")
        XCTAssertTrue(queuedEvents(op).isEmpty, "nothing is queued while opted out by default")

        op.optInTracking()
        op.track(event: "after-consent")
        let events = queuedEvents(op)
        XCTAssertEqual(events.compactMap { $0["event"] as? String }, ["$opt_in", "after-consent"])
        for event in events {
            XCTAssertEqual(event["visitor_id"] as? String, "configured-visitor")
            XCTAssertEqual(event[OursPrivacyPersistence.localIdentityModeKey] as? Bool, true)
            let eventProperties = event["eventProperties"] as? [String: Any]
            XCTAssertEqual(eventProperties?["plan"] as? String, "pro")
            let userProperties = event["userProperties"] as? [String: Any]
            let custom = userProperties?["custom_properties"] as? [String: Any]
            let consent = userProperties?["consent"] as? [String: Any]
            XCTAssertEqual(custom?["tier"] as? String, "gold")
            XCTAssertEqual(consent?["analytics"] as? Bool, true)
        }
    }

    func testPC02_defaultOptOutIsNotStoredAndNextLaunchWithOptionOffIsOptedIn() async {
        let name = makeName()
        let first = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: true))
        XCTAssertTrue(first.hasOptedOutTracking())
        XCTAssertNil(OursPrivacyPersistence.loadOptOutStatusFlag(instanceName: name),
                     "the default opt-out must not be stored")

        let next = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: false))
        XCTAssertFalse(next.hasOptedOutTracking())
        next.track(event: "tracked")
        XCTAssertEqual(queuedEvents(next).compactMap { $0["event"] as? String }, ["tracked"])
    }

    func testPC02_defaultOptOutIsRecomputedOnEveryLaunch() async {
        let name = makeName()
        _ = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: false))
        let next = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: true))
        XCTAssertTrue(next.hasOptedOutTracking())
    }

    func testPC03_explicitOptOutSurvivesRestartWithOptionOff() async {
        let name = makeName()
        let first = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: true))
        first.optOutTracking()
        first.trackingQueue.sync {}

        let next = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: false))
        XCTAssertTrue(next.hasOptedOutTracking())
    }

    func testPC03_explicitOptInSurvivesRestartWithOptionOn() async {
        let name = makeName()
        let first = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: true))
        first.optInTracking()
        first.trackingQueue.sync {}

        let next = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: true))
        XCTAssertFalse(next.hasOptedOutTracking())
    }

    func testPC03_storedOptOutFromEarlierInstallStaysWithOptionOff() async {
        let name = makeName()
        OursPrivacyPersistence.saveOptOutStatusFlag(value: true, instanceName: name)

        let op = await launch(name, options: OursPrivacyInitOptions(optedOutByDefault: false))
        XCTAssertTrue(op.hasOptedOutTracking())
    }
}

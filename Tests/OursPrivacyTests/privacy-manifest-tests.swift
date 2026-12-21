import Foundation
import XCTest
@testable import OursPrivacyKit

/// App Store Connect rejects apps whose bundled SDK privacy manifest omits a
/// required-reason API the SDK calls, and app privacy labels are built from
/// the declared collected data types. These tests read the manifest the
/// package actually bundles.
final class PrivacyManifestTests: XCTestCase {
    private let linkedAnalytics = CollectedType(linked: true, tracking: false,
                                                purposes: ["NSPrivacyCollectedDataTypePurposeAnalytics"])

    private struct CollectedType: Equatable {
        let linked: Bool
        let tracking: Bool
        let purposes: Set<String>
    }

    private func bundledManifest(file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
                                "PrivacyInfo.xcprivacy is not bundled with OursPrivacyKit", file: file, line: line)
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try XCTUnwrap(plist as? [String: Any], file: file, line: line)
    }

    private func accessedAPIReasons(_ manifest: [String: Any]) throws -> [String: Set<String>] {
        let entries = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var reasons: [String: Set<String>] = [:]
        for entry in entries {
            let category = try XCTUnwrap(entry["NSPrivacyAccessedAPIType"] as? String)
            let values = try XCTUnwrap(entry["NSPrivacyAccessedAPITypeReasons"] as? [String])
            XCTAssertNil(reasons[category], "\(category) is declared twice")
            reasons[category] = Set(values)
        }
        return reasons
    }

    func testBundleShipsOnlyThePrivacyManifest() throws {
        let resources = try XCTUnwrap(Bundle.module.resourceURL)
        let names = try FileManager.default.contentsOfDirectory(atPath: resources.path)
        XCTAssertTrue(names.contains("PrivacyInfo.xcprivacy"))
        XCTAssertFalse(names.contains { $0.hasSuffix(".docc") }, "documentation source ships inside customer apps")
    }

    func testManifestDeclaresRequiredReasonAPIs() throws {
        let reasons = try accessedAPIReasons(try bundledManifest())
        XCTAssertEqual(reasons, [
            // Own "OursPrivacy" suite inside the app's container, not an App Group.
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            // ProcessInfo.systemUptime measures foreground time between in-app events.
            "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1"]
        ])
    }

    func testManifestCoversEveryRequiredReasonAPIInSources() throws {
        let declared = Set(try accessedAPIReasons(try bundledManifest()).keys)
        let patterns: [String: String] = [
            "NSPrivacyAccessedAPICategoryUserDefaults": #"\bUserDefaults\b|NSUserDefaults|CFPreferences"#,
            "NSPrivacyAccessedAPICategorySystemBootTime": #"systemUptime|mach_absolute_time|kern\.boottime"#,
            "NSPrivacyAccessedAPICategoryFileTimestamp":
                #"creationDate|modificationDate|contentModificationDate|fileModificationDate|getattrlist|\bf?stat\(|\blstat\("#,
            "NSPrivacyAccessedAPICategoryDiskSpace": #"volumeAvailableCapacity|volumeTotalCapacity|systemFreeSize|systemSize|statv?fs"#,
            "NSPrivacyAccessedAPICategoryActiveKeyboards": #"activeInputModes"#
        ]
        let sources = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OursPrivacy")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var used: Set<String> = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let code = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            for (category, pattern) in patterns where code.range(of: pattern, options: .regularExpression) != nil {
                used.insert(category)
            }
        }
        XCTAssertTrue(used.contains("NSPrivacyAccessedAPICategoryUserDefaults"), "source scan found nothing in \(sources.path)")
        XCTAssertEqual(declared, used)
    }

    func testManifestDeclaresCollectedDataTypes() throws {
        let manifest = try bundledManifest()
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [String])?.count, 0)

        let entries = try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        var collected: [String: CollectedType] = [:]
        for entry in entries {
            let type = try XCTUnwrap(entry["NSPrivacyCollectedDataType"] as? String)
            XCTAssertNil(collected[type], "\(type) is declared twice")
            collected[type] = CollectedType(
                linked: try XCTUnwrap(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool),
                tracking: try XCTUnwrap(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool),
                purposes: Set(try XCTUnwrap(entry["NSPrivacyCollectedDataTypePurposes"] as? [String])))
        }
        XCTAssertEqual(collected, [
            // track, trackScreen, lifecycle and session events.
            "NSPrivacyCollectedDataTypeProductInteraction": linkedAnalytics,
            // Per-install visitor_id.
            "NSPrivacyCollectedDataTypeDeviceID": linkedAnalytics,
            // OursPrivacyUserProperties.externalId.
            "NSPrivacyCollectedDataTypeUserID": linkedAnalytics,
            // OursPrivacyUserProperties email, phoneNumber, firstName/lastName, city/state/zip/country.
            "NSPrivacyCollectedDataTypeEmailAddress": linkedAnalytics,
            "NSPrivacyCollectedDataTypePhoneNumber": linkedAnalytics,
            "NSPrivacyCollectedDataTypeName": linkedAnalytics,
            "NSPrivacyCollectedDataTypePhysicalAddress": linkedAnalytics,
            // gender, dateOfBirth, companyName, jobTitle.
            "NSPrivacyCollectedDataTypeOtherDataTypes": linkedAnalytics,
            // Opt-in StoreKit $ae_iap events.
            "NSPrivacyCollectedDataTypePurchaseHistory": linkedAnalytics,
            // Ad click IDs and UTM parameters from deep links.
            "NSPrivacyCollectedDataTypeAdvertisingData": CollectedType(
                linked: true, tracking: false,
                purposes: ["NSPrivacyCollectedDataTypePurposeAnalytics",
                           "NSPrivacyCollectedDataTypePurposeDeveloperAdvertising"])
        ])
    }
}

import Foundation
import XCTest
@testable import OursPrivacyKit

private final class HangingIngestProtocol: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix("sdk-server-race.test") == true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

final class FlushLifetimeTests: XCTestCase {
    @MainActor
    func testRunningFlushTimerDoesNotKeepFlushAlive() async {
        weak var released: Flush?
        weak var timer: Timer?
        do {
            let flush = Flush(serverURL: "https://flush-lifetime.test")
            flush.flushInterval = 0.05
            await drainMainQueue()
            released = flush
            timer = flush.timer
            XCTAssertNotNil(timer)
        }
        await drainMainQueue()
        XCTAssertNil(released, "the repeating timer retains its Flush")
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNotEqual(timer?.isValid, true, "the timer keeps firing after its Flush is gone")
    }

    @MainActor
    func testReleasedInstanceStopsItsFlushTimer() async {
        let token = "released-\(UUID().uuidString)"
        defer { OursPrivacyPersistence.deleteUserDefaultsData(instanceName: token) }
        weak var released: OursPrivacy?
        weak var flush: Flush?
        do {
            let op = OursPrivacy(token: token, trackAutomaticEvents: false)
            await op.initialize()
            await drainMainQueue()
            op.trackingQueue.sync {}
            released = op
            flush = op.flushInstance
        }
        await drainMainQueue()
        XCTAssertNil(released)
        XCTAssertNil(flush)
    }

    func testServerURLCanChangeWhileAnUploadIsStarting() {
        XCTAssertTrue(URLProtocol.registerClass(HangingIngestProtocol.self))
        defer { URLProtocol.unregisterClass(HangingIngestProtocol.self) }
        let op = OursPrivacy(token: "server-race-\(UUID().uuidString)", trackAutomaticEvents: false)
        defer { OursPrivacyPersistence.deleteUserDefaultsData(instanceName: op.name) }
        op.serverURL = "https://0.sdk-server-race.test"
        let request = op.flushInstance.flushRequest
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            for iteration in 0 ..< 50 {
                if index == 0 {
                    op.serverURL = "https://\(iteration).sdk-server-race.test"
                } else {
                    _ = request.sendRequest("{}", type: .events, headers: [:], generation: request.requestGeneration)
                }
            }
        }
        XCTAssertEqual(request.serverURL, "https://49.sdk-server-race.test")
    }

    @MainActor
    private func drainMainQueue() async {
        for _ in 0 ..< 3 {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }
}

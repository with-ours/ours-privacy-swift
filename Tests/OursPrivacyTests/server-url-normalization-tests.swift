import Foundation
import XCTest
@testable import OursPrivacyKit

private final class RequestedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    let received = DispatchSemaphore(value: 0)

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
        received.signal()
    }

    func removeAll() {
        lock.lock()
        urls.removeAll()
        lock.unlock()
        while received.wait(timeout: .now()) == .success {}
    }

    var all: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}

private final class ServerURLProtocol: URLProtocol {
    static let requests = RequestedURLs()

    override static func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "sdk-server-url.test"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let url = request.url { Self.requests.append(url) }
        let response = HTTPURLResponse(url: request.url ?? URL(fileURLWithPath: "/"),
                                       statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: Data(#"{"success":true}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class ServerURLNormalizationTests: XCTestCase {
    private var names: [String] = []

    override func setUp() {
        super.setUp()
        XCTAssertTrue(URLProtocol.registerClass(ServerURLProtocol.self))
        ServerURLProtocol.requests.removeAll()
    }

    override func tearDown() {
        URLProtocol.unregisterClass(ServerURLProtocol.self)
        for name in names {
            OursPrivacyPersistence.deleteUserDefaultsData(instanceName: name)
        }
        names.removeAll()
        super.tearDown()
    }

    private func makeInstance() -> OursPrivacy {
        let op = OursPrivacy(token: "server-url-\(UUID().uuidString)")
        names.append(op.name)
        return op
    }

    /// Queues one event, flushes it and returns the URL the SDK requested.
    private func requestedURL(_ op: OursPrivacy) -> URL? {
        op.track(event: "server-url")
        op.trackingQueue.sync {}
        op.flush(performFullFlush: true)
        guard ServerURLProtocol.requests.received.wait(timeout: .now() + 5) == .success else {
            XCTFail("no request reached the test server")
            return nil
        }
        return ServerURLProtocol.requests.all.last
    }

    func testPC16_trailingSlashIsStrippedFromServerURL() async {
        let op = makeInstance()
        await op.initialize(options: OursPrivacyInitOptions(serverURL: "https://sdk-server-url.test/"))

        let url = requestedURL(op)
        XCTAssertEqual(url?.host, "sdk-server-url.test")
        XCTAssertEqual(url?.path, "/ingest")
    }

    func testPC16_trailingSlashesAreStrippedFromProxyPath() async {
        let op = makeInstance()
        await op.initialize(options: OursPrivacyInitOptions(serverURL: "https://sdk-server-url.test/proxy//"))

        XCTAssertEqual(requestedURL(op)?.path, "/proxy/ingest")
    }

    func testPC16_emptyServerURLIsIgnored() async {
        let op = makeInstance()
        op.serverURL = "https://sdk-server-url.test"
        await op.initialize(options: OursPrivacyInitOptions(serverURL: ""))
        XCTAssertEqual(op.serverURL, "https://sdk-server-url.test")

        op.serverURL = "  "
        XCTAssertEqual(op.serverURL, "https://sdk-server-url.test")
        let url = requestedURL(op)
        XCTAssertEqual(url?.host, "sdk-server-url.test")
        XCTAssertEqual(url?.path, "/ingest")
    }

    func testPC16_emptyProxyServerURLKeepsTheDefaultEndpoint() throws {
        let config = try XCTUnwrap(ProxyServerConfig(serverUrl: ""))
        let op = OursPrivacy(token: "server-url-\(UUID().uuidString)", proxyServerConfig: config)
        names.append(op.name)

        XCTAssertEqual(op.serverURL, BasePath.DefaultAPIEndpoint)
        XCTAssertEqual(op.flushInstance.serverURL, BasePath.DefaultAPIEndpoint)
    }
}

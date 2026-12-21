//
//  Network.swift
//  Ours Privacy
//
//  Copyright © 2025 Ours Wellness Inc.  All rights reserved.
//
//  Created by Yarden Eitan on 6/2/16.
//  Copyright © 2016 Mixpanel. All rights reserved.
//

import Foundation

struct BasePath {
    static let DefaultAPIEndpoint = "https://cdn.oursprivacy.com"

    static func isBlank(_ serverURL: String) -> Bool {
        serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func buildURL(base: String, path: String, queryItems: [URLQueryItem]?) -> URL? {
        guard let url = URL(string: base) else {
            return nil
        }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return nil
        }
        // A base ending in "/" would otherwise produce "//ingest".
        while components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        components.path += path
        components.queryItems = queryItems
        // adding workaround to replece + for %2B as it's not done by default within URLComponents
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}

enum RequestMethod: String {
    case get
    case post
}

struct Resource<A: Sendable>: Sendable {
    let path: String
    let method: RequestMethod
    let requestBody: Data?
    let queryItems: [URLQueryItem]?
    let headers: [String: String]
    let parse: @Sendable (Data) -> A?
}

struct OursResponse: Sendable {
    let success: Bool
}

enum Reason: Sendable {
    case parseError
    case noData
    case notOKStatusCode(statusCode: Int)
    case other(Error)

    /// Safe to log: never includes the request URL, response body or error text.
    var logSummary: String {
        switch self {
        case .parseError: return "an unreadable response"
        case .noData: return "no response"
        case let .notOKStatusCode(statusCode): return "HTTP \(statusCode)"
        case let .other(error): return error.logSummary
        }
    }
}

extension Error {
    /// The error's domain and code. Descriptions and `userInfo` can hold URLs
    /// and other request data, so they are never logged.
    var logSummary: String {
        let error = self as NSError
        return "\(error.domain) \(error.code)"
    }
}

public struct ServerProxyResource {
    public init(queryItems: [URLQueryItem]? = nil, headers: [String: String]) {
        self.queryItems = queryItems
        self.headers = headers
    }

    public let queryItems: [URLQueryItem]?
    public let headers: [String: String]
}

class Network {

    // The host sets this from any thread while the network queue reads it.
    var serverURL: String {
        get {
            serverURLLock.lock()
            defer { serverURLLock.unlock() }
            return _serverURL
        }
        set {
            serverURLLock.lock()
            _serverURL = newValue
            serverURLLock.unlock()
        }
    }
    private let serverURLLock = NSLock()
    private var _serverURL: String

    required init(serverURL: String) {
        _serverURL = serverURL
    }

    class func makeRequestTask<A: Sendable>(base: String,
                                            resource: Resource<A>,
                                            failure: @escaping @Sendable (Reason, Data?, URLResponse?) -> Void,
                                            success: @escaping @Sendable (A, URLResponse?) -> Void) -> URLSessionDataTask? {
        guard let request = buildURLRequest(base, resource: resource) else {
            return nil
        }

        let task = URLSession.shared.dataTask(with: request) { (data, response, error) in
            guard let httpResponse = response as? HTTPURLResponse else {

                if let hasError = error {
                    failure(.other(hasError), data, response)
                } else {
                    failure(.noData, data, response)
                }
                return
            }
            OursPrivacyLogger.info(message: "\(resource.path) responded with HTTP \(httpResponse.statusCode)")
            guard (200 ..< 300).contains(httpResponse.statusCode) else {
                failure(.notOKStatusCode(statusCode: httpResponse.statusCode), data, response)
                return
            }
            let responseData = data ?? Data()
            guard let result = resource.parse(responseData) else {
                failure(.parseError, data, response)
                return
            }
            success(result, response)
        }
        return task
    }

    private class func buildURLRequest<A: Sendable>(_ base: String, resource: Resource<A>) -> URLRequest? {
        guard let url = BasePath.buildURL(base: base,
                                          path: resource.path,
                                          queryItems: resource.queryItems) else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = resource.method.rawValue
        request.httpBody = resource.requestBody

        for (k, v) in resource.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        return request as URLRequest
    }

    class func buildResource<A: Sendable>(path: String,
                                          method: RequestMethod,
                                          requestBody: Data? = nil,
                                          queryItems: [URLQueryItem]? = nil,
                                          headers: [String: String],
                                          parse: @escaping @Sendable (Data) -> A?) -> Resource<A> {
        return Resource(path: path,
                        method: method,
                        requestBody: requestBody,
                        queryItems: queryItems,
                        headers: headers,
                        parse: parse)
    }
}

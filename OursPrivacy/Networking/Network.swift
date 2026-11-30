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

    var serverURL: String

    required init(serverURL: String) {
        self.serverURL = serverURL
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
            OursPrivacyLogger.info(message: "HTTP Response is \(httpResponse)")
            guard (200 ..< 300).contains(httpResponse.statusCode) else {
                failure(.notOKStatusCode(statusCode: httpResponse.statusCode), data, response)
                return
            }
            let responseData = data ?? Data()
            guard let result = resource.parse(responseData) else {
                failure(.parseError, data, response)
                return
            }
            OursPrivacyLogger.debug(message: "Network result is \(result)")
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

        OursPrivacyLogger.debug(message: "Fetching URL")
        OursPrivacyLogger.debug(message: url.absoluteURL)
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

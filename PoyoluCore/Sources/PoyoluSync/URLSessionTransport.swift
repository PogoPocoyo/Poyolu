import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The real network transport. Uses an ephemeral session so nothing about
/// these requests lands in a shared cookie store or URL cache.
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    let session: URLSession

    public init(userAgent: String = "Poyolu/1.0 (iOS)") {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw FxAError.invalidResponse("not HTTP") }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String { headers[key] = "\(value)" }
        }
        return HTTPResponse(status: http.statusCode, headers: headers, body: data)
    }
}

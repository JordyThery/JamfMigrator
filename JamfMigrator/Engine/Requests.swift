//
//  Requests.swift
//  JamfMigrator
//
//  The app's way of sending a request through JTKit's Platform client.
//

import Foundation
import JTKit

enum HTTPMethod: String, Sendable {
    case get    = "GET"
    case post   = "POST"
    case put    = "PUT"
    case patch  = "PATCH"
    case delete = "DELETE"

    var isWrite: Bool { self != .get }

    /// PUT replaces a whole record and DELETE removes one, so sending either
    /// twice does no harm: JTKit retries them after a server error, as it
    /// does reads. A PreStage's PUT is the exception (`MigrationEngine.write`).
    var isIdempotent: Bool { self == .get || self == .put || self == .delete }

    /// How JTKit may repeat it. A DELETE repeated after a server error or a
    /// network drop that answers 404 was done by the earlier attempt, so it
    /// counts as deleted (JTKit's `.safeNotFoundIsDone`; a 404 on the first
    /// attempt is still an error).
    var repeating: HTTPRequest.Repeating {
        switch self {
        case .delete: .safeNotFoundIsDone
        case .get, .put: .safe
        case .post, .patch: .standard
        }
    }
}

/// JamfMigrator's requests on JTKit's client for one tenant: the platform API
/// gateway, or a Jamf Pro server reached directly (`pro/…` → `api/…`,
/// `proclassic/…` → `JSSResource/…`).
///
/// JTKit adds the bearer token, the `X-Environment-Id` header (gateway only),
/// its User-Agent, retries (429 for every method; server errors and network
/// drops for reads, PUT and DELETE; one new sign-in after a 401), XML for
/// `/proclassic` and JSON otherwise, and writes every request to the activity
/// log. On top of that writes get `Accept-Encoding: identity`. A request
/// names the Jamf Pro privileges it needs (from its type's `ObjectAccess`), so
/// a refusal on a direct connection says which one is missing.
extension JamfPlatform.Client {

    /// The pause between two writes, which keeps a run under Jamf's unpublished rate limits.
    static let defaultWriteSpacing: Duration = .milliseconds(200)

    /// Blueprints and Compliance Benchmarks exist only behind the gateway.
    var supportsPlatformEndpoints: Bool { server == .platformAPI }

    /// - Parameter repeating: when the request is sent again after a server
    ///   error or a network drop; nil follows the method (`HTTPMethod.repeating`).
    func send(_ method: HTTPMethod,
              _ path: String,
              query: [URLQueryItem] = [],
              body: Data? = nil,
              contentType: String? = nil,
              accept: String? = nil,
              privileges: [JamfPro.Privilege] = [],
              withholdsContents: Bool = false,
              repeating: HTTPRequest.Repeating? = nil) async throws -> HTTPResponse {
        try await send(HTTPRequest(method: method.rawValue,
                                   path: path,
                                   query: query,
                                   body: body,
                                   accept: accept,
                                   contentType: contentType,
                                   headers: method.isWrite ? ["Accept-Encoding": "identity"] : [:],
                                   repeating: repeating ?? method.repeating,
                                   withholdsContents: withholdsContents),
                       privileges: privileges)
    }
}

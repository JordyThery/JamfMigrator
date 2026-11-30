//
//  Tenant.swift
//  JamfMigrator
//
//  One Jamf tenant: through the Jamf Platform API gateway, or a direct Jamf
//  Pro server.
//

import Foundation
import JTKit

/// A tenant as stored on disk. The client secret is not part of this model;
/// it lives in the Keychain, keyed by `id` (see `TenantStore`).
///
/// The Codable keys are the property names and must stay as they are: they
/// are what tenants.json has always contained. `region` is saved as "us",
/// "eu" or "apac", the raw values of JTKit's `JamfRegion`.
struct Tenant: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var region: JamfRegion = .us
    /// The Environment ID, sent as X-Environment-Id.
    var environmentId: String = ""
    /// The API integration's client ID.
    var clientId: String = ""
    /// A direct Jamf Pro server URL (https://yourcompany.jamfcloud.com) for
    /// tenants without Jamf Platform API access. Empty or nil = the gateway.
    var serverURL: String?
    /// For direct connections: a Jamf Pro username instead of an API client.
    /// nil = API client; any string, an empty one included (chosen but not
    /// typed yet), = username and password. The password sits in the same
    /// Keychain slot as the client secret.
    var username: String?
    /// A protected tenant can never be wiped. Recommended for the source tenant.
    var isProtected = false

    /// Whether this tenant connects through the Jamf Platform API gateway.
    var usesGateway: Bool {
        (serverURL ?? "").isEmpty
    }
}

extension Tenant {
    /// Decodes tenants.json with the synthesized keys. Saved files from
    /// before 1.2.4 used an empty username for API client, so an empty one
    /// is read as nil: no saved tenant changes how it signs in.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        region = try container.decode(JamfRegion.self, forKey: .region)
        environmentId = try container.decode(String.self, forKey: .environmentId)
        clientId = try container.decode(String.self, forKey: .clientId)
        serverURL = try container.decodeIfPresent(String.self, forKey: .serverURL)
        let username = try container.decodeIfPresent(String.self, forKey: .username)
        self.username = (username ?? "").isEmpty ? nil : username
        isProtected = try container.decode(Bool.self, forKey: .isProtected)
    }
}

/// How JTKit's shared connections list and editor see a tenant. A gateway
/// tenant is a Jamf Platform API connection; a tenant with a server URL is a
/// Jamf Pro connection, signing in with an API client or, when its username
/// isn't nil (an empty one included), with username and password.
extension Tenant: ConnectionRecord {

    init(connection: Connection) {
        self.init(id: connection.id, name: connection.name)
        self.connection = connection
    }

    var connection: Connection {
        get {
            Connection(id: id,
                       name: name,
                       service: usesGateway ? .jamfPlatform : .jamfPro,
                       signIn: !usesGateway && username != nil ? .usernamePassword : .apiClient,
                       serverURL: serverURL ?? "",
                       region: region,
                       environmentID: environmentId,
                       clientID: clientId,
                       username: username ?? "")
        }
        set {
            // Only fields that changed are written, so setting back what was
            // read leaves the tenant exactly as it was.
            if name != newValue.name { name = newValue.name }
            if region != newValue.region { region = newValue.region }
            if environmentId != newValue.environmentID { environmentId = newValue.environmentID }
            if clientId != newValue.clientID { clientId = newValue.clientID }
            switch newValue.service {
            case .jamfPro:
                // an empty URL would read back as a gateway tenant, so a new
                // Jamf Pro tenant starts at "https://"
                let url = newValue.serverURL.isEmpty ? "https://" : newValue.serverURL
                if serverURL != url { serverURL = url }
                // nil = API client; an empty username is username and
                // password with the name not typed yet
                if newValue.signIn == .usernamePassword {
                    if username != newValue.username { username = newValue.username }
                } else if username != nil {
                    username = nil
                }
            default:
                // the gateway ignores serverURL and username; only clear the URL
                if !(serverURL ?? "").isEmpty { serverURL = nil }
            }
        }
    }

    var listBadge: (systemImage: String, help: String)? {
        isProtected ? ("lock.fill", "Protected: this tenant can never be wiped.") : nil
    }
}

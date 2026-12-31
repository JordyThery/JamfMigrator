//
//  Preflight.swift
//  JamfMigrator
//
//  Checks that run before a plan: both tenants answer, they have
//  the permissions the selected types need, and the destination's contents
//  are counted so a non-empty destination can be called out. Also carries the
//  manual checklist of what the API can’t copy.
//

import Foundation
import JTKit

struct PreflightReport: Sendable {

    struct TenantCheck: Sendable {
        let reachable: Bool
        let version: String?
        let error: String?
    }

    let source: TenantCheck
    let destination: TenantCheck
    /// Permission check results per registry key.
    let sourcePermissions: [String: JamfPlatform.PermissionResult]
    let destinationPermissions: [String: JamfPlatform.PermissionResult]
    /// Objects already on the destination, per registry key, that tell an
    /// empty tenant from one in use; -1 = the list failed. Settings, Jamf
    /// Pro accounts and built-in groups aren't counted: every tenant has
    /// them (`Preflight.countsForEmptiness`).
    let destinationCounts: [String: Int]
    /// Selected types that need the Jamf Platform API gateway while a tenant
    /// connects directly. They aren't probed — they are Blocked by design,
    /// not missing a permission.
    var unavailableTypes: [String] = []
    /// Selected types that refer to categories: without the category list,
    /// everything of these types is Blocked too.
    var categoryDependents: [String] = []
    /// What to grant on each tenant for the types it may not read, in
    /// JTKit's words: Jamf Account permissions behind the gateway, Jamf Pro
    /// privileges on a direct connection. Nil when nothing is missing there.
    var sourceGrant: String?
    var destinationGrant: String?

    /// What the destination holds, as far as the counted lists tell.
    enum DestinationContents: Sendable {
        case empty
        case notEmpty
        /// A list couldn't be read, and nothing else was found.
        case unknown
    }

    var destinationContents: DestinationContents {
        if destinationCounts.values.contains(where: { $0 > 0 }) { return .notEmpty }
        // a failed list must not read as empty
        if destinationCounts.values.contains(where: { $0 < 0 }) { return .unknown }
        return .empty
    }

    var destinationIsEmpty: Bool { destinationContents == .empty }

    /// The line about the destination's contents; nil when it is empty.
    var destinationContentsLine: String? {
        switch destinationContents {
        case .empty: nil
        case .notEmpty: "The destination isn’t empty."
        case .unknown: "Couldn’t tell whether the destination is empty: a list couldn’t be read."
        }
    }

    /// Registry keys either integration lacks permission for (HTTP 403).
    var missingPermissionTypes: [String] {
        types { $0 == .missingPermission }
    }

    /// Registry keys whose list isn't on a tenant (HTTP 404), and no
    /// permission is missing for.
    var notFoundTypes: [String] {
        types { $0 == .notFound }.filter { !missingPermissionTypes.contains($0) }
    }

    /// Registry keys that couldn't be checked (another status, or no answer)
    /// and aren't in either list above.
    var uncheckedTypes: [String] {
        let flagged = Set(missingPermissionTypes + notFoundTypes)
        return types {
            switch $0 {
            case .failed, .unreachable: true
            default: false
            }
        }.filter { !flagged.contains($0) }
    }

    /// Every type in one of the three lists.
    var flaggedTypes: [String] {
        missingPermissionTypes + notFoundTypes + uncheckedTypes
    }

    /// The types that will fail, for the button that leaves them out: those
    /// refused or not found, and those that need the category list when that
    /// is one of them (it can be checked without being selected).
    var failingTypes: [String] {
        let failing = missingPermissionTypes + notFoundTypes
        guard failing.contains("categories") else { return failing }
        return failing + categoryDependents.filter { !failing.contains($0) }
    }

    /// Display names for `keys`; Categories also says which selected types
    /// need them: "Categories (needed by Scripts, Policies)".
    func names(_ keys: [String]) -> String {
        ObjectRegistry.types.filter { keys.contains($0.key) }.map { type in
            guard type.key == "categories", !categoryDependents.isEmpty else { return type.displayName }
            return "\(type.displayName) (needed by \(Self.displayNames(categoryDependents)))"
        }.joined(separator: ", ")
    }

    /// Keys with a result matching `match` on either tenant.
    private func types(where match: (JamfPlatform.PermissionResult) -> Bool) -> [String] {
        let keys = Set(sourcePermissions.filter { match($0.value) }.keys)
            .union(destinationPermissions.filter { match($0.value) }.keys)
        return keys.sorted()
    }

    /// Only an unreachable tenant stops a clone. Missing permissions and a
    /// non-empty destination are warnings: the affected types simply fail or
    /// update in place, and the user decides.
    var isReady: Bool {
        source.reachable && destination.reachable
    }

    var hasWarnings: Bool {
        !flaggedTypes.isEmpty || !destinationIsEmpty
    }

    /// What to grant, per tenant that is missing something, in that order.
    var grants: [(tenant: String, text: String)] {
        [("Source", sourceGrant), ("Destination", destinationGrant)].compactMap { tenant, text in
            text.map { (tenant, $0) }
        }
    }

    /// Display names for a list of registry keys, in registry order.
    static func displayNames(_ keys: [String]) -> String {
        ObjectRegistry.types.filter { keys.contains($0.key) }.map(\.displayName)
            .joined(separator: ", ")
    }

    /// The connection check's line when no type is flagged: it reads each
    /// type's list, so it can't vouch for writing.
    static let readsEverythingLine = "Both tenants can read every selected type."
    /// Said under it: the check can't vouch for writing.
    static let writesNotCheckedLine = "Write permissions on the destination can’t be checked without writing."

    /// Why Blueprints and Compliance Benchmarks are left out: the one
    /// sentence everywhere the app says so.
    static let gatewayOnlyReason = "Blueprints and Compliance Benchmarks need the Jamf Platform API gateway; a selected tenant connects directly to Jamf Pro."

    /// What the API can’t copy; shown before every clone.
    static let manualChecklist: [String] = [
        "ADE token: create one per tenant in Apple Business or Apple School Manager with the destination’s public key.",
        "Apps and Books (VPP) tokens.",
        "APNs certificate.",
        "SSO certificates.",
        "API roles and clients (the Jamf Platform API doesn’t serve them).",
        "Package files: the Jamf Platform API can’t upload them, so they must already be on the destination’s distribution points.",
    ]
}

enum Preflight {

    static func run(source: JamfPlatform.Client, dest: JamfPlatform.Client, typeKeys: Set<String>) async -> PreflightReport {
        let sourceCheck = await check(source)
        let destCheck = await check(dest)

        // gateway-only types can't be reached over a direct connection;
        // probing them would report a "missing permission" that isn't one
        let directPair = !(source.supportsPlatformEndpoints && dest.supportsPlatformEndpoints)
        let selected = ObjectRegistry.types.filter { typeKeys.contains($0.key) }
        let unavailable = directPair ? selected.filter(\.requiresGateway).map(\.key) : []
        let types = selected.filter { !unavailable.contains($0.key) }
        // the same GETs as always: each type's list, without paging
        // parameters, with the permission and privilege it needs; and the
        // category list a selected type refers to (Preview reads it, and
        // over the Platform API it needs a second permission)
        let checked = types + referredLists(of: types)
        let checks = checked.map(permissionCheck)

        var sourcePermissions = [String: JamfPlatform.PermissionResult]()
        var destPermissions = [String: JamfPlatform.PermissionResult]()
        if sourceCheck.reachable {
            sourcePermissions = keyed(await source.checkPermissions(checks), types: checked)
        }
        if destCheck.reachable {
            destPermissions = keyed(await dest.checkPermissions(checks), types: checked)
        }

        // counts only where the destination integration can actually list
        var destinationCounts = [String: Int]()
        if destCheck.reachable {
            for type in types where destPermissions[type.key] == .allowed && countsForEmptiness(type) {
                // -1 marks a failed list; it must not read as "empty"
                if let refs = try? await ObjectLister.list(type, on: dest) {
                    let builtIn = DeleteEngine.protectedNames[type.key] ?? []
                    destinationCounts[type.key] = refs.filter { !builtIn.contains($0.name) }.count
                } else {
                    destinationCounts[type.key] = -1
                }
            }
        }

        return PreflightReport(source: sourceCheck,
                               destination: destCheck,
                               sourcePermissions: sourcePermissions,
                               destinationPermissions: destPermissions,
                               destinationCounts: destinationCounts,
                               unavailableTypes: unavailable,
                               categoryDependents: types.filter { $0.dependencies.contains("categories") }.map(\.key),
                               sourceGrant: grant(for: checked, missing: sourcePermissions, on: source),
                               destinationGrant: grant(for: checked, missing: destPermissions, on: dest))
    }

    /// Whether a type's objects tell an empty destination from one in use:
    /// not the settings (every tenant has them) nor the Jamf Pro accounts
    /// (every tenant has the one it is managed with); built-in groups are
    /// left out of the count.
    static func countsForEmptiness(_ type: ObjectType) -> Bool {
        if case .singleton = type.listShape { return false }
        return !["jamfusers", "jamfgroups"].contains(type.key)
    }

    /// A type's list check: its Jamf Account read permission and, for a
    /// direct connection, its first read privilege.
    static func permissionCheck(_ type: ObjectType) -> JamfPlatform.PermissionCheck {
        JamfPlatform.PermissionCheck(type.displayName, path: type.api.listPath, query: [],
                                     permission: type.access.readPermission,
                                     jamfProPrivilege: type.access.read.first?.rawValue)
    }

    /// The lists the selected types refer to that the check also reads:
    /// categories, when a selected type refers to them and they aren't
    /// selected themselves (scripts, policies, …).
    static func referredLists(of types: [ObjectType]) -> [ObjectType] {
        let keys = Set(types.map(\.key))
        guard !keys.contains("categories"), types.contains(where: { $0.dependencies.contains("categories") }),
              let categories = ObjectRegistry.type("categories") else { return [] }
        return [categories]
    }

    /// One sentence naming what to grant for the types refused (403) on
    /// `client`'s tenant: every read privilege of each (some types need two)
    /// and every Jamf Account read permission (categories need two).
    static func grant(for types: [ObjectType], missing results: [String: JamfPlatform.PermissionResult],
                      on client: JamfPlatform.Client) -> String? {
        let refused = types.filter { results[$0.key] == .missingPermission }
        let checks = refused.flatMap { type -> [JamfPlatform.PermissionCheck] in
            let check = permissionCheck(type)
            let permissions = type.access.readPermissions
            let privileges = type.access.read.map(\.rawValue)
            return (0..<max(permissions.count, privileges.count, 1)).map { index in
                var each = check
                each.permission = permissions[min(index, permissions.count - 1)]
                each.jamfProPrivilege = privileges.isEmpty ? nil : privileges[min(index, privileges.count - 1)]
                return each
            }
        }
        return JamfPlatform.PermissionCheck.hint(for: checks, on: client.server, signIn: client.signIn)
    }

    /// Whether the tenant answers, and its Jamf Pro version. Also Settings'
    /// Test Connection.
    static func check(_ client: JamfPlatform.Client) async -> PreflightReport.TenantCheck {
        do {
            let version = try await client.jamfProVersion()
            return .init(reachable: true, version: version.version, error: nil)
        } catch {
            return .init(reachable: false, version: nil, error: error.localizedDescription)
        }
    }

    /// The results by registry key; they come back in the order of `types`.
    private static func keyed(_ results: [(check: JamfPlatform.PermissionCheck, result: JamfPlatform.PermissionResult)],
                              types: [ObjectType]) -> [String: JamfPlatform.PermissionResult] {
        Dictionary(zip(types, results).map { ($0.key, $1.result) }, uniquingKeysWith: { first, _ in first })
    }
}

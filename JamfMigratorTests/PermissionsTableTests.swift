//
//  PermissionsTableTests.swift
//  JamfMigratorTests
//
//  The README's Permissions tables against the code: every Jamf Account
//  permission and Jamf Pro privilege the app's requests name is in a table,
//  and every row names something the app needs.
//

import Foundation
import JTKit
import Testing
@testable import JamfMigrator

@Suite("Permissions table")
struct PermissionsTableTests {

    private static var repository: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// One table row: its three cells.
    private struct Row {
        let permission: String
        let neededFor: String
        let endpoint: String
    }

    /// The rows of the table under the `### <heading prefix>` heading inside
    /// the README's `## Permissions` section.
    private static func rows(under headingPrefix: String) throws -> [Row] {
        let readme = try String(contentsOf: repository.appendingPathComponent("README.md"), encoding: .utf8)
        let lines = readme.components(separatedBy: "\n")
        let start = try #require(lines.firstIndex(of: "## Permissions"), "README has no Permissions section")
        let section = lines[(start + 1)...].prefix { !$0.hasPrefix("## ") }
        let heading = try #require(section.firstIndex { $0.hasPrefix("### \(headingPrefix)") },
                                   "No \(headingPrefix) table")
        let table = section[(heading + 1)...]
            .drop { !$0.hasPrefix("|") }
            .prefix { $0.hasPrefix("|") }
        #expect(table.first == "| Permission | Needed for | Endpoint |")
        return try table.dropFirst(2).map { line in
            let cells = line.split(separator: "|", omittingEmptySubsequences: false)
                .dropFirst().dropLast()
                .map { $0.trimmingCharacters(in: .whitespaces) }
            try #require(cells.count == 3, "Malformed row: \(line)")
            return Row(permission: cells[0], neededFor: cells[1], endpoint: cells[2])
        }
    }

    /// Rows are well formed: required ones first, endpoints in backticks.
    private static func checkForm(_ rows: [Row]) {
        #expect(!rows.isEmpty)
        let required = rows.map { $0.neededFor.hasPrefix("**Required.**") }
        for row in rows {
            #expect(row.neededFor.hasPrefix("**Required.** ") || row.neededFor.hasPrefix("Optional. "), "\(row.permission)")
            #expect(row.endpoint.hasPrefix("`") && row.endpoint.hasSuffix("`"), "\(row.permission)")
        }
        #expect(required == required.sorted { $0 && !$1 }, "Required rows come first")
    }

    // MARK: - What the code needs

    /// Actions of the gateway-only namespaces, which have no Jamf Pro
    /// privileges to derive them from: Blueprints are deployed after a write
    /// (`MigrationEngine`, mirroring the source); Compliance Benchmarks have no
    /// update endpoint, so a change is a delete and a create (Replace).
    private static let gatewayOnlyActions: [String: [String]] = [
        "blueprints": ["create", "update", "delete", "deploy"],
        "compliance-benchmarks": ["create", "delete"],
    ]

    /// The list types the app reads besides the registry's.
    private static var otherTypes: [ObjectType] { [MappingCatalog.adeInstancesType] }

    /// Every Jamf Account permission the app's requests need behind the gateway.
    private static var codePermissions: Set<String> {
        var needed = Set<String>()
        for type in ObjectRegistry.types + otherTypes {
            let access = type.access
            needed.formUnion(access.readPermissions)
            if type.requiresGateway {
                for action in gatewayOnlyActions[access.capability] ?? [] {
                    needed.insert("\(access.capability):\(action)")
                }
                continue
            }
            if !access.create.isEmpty { needed.insert("\(access.capability):create") }
            if !access.update.isEmpty { needed.insert("\(access.capability):update") }
            if !access.delete.isEmpty { needed.insert("\(access.capability):delete") }
        }
        needed.formUnion(MigrationEngine.patchSourceLists.map(\.permission))
        return needed
    }

    /// Every Jamf Pro privilege the app's requests name on a direct connection.
    private static var codePrivileges: Set<String> {
        var needed = Set<String>()
        for type in ObjectRegistry.types + otherTypes where !type.requiresGateway {
            let access = type.access
            needed.formUnion((access.read + access.create + access.update + access.delete).map(\.rawValue))
        }
        needed.formUnion(MigrationEngine.patchSourceLists.map(\.privilege.rawValue))
        return needed
    }

    /// Rows with no request behind them. View License Serial Numbers: no
    /// request names it, but without it Jamf Pro likely leaves the serial
    /// numbers out of a licensed software record the source returns.
    private static let privilegesWithoutRequest: Set<String> = ["View License Serial Numbers"]

    // MARK: - Tests

    @Test func platformTableMatchesTheCode() throws {
        let rows = try Self.rows(under: "Jamf Platform API")
        Self.checkForm(rows)
        var inTable = Set<String>()
        for row in rows {
            // "Name — Read, Create (`cap:read`, `cap:create`)"
            let parts = row.permission.components(separatedBy: " — ")
            try #require(parts.count == 2, "No “Name — Action” in \(row.permission)")
            let scopes = row.permission.matches(of: /`([a-z-]+):([a-z]+)`/).map { (String($0.1), String($0.2)) }
            #expect(!scopes.isEmpty, "\(row.permission)")
            #expect(Set(scopes.map(\.0)).count == 1, "One capability per row: \(row.permission)")
            let actions = parts[1].prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)
            #expect(actions == scopes.map { $0.1.capitalized }.joined(separator: ", "), "\(row.permission)")
            inTable.formUnion(scopes.map { "\($0.0):\($0.1)" })
        }
        let needed = Self.codePermissions
        #expect(needed.subtracting(inTable).sorted() == [], "Missing from the README")
        #expect(inTable.subtracting(needed).sorted() == [], "In the README but not needed")
    }

    @Test func jamfProTableMatchesTheCode() throws {
        let rows = try Self.rows(under: "Jamf Pro")
        Self.checkForm(rows)
        let names = rows.flatMap { $0.permission.components(separatedBy: ", ") }
        #expect(names.count == Set(names).count, "A privilege is listed twice")
        let inTable = Set(names)
        let needed = Self.codePrivileges
        #expect(needed.subtracting(inTable).sorted() == [], "Missing from the README")
        #expect(inTable.subtracting(needed).subtracting(Self.privilegesWithoutRequest).sorted() == [],
                "In the README but not needed")
        #expect(Self.privilegesWithoutRequest.isSubset(of: inTable))
    }

    @Test func readmeLinksTheDetailPage() throws {
        let readme = try String(contentsOf: Self.repository.appendingPathComponent("README.md"), encoding: .utf8)
        let section = try #require(readme.components(separatedBy: "## Permissions\n").dropFirst().first)
        let body = section.components(separatedBy: "\n## ").first ?? ""
        #expect(body.contains("[docs/permissions.md](docs/permissions.md)"))
    }
}

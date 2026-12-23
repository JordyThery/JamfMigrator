//
//  TenantMappings.swift
//  JamfMigrator
//
//  Cross-tenant mappings that can't be resolved by name: ADE (device
//  enrollment) instances and distribution points. Collected in the Clone
//  wizard and consumed by the PreStage transforms.
//

import Foundation
import JTKit

/// Source id → destination id mappings for one tenant pair.
struct TenantMappings: Codable, Equatable, Sendable {
    /// ADE instance mapping. Devices belong to each tenant's own ADE token,
    /// so instances can only be matched by hand — except when the destination
    /// has exactly one, which maps automatically.
    var adeInstances: [String: String] = [:]
    /// Distribution point mapping, for PreStage custom package sources.
    /// "-2" is the cloud distribution point and maps to itself.
    var distributionPoints: [String: String] = [:]

    var isEmpty: Bool { adeInstances.isEmpty && distributionPoints.isEmpty }

    /// Identity mappings over every id this mapping knows about, for
    /// normalizing a destination payload (its ids are already destination
    /// ids and must pass through unchanged).
    var identity: TenantMappings {
        func identical(_ map: [String: String]) -> [String: String] {
            var out: [String: String] = [:]
            for (key, value) in map { out[key] = key; out[value] = value }
            return out
        }
        return TenantMappings(adeInstances: identical(adeInstances),
                              distributionPoints: identical(distributionPoints))
    }
}

/// The registry key under which platform device-group lookups are stored in
/// the transform context: Blueprints and Benchmarks reference groups by their
/// groupPlatformId UUID (/pro/v2/groups), not the Jamf Pro id.
let platformGroupsKey = "platformgroups"

enum MappingCatalog {

    /// Device groups as the platform namespaces see them: id = groupPlatformId
    /// (JTKit's `platformGroups()`, `pro/v2/groups`; a refusal names the
    /// group read privileges). The name is the group's lookup key: its kind
    /// and its name (`platformGroupKey`), because a computer group and a
    /// mobile device group can have the same name.
    static func platformGroups(on client: JamfPlatform.Client) async throws -> [ObjectRef] {
        try await client.platformGroups().map { ObjectRef(id: $0.id, name: platformGroupKey($0.deviceType, $0.name)) }
    }

    /// A platform group's lookup key: its kind (computer or mobile device)
    /// and its name, so same-named groups of the two kinds never swap.
    static func platformGroupKey(_ kind: JamfPlatform.DeviceGroup.DeviceType, _ name: String) -> String {
        let prefix = switch kind {
        case .computer: "computer"
        case .mobile: "mobile"
        case .other(let raw): "other-\(raw.lowercased())"
        }
        return prefix + platformGroupKeySeparator + name
    }

    static let platformGroupKeySeparator = "\u{1F}"

    /// The group's own name in a lookup key.
    static func platformGroupName(_ key: String) -> String {
        key.components(separatedBy: platformGroupKeySeparator).dropFirst().joined(separator: platformGroupKeySeparator)
    }

    /// The kind of the device groups of one registry type.
    static func platformGroupKind(ofGroupType typeKey: String) -> JamfPlatform.DeviceGroup.DeviceType {
        typeKey.contains("mobiledevice") ? .mobile : .computer
    }

    /// The three platform group lookups. A destination key held by more than
    /// one group (two computer groups of one name) is left out, so what uses
    /// it is Blocked instead of written with either.
    static func platformGroupLookups(destination: [ObjectRef], source: [ObjectRef])
        -> (destIdsByName: [String: String], destNamesById: [String: String], sourceNamesById: [String: String]) {
        let counts = Dictionary(destination.map { ($0.name, 1) }, uniquingKeysWith: +)
        let destIds = Dictionary(destination.filter { counts[$0.name] == 1 }.map { ($0.name, $0.id) },
                                 uniquingKeysWith: { first, _ in first })
        let destNames = Dictionary(destination.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let sourceNames = Dictionary(source.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return (destIds, destNames, sourceNames)
    }

    /// The ADE instances list (/pro/v1/device-enrollments), read only.
    static let adeInstancesType = ObjectType(key: "deviceenrollments", displayName: "ADE instances", step: 0,
                                             api: .pro(version: 1, resource: "device-enrollments"),
                                             listShape: .proPaginated,
                                             access: ObjectAccess(capability: "device-enrollment-program-instances",
                                                                  read: [.readDeviceEnrollmentProgramInstances]))

    /// The tenant's ADE instances (/pro/v1/device-enrollments).
    static func adeInstances(on client: JamfPlatform.Client) async throws -> [ObjectRef] {
        try await ObjectLister.list(adeInstancesType, on: client)
    }

    /// The tenant's distribution points (/pro/v1/distribution-points).
    static func distributionPoints(on client: JamfPlatform.Client) async throws -> [ObjectRef] {
        guard let type = ObjectRegistry.type("distributionpoints") else { return [] }
        return try await ObjectLister.list(type, on: client)
    }

    /// Proposes mappings: names that match map to each other; otherwise, when
    /// the destination has exactly one ADE instance, everything maps to it.
    static func propose(sourceADE: [ObjectRef], destADE: [ObjectRef],
                        sourceDPs: [ObjectRef], destDPs: [ObjectRef]) -> TenantMappings {
        var mappings = TenantMappings()

        let destADEByName = Dictionary(destADE.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        for instance in sourceADE {
            if let match = destADEByName[instance.name] {
                mappings.adeInstances[instance.id] = match
            } else if destADE.count == 1 {
                mappings.adeInstances[instance.id] = destADE[0].id
            }
        }

        let destDPByName = Dictionary(destDPs.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
        for dp in sourceDPs {
            if let match = destDPByName[dp.name] {
                mappings.distributionPoints[dp.id] = match
            }
        }
        // the cloud distribution point is the same pseudo-id on every tenant
        mappings.distributionPoints["-2"] = "-2"
        return mappings
    }
}

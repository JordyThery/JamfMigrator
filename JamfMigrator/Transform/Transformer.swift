//
//  Transformer.swift
//  JamfMigrator
//
//  Turns a source object's payload into what gets written to the destination.
//

import Foundation

enum TransformAction: Sendable {
    case create
    /// Updating an existing destination object with this id.
    case update(destId: String)
}

/// Everything a transform may need to look up. Built by the engine per type.
struct TransformContext: Sendable {
    var action: TransformAction = .create
    /// Destination ids by object name, per registry key ("categories", "sites", …).
    var destIdsByName: [String: [String: String]] = [:]
    /// Source object names by id, per registry key (to resolve id-only references).
    var sourceNamesById: [String: [String: String]] = [:]
    /// Service-account secrets from Settings, by key ("bind", "ldap", "fsrw",
    /// "fsro", "prestageadmin", "recoverylock").
    var secrets: [String: String] = [:]
    /// Which registry keys are part of this run (networksegments blanks the
    /// SUS reference when software update servers aren't migrated).
    var includedTypes: Set<String> = []
    /// For profile updates: the destination profile's payload UUID to keep.
    var destProfileUUID: String? = nil
    /// ADE and distribution-point mappings from the Clone Tenant wizard; the
    /// PreStage transforms consume these.
    var mappings = TenantMappings()
    /// For PreStage updates: the destination's versionLock values, which every
    /// PUT must echo. Keys: "root", "locationInformation",
    /// "purchasingInformation", "accountSettings".
    var destVersionLocks: [String: Int] = [:]
    /// For PreStage updates: the destination's nested block ids, which a PUT
    /// must echo (a POST sends "-1").
    var destPreStageIds: [String: String] = [:]
    /// For mobile device PreStage updates: the destination's own device
    /// names, whose `id` and `used` a PUT must send back.
    var destPreStageNames: [PreStageDeviceName] = []
    /// Single sign-on: the switches already on at the destination; the
    /// source's other switches are written off.
    var destEnabledFlags: Set<String> = []
    /// For enrollment customization updates: the destination's own branding
    /// image address, sent back so an Update keeps its image.
    var destBrandingIconUrl: String? = nil
    /// Set by the planner when transforming both sides of a diff: fields that
    /// are regenerated on every write (Blueprint payload identifiers) use a
    /// stable placeholder instead, so identical objects compare as unchanged.
    var isForComparison = false
    /// Set by the comparison: notes each reference that resolves to an
    /// object the run will create (Preview's "will exist").
    var plannedReferences: PlannedReferenceRecorder? = nil
    /// Lists a type may do without that couldn't be read (Onboarding's items:
    /// policies, profiles, Mac apps, App Installers), with the reason. Only
    /// what refers to such a list is Blocked.
    var unreadableLists: [String: String] = [:]
    /// The destination's Jamf Pro version, when known (from the permission
    /// check), for warnings about what that version doesn't keep.
    var destinationVersion: String? = nil

    /// Notes every lookup list the transform asks for (the registry's
    /// dependencies must name each one, or Run doesn't load it).
    var lookupRecorder: LookupRecorder? = nil

    func destId(_ typeKey: String, named name: String) -> String? {
        lookupRecorder?.add(typeKey)
        let id = destIdsByName[typeKey]?[name]
        if id == MigrationPlanner.plannedId { plannedReferences?.add(PlannedDependency(typeKey: typeKey, name: name)) }
        return id
    }

    func sourceName(_ typeKey: String, id: String) -> String? {
        lookupRecorder?.add(typeKey)
        return sourceNamesById[typeKey]?[id]
    }
}

/// A self-service icon found on a policy or app; the engine copies it after
/// the object is written.
struct SelfServiceIcon: Sendable, Equatable {
    let name: String
    /// The icon id extracted from the icon URI — numeric on older instances,
    /// a CDN hash (hash_…) on Jamf Cloud.
    let sourceId: String
    /// The full icon URI; CDN-hash icons download straight from it.
    var uri: String = ""
    /// A policy's Self Service display name — an icon-only PUT resets it to
    /// the policy name, so assign echoes it back.
    var displayName: String = ""
}

/// An entry of a mobile device PreStage's names list, as its tenant has it.
struct PreStageDeviceName: Sendable, Equatable {
    let name: String
    let id: String
    /// Whether Jamf already gave the name to a device.
    let used: Bool
}

struct TransformedObject: Sendable {
    var body: Data
    var contentType: String
    /// Create somewhere other than the type's default create path
    /// (patch policies create under their title).
    var createPathOverride: String? = nil
    var warnings: [String] = []
    var icon: SelfServiceIcon? = nil
    /// Patch titles: the title to subscribe the destination to before the
    /// configuration can be written (see MigrationEngine).
    var patchSubscription: PatchSubscription? = nil
    /// Why an Update of this object can't be written: a password Jamf Pro
    /// doesn't return would be replaced (decided by Jordy on 2026-12-17: an
    /// Update never writes the placeholder). The comparison Blocks the row
    /// with this reason only when there is something to update, so an
    /// object that is already the same stays Unchanged.
    var updateBlockReason: String? = nil
}

/// A patch title as the patch source identifies it. The configuration's own
/// softwareTitleId is a per-tenant row id, so a create first subscribes the
/// destination by name id and patch source, which yields its row.
struct PatchSubscription: Sendable, Equatable {
    let nameId: String
    let sourceName: String
    let displayName: String
}

enum TransformOutcome: Sendable {
    case write(TransformedObject)
    /// The object can't be migrated (ASM class, FileVault profile, patch EA, …).
    case blocked(reason: String)
}

/// The placeholder written on a Create where the API won't return a secret
/// and Settings holds no replacement. An Update never writes it
/// (`TransformedObject.updateBlockReason`).
let placeholderSecret = "changeM3!"

/// The references a comparison resolved to planned objects.
final class PlannedReferenceRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var references = Set<PlannedDependency>()

    func add(_ reference: PlannedDependency) { lock.withLock { _ = references.insert(reference) } }
    var all: Set<PlannedDependency> { lock.withLock { references } }
}

/// The lookup lists a transform asked for.
final class LookupRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var keys = Set<String>()

    func add(_ typeKey: String) { lock.withLock { _ = keys.insert(typeKey) } }
    var all: Set<String> { lock.withLock { keys } }
}

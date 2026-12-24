//
//  MigrationPlanner.swift
//  JamfMigrator
//
//  The dry run: reads both tenants, changes nothing, and decides one outcome
//  per object. "Update vs Unchanged" compares the source object and the
//  destination object after both went through the same transform, so the
//  diff only shows differences that a real run would actually write.
//

import CryptoKit
import Foundation
import JTKit

actor MigrationPlanner {

    private let source: JamfPlatform.Client
    private let dest: JamfPlatform.Client
    private let secrets: [String: String]
    private let mappings: TenantMappings
    private let progress: (@Sendable (String) -> Void)?
    /// The destination's Jamf Pro version, from the permission check.
    private let destinationVersion: String?
    /// The account a direct username-and-password destination signs in
    /// with: a copy never changes it.
    private let signedInUsername: String?

    /// Real destination lookups per registry key.
    private var destIdsByName = [String: [String: String]]()
    private var destNamesById = [String: [String: String]]()
    private var destDuplicateNames = [String: Set<String>]()
    private var sourceNamesById = [String: [String: String]]()
    /// Names that will exist on the destination after the run (existing plus
    /// planned creates), so later steps aren't Blocked on dependencies this
    /// same run creates.
    private var plannedNames = [String: Set<String>]()
    /// Dependency lists a type may do without that couldn't be read, with why.
    private var unreadableLists = [String: String]()

    /// The sentinel id used for references to objects this run will create.
    static let plannedId = "(planned)"

    init(source: JamfPlatform.Client,
         dest: JamfPlatform.Client,
         secrets: [String: String] = [:],
         mappings: TenantMappings = TenantMappings(),
         destinationVersion: String? = nil,
         signedInUsername: String? = nil,
         progress: (@Sendable (String) -> Void)? = nil) {
        self.source = source
        self.dest = dest
        self.secrets = secrets
        self.mappings = mappings
        self.destinationVersion = destinationVersion
        self.signedInUsername = signedInUsername
        self.progress = progress
    }

    // MARK: Copy plan

    /// - Parameter only: a test-only limit to named source objects (see
    ///   `OnlyObjects`); the app itself never passes one.
    func plan(typeKeys: Set<String>, only: OnlyObjects? = nil) async -> MigrationPlan {
        var plan = MigrationPlan(mode: .copy, typeKeys: typeKeys)
        for type in ObjectRegistry.types where typeKeys.contains(type.key) {
            progress?(type.displayName)
            do {
                try await planType(type, included: typeKeys, only: only, into: &plan)
            } catch {
                var entry = ObjectPlan(typeKey: type.key, objectId: "-", name: "(all objects)",
                                       change: .blocked(reason: error.localizedDescription))
                entry.isReadFailure = true
                plan.entries.append(entry)
            }
        }
        return plan
    }

    private func planType(_ type: ObjectType, included: Set<String>, only: OnlyObjects?,
                          into plan: inout MigrationPlan) async throws {
        if type.requiresGateway && !(source.supportsPlatformEndpoints && dest.supportsPlatformEndpoints) {
            plan.entries.append(ObjectPlan(typeKey: type.key, objectId: "-", name: "(all objects)",
                                           change: .blocked(reason: PreflightReport.gatewayOnlyReason)))
            return
        }
        for dependency in type.dependencies + ["sites"] {
            do {
                try await loadLookups(for: dependency)
                unreadableLists[dependency] = nil
            } catch where Self.mayDoWithout(dependency, for: type) && !(error is CancellationError) {
                // only what refers to this list is Blocked, by the transform
                unreadableLists[dependency] = error.localizedDescription
            }
        }
        try await loadLookups(for: type.key)
        if ["blueprints", "compliancebenchmarks"].contains(type.key) {
            try await loadPlatformGroupLookups()
        }

        let sourceRefs = try await ObjectLister.list(type, on: source)
        sourceNamesById[type.key] = Dictionary(sourceRefs.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

        // name matching can't tell same-named source objects apart, so every
        // one of them is Blocked, whichever are ticked
        let refs = sourceRefs.limited(to: only, typeKey: type.key)
        let nameCounts = Dictionary(refs.map { ($0.name, 1) }, uniquingKeysWith: +)
        for ref in refs {
            if (nameCounts[ref.name] ?? 0) > 1 {
                plan.entries.append(ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                                               change: .blocked(reason: "\(nameCounts[ref.name] ?? 0) source objects are named “\(ref.name)”; rename them so each can be migrated.")))
                continue
            }
            let entry = await planObject(type, ref: ref, included: included)
            plan.entries.append(entry)
            if case .blocked = entry.change {} else {
                plannedNames[type.key, default: []].insert(ref.name)
            }
        }
    }

    private func planObject(_ type: ObjectType, ref: ObjectRef, included: Set<String>) async -> ObjectPlan {
        if destDuplicateNames[type.key]?.contains(ref.name) == true {
            return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                              change: .blocked(reason: "More than one destination object is named “\(ref.name)”."))
        }
        do {
            let payload = try await ObjectLister.detail(type, id: ref.id, on: source)
            let existingDestId = destIdsByName[type.key]?[ref.name]
            var destPayload: ObjectPayload? = nil
            if let existingDestId {
                destPayload = try await ObjectLister.detail(type, id: existingDestId, on: dest)
            }
            return Self.compare(type, ref: ref, sourcePayload: payload, destId: existingDestId, destPayload: destPayload,
                                inputs: ComparisonInputs(destIdsByName: destIdsByName, destNamesById: destNamesById,
                                                         sourceNamesById: sourceNamesById,
                                                         plannedCreates: Self.creates(in: plannedNames, existing: destIdsByName),
                                                         secrets: secrets, included: included, mappings: mappings,
                                                         unreadable: unreadableLists, destinationVersion: destinationVersion,
                                                         signedInUsername: signedInUsername))
        } catch {
            var entry = ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                                   change: .blocked(reason: error.localizedDescription))
            entry.isReadFailure = true
            return entry
        }
    }

    /// The planned names that aren't on the destination: what this run creates.
    private static func creates(in planned: [String: Set<String>], existing: [String: [String: String]]) -> [String: Set<String>] {
        var creates = [String: Set<String>]()
        for (typeKey, names) in planned {
            let new = names.filter { existing[typeKey]?[$0] == nil }
            if !new.isEmpty { creates[typeKey] = new }
        }
        return creates
    }

    // MARK: The comparison (shared with Run)

    /// What a comparison needs besides the two payloads. Run passes the same
    /// lookups Preview had, so an unchanged object compares the same.
    struct ComparisonInputs {
        /// Destination ids by name, per registry key, as they exist (no planned ones).
        var destIdsByName: [String: [String: String]]
        var destNamesById: [String: [String: String]]
        var sourceNamesById: [String: [String: String]]
        /// The names this run creates before this object, per registry key:
        /// references to them count as "will exist".
        var plannedCreates: [String: Set<String>]
        var secrets: [String: String]
        var included: Set<String>
        var mappings: TenantMappings
        /// Dependency lists the type may do without that couldn't be read.
        var unreadable: [String: String] = [:]
        /// The destination's Jamf Pro version, when known.
        var destinationVersion: String? = nil
        /// The account the destination's direct connection signs in with.
        var signedInUsername: String? = nil
    }

    /// Whether `type` can be planned without the `dependency` list: only
    /// Onboarding, whose items each name one object (an item that needs an
    /// unreadable list is what's Blocked, not the whole setting).
    static func mayDoWithout(_ dependency: String, for type: ObjectType) -> Bool {
        type.key == "onboarding" && type.dependencies.contains(dependency)
    }

    /// Decides one object's outcome from its payloads: Create, Update,
    /// Replace, Unchanged or Blocked, with the diff, the digests of what was
    /// compared and the objects it needs this run to create. No network.
    static func compare(_ type: ObjectType, ref: ObjectRef, sourcePayload payload: ObjectPayload,
                        destId existingDestId: String?, destPayload: ObjectPayload?,
                        inputs: ComparisonInputs) -> ObjectPlan {
        var lookups = inputs.destIdsByName
        for (typeKey, names) in inputs.plannedCreates {
            for name in names where lookups[typeKey]?[name] == nil {
                lookups[typeKey, default: [:]][name] = plannedId
            }
        }
        // a device group this run creates is a platform group once it exists,
        // so a Blueprint or Benchmark scoped to it isn't Blocked
        for name in plannedDeviceGroups(inputs.plannedCreates) where lookups[platformGroupsKey]?[name] == nil {
            lookups[platformGroupsKey, default: [:]][name] = plannedId
        }
        let references = PlannedReferenceRecorder()
        var context = TransformContext()
        context.isForComparison = true
        context.destIdsByName = lookups
        context.sourceNamesById = inputs.sourceNamesById
        context.secrets = inputs.secrets
        context.includedTypes = inputs.included
        context.mappings = inputs.mappings
        context.plannedReferences = references
        context.unreadableLists = inputs.unreadable
        context.destinationVersion = inputs.destinationVersion

        if let existingDestId {
            context.action = .update(destId: existingDestId)
            if ["osxconfigurationprofiles", "mobiledeviceconfigurationprofiles"].contains(type.key),
               case .xml(let destXml)? = destPayload {
                context.destProfileUUID = ClassicXML.value(of: "uuid", in: ClassicXML.value(of: "general", in: destXml))
            }
            if ["computerprestages", "mobiledeviceprestages"].contains(type.key),
               case .json(let destJson)? = destPayload {
                context.destVersionLocks = versionLocks(in: destJson)
                context.destPreStageIds = nestedIds(in: destJson)
            }
            if type.key == "sso", case .json(let destJson)? = destPayload {
                context.destEnabledFlags = ProTransformer.enabledFlags(in: destJson)
            }
            if type.key == "enrollmentcustomizations", case .json(let destJson)? = destPayload {
                context.destBrandingIconUrl = ProTransformer.brandingIconUrl(in: destJson)
            }
        }

        let outcome = transform(type, payload: payload, context: context)
        switch outcome {
        case .blocked(let reason):
            return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: .blocked(reason: reason))
        case .write(let transformed):
            var sourceDictionary: [String: Any]
            do {
                sourceDictionary = ClassicTransformer.comparing(
                    try dictionary(from: transformed, isClassic: type.api.isClassic), typeKey: type.key)
            } catch {
                return unreadable(type, ref: ref, error, side: "source")
            }
            // a Blueprint the source has deployed must be deployed on the
            // destination too: a deploy that failed or didn't confirm shows
            // as an Update, and Run deploys it again (the rule "deploy state
            // mirrors the source"; an undeployed source asks nothing)
            let mirrorsDeployment: Bool
            if type.key == "blueprints", case .json(let sourceJson) = payload,
               MigrationEngine.blueprintDeployment(sourceJson) != .leaveUndeployed {
                mirrorsDeployment = true
                sourceDictionary[blueprintDeployedField] = JamfPlatform.BlueprintState.deployed.displayName
            } else {
                mirrorsDeployment = false
            }
            var plan = ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: .create,
                                  warnings: transformed.warnings)
            plan.sourceDigest = digest(sourceDictionary)
            plan.plannedDependencies = dependencies(of: type, in: sourceDictionary, recorded: references.all,
                                                    plannedCreates: inputs.plannedCreates)
            // a Blueprint holding a password Jamf returns masked is never
            // written: the copy can't hold the password (only when there is
            // something to write)
            let maskedReason = maskedBlockReason(maskedValues(type, in: payload))
            guard let existingDestId, let destPayload else {
                if let maskedReason {
                    return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: .blocked(reason: maskedReason),
                                      sourceDigest: plan.sourceDigest)
                }
                return plan
            }
            // normalize the destination object the same way and compare —
            // same action, locks and nested ids so the echoed fields cancel
            // out, and identity mappings because the destination payload
            // already holds destination ids
            var destContext = TransformContext()
            destContext.isForComparison = true
            destContext.action = context.action
            destContext.destIdsByName = inputs.destIdsByName
            destContext.sourceNamesById = inputs.destNamesById
            destContext.secrets = inputs.secrets
            destContext.includedTypes = inputs.included
            destContext.mappings = inputs.mappings.identity
            destContext.unreadableLists = inputs.unreadable
            destContext.destVersionLocks = context.destVersionLocks
            destContext.destPreStageIds = context.destPreStageIds
            destContext.destEnabledFlags = context.destEnabledFlags
            destContext.destBrandingIconUrl = context.destBrandingIconUrl
            guard case .write(let normalizedDest) = transform(type, payload: destPayload, context: destContext) else {
                if let reason = copyKeepReason(type, name: ref.name, destPayload: destPayload,
                                               signedInUsername: inputs.signedInUsername) {
                    return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: .blocked(reason: reason),
                                      sourceDigest: plan.sourceDigest)
                }
                if let reason = transformed.updateBlockReason ?? maskedReason {
                    return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: .blocked(reason: reason),
                                      sourceDigest: plan.sourceDigest)
                }
                return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                                  change: .update(destId: existingDestId), warnings: transformed.warnings,
                                  sourceDigest: plan.sourceDigest, plannedDependencies: plan.plannedDependencies)
            }
            var destDictionary: [String: Any]
            do {
                destDictionary = ClassicTransformer.comparing(
                    try dictionary(from: normalizedDest, isClassic: type.api.isClassic), typeKey: type.key)
            } catch {
                return unreadable(type, ref: ref, error, side: "destination")
            }
            if mirrorsDeployment, case .json(let destJson) = destPayload {
                destDictionary[blueprintDeployedField] = (MigrationEngine.blueprintState(destJson)
                                                          ?? .notDeployed).displayName
            }
            plan.destDigest = digest(destDictionary)
            // Settings › Secrets values never go into the plan: only that the field differs
            let diff = PayloadDiff.hidingSecrets(PayloadDiff.diff(source: sourceDictionary, destination: destDictionary),
                                                 values: Array(inputs.secrets.values))
            if diff.isEmpty {
                // masked values compare as the same mask on both sides
                let holdsMasks = maskedReason != nil || !maskedValues(type, in: destPayload).isEmpty
                return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                                  change: .unchanged(destId: existingDestId),
                                  warnings: holdsMasks ? [maskedUnchangedNote] : [],
                                  sourceDigest: plan.sourceDigest, destDigest: plan.destDigest)
            }
            // the accounts that keep the destination reachable are never changed
            if let reason = copyKeepReason(type, name: ref.name, destPayload: destPayload,
                                           signedInUsername: inputs.signedInUsername) {
                return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: .blocked(reason: reason),
                                  sourceDigest: plan.sourceDigest, destDigest: plan.destDigest)
            }
            // an update that would replace a password Jamf Pro doesn't return
            // is never written (only when there is something to update)
            if let reason = transformed.updateBlockReason ?? maskedReason {
                return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: .blocked(reason: reason),
                                  sourceDigest: plan.sourceDigest, destDigest: plan.destDigest)
            }
            // benchmarks have no update endpoint: delete and recreate
            let change: PlannedChange = type.key == "compliancebenchmarks"
                ? .replace(destId: existingDestId) : .update(destId: existingDestId)
            return ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name, change: change,
                              warnings: transformed.warnings, diff: diff,
                              sourceDigest: plan.sourceDigest, destDigest: plan.destDigest,
                              plannedDependencies: plan.plannedDependencies)
        }
    }

    // MARK: Values Jamf returns masked

    /// The values Jamf returned masked in a Blueprint's configuration
    /// profile payloads, e.g. a Wi-Fi password as ten asterisks. The app
    /// can't read them, and it gives payloads new identifiers, so Jamf would
    /// refuse the mask (400) or the copy would have no password.
    static func maskedValues(_ type: ObjectType, in payload: ObjectPayload) -> [JamfPlatform.MaskedValues.Location] {
        guard type.key == "blueprints", case .json(let json) = payload, let steps = json["steps"],
              JSONSerialization.isValidJSONObject([steps]),
              let data = try? JSONSerialization.data(withJSONObject: steps),
              let lossless = try? LosslessJSON(data: data)
        else { return [] }
        return JamfPlatform.MaskedValues.locations(inSteps: lossless)
    }

    /// Why a Blueprint with masked values is Blocked, naming its payloads;
    /// nil without any.
    static func maskedBlockReason(_ locations: [JamfPlatform.MaskedValues.Location]) -> String? {
        var names = [String]()
        for name in locations.map(\.payloadName) where !names.contains(name) { names.append(name) }
        guard !names.isEmpty else { return nil }
        let list = names.map { "“\($0)”" }.joined(separator: ", ")
        return "Jamf doesn’t return the password in \(names.count == 1 ? "payload" : "payloads") \(list), so this Blueprint can’t be copied; set it up in Jamf Pro."
    }

    /// The note on an Unchanged Blueprint with masked values.
    static let maskedUnchangedNote = "Hidden passwords can’t be compared: Jamf doesn’t return them."

    /// The compared-only field that carries a Blueprint's deploy state
    /// (never written: the transform strips `deploymentState`).
    static let blueprintDeployedField = "deploymentState"

    /// An object whose payload couldn't be read on one side: Blocked as a
    /// read failure, so Verify reports its type as not checked.
    private static func unreadable(_ type: ObjectType, ref: ObjectRef, _ error: Error, side: String) -> ObjectPlan {
        var entry = ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                               change: .blocked(reason: "On the \(side): \(error.localizedDescription)"))
        entry.isReadFailure = true
        return entry
    }

    /// The device group types whose groups Blueprints and Benchmarks scope
    /// by platform id.
    static let deviceGroupKeys = ["smartcomputergroups", "staticcomputergroups",
                                  "smartmobiledevicegroups", "staticmobiledevicegroups"]

    /// The device groups the run creates, of every group type, as platform
    /// group lookup keys (kind and name, `MappingCatalog.platformGroupKey`).
    static func plannedDeviceGroups(_ plannedCreates: [String: Set<String>]) -> Set<String> {
        deviceGroupKeys.reduce(into: Set<String>()) { keys, typeKey in
            let kind = MappingCatalog.platformGroupKind(ofGroupType: typeKey)
            keys.formUnion((plannedCreates[typeKey] ?? []).map { MappingCatalog.platformGroupKey(kind, $0) })
        }
    }

    /// A SHA-256 of a compared payload, so Run can tell whether an object is
    /// still what Preview saw without keeping its contents. It is taken of
    /// the form `PayloadDiff` compares (empty and missing alike, true and 1
    /// alike), so a field Preview treats as equal never stops a run.
    static func digest(_ dictionary: [String: Any]) -> String {
        let form = PayloadDiff.comparedForm(dictionary)
        let data = (try? JSONSerialization.data(withJSONObject: form, options: [.sortedKeys])) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The run-created objects an object refers to: Jamf Pro references
    /// that resolved to a planned object, and Classic references by name
    /// (a `…/name` below the object's own name) to a planned object of a
    /// type it depends on.
    private static func dependencies(of type: ObjectType, in dictionary: [String: Any],
                                     recorded: Set<PlannedDependency>,
                                     plannedCreates: [String: Set<String>]) -> [PlannedDependency] {
        // a planned platform group is the device group the run creates
        var found = Set(recorded.map { dependency -> PlannedDependency in
            guard dependency.typeKey == platformGroupsKey else { return dependency }
            let name = MappingCatalog.platformGroupName(dependency.name)
            guard let key = deviceGroupKeys.first(where: {
                MappingCatalog.platformGroupKey(MappingCatalog.platformGroupKind(ofGroupType: $0), name) == dependency.name
                    && plannedCreates[$0]?.contains(name) == true
            }) else { return dependency }
            return PlannedDependency(typeKey: key, name: name)
        })
        if type.api.isClassic {
            var names: [String] = []
            collectReferenceNames(dictionary, path: [], into: &names)
            for dependency in type.dependencies {
                for name in names where plannedCreates[dependency]?.contains(name) == true {
                    found.insert(PlannedDependency(typeKey: dependency, name: name))
                }
            }
        }
        return found.sorted { ($0.typeKey, $0.name) < ($1.typeKey, $1.name) }
    }

    private static func collectReferenceNames(_ value: Any, path: [String], into names: inout [String]) {
        switch value {
        case let object as [String: Any]:
            for (key, child) in object { collectReferenceNames(child, path: path + [key], into: &names) }
        case let array as [Any]:
            for child in array { collectReferenceNames(child, path: path, into: &names) }
        case let text as String:
            // the object's own name is `<root>/name` or `<root>/general/name`
            guard path.last == "name", path.count > 2, !(path.count == 3 && path[1] == "general") else { return }
            names.append(text)
        default:
            return
        }
    }

    // MARK: Delete plan

    /// What delete mode would remove, in deletion order, with the built-ins
    /// kept, and the Jamf Pro accounts that keep the tenant reachable: the
    /// signed-in account (`signedInUsername`, a direct username-and-password
    /// connection's) and every full-access administrator account or group.
    func planDeletion(typeKeys: Set<String>, signedInUsername: String? = nil) async -> MigrationPlan {
        var plan = MigrationPlan(mode: .delete, typeKeys: typeKeys)
        // whether a Jamf Pro user account with full access and the
        // Administrator privilege set stays (decided by Jordy on 2026-12-18)
        var administrators: [AdministratorStatus] = []
        for type in ObjectRegistry.deletionOrder where typeKeys.contains(type.key) {
            progress?(type.displayName)
            if type.requiresGateway && !dest.supportsPlatformEndpoints {
                continue
            }
            if case .singleton = type.listShape {
                // settings can't be deleted; they are left as they are
                continue
            }
            do {
                let refs = try await ObjectLister.list(type, on: dest)
                for ref in refs {
                    if DeleteEngine.protectedNames[type.key]?.contains(ref.name) == true {
                        plan.entries.append(ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                                                       change: .keep(reason: "Built-in object.")))
                    } else if let assessment = await accountAssessment(type, ref: ref, signedInUsername: signedInUsername),
                              let reason = assessment.keepReason {
                        if type.key == "jamfusers" { administrators.append(assessment.administrator) }
                        plan.entries.append(ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                                                       change: .keep(reason: reason)))
                    } else {
                        plan.entries.append(ObjectPlan(typeKey: type.key, objectId: ref.id, name: ref.name,
                                                       change: .delete))
                    }
                }
            } catch {
                var entry = ObjectPlan(typeKey: type.key, objectId: "-", name: "(whole step)",
                                       change: .blocked(reason: error.localizedDescription))
                entry.isReadFailure = true
                plan.entries.append(entry)
                if type.key == "jamfusers" { administrators.append(.unknown) }
            }
        }
        if typeKeys.contains("jamfusers") {
            plan.blockedReason = Self.administratorBlockReason(administrators)
        }
        return plan
    }

    /// Whether an account has full access and the Administrator privilege
    /// set, directly or through a kept group.
    enum AdministratorStatus: Sendable {
        case yes
        case no
        /// Its access, or its groups, couldn't be read.
        case unknown
    }

    /// Why a delete plan is Blocked (decided by Jordy on 2026-12-18): it
    /// would leave no Jamf Pro user account with full access and the
    /// Administrator privilege set, or it can't tell. `kept` holds each
    /// kept account's status (deleted accounts never qualify: those that do,
    /// or might, are always kept). Only for a plan that has Jamf Pro user
    /// accounts in it: groups that qualify are always kept, so deleting
    /// groups alone never takes the last administrator's access away.
    static func administratorBlockReason(_ kept: [AdministratorStatus]) -> String? {
        if kept.contains(.yes) { return nil }
        if kept.contains(.unknown) { return administratorUnknownReason }
        return noAdministratorReason
    }

    static let noAdministratorReason = "This plan would leave the tenant without an account with full access and the Administrator privilege set. Give an account that access in Jamf Pro, or leave Jamf user accounts out, then Preview again."
    static let administratorUnknownReason = "Couldn’t tell whether this plan leaves the tenant an account with full access and the Administrator privilege set, because some access couldn’t be read. Preview again, or leave Jamf user accounts out."

    /// Why a Jamf Pro account or account group is never deleted, or nil
    /// for any other object: it is the signed-in account, it has full access
    /// with the Administrator privilege set, or its access couldn't be read
    /// (so it could be the last administrator).
    private func accountKeepReason(_ type: ObjectType, ref: ObjectRef, signedInUsername: String?) async -> String? {
        await Self.accountKeepReason(type, ref: ref, signedInUsername: signedInUsername, on: dest)
    }

    /// The same, read from `dest` now: Preview's plan, and the delete
    /// engine right before it deletes an account or group.
    static func accountKeepReason(_ type: ObjectType, ref: ObjectRef, signedInUsername: String?,
                                  on dest: JamfPlatform.Client) async -> String? {
        if type.key == "jamfusers", isSignedIn(ref.name, signedInUsername) {
            return signedInKeepReason
        }
        return await accountAssessment(type, ref: ref, signedInUsername: signedInUsername, on: dest)?.keepReason
    }

    private static let signedInKeepReason = "The account this connection signs in with."

    /// Why a Jamf Pro account or group is kept (nil: it is deleted), and
    /// whether it has full access with the Administrator privilege set.
    struct AccountAssessment: Sendable {
        var keepReason: String?
        var administrator: AdministratorStatus
    }

    private func accountAssessment(_ type: ObjectType, ref: ObjectRef, signedInUsername: String?) async -> AccountAssessment? {
        await Self.accountAssessment(type, ref: ref, signedInUsername: signedInUsername, on: dest)
    }

    /// The assessment of a Jamf Pro account or group read from `dest` now;
    /// nil for any other object. The signed-in account is read too, so the
    /// plan knows whether it is an administrator.
    static func accountAssessment(_ type: ObjectType, ref: ObjectRef, signedInUsername: String?,
                                  on dest: JamfPlatform.Client) async -> AccountAssessment? {
        switch type.key {
        case "jamfusers":
            let signedIn = isSignedIn(ref.name, signedInUsername)
            func assessment(_ reason: String?, _ administrator: AdministratorStatus) -> AccountAssessment {
                AccountAssessment(keepReason: signedIn ? signedInKeepReason : reason, administrator: administrator)
            }
            guard case .json(let json)? = try? await ObjectLister.detail(type, id: ref.id, on: dest) else {
                return assessment("Its access couldn’t be read, so it could be the last administrator.", .unknown)
            }
            let accessLevel = json["accessLevel"] as? String
            let privilegeSet = json["privilegeLevel"] as? String
            if let reason = isFullAdministrator(accessLevel: accessLevel, privilegeSet: privilegeSet) {
                let full = administratorAccess(accessLevel: accessLevel, privilegeSet: privilegeSet) == .full
                return assessment(reason, full ? .yes : .unknown)
            }
            // group-based access: its rights come from its groups, which
            // only the groups list (they name their members)
            guard isGroupBasedAccess(accessLevel) else { return assessment(nil, .no) }
            let group = await groupAdministrator(member: ref.name, on: dest)
            return assessment(group.reason, group.administrator)
        case "jamfgroups":
            guard case .xml(let xml)? = try? await ObjectLister.detail(type, id: ref.id, on: dest) else {
                return AccountAssessment(keepReason: "Its access couldn’t be read, so it could hold the last administrator.",
                                         administrator: .unknown)
            }
            let accessLevel = ClassicXML.text(of: "access_level", in: xml)
            let privilegeSet = ClassicXML.text(of: "privilege_set", in: xml)
            let access = administratorAccess(accessLevel: accessLevel, privilegeSet: privilegeSet)
            return AccountAssessment(keepReason: isFullAdministrator(accessLevel: accessLevel, privilegeSet: privilegeSet),
                                     administrator: access == .full ? .yes : access == .unreadable ? .unknown : .no)
        default:
            return nil
        }
    }

    /// Whether an account's access level is "Group Based Access" (Jamf Pro
    /// API `GroupBasedAccess`).
    static func isGroupBasedAccess(_ accessLevel: String?) -> Bool {
        (accessLevel ?? "").lowercased().filter(\.isLetter).hasPrefix("groupbased")
    }

    /// Why an account with group-based access is kept: it is a member of a
    /// group that is kept (full access with the Administrator privilege set,
    /// or access not stated), or the groups couldn't be read, so it could
    /// be the last administrator. Nil when no kept group names it.
    static func groupAdministratorReason(member name: String, on dest: JamfPlatform.Client) async -> String? {
        await groupAdministrator(member: name, on: dest).reason
    }

    /// The same, and whether the account has full access with the
    /// Administrator privilege set through its groups: the reason names the
    /// first kept group that lists it.
    static func groupAdministrator(member name: String, on dest: JamfPlatform.Client)
        async -> (reason: String?, administrator: AdministratorStatus) {
        let unreadable = "Its access comes from groups that couldn’t be read, so it could be the last administrator."
        guard let groupType = ObjectRegistry.type("jamfgroups"),
              let groups = try? await ObjectLister.list(groupType, on: dest) else { return (unreadable, .unknown) }
        var reason: String?
        for group in groups {
            guard case .xml(let xml)? = try? await ObjectLister.detail(groupType, id: group.id, on: dest) else {
                return (reason ?? unreadable, .unknown)
            }
            let access = administratorAccess(accessLevel: ClassicXML.text(of: "access_level", in: xml),
                                             privilegeSet: ClassicXML.text(of: "privilege_set", in: xml))
            guard access != nil else { continue }
            let members = ClassicXML.values(of: "name", in: ClassicXML.value(of: "members", in: xml)).map(ClassicXML.unescape)
            guard members.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            reason = reason ?? "A member of the group “\(group.name)”, which is kept: delete mode never removes the accounts that keep the tenant reachable."
            // a group whose access isn't stated: a later one may still be full
            if access == .full { return (reason, .yes) }
        }
        return (reason, reason == nil ? .no : .unknown)
    }

    /// Whether `name` is the account a direct connection signs in with (Jamf
    /// Pro account names are case-insensitive).
    static func isSignedIn(_ name: String, _ signedInUsername: String?) -> Bool {
        guard let signedInUsername, !signedInUsername.isEmpty else { return false }
        return name.caseInsensitiveCompare(signedInUsername) == .orderedSame
    }

    /// How an account's access counts for the accounts that keep a tenant
    /// reachable.
    enum AdministratorAccess {
        /// Full access with the Administrator privilege set.
        case full
        /// Not stated, so it could be the last administrator.
        case unreadable
    }

    static func administratorAccess(accessLevel: String?, privilegeSet: String?) -> AdministratorAccess? {
        func normalized(_ text: String?) -> String {
            (text ?? "").lowercased().filter(\.isLetter)
        }
        let access = normalized(accessLevel), privileges = normalized(privilegeSet)
        if access.isEmpty || privileges.isEmpty { return .unreadable }
        if access == "fullaccess" && privileges == "administrator" { return .full }
        return nil
    }

    /// The keep reason for an account or group with full access and the
    /// Administrator privilege set, or whose access isn't stated; nil otherwise.
    static func isFullAdministrator(accessLevel: String?, privilegeSet: String?) -> String? {
        switch administratorAccess(accessLevel: accessLevel, privilegeSet: privilegeSet) {
        case .unreadable: "Its access couldn’t be read, so it could be the last administrator."
        case .full: "A full-access administrator: delete mode never removes the accounts that keep the tenant reachable."
        case nil: nil
        }
    }

    /// Why a copy never updates this destination account or account group
    /// (decided by Jordy on 2026-11-27): it is the account the destination's
    /// connection signs in with, a full-access administrator, or its access
    /// couldn't be read. Nil for any other object.
    static func copyKeepReason(_ type: ObjectType, name: String, destPayload: ObjectPayload,
                               signedInUsername: String?) -> String? {
        let access: AdministratorAccess?
        switch (type.key, destPayload) {
        case ("jamfusers", .json(let json)):
            if isSignedIn(name, signedInUsername) {
                return "The account the destination’s connection signs in with: a copy never changes the accounts that keep the destination reachable."
            }
            access = administratorAccess(accessLevel: json["accessLevel"] as? String,
                                         privilegeSet: json["privilegeLevel"] as? String)
        case ("jamfgroups", .xml(let xml)):
            access = administratorAccess(accessLevel: ClassicXML.text(of: "access_level", in: xml),
                                         privilegeSet: ClassicXML.text(of: "privilege_set", in: xml))
        case ("jamfusers", _), ("jamfgroups", _):
            access = .unreadable
        default:
            return nil
        }
        switch access {
        case .full: return "A full-access administrator on the destination: a copy never changes the accounts that keep the destination reachable."
        case .unreadable: return "Its access on the destination couldn’t be read, so it could be the last administrator: a copy never changes it."
        case nil: return nil
        }
    }

    // MARK: Helpers

    private static func transform(_ type: ObjectType, payload: ObjectPayload, context: TransformContext) -> TransformOutcome {
        switch payload {
        case .xml(let xml):
            ClassicTransformer.transform(type: type, xml: xml, context: context)
        case .json(let json):
            ProTransformer.transform(type: type, json: json, context: context)
        }
    }

    private static func dictionary(from object: TransformedObject, isClassic: Bool) throws -> [String: Any] {
        if isClassic {
            return try XMLDictionary.parse(String(decoding: object.body, as: UTF8.self))
        }
        return (try? JSONSerialization.jsonObject(with: object.body) as? [String: Any]) ?? [:]
    }

    /// Blueprints and Benchmarks reference device groups by platform UUID.
    private func loadPlatformGroupLookups() async throws {
        guard destIdsByName[platformGroupsKey] == nil else { return }
        let destGroups = try await MappingCatalog.platformGroups(on: dest)
        let sourceGroups = try await MappingCatalog.platformGroups(on: source)
        // keyed by kind and name: a computer and a mobile device group can share a name
        let lookups = MappingCatalog.platformGroupLookups(destination: destGroups, source: sourceGroups)
        destIdsByName[platformGroupsKey] = lookups.destIdsByName
        destNamesById[platformGroupsKey] = lookups.destNamesById
        sourceNamesById[platformGroupsKey] = lookups.sourceNamesById
    }

    /// The nested block ids a PreStage PUT must echo.
    static func nestedIds(in json: [String: Any]) -> [String: String] {
        var ids = [String: String]()
        for block in ["locationInformation", "purchasingInformation", "accountSettings"] {
            if let nested = json[block] as? [String: Any], let id = nested["id"] {
                ids[block] = "\(id)"
            }
        }
        return ids
    }

    /// The versionLock values a PreStage PUT must echo.
    static func versionLocks(in json: [String: Any]) -> [String: Int] {
        var locks = [String: Int]()
        if let root = json["versionLock"] as? Int { locks["root"] = root }
        for block in ["locationInformation", "purchasingInformation", "accountSettings"] {
            if let nested = json[block] as? [String: Any], let lock = nested["versionLock"] as? Int {
                locks[block] = lock
            }
        }
        return locks
    }

    private func loadLookups(for typeKey: String) async throws {
        guard let type = ObjectRegistry.type(typeKey) else { return }
        if destIdsByName[typeKey] == nil {
            let refs = try await ObjectLister.list(type, on: dest)
            var byName = [String: String]()
            var duplicates = Set<String>()
            for ref in refs {
                if byName[ref.name] != nil {
                    duplicates.insert(ref.name)
                } else {
                    byName[ref.name] = ref.id
                }
            }
            destIdsByName[typeKey] = byName
            destNamesById[typeKey] = Dictionary(refs.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            destDuplicateNames[typeKey] = duplicates
        }
        // source id → name, so references in detail payloads (which carry
        // ids only) resolve even when the dependency isn't being planned
        if sourceNamesById[typeKey] == nil {
            let refs = try await ObjectLister.list(type, on: source)
            sourceNamesById[typeKey] = Dictionary(refs.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }
    }
}

import Foundation
import Testing
@testable import JamfMigrator
import JTKit

// Review of 23 December 2026. Made-up names and IDs; no network.

/// A computer group and a mobile device group with one name are told apart.
struct SameNamedDeviceGroupsTests {
    private let computerStaff = MappingCatalog.platformGroupKey(.computer, "Staff")
    private let mobileStaff = MappingCatalog.platformGroupKey(.mobile, "Staff")

    private func blueprint(_ groups: [String]) -> ObjectPayload {
        .json(["id": "B1", "name": "Baseline", "scope": ["deviceGroups": groups]])
    }

    private func inputs(dest: [ObjectRef], source: [ObjectRef],
                        planned: [String: Set<String>] = [:]) -> MigrationPlanner.ComparisonInputs {
        let lookups = MappingCatalog.platformGroupLookups(destination: dest, source: source)
        return MigrationPlanner.ComparisonInputs(
            destIdsByName: [platformGroupsKey: lookups.destIdsByName], destNamesById: [platformGroupsKey: lookups.destNamesById],
            sourceNamesById: [platformGroupsKey: lookups.sourceNamesById], plannedCreates: planned, secrets: [:],
            included: ["blueprints", "smartcomputergroups", "smartmobiledevicegroups"], mappings: TenantMappings())
    }

    @Test func theComputerGroupIsUsedWhenTheMobileGroupIsListedFirst() throws {
        let dest = [ObjectRef(id: "DEST-MOBILE", name: mobileStaff), ObjectRef(id: "DEST-COMPUTER", name: computerStaff)]
        let source = [ObjectRef(id: "SRC-MOBILE", name: mobileStaff), ObjectRef(id: "SRC-COMPUTER", name: computerStaff)]
        let plan = MigrationPlanner.compare(ObjectRegistry.type("blueprints")!, ref: ObjectRef(id: "B1", name: "Baseline"),
                                            sourcePayload: blueprint(["SRC-COMPUTER"]), destId: nil, destPayload: nil,
                                            inputs: inputs(dest: dest, source: source))
        #expect(plan.change == .create)
        let lookups = MappingCatalog.platformGroupLookups(destination: dest, source: source)
        var context = TransformContext()
        context.destIdsByName = [platformGroupsKey: lookups.destIdsByName]
        context.sourceNamesById = [platformGroupsKey: lookups.sourceNamesById]
        let outcome = ProTransformer.transform(type: ObjectRegistry.type("blueprints")!,
                                               json: ["id": "B1", "name": "Baseline", "scope": ["deviceGroups": ["SRC-COMPUTER"]]],
                                               context: context)
        guard case .write(let object) = outcome else { Issue.record("expected a write: \(outcome)"); return }
        let out = try #require(try JSONSerialization.jsonObject(with: object.body) as? [String: Any])
        #expect((out["scope"] as? [String: Any])?["deviceGroups"] as? [String] == ["DEST-COMPUTER"])
    }

    @Test func aMobileGroupOfTheSameNameIsNotAPlannedComputerGroup() {
        // the run creates computer group "Staff"; the destination has only a mobile "Staff"
        let dest = [ObjectRef(id: "DEST-MOBILE", name: mobileStaff)]
        let source = [ObjectRef(id: "SRC-COMPUTER", name: computerStaff)]
        let plan = MigrationPlanner.compare(ObjectRegistry.type("blueprints")!, ref: ObjectRef(id: "B1", name: "Baseline"),
                                            sourcePayload: blueprint(["SRC-COMPUTER"]), destId: nil, destPayload: nil,
                                            inputs: inputs(dest: dest, source: source, planned: ["smartcomputergroups": ["Staff"]]))
        #expect(plan.change == .create)
        #expect(plan.plannedDependencies == [PlannedDependency(typeKey: "smartcomputergroups", name: "Staff")])
    }

    @Test func twoDestinationGroupsOfOneKindAndNameBlock() {
        let dest = [ObjectRef(id: "DEST-1", name: computerStaff), ObjectRef(id: "DEST-2", name: computerStaff)]
        let source = [ObjectRef(id: "SRC-COMPUTER", name: computerStaff)]
        let plan = MigrationPlanner.compare(ObjectRegistry.type("blueprints")!, ref: ObjectRef(id: "B1", name: "Baseline"),
                                            sourcePayload: blueprint(["SRC-COMPUTER"]), destId: nil, destPayload: nil,
                                            inputs: inputs(dest: dest, source: source))
        if case .blocked = plan.change {} else { Issue.record("expected Blocked, got \(plan.change)") }
    }
}

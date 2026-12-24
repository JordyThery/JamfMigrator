import Foundation
import Testing
@testable import JamfMigrator
import JTKit

// Blueprints holding a value Jamf returns masked (a Wi-Fi password as ten
// asterisks): never created or updated, and Unchanged with a note. Made-up
// names and IDs; no network.

private let mask = "**********"
private let blueprints = ObjectRegistry.type("blueprints")!

private func wifi(_ password: String?, name: String = "ZZ Office Wi-Fi", identifier: String = "com.example.zz.wifi") -> [String: Any] {
    var payload: [String: Any] = ["payloadType": "com.apple.wifi.managed", "payloadIdentifier": identifier,
                                  "payloadDisplayName": name, "SSID_STR": "ZZ Office", "SetupModes": ["System"]]
    if let password { payload["Password"] = password }
    return payload
}

private func blueprint(_ payloads: [[String: Any]], description: String = "Lab") -> ObjectPayload {
    .json(["id": "B1", "name": "ZZ Lab", "description": description,
           "steps": [["name": "Step 1", "components": [
               ["identifier": "com.jamf.ddm.passcode-settings", "configuration": ["MinimumLength": ["Included": true, "Value": 6]]],
               ["identifier": "com.jamf.ddm-configuration-profile",
                "configuration": ["payloadDisplayName": "ZZ Profile", "payloadContent": payloads]],
           ]]]])
}

private let inputs = MigrationPlanner.ComparisonInputs(
    destIdsByName: [:], destNamesById: [:], sourceNamesById: [:], plannedCreates: [:], secrets: [:],
    included: ["blueprints"], mappings: TenantMappings())

private func compare(_ source: ObjectPayload, dest: ObjectPayload? = nil) -> ObjectPlan {
    MigrationPlanner.compare(blueprints, ref: ObjectRef(id: "B1", name: "ZZ Lab"), sourcePayload: source,
                             destId: dest == nil ? nil : "D1", destPayload: dest, inputs: inputs)
}

private func blockReason(_ plan: ObjectPlan) -> String? {
    if case .blocked(let reason) = plan.change { return reason }
    return nil
}

struct MaskedBlueprintTests {
    @Test func aCreateWithAMaskIsBlockedNamingThePayload() throws {
        let plan = compare(blueprint([wifi(mask)]))
        let reason = try #require(blockReason(plan))
        #expect(reason.contains("“ZZ Office Wi-Fi”"), "\(reason)")
        #expect(!reason.contains(mask))
        #expect(compare(blueprint([wifi(nil)])).change == .create, "without a mask it's created")
        #expect(compare(blueprint([wifi("zz**pass**")])).change == .create, "some asterisks in a text aren't a mask")
    }

    @Test func eachPayloadWithAMaskIsNamedOnce() throws {
        let payloads = [wifi(mask), wifi(mask, name: "ZZ Guest Wi-Fi", identifier: "com.example.zz.guest"), wifi(nil, name: "ZZ Open")]
        let reason = try #require(MigrationPlanner.maskedBlockReason(MigrationPlanner.maskedValues(blueprints, in: blueprint(payloads))))
        #expect(reason.contains("payloads “ZZ Office Wi-Fi”, “ZZ Guest Wi-Fi”,"), "\(reason)")
        #expect(!reason.contains("ZZ Open"))
        #expect(MigrationPlanner.maskedBlockReason([]) == nil)
    }

    @Test func anUpdateWithAMaskIsBlocked() throws {
        let plan = compare(blueprint([wifi(mask)], description: "Changed"), dest: blueprint([wifi(mask)]))
        #expect(try #require(blockReason(plan)).contains("“ZZ Office Wi-Fi”"))
        // the destination's mask alone doesn't block: the source has no password to copy
        #expect(compare(blueprint([wifi(nil)]), dest: blueprint([wifi(mask)])).change == .update(destId: "D1"))
    }

    @Test func theSameApartFromMasksIsUnchangedWithANote() {
        let plan = compare(blueprint([wifi(mask)]), dest: blueprint([wifi(mask)]))
        #expect(plan.change == .unchanged(destId: "D1"))
        #expect(plan.warnings == [MigrationPlanner.maskedUnchangedNote])
        #expect(compare(blueprint([wifi(nil)]), dest: blueprint([wifi(nil)])).warnings.isEmpty, "no note without a mask")
    }

    @Test func otherTypesAreNotLookedAt() {
        let profile = ObjectRegistry.type("osxconfigurationprofiles")!
        #expect(MigrationPlanner.maskedValues(profile, in: blueprint([wifi(mask)])).isEmpty)
    }

    @Test func runStopsWhenAMaskAppearedSincePreview() throws {
        // Preview planned a create; a colleague then added a Wi-Fi password on the source
        let planned = compare(blueprint([wifi(nil)]))
        let now = compare(blueprint([wifi(mask)]))
        let change = try #require(MigrationEngine.changeSincePreview(planned: planned, now: now))
        #expect(change.contains("can no longer be migrated") && change.contains("“ZZ Office Wi-Fi”"), "\(change)")
        // and an update the same way
        let plannedUpdate = compare(blueprint([wifi(nil)], description: "Changed"), dest: blueprint([wifi(nil)]))
        let nowUpdate = compare(blueprint([wifi(mask)], description: "Changed"), dest: blueprint([wifi(nil)]))
        #expect(MigrationEngine.changeSincePreview(planned: plannedUpdate, now: nowUpdate)?.contains("can no longer be migrated") == true)
    }
}

//
//  PlatformObjectTests.swift
//  JamfMigratorTests
//
//  Platform objects: PreStages, enrollment customizations, Blueprints,
//  Compliance Benchmarks and the tenant-settings singletons.
//

import Foundation
import Testing
import JTKit
@testable import JamfMigrator

private func platformContext() -> TransformContext {
    var context = TransformContext()
    context.destIdsByName = [
        "sites": ["HQ": "9"],
        "buildings": ["Main": "21"],
        "departments": ["IT": "31"],
        "packages": ["Chrome-120.pkg": "41"],
        "osxconfigurationprofiles": ["Wi-Fi": "51"],
        "enrollmentcustomizations": ["Welcome": "61"],
        platformGroupsKey: ["All Laptops": "DEST-GROUP-UUID"],
    ]
    context.sourceNamesById = [
        "sites": ["2": "HQ"],
        "buildings": ["1": "Main"],
        "departments": ["3": "IT"],
        "packages": ["8": "Chrome-120.pkg"],
        "osxconfigurationprofiles": ["5": "Wi-Fi"],
        "enrollmentcustomizations": ["6": "Welcome"],
        platformGroupsKey: ["SRC-GROUP-UUID": "All Laptops"],
    ]
    context.mappings = TenantMappings(adeInstances: ["1": "7"], distributionPoints: ["-2": "-2"])
    return context
}

private func jsonBody(_ outcome: TransformOutcome) throws -> [String: Any] {
    guard case .write(let object) = outcome else {
        Issue.record("expected .write, got \(outcome)")
        throw NotAWrite()
    }
    return try JSONSerialization.jsonObject(with: object.body) as! [String: Any]
}

struct PreStageTransformTests {

    private var sourcePreStage: [String: Any] {
        ["id": "1", "displayName": "Standard Macs", "versionLock": 6,
         "profileUuid": "ABC", "defaultPrestage": false,
         "deviceEnrollmentProgramInstanceId": "1",
         "siteId": "2", "enrollmentSiteId": "2",
         "enrollmentCustomizationId": "6",
         "prestageInstalledProfileIds": ["5"],
         "customPackageIds": ["8"],
         "customPackageDistributionPointId": "-2",
         "locationInformation": ["id": "1", "buildingId": "1", "departmentId": "3", "versionLock": 3],
         "purchasingInformation": ["id": "1", "versionLock": 2],
         "accountSettings": ["id": "1", "localAdminAccountEnabled": true, "versionLock": 2]]
    }

    @Test func createRemapsEverythingAndStripsLocks() throws {
        let type = ObjectRegistry.type("computerprestages")!
        let out = try jsonBody(ProTransformer.transform(type: type, json: sourcePreStage, context: platformContext()))

        #expect(out["id"] == nil)
        #expect(out["profileUuid"] == nil)
        #expect(out["versionLock"] == nil)
        #expect(out["deviceEnrollmentProgramInstanceId"] as? String == "7")
        #expect(out["siteId"] as? String == "9")
        #expect(out["enrollmentSiteId"] as? String == "9")
        #expect(out["enrollmentCustomizationId"] as? String == "61")
        #expect(out["prestageInstalledProfileIds"] as? [String] == ["51"])
        #expect(out["customPackageIds"] as? [String] == ["41"])
        // the API requires nested id/versionLock even on create: -1 / 0
        let location = out["locationInformation"] as? [String: Any]
        #expect(location?["buildingId"] as? String == "21")
        #expect(location?["departmentId"] as? String == "31")
        #expect(location?["id"] as? String == "-1")
        #expect(location?["versionLock"] as? Int == 0)
    }

    @Test func updateEchoesTheDestinationVersionLocks() throws {
        let type = ObjectRegistry.type("computerprestages")!
        var context = platformContext()
        context.action = .update(destId: "77")
        context.destVersionLocks = ["root": 12, "locationInformation": 4, "purchasingInformation": 5, "accountSettings": 6]
        context.destPreStageIds = ["locationInformation": "9", "purchasingInformation": "9", "accountSettings": "9"]
        let out = try jsonBody(ProTransformer.transform(type: type, json: sourcePreStage, context: context))

        #expect(out["versionLock"] as? Int == 12)
        #expect((out["locationInformation"] as? [String: Any])?["versionLock"] as? Int == 4)
        #expect((out["locationInformation"] as? [String: Any])?["id"] as? String == "9")
        #expect((out["purchasingInformation"] as? [String: Any])?["versionLock"] as? Int == 5)
        #expect((out["accountSettings"] as? [String: Any])?["versionLock"] as? Int == 6)
    }

    @Test func unmappedADEInstanceBlocks() {
        let type = ObjectRegistry.type("computerprestages")!
        var context = platformContext()
        context.mappings.adeInstances = [:]
        guard case .blocked(let reason) = ProTransformer.transform(type: type, json: sourcePreStage, context: context) else {
            Issue.record("expected .blocked")
            return
        }
        #expect(reason.contains("ADE"))
    }

    @Test func adminPasswordWarningIsAttached() throws {
        let type = ObjectRegistry.type("computerprestages")!
        let outcome = ProTransformer.transform(type: type, json: sourcePreStage, context: platformContext())
        guard case .write(let object) = outcome else { return }
        #expect(object.warnings.contains { $0.contains("admin password") })
    }
}

struct BlueprintBenchmarkTransformTests {

    @Test func blueprintRemapsGroupsAndReassignsPayloadIdentifiers() throws {
        let type = ObjectRegistry.type("blueprints")!
        let source: [String: Any] = [
            "id": "B1", "name": "Baseline", "created": "x", "updated": "y",
            "deploymentState": "DEPLOYED",
            "scope": ["deviceGroups": ["SRC-GROUP-UUID"]],
            "activationPredicate": "group == 'SRC-GROUP-UUID'",
            "steps": [["components": [["type": "configuration-profile",
                                       "payloadIdentifier": "OLD-PAYLOAD-ID",
                                       "settings": ["RequirePasscode": ["Included": true, "Value": true]]]]]],
        ]
        let out = try jsonBody(ProTransformer.transform(type: type, json: source, context: platformContext()))

        #expect(out["id"] == nil)
        #expect(out["deploymentState"] == nil)
        #expect((out["scope"] as? [String: Any])?["deviceGroups"] as? [String] == ["DEST-GROUP-UUID"])
        #expect(out["activationPredicate"] as? String == "group == 'DEST-GROUP-UUID'")
        let component = (((out["steps"] as? [[String: Any]])?.first?["components"] as? [[String: Any]]))?.first
        let newIdentifier = component?["payloadIdentifier"] as? String
        #expect(newIdentifier != nil && newIdentifier != "OLD-PAYLOAD-ID")
    }

    @Test func blueprintWithUnknownGroupBlocks() {
        let type = ObjectRegistry.type("blueprints")!
        let source: [String: Any] = ["name": "Baseline", "scope": ["deviceGroups": ["UNKNOWN-UUID"]]]
        guard case .blocked = ProTransformer.transform(type: type, json: source, context: platformContext()) else {
            Issue.record("expected .blocked")
            return
        }
    }

    @Test func benchmarkBuildsThePostShape() throws {
        let type = ObjectRegistry.type("compliancebenchmarks")!
        let source: [String: Any] = [
            "id": "C1", "title": "CIS Level 1", "baselineId": "cis-l1",
            "enforcementMode": "MONITOR", "syncState": "SYNCED",
            "rules": [["id": "r1", "enabled": true, "odv": "8", "extra": "dropme"]],
            "target": ["deviceGroups": ["SRC-GROUP-UUID"]],
        ]
        let out = try jsonBody(ProTransformer.transform(type: type, json: source, context: platformContext()))

        #expect(out["sourceBaselineId"] as? String == "cis-l1")
        #expect(out["baselineId"] == nil)
        #expect(out["syncState"] == nil)
        let rule = (out["rules"] as? [[String: Any]])?.first
        #expect(rule?["id"] as? String == "r1")
        #expect(rule?["extra"] == nil)
        #expect((out["target"] as? [String: Any])?["deviceGroups"] as? [String] == ["DEST-GROUP-UUID"])
    }

    @Test func singletonCopiesWithSecretWarnings() throws {
        let type = ObjectRegistry.type("smtpserver")!
        let outcome = ProTransformer.transform(type: type, json: ["enabled": true, "connectionSettings": ["host": "smtp.x"]],
                                               context: platformContext())
        let out = try jsonBody(outcome)
        #expect(out["enabled"] as? Bool == true)
        guard case .write(let object) = outcome else { return }
        #expect(object.warnings.contains { $0.contains("SMTP password") })
    }
}

struct PlatformObjectEngineTests {

    @Test func singletonsAreUpdatedInPlace() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v3/check-in"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["checkInFrequency": 15]))
            case ("dst", "GET", "/pro/v3/check-in"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["checkInFrequency": 30]))
            case ("dst", "PUT", "/pro/v3/check-in"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["checkInFrequency": 15]))
            default:
                return nil
            }
        }
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let report = await engine.migrate(typeKeys: ["checkin"])

        #expect(report.entries.first?.status == .updated(destId: "singleton"))
        #expect(gateway.writes(to: "dst").map { "\($0.method) \($0.path)" } == ["PUT /pro/v3/check-in"])
    }

    @Test func benchmarksAreReplacedAndSyncIsPolled() async throws {
        let posted = Locked(false)
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C1", "title": "CIS Level 1"]]]))
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks/C1"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "C1", "title": "CIS Level 1", "baselineId": "cis-l1",
                     "rules": [["id": "r1", "enabled": true]]]))
            case ("dst", "GET", "/compliance-benchmarks/v1/benchmarks"):
                // syncState only appears on list entries; after the recreate
                // the list serves the new benchmark as SYNCED for the poll
                if posted.value {
                    return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C10", "title": "CIS Level 1", "syncState": "SYNCED"]]]))
                }
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C9", "title": "CIS Level 1"]]]))
            case ("dst", "DELETE", "/compliance-benchmarks/v1/benchmarks/C9"):
                return MockHTTP.Reply(status: 204)
            case ("dst", "POST", "/compliance-benchmarks/v1/benchmarks"):
                posted.withLock { $0 = true }
                // the create response names the id benchmarkId (verified live)
                return MockHTTP.Reply(status: 201, data: MockHTTP.json(["benchmarkId": "C10", "title": "CIS Level 1", "syncState": "SYNCING"]))
            default:
                return nil
            }
        }
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let report = await engine.migrate(typeKeys: ["compliancebenchmarks"])

        #expect(report.entries.first?.status == .updated(destId: "C10"))
        let writes = gateway.writes(to: "dst").map { "\($0.method) \($0.path)" }
        #expect(writes == ["DELETE /compliance-benchmarks/v1/benchmarks/C9", "POST /compliance-benchmarks/v1/benchmarks"])
    }

    /// A 409 duplicate title on a planned create is a failure: nothing was
    /// written, so it is never reported as unchanged.
    @Test func benchmarkDuplicateTitleIsAFailure() async throws {
        let listCalls = Locked(0)
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C1", "title": "CIS Level 1"]]]))
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks/C1"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "C1", "title": "CIS Level 1", "baselineId": "cis-l1"]))
            case ("dst", "GET", "/compliance-benchmarks/v1/benchmarks"):
                listCalls.withLock { $0 += 1 }
                // Preview's and Run's lists: empty (no match, so the engine
                // creates); the re-list after the 409 shows the benchmark
                // that appeared
                if listCalls.value <= 2 {
                    return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": []]))
                }
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C9", "title": "CIS Level 1"]]]))
            case ("dst", "POST", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 409, data: MockHTTP.json(["message": "title already exists", "error": "DuplicateFieldException", "statusCode": 409]))
            default:
                return nil
            }
        }
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let report = await engine.migrate(typeKeys: ["compliancebenchmarks"])
        guard case .failed(let reason)? = report.entries.first?.status else {
            Issue.record("expected .failed, got \(String(describing: report.entries.first?.status))")
            return
        }
        #expect(reason.contains("already exists"))
    }

    /// A benchmark the destination holds, differing from the source, whose
    /// DELETE answers `deleteStatus` and whose recreate answers `postStatus`.
    private func replaceGateway(deleteStatus: Int, postStatus: Int, deleted: Locked<Bool>) -> FakeGateway {
        FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C1", "title": "CIS Level 1"]]]))
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks/C1"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "C1", "title": "CIS Level 1", "baselineId": "cis-l1", "enforcementMode": "ENFORCE"]))
            case ("dst", "GET", "/compliance-benchmarks/v1/benchmarks"):
                let entries: [[String: Any]] = deleted.value ? [] : [["id": "C9", "title": "CIS Level 1"]]
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": entries]))
            case ("dst", "GET", "/compliance-benchmarks/v1/benchmarks/C9"):
                if deleted.value { return MockHTTP.Reply(status: 403) }
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "C9", "title": "CIS Level 1", "baselineId": "cis-l1", "enforcementMode": "MONITOR"]))
            case ("dst", "DELETE", "/compliance-benchmarks/v1/benchmarks/C9"):
                if deleteStatus < 300 { deleted.withLock { $0 = true } }
                return MockHTTP.Reply(status: deleteStatus)
            case ("dst", "POST", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: postStatus, data: MockHTTP.json(["benchmarkId": "C10"]))
            default:
                return nil
            }
        }
    }

    /// A refused DELETE (403) leaves the benchmark in the list: the Replace
    /// fails, nothing is created, and it is never "unchanged".
    @Test func aRefusedBenchmarkDeleteFailsTheReplace() async throws {
        let gateway = replaceGateway(deleteStatus: 403, postStatus: 201, deleted: Locked(false))
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
            .migrate(typeKeys: ["compliancebenchmarks"])
        guard case .failed? = report.entries.first?.status else {
            Issue.record("expected .failed, got \(String(describing: report.entries.first?.status))")
            return
        }
        #expect(gateway.writes(to: "dst").map(\.method) == ["DELETE"])
    }

    /// When the recreate fails after the delete, the reason says the
    /// benchmark is gone from the destination.
    @Test func aFailedRecreateSaysTheBenchmarkWasDeleted() async throws {
        let gateway = replaceGateway(deleteStatus: 204, postStatus: 400, deleted: Locked(false))
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
            .migrate(typeKeys: ["compliancebenchmarks"])
        guard case .failed(let reason)? = report.entries.first?.status else {
            Issue.record("expected .failed, got \(String(describing: report.entries.first?.status))")
            return
        }
        #expect(reason.hasPrefix("Deleted on the destination"))
    }

    /// A fake destination Blueprint B7 that shows a new deployment once it
    /// is deployed, ending as `job`.
    private func blueprintGateway(job: String, sourceState: String = "DEPLOYED") -> FakeGateway {
        let deployed = Locked(false)
        return FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/blueprints/v1/blueprints"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "B1", "name": "Baseline"]]]))
            case ("src", "GET", "/blueprints/v1/blueprints/B1"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "B1", "name": "Baseline", "deploymentState": ["state": sourceState], "steps": []]))
            case ("dst", "POST", "/blueprints/v1/blueprints"):
                return MockHTTP.Reply(status: 201, data: MockHTTP.json(["id": "B7"]))
            case ("dst", "POST", "/blueprints/v1/blueprints/B7/deploy"):
                deployed.withLock { $0 = true }
                return MockHTTP.Reply(status: 202)
            case ("dst", "GET", "/blueprints/v1/blueprints/B7"):
                // JTKit's watch tells this deployment from an earlier one by its start time
                let state: [String: Any] = deployed.value
                    ? ["state": "DEPLOYED", "lastDeployment": ["started": "2026-10-26T10:00:00Z", "state": job]]
                    : ["state": "NOT_DEPLOYED"]
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "B7", "name": "Baseline", "deploymentState": state]))
            case ("dst", "GET", "/blueprints/v1/blueprints/B7/report"):
                return MockHTTP.Reply(status: 404)
            default:
                return nil
            }
        }
    }

    @Test func deployedBlueprintsAreDeployedOnTheDestination() async throws {
        let gateway = blueprintGateway(job: "SUCCEEDED")
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let report = await engine.migrate(typeKeys: ["blueprints"])

        #expect(report.entries.first?.status == .created(destId: "B7"))
        #expect(report.entries.first?.warnings == [])
        let writes = gateway.writes(to: "dst").map { "\($0.method) \($0.path)" }
        #expect(writes == ["POST /blueprints/v1/blueprints", "POST /blueprints/v1/blueprints/B7/deploy"])
    }

    @Test func aFailedBlueprintDeploymentIsAWarning() async throws {
        let gateway = blueprintGateway(job: "FAILED")
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let report = await engine.migrate(typeKeys: ["blueprints"])

        #expect(report.entries.first?.status == .created(destId: "B7"))
        #expect(report.entries.first?.warnings == ["The Blueprint was written but its deployment failed on the destination; check it there."])
    }

    /// A Blueprint that isn't deployed on the source is created and left
    /// undeployed: it never reaches the destination's devices.
    @Test func aNotDeployedBlueprintStaysUndeployed() async throws {
        let gateway = blueprintGateway(job: "SUCCEEDED", sourceState: "NOT_DEPLOYED")
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
            .migrate(typeKeys: ["blueprints"])

        #expect(report.entries.first?.status == .created(destId: "B7"))
        #expect(gateway.writes(to: "dst").map { "\($0.method) \($0.path)" } == ["POST /blueprints/v1/blueprints"])
    }

    /// An out-of-date source Blueprint is deployed, with a warning.
    @Test func anOutOfDateBlueprintIsDeployedWithAWarning() async throws {
        let gateway = blueprintGateway(job: "SUCCEEDED", sourceState: "OUT_OF_DATE")
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
            .migrate(typeKeys: ["blueprints"])

        #expect(gateway.writes(to: "dst").map { "\($0.method) \($0.path)" }
                == ["POST /blueprints/v1/blueprints", "POST /blueprints/v1/blueprints/B7/deploy"])
        #expect(report.entries.first?.warnings.first?.contains("out of date on the source") == true)
    }

    @Test(arguments: [("DEPLOYED", MigrationEngine.BlueprintDeployment.deploy),
                      ("OUT_OF_DATE", .deployWithWarning),
                      ("NOT_DEPLOYED", .leaveUndeployed),
                      ("SOMETHING_NEW", .leaveUndeployed)])
    func blueprintDeploymentFollowsTheSourceState(state: String, expected: MigrationEngine.BlueprintDeployment) {
        #expect(MigrationEngine.blueprintDeployment(["deploymentState": ["state": state]]) == expected)
        #expect(MigrationEngine.blueprintDeployment([:]) == .leaveUndeployed)
    }

    @Test func blueprintDelete500IsVerifiedWithAGet() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("dst", "GET", "/blueprints/v1/blueprints"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "B1", "name": "Baseline"]]]))
            case ("dst", "DELETE", "/blueprints/v1/blueprints/B1"):
                return MockHTTP.Reply(status: 500, data: Data("boom".utf8))
            case ("dst", "GET", "/blueprints/v1/blueprints/B1"):
                return MockHTTP.Reply(status: 404)
            default:
                return nil
            }
        }
        let engine = DeleteEngine(client: gateway.dest, journal: makeJournal(mode: .delete))
        let report = await engine.delete(typeKeys: ["blueprints"])
        #expect(report.entries.first?.status == .deleted)
    }

    @Test func deletePlansAndRunsSkipSingletons() async throws {
        let gateway = FakeGateway { _, _, _, _ in nil }
        let engine = DeleteEngine(client: gateway.dest, journal: makeJournal(mode: .delete))
        let report = await engine.delete(typeKeys: ["checkin", "smtpserver"])
        #expect(report.entries.isEmpty)
        #expect(gateway.requests.value.filter { $0.method == "DELETE" }.isEmpty)

        let planner = MigrationPlanner(source: gateway.source, dest: gateway.dest)
        let plan = await planner.planDeletion(typeKeys: ["checkin", "smtpserver"])
        #expect(plan.entries.isEmpty)
    }
}

struct PlatformObjectPlannerTests {

    @Test func benchmarkDifferencesPlanAsReplace() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C1", "title": "CIS Level 1"]]]))
            case ("dst", "GET", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C9", "title": "CIS Level 1"]]]))
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks/C1"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "C1", "title": "CIS Level 1", "baselineId": "cis-l1", "enforcementMode": "ENFORCE"]))
            case ("dst", "GET", "/compliance-benchmarks/v1/benchmarks/C9"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "C9", "title": "CIS Level 1", "baselineId": "cis-l1", "enforcementMode": "MONITOR"]))
            default:
                return nil
            }
        }
        let planner = MigrationPlanner(source: gateway.source, dest: gateway.dest)
        let plan = await planner.plan(typeKeys: ["compliancebenchmarks"])

        guard case .replace(let destId) = plan.entries.first?.change else {
            Issue.record("expected .replace, got \(String(describing: plan.entries.first?.change))")
            return
        }
        #expect(destId == "C9")
        #expect(plan.counts.replace == 1)
        #expect(plan.changeCount == 1)
    }

    @Test func gatewayOnlyTypesBlockOnDirectConnections() async throws {
        let session = MockHTTP.session { request in
            if request.url?.path.contains("token") == true { return MockHTTP.tokenJSON() }
            return MockHTTP.Reply(status: 200, data: Data("{}".utf8))
        }
        let direct = JamfPlatform.Client.fakeDirect(session: session)
        let gateway = FakeGateway { _, _, _, _ in nil }

        let planner = MigrationPlanner(source: gateway.source, dest: direct)
        let plan = await planner.plan(typeKeys: ["blueprints"])
        guard case .blocked(let reason) = plan.entries.first?.change else {
            Issue.record("expected .blocked")
            return
        }
        #expect(reason.contains("Platform API gateway"))
    }
}

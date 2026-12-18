//
//  EngineTests.swift
//  JamfMigratorTests
//
//  MigrationEngine and DeleteEngine against a fake gateway. The handler
//  routes source vs destination tenant by the X-Environment-Id header.
//

import Foundation
import Testing
import JTKit
@testable import JamfMigrator

struct MigrationEngineTests {

    @Test func createsACategoryAndAPolicyWithRemappedReferences() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["totalCount": 1, "results": [["id": "5", "name": "Utilities"]]]))
            case ("src", "GET", "/pro/v1/categories/5"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "5", "name": "Utilities", "priority": 9]))
            case ("dst", "POST", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 201, data: MockHTTP.json(["id": "77", "href": "https://internal"]))
            case ("src", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 10, "name": "Install Chrome"]]]))
            case ("src", "GET", "/proclassic/policies/id/10"):
                return MockHTTP.Reply(status: 200, data: Data("<policy><general><id>10</id><name>Install Chrome</name></general></policy>".utf8))
            case ("dst", "POST", "/proclassic/policies/id/0"):
                return MockHTTP.Reply(status: 201, data: Data("<policy><id>31</id></policy>".utf8))
            default:
                return nil
            }
        }

        let journal = makeJournal()
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: journal)
        let report = await engine.migrate(typeKeys: ["categories", "policies"])

        #expect(report.entries.count == 2)
        #expect(report.entries(for: "categories").first?.status == .created(destId: "77"))
        #expect(report.entries(for: "policies").first?.status == .created(destId: "31"))
        #expect(await journal.status(type: "categories", objectId: "5")?.destId == "77")
        #expect(await journal.status(type: "policies", objectId: "10")?.destId == "31")

        let writes = gateway.writes(to: "dst")
        #expect(writes.map(\.path) == ["/pro/v1/categories", "/proclassic/policies/id/0"])
        // the policy body went out as XML with the id stripped
        let policyBody = String(decoding: writes.last?.body ?? Data(), as: UTF8.self)
        #expect(!policyBody.contains("<id>"))
        #expect(policyBody.contains("Install Chrome"))
    }

    @Test func matchesByNameAndUpdates() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["totalCount": 1, "results": [["id": "5", "name": "Utilities"]]]))
            case ("dst", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["totalCount": 1, "results": [["id": "70", "name": "Utilities"]]]))
            case ("src", "GET", "/pro/v1/categories/5"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "5", "name": "Utilities", "priority": 9]))
            case ("dst", "GET", "/pro/v1/categories/70"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "70", "name": "Utilities", "priority": 1]))
            case ("dst", "PUT", "/pro/v1/categories/70"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "70"]))
            default:
                return nil
            }
        }

        let journal = makeJournal()
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: journal)
        let report = await engine.migrate(typeKeys: ["categories"])

        #expect(report.entries.first?.status == .updated(destId: "70"))
        #expect(gateway.writes(to: "dst").map { "\($0.method) \($0.path)" } == ["PUT /pro/v1/categories/70"])
    }

    /// A new patch title subscribes the destination by name id first (the
    /// Pro create needs the destination's own softwareTitleId), then the
    /// configuration is written to the new id.
    @Test func patchTitlesSubscribeTheDestinationBeforeWriting() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v3/patch-software-title-configurations"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json([["id": "6", "displayName": "Google Chrome"]]))
            case ("dst", "GET", "/pro/v3/patch-software-title-configurations"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json([[String: Any]]()))
            case ("src", "GET", "/pro/v3/patch-software-title-configurations/6"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "6", "displayName": "Google Chrome", "softwareTitleId": "6", "softwareTitleNameId": "0BC",
                     "patchSourceName": "Jamf", "categoryId": "-1", "siteId": "-1", "packages": [[String: Any]]()]))
            case ("dst", "GET", "/proclassic/patchinternalsources"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["patch_internal_sources": [["id": 1, "name": "Jamf"]]]))
            case ("dst", "GET", "/proclassic/patchexternalsources"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["patch_external_sources": [[String: Any]]()]))
            case ("dst", "POST", "/proclassic/patchsoftwaretitles/id/0"):
                return MockHTTP.Reply(status: 201, data: Data("<patch_software_title><id>152</id></patch_software_title>".utf8))
            case ("dst", "PATCH", "/pro/v3/patch-software-title-configurations/152"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "152"]))
            default:
                return nil
            }
        }

        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let report = await engine.migrate(typeKeys: ["patchsoftwaretitles"])

        #expect(report.entries.first?.status == .created(destId: "152"))
        let writes = gateway.writes(to: "dst")
        #expect(writes.map { "\($0.method) \($0.path)" } == ["POST /proclassic/patchsoftwaretitles/id/0",
                                                            "PATCH /pro/v3/patch-software-title-configurations/152"])
        let subscribe = String(decoding: writes.first?.body ?? Data(), as: UTF8.self)
        #expect(subscribe.contains("<name_id>0BC</name_id>"))
        #expect(subscribe.contains("<source_id>1</source_id>"))
        let patch = try JSONSerialization.jsonObject(with: writes.last?.body ?? Data()) as? [String: Any]
        #expect(patch?["softwareTitleId"] == nil, "the source's row id is never sent")
        #expect(patch?["displayName"] as? String == "Google Chrome")
    }

    @Test func patchTitlesFailClearlyWithoutThePatchSource() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v3/patch-software-title-configurations"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json([["id": "6", "displayName": "Custom Tool"]]))
            case ("src", "GET", "/pro/v3/patch-software-title-configurations/6"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "6", "displayName": "Custom Tool", "softwareTitleNameId": "CT1", "patchSourceName": "Acme Patch Server"]))
            case ("dst", "GET", "/proclassic/patchinternalsources"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["patch_internal_sources": [["id": 1, "name": "Jamf"]]]))
            default:
                return nil
            }
        }

        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let report = await engine.migrate(typeKeys: ["patchsoftwaretitles"])

        guard case .failed(let reason)? = report.entries.first?.status else {
            Issue.record("expected .failed, got \(String(describing: report.entries.first?.status))")
            return
        }
        #expect(reason.contains("Acme Patch Server"))
        #expect(gateway.writes(to: "dst").isEmpty, "nothing is written without the source")
    }

    /// A category on the source only, created as id 88 on the destination.
    private func newCategoryGateway() -> FakeGateway {
        FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["totalCount": 1, "results": [["id": "5", "name": "Utilities"]]]))
            case ("src", "GET", "/pro/v1/categories/5"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "5", "name": "Utilities", "priority": 9]))
            case ("dst", "POST", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 201, data: MockHTTP.json(["id": "88"]))
            default:
                return nil
            }
        }
    }

    /// Resume Run of the same plan skips what the journal says is done.
    @Test func resumeOfTheSamePlanSkipsFinishedObjects() async throws {
        let gateway = newCategoryGateway()
        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest).plan(typeKeys: ["categories"])
        let journal = makeJournal()
        await journal.begin(planId: plan.id)
        await journal.record(type: "categories", objectId: "5", status: .created(destId: "77"))
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: journal)
        let report = await engine.run(plan, including: plan.runnableIds)

        #expect(report.entries.first?.status == .created(destId: "77"))
        #expect(gateway.writes(to: "dst").isEmpty)
    }

    /// A journal left by a run of an earlier plan never makes a new plan's
    /// Run skip a write Preview planned, nor report the old outcome.
    @Test func aJournalFromAnEarlierPlanNeverSkipsAPlannedWrite() async throws {
        let gateway = newCategoryGateway()
        let journal = makeJournal()
        await journal.begin(planId: UUID())
        await journal.record(type: "categories", objectId: "5", status: .updated(destId: "77"))

        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest).plan(typeKeys: ["categories"])
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: journal)
            .run(plan, including: plan.runnableIds)

        #expect(report.entries.first?.status == .created(destId: "88"))
        #expect(gateway.writes(to: "dst").map { "\($0.method) \($0.path)" } == ["POST /pro/v1/categories"])
        #expect(await journal.journal.planId == plan.id)
    }

    /// The same for a journal from before journals named their plan.
    @Test func aJournalWithoutAPlanNeverSkipsAPlannedWrite() async throws {
        let gateway = newCategoryGateway()
        let journal = makeJournal()
        await journal.record(type: "categories", objectId: "5", status: .created(destId: "77"))
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: journal)
            .migrate(typeKeys: ["categories"])
        #expect(report.entries.first?.status == .created(destId: "88"))
    }

    @Test func blockedObjectsAreReportedNotWritten() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/proclassic/classes"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["classes": [["id": 3, "name": "Math"]]]))
            case ("src", "GET", "/proclassic/classes/id/3"):
                return MockHTTP.Reply(status: 200, data: Data("<class><name>Math</name><source>Apple School Manager</source></class>".utf8))
            default:
                return nil
            }
        }

        // Preview shows it Blocked; Run never touches a Blocked row
        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest).plan(typeKeys: ["classes"])
        guard case .blocked(let reason)? = plan.entries.first?.change else {
            Issue.record("expected .blocked, got \(String(describing: plan.entries.first))")
            return
        }
        #expect(reason.contains("Apple School Manager"))
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
            .run(plan, including: ["classes": ["3"]])
        #expect(report.entries.isEmpty)
        #expect(gateway.writes(to: "dst").isEmpty)
    }

    @Test func copiesTheSelfServiceIcon() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 10, "name": "Chrome"]]]))
            case ("src", "GET", "/proclassic/policies/id/10"):
                return MockHTTP.Reply(status: 200, data: Data("""
                <policy><general><id>10</id><name>Chrome</name></general>\
                <self_service><self_service_icon><id>66</id><filename>chrome.png</filename>\
                <uri>https://src/iconservlet?id=66</uri></self_service_icon></self_service></policy>
                """.utf8))
            case ("dst", "POST", "/proclassic/policies/id/0"):
                return MockHTTP.Reply(status: 201, data: Data("<policy><id>31</id></policy>".utf8))
            case ("src", "GET", "/pro/v1/icon/download/66"):
                return MockHTTP.Reply(status: 200, data: Data([0x89, 0x50, 0x4E, 0x47]))
            case ("dst", "POST", "/pro/v1/icon"):
                return MockHTTP.Reply(status: 201, data: MockHTTP.json(["id": 9, "url": "https://dst/icon/9"]))
            case ("dst", "PUT", "/proclassic/policies/id/31"):
                return MockHTTP.Reply(status: 200, data: Data("<policy><id>31</id></policy>".utf8))
            default:
                return nil
            }
        }

        let journal = makeJournal()
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: journal)
        let report = await engine.migrate(typeKeys: ["policies"])

        #expect(report.entries.first?.status == .created(destId: "31"))
        let writes = gateway.writes(to: "dst").map { "\($0.method) \($0.path)" }
        #expect(writes == ["POST /proclassic/policies/id/0", "POST /pro/v1/icon", "PUT /proclassic/policies/id/31"])
        // the follow-up PUT points the policy at the new icon id
        let assignBody = String(decoding: gateway.writes(to: "dst").last?.body ?? Data(), as: UTF8.self)
        #expect(assignBody.contains("<self_service_icon><id>9</id></self_service_icon>"))
    }

    @Test func aRefusedIconUploadNamesItsPrivilegesAsAlternatives() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 10, "name": "Chrome"]]]))
            case ("src", "GET", "/proclassic/policies/id/10"):
                return MockHTTP.Reply(status: 200, data: Data("""
                <policy><general><id>10</id><name>Chrome</name></general>\
                <self_service><self_service_icon><id>66</id><filename>chrome.png</filename>\
                <uri>https://src/iconservlet?id=66</uri></self_service_icon></self_service></policy>
                """.utf8))
            case ("dst", "POST", "/proclassic/policies/id/0"):
                return MockHTTP.Reply(status: 201, data: Data("<policy><id>31</id></policy>".utf8))
            case ("src", "GET", "/pro/v1/icon/download/66"):
                return MockHTTP.Reply(status: 200, data: Data([0x89, 0x50, 0x4E, 0x47]))
            case ("dst", "POST", "/pro/v1/icon"):
                return MockHTTP.Reply(status: 403, data: MockHTTP.json(["httpStatus": 403, "errors": [] as [Any]]))
            default:
                return nil
            }
        }

        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
            .migrate(typeKeys: ["policies"])

        // the policy is still created, without its icon, with a warning
        #expect(report.entries.first?.status == .created(destId: "31"))
        let writes = gateway.writes(to: "dst").map { "\($0.method) \($0.path)" }
        #expect(writes == ["POST /proclassic/policies/id/0", "POST /pro/v1/icon"])
        let warning = try #require(report.entries.first?.warnings.first)
        #expect(warning.contains("any one of these privileges"))
        for privilege in IconMigrator.uploadPrivileges {
            #expect(warning.contains("“\(privilege.rawValue)”"))
        }
        #expect(warning.contains("or “Update Mobile Device Self Service”"))
        #expect(warning.contains("Jamf names no capability"))
    }
}

struct DeleteEngineTests {

    @Test func deletesInReverseOrderSkipsBuiltInsAndRetriesDependencies() async throws {
        let groupDeleteCount = Locked(0)
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("dst", "GET", "/pro/v3/computer-groups/smart-groups"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 2, "results": [
                    ["id": "1", "name": "All Managed Clients"],
                    ["id": "12", "name": "All Laptops"],
                ]]))
            case ("dst", "DELETE", "/pro/v3/computer-groups/smart-groups/12"):
                groupDeleteCount.withLock { $0 += 1 }
                if groupDeleteCount.value == 1 {
                    return MockHTTP.Reply(status: 422, data: MockHTTP.json(
                        ["httpStatus": 422, "errors": [["code": "HAS_DEPENDENCIES"]]]))
                }
                return MockHTTP.Reply(status: 204)
            case ("dst", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 31, "name": "Chrome"]]]))
            case ("dst", "DELETE", "/proclassic/policies/id/31"):
                return MockHTTP.Reply(status: 200, data: Data("<policy><id>31</id></policy>".utf8))
            default:
                return nil
            }
        }

        let journal = makeJournal(mode: .delete)
        let engine = DeleteEngine(client: gateway.dest, journal: journal)
        let report = await engine.delete(typeKeys: ["policies", "smartcomputergroups"])

        // policies (step 8) delete before groups (step 6); the built-in group
        // is kept by Preview and never touched; the held group succeeds on retry
        let deletes = gateway.requests.value.filter { $0.method == "DELETE" }.map(\.path)
        #expect(deletes == ["/proclassic/policies/id/31",
                            "/pro/v3/computer-groups/smart-groups/12",
                            "/pro/v3/computer-groups/smart-groups/12"])
        #expect(report.entries.filter { $0.status == .deleted }.count == 2)
        #expect(report.entries.count == 2)
    }

    @Test func classicMisleading400IsVerifiedWithAGet() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("dst", "GET", "/proclassic/sites"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["sites": [["id": 4, "name": "HQ"]]]))
            case ("dst", "DELETE", "/proclassic/sites/id/4"):
                return MockHTTP.Reply(status: 400, data: Data("Bad Request".utf8))
            case ("dst", "GET", "/proclassic/sites/id/4"):
                return MockHTTP.Reply(status: 404)
            default:
                return nil
            }
        }

        let journal = makeJournal(mode: .delete)
        let engine = DeleteEngine(client: gateway.dest, journal: journal)
        let report = await engine.delete(typeKeys: ["sites"])

        #expect(report.entries.first?.status == .deleted)
    }
}

struct RunJournalTests {

    @Test func journalRoundTripsForResume() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("JournalTest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let first = JournalStore(url: url, mode: .copy)
        await first.record(type: "categories", objectId: "5", status: .created(destId: "77"))
        await first.record(type: "policies", objectId: "10", status: .failed(reason: "boom"))

        let resumed = JournalStore(url: url, mode: .copy)
        #expect(await resumed.status(type: "categories", objectId: "5") == .created(destId: "77"))
        #expect(await resumed.status(type: "policies", objectId: "10") == .failed(reason: "boom"))

        // a different mode starts fresh
        let wipeJournal = JournalStore(url: url, mode: .delete)
        #expect(await wipeJournal.status(type: "categories", objectId: "5") == nil)
    }
}

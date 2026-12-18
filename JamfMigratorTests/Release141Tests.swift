//
//  Release141Tests.swift
//  JamfMigratorTests
//
//  1.4.1: an Update never writes the placeholder password, the lookups a
//  transform uses are its type's dependencies, XML that can't be read is a
//  read failure, a Blueprint's deploy state is compared, group-based
//  administrators are kept in delete mode, and the connection check's lines.
//

import Foundation
import JTKit
import Testing
@testable import JamfMigrator

private func compare(_ key: String, source: ObjectPayload, destination: ObjectPayload?,
                     secrets: [String: String] = [:]) -> ObjectPlan {
    MigrationPlanner.compare(
        ObjectRegistry.type(key)!, ref: ObjectRef(id: "1", name: "X"), sourcePayload: source,
        destId: destination == nil ? nil : "8", destPayload: destination,
        inputs: MigrationPlanner.ComparisonInputs(destIdsByName: [:], destNamesById: [:], sourceNamesById: [:],
                                                  plannedCreates: [:], secrets: secrets, included: [key],
                                                  mappings: TenantMappings()))
}

private func body(_ outcome: TransformOutcome) -> String? {
    guard case .write(let object) = outcome else { return nil }
    return String(decoding: object.body, as: UTF8.self)
}

// MARK: - Placeholder passwords on Update

struct UpdateNeverWritesThePlaceholderTests {

    private static func ldap(host: String) -> ObjectPayload {
        .xml("<ldap_server><connection><name>X</name><hostname>\(host)</hostname><account><distinguished_username>svc</distinguished_username><password_sha256 since=\"9.23\">abc</password_sha256></account></connection></ldap_server>")
    }

    private static func binding(domain: String) -> ObjectPayload {
        .xml("<directory_binding><name>X</name><domain>\(domain)</domain><username>svc</username><password_sha256 since=\"9.23\">abc</password_sha256></directory_binding>")
    }

    @Test("LDAP and directory binding: an Update without Settings › Secrets is Blocked, an equal one stays Unchanged",
          arguments: ["ldapservers", "directorybindings"])
    func classicServiceAccounts(key: String) {
        let make: (String) -> ObjectPayload = key == "ldapservers" ? { Self.ldap(host: $0) } : { Self.binding(domain: $0) }
        let reason = key == "ldapservers" ? "Set the LDAP bind password in Settings › Secrets."
                                          : "Set the directory binding password in Settings › Secrets."

        let changed = compare(key, source: make("new.example.test"), destination: make("old.example.test"))
        #expect(changed.change == .blocked(reason: reason))

        let same = compare(key, source: make("a.example.test"), destination: make("a.example.test"))
        #expect(same.change == .unchanged(destId: "8"))

        // with the value in Settings › Secrets the Update goes ahead
        let secret = key == "ldapservers" ? "ldap" : "bind"
        let withSecret = compare(key, source: make("new.example.test"), destination: make("old.example.test"),
                                 secrets: [secret: "Real-Pa55"])
        #expect(withSecret.change == .update(destId: "8"))
    }

    @Test("The Update payload has no password; a Create still writes the placeholder, with a warning",
          arguments: ["ldapservers", "directorybindings"])
    func classicPayloads(key: String) throws {
        let type = try #require(ObjectRegistry.type(key))
        guard case .xml(let xml) = key == "ldapservers" ? Self.ldap(host: "a") : Self.binding(domain: "a") else { return }

        let update = ClassicTransformer.transform(type: type, xml: xml, context: TransformContext(action: .update(destId: "8")))
        let updateBody = try #require(body(update))
        #expect(!updateBody.contains("password"), "\(updateBody)")
        #expect(!updateBody.contains(placeholderSecret))

        let create = ClassicTransformer.transform(type: type, xml: xml, context: TransformContext(action: .create))
        #expect(body(create)?.contains("<password>\(placeholderSecret)</password>") == true)
        guard case .write(let created) = create else { return }
        #expect(created.updateBlockReason == nil)
        #expect(created.warnings.contains { $0.contains("placeholder is written") })
    }

    private static func policy(name: String) -> ObjectPayload {
        .xml("<policy><general><name>X</name><frequency>\(name)</frequency></general><account_maintenance><accounts><account><action>Create</action><username>local</username><password_sha256 since=\"9.23\">hash</password_sha256></account></accounts></account_maintenance></policy>")
    }

    @Test("A policy that sets a local account password: an Update is Blocked, never written with the placeholder")
    func policyAccountPassword() throws {
        let changed = compare("policies", source: Self.policy(name: "Ongoing"), destination: Self.policy(name: "Once per computer"))
        guard case .blocked(let reason) = changed.change else { Issue.record("\(changed.change)"); return }
        #expect(reason.hasPrefix("This policy sets a local account password"))

        #expect(compare("policies", source: Self.policy(name: "Ongoing"), destination: Self.policy(name: "Ongoing")).change
                == .unchanged(destId: "8"))

        let created = compare("policies", source: Self.policy(name: "Ongoing"), destination: nil)
        #expect(created.change == .create)
        #expect(created.warnings.contains { $0.contains("placeholder") })
    }

    private static func preStage(name: String, type: String = "MANUAL") -> [String: Any] {
        ["id": "1", "displayName": "Macs", "supportPhoneNumber": name, "enableRecoveryLock": true,
         "recoveryLockPasswordType": type, "siteId": "-1", "versionLock": 2]
    }

    @Test("A manual Recovery Lock: an Update needs Settings › Secrets; a Create writes the placeholder")
    func recoveryLock() throws {
        let changed = compare("computerprestages", source: .json(Self.preStage(name: "1")),
                              destination: .json(Self.preStage(name: "2")))
        #expect(changed.change == .blocked(reason: "Set the Recovery Lock password in Settings › Secrets."))

        #expect(compare("computerprestages", source: .json(Self.preStage(name: "1")),
                        destination: .json(Self.preStage(name: "1"))).change == .unchanged(destId: "8"))

        let withSecret = compare("computerprestages", source: .json(Self.preStage(name: "1")),
                                 destination: .json(Self.preStage(name: "2")), secrets: ["recoverylock": "Lock-Pa55"])
        #expect(withSecret.change == .update(destId: "8"))

        let type = try #require(ObjectRegistry.type("computerprestages"))
        let update = ProTransformer.transform(type: type, json: Self.preStage(name: "1"),
                                              context: TransformContext(action: .update(destId: "8")))
        #expect(body(update)?.contains(#""recoveryLockPassword""#) == false)
        #expect(body(update)?.contains(placeholderSecret) == false)

        let create = ProTransformer.transform(type: type, json: Self.preStage(name: "1"), context: TransformContext())
        #expect(body(create)?.contains(placeholderSecret) == true)

        // a random password needs nothing from Settings
        #expect(compare("computerprestages", source: .json(Self.preStage(name: "1", type: "RANDOM")),
                        destination: .json(Self.preStage(name: "2", type: "RANDOM"))).change == .update(destId: "8"))
    }
}

// MARK: - Every lookup a transform uses is a dependency

struct TransformLookupsAreDependenciesTests {

    /// A payload with every reference a Jamf Pro transform reads, each
    /// pointing at id "1".
    private static let proPayload: [String: Any] = [
        "id": "1", "name": "X", "displayName": "X", "username": "X", "title": "X",
        "categoryId": "1", "siteId": "1", "enrollmentSiteId": "1", "smartGroupId": "1",
        "selfServiceSettings": ["categories": [["id": "1"]]],
        "packages": [["packageId": "1", "version": "1"]],
        "softwareTitleNameId": "n1", "patchSourceName": "Jamf",
        "locationInformation": ["buildingId": "1", "departmentId": "1"],
        "purchasingInformation": ["id": "1"],
        "enrollmentCustomizationId": "1", "prestageInstalledProfileIds": ["1"], "customPackageIds": ["1"],
        "pssoConfigProfileId": "1", "rtsConfigProfileId": "1",
        "scope": ["deviceGroups": ["1"]], "target": ["deviceGroups": ["1"]],
        "onboardingItems": [["entityId": "1", "selfServiceEntityType": "OS_X_POLICY"],
                            ["entityId": "1", "selfServiceEntityType": "OS_X_CONFIGURATION_PROFILE"],
                            ["entityId": "1", "selfServiceEntityType": "OS_X_MAC_APP"],
                            ["entityId": "1", "selfServiceEntityType": "APP_INSTALLER"]],
    ]

    /// The same for Classic XML.
    private static let classicPayload = "<object><general><name>X</name></general><name>X</name><ldap_server><name>N1</name></ldap_server><software_title_configuration_id>1</software_title_configuration_id></object>"

    @Test("Every lookup list a transform asks for is loaded for its type (dependencies, sites, platform groups)",
          arguments: ObjectRegistry.types.map(\.key))
    func lookupsAreDependencies(key: String) throws {
        let type = try #require(ObjectRegistry.type(key))
        let recorder = LookupRecorder()
        var context = TransformContext()
        let keys = ObjectRegistry.types.map(\.key) + [platformGroupsKey]
        context.sourceNamesById = Dictionary(uniqueKeysWithValues: keys.map { ($0, ["1": "N1"]) })
        context.destIdsByName = Dictionary(uniqueKeysWithValues: keys.map { ($0, ["N1": "101"]) })
        context.mappings.adeInstances = ["1": "1"]
        context.lookupRecorder = recorder
        if type.api.isClassic {
            _ = ClassicTransformer.transform(type: type, xml: Self.classicPayload, context: context)
        } else {
            _ = ProTransformer.transform(type: type, json: Self.proPayload, context: context)
        }
        var loaded = Set(type.dependencies + ["sites"])
        if ["blueprints", "compliancebenchmarks"].contains(key) { loaded.insert(platformGroupsKey) }
        let missing = recorder.all.subtracting(loaded)
        #expect(missing.isEmpty, "\(key) looks up \(missing.sorted()) without declaring it")
    }

    @Test("A mobile device PreStage keeps its building and department")
    func mobilePreStageBuilding() throws {
        let type = try #require(ObjectRegistry.type("mobiledeviceprestages"))
        #expect(type.dependencies.contains("buildings") && type.dependencies.contains("departments"))
        var context = TransformContext()
        context.sourceNamesById = ["buildings": ["3": "HQ"], "departments": ["4": "IT"]]
        context.destIdsByName = ["buildings": ["HQ": "30"], "departments": ["IT": "40"]]
        let outcome = ProTransformer.transform(
            type: type, json: ["displayName": "iPads", "locationInformation": ["buildingId": "3", "departmentId": "4"]],
            context: context)
        guard case .write(let object) = outcome,
              let json = try JSONSerialization.jsonObject(with: object.body) as? [String: Any],
              let location = json["locationInformation"] as? [String: Any] else {
            Issue.record("\(outcome)")
            return
        }
        #expect(location["buildingId"] as? String == "30")
        #expect(location["departmentId"] as? String == "40")
        #expect(object.warnings.isEmpty, "\(object.warnings)")
    }
}

// MARK: - XML that can't be read

struct UnreadableXMLTests {

    @Test("XML the parser rejects throws instead of reading as an empty object")
    func parseThrows() {
        #expect(throws: XMLDictionary.Unreadable.self) { try XMLDictionary.parse("<policy><general><name>A\u{01}</name></general></policy>") }
        #expect(throws: XMLDictionary.Unreadable.self) { try XMLDictionary.parse("<policy><general>") }
    }

    @Test("An unreadable source or destination is a read failure, never Unchanged")
    func compareBlocksAsReadFailure() {
        let good = ObjectPayload.xml("<script><name>X</name><notes>a</notes></script>")
        let bad = ObjectPayload.xml("<script><name>X</name><notes>a\u{01}</notes></script>")
        for (source, destination) in [(bad, good), (good, bad), (bad, bad)] {
            let plan = compare("printers", source: source, destination: destination)
            guard case .blocked(let reason) = plan.change else { Issue.record("\(plan.change)"); continue }
            #expect(reason.contains("XML couldn’t be read"))
            #expect(plan.isReadFailure)
        }
    }
}

// MARK: - Blueprint deploy state

struct BlueprintDeployStateTests {

    private static func blueprint(_ state: String) -> ObjectPayload {
        .json(["id": "b", "name": "X", "description": "Same", "deploymentState": ["state": state]])
    }

    @Test("A source Blueprint that is deployed, with an undeployed copy, is an Update")
    func deployedSourceUndeployedCopy() {
        for destination in ["NOT_DEPLOYED", "OUT_OF_DATE"] {
            let plan = compare("blueprints", source: Self.blueprint("DEPLOYED"), destination: Self.blueprint(destination))
            #expect(plan.change == .update(destId: "8"), "\(destination)")
            #expect(plan.diff.contains { $0.path == MigrationPlanner.blueprintDeployedField })
        }
        #expect(compare("blueprints", source: Self.blueprint("OUT_OF_DATE"), destination: Self.blueprint("NOT_DEPLOYED")).change
                == .update(destId: "8"))
    }

    @Test("A deployed copy, or an undeployed source, compares as Unchanged")
    func nothingToDeploy() {
        for (source, destination) in [("DEPLOYED", "DEPLOYED"), ("OUT_OF_DATE", "DEPLOYED"),
                                      ("NOT_DEPLOYED", "NOT_DEPLOYED"), ("NOT_DEPLOYED", "DEPLOYED")] {
            #expect(compare("blueprints", source: Self.blueprint(source), destination: Self.blueprint(destination)).change
                    == .unchanged(destId: "8"), "\(source) → \(destination)")
        }
    }

    @Test("A Blueprint's division isn't copied, with a warning")
    func divisionIsLeftOut() throws {
        let type = try #require(ObjectRegistry.type("blueprints"))
        let outcome = ProTransformer.transform(type: type, json: ["name": "X", "divisionId": "d-1"], context: TransformContext())
        guard case .write(let object) = outcome else { Issue.record("\(outcome)"); return }
        #expect(!String(decoding: object.body, as: UTF8.self).contains("divisionId"))
        #expect(object.warnings.contains { $0.contains("division") })
    }
}

// MARK: - Group-based administrators in delete mode

struct GroupBasedAdministratorsAreKeptTests {

    private static func account(_ id: String, _ name: String, _ access: String, _ privileges: String) -> MockHTTP.Reply {
        MockHTTP.Reply(status: 200, data: MockHTTP.json(
            ["id": id, "username": name, "accessLevel": access, "privilegeLevel": privileges]))
    }

    private static func group(_ id: Int, _ name: String, _ privileges: String, member: String) -> MockHTTP.Reply {
        MockHTTP.Reply(status: 200, data: Data(
            "<group><id>\(id)</id><name>\(name)</name><access_level>Full Access</access_level><privilege_set>\(privileges)</privilege_set><members><user><id>9</id><name>\(member)</name></user></members></group>".utf8))
    }

    @Test("A member of a kept administrator group is kept; a member of another group is deleted")
    func membersOfKeptGroups() async {
        let groupsReadable = Locked(true)
        let gateway = FakeGateway { _, method, path, _ in
            guard method == "GET" else { return nil }
            switch path {
            case "/pro/v1/accounts":
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 2, "results": [
                    ["id": "3", "username": "helpdesk"], ["id": "4", "username": "viewer"],
                ]]))
            case "/proclassic/accounts":
                guard groupsReadable.withLock({ $0 }) else { return MockHTTP.Reply(status: 500) }
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["accounts": ["users": [Any](), "groups": [
                    ["id": 7, "name": "Admins"], ["id": 8, "name": "Auditors"],
                ]]]))
            case "/pro/v1/accounts/3": return Self.account("3", "helpdesk", "GroupBasedAccess", "CUSTOM")
            case "/pro/v1/accounts/4": return Self.account("4", "viewer", "GroupBasedAccess", "CUSTOM")
            case "/proclassic/accounts/groupid/7": return Self.group(7, "Admins", "Administrator", member: "HelpDesk")
            case "/proclassic/accounts/groupid/8": return Self.group(8, "Auditors", "Auditor", member: "viewer")
            default: return nil
            }
        }
        let planner = MigrationPlanner(source: gateway.source, dest: gateway.dest)
        let plan = await planner.planDeletion(typeKeys: ["jamfusers"])
        func change(_ name: String) -> PlannedChange? { plan.entries.first { $0.name == name }?.change }
        guard case .keep(let reason)? = change("helpdesk") else { Issue.record("\(String(describing: change("helpdesk")))"); return }
        #expect(reason.contains("“Admins”"))
        #expect(change("viewer") == .delete)

        // groups that can't be read: a group-based account could be the last administrator
        groupsReadable.withLock { $0 = false }
        let unread = await MigrationPlanner(source: gateway.source, dest: gateway.dest).planDeletion(typeKeys: ["jamfusers"])
        for entry in unread.entries {
            guard case .keep = entry.change else { Issue.record("\(entry.name): \(entry.change)"); continue }
        }
    }

    @Test func groupBasedAccessIsRecognized() {
        #expect(MigrationPlanner.isGroupBasedAccess("GroupBasedAccess"))
        #expect(MigrationPlanner.isGroupBasedAccess("Group Based Access"))
        #expect(!MigrationPlanner.isGroupBasedAccess("FullAccess"))
        #expect(!MigrationPlanner.isGroupBasedAccess(nil))
    }
}

// MARK: - The connection check's lines

struct ConnectionCheckLinesTests {

    private static func report(_ counts: [String: Int]) -> PreflightReport {
        let reachable = PreflightReport.TenantCheck(reachable: true, version: "11.34.0", error: nil)
        return PreflightReport(source: reachable, destination: reachable, sourcePermissions: [:],
                               destinationPermissions: [:], destinationCounts: counts)
    }

    @Test func destinationContents() {
        #expect(Self.report([:]).destinationContents == .empty)
        #expect(Self.report(["categories": 0, "scripts": 0]).destinationIsEmpty)
        #expect(Self.report(["categories": 0, "scripts": -1]).destinationContents == .unknown)
        #expect(Self.report(["categories": 2, "scripts": -1]).destinationContents == .notEmpty)
        #expect(Self.report(["categories": 0, "scripts": -1]).destinationContentsLine?.hasPrefix("Couldn’t tell") == true)
        #expect(Self.report([:]).destinationContentsLine == nil)
        #expect(!Self.report(["scripts": -1]).destinationIsEmpty, "a failed list never reads as empty")
    }

    @Test("Settings and accounts don't count; built-in groups are left out of the count")
    func whatCounts() async throws {
        #expect(!Preflight.countsForEmptiness(try #require(ObjectRegistry.type("checkin"))))
        #expect(!Preflight.countsForEmptiness(try #require(ObjectRegistry.type("jamfusers"))))
        #expect(!Preflight.countsForEmptiness(try #require(ObjectRegistry.type("jamfgroups"))))
        #expect(Preflight.countsForEmptiness(try #require(ObjectRegistry.type("categories"))))

        let gateway = FakeGateway { env, method, path, _ in
            switch (method, path) {
            case ("GET", "/pro/v1/jamf-pro-version"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["version": "11.34.0"]))
            case ("GET", "/pro/v3/computer-groups/smart-groups"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 2, "results": [
                    ["id": "1", "name": "All Managed Clients"], ["id": "2", "name": "All Managed Servers"],
                ]]))
            case ("GET", "/pro/v1/accounts"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "1", "username": "admin"]]]))
            default:
                return nil
            }
        }
        let report = await Preflight.run(source: gateway.source, dest: gateway.dest,
                                         typeKeys: ["smartcomputergroups", "jamfusers", "checkin"])
        #expect(report.destinationCounts["smartcomputergroups"] == 0)
        #expect(report.destinationCounts["jamfusers"] == nil)
        #expect(report.destinationIsEmpty, "\(report.destinationCounts)")
    }

    @Test("The check says it read, not that it can write")
    @MainActor
    func readsLine() {
        #expect(PreflightReport.readsEverythingLine.hasPrefix("Both tenants can read every selected type."))
        #expect(AppState.preflightAnnouncement(Self.report([:])).contains("can read every selected type"))
    }
}

// MARK: - Smaller fixes

struct SmallerFixesTests {

    @Test("A repeated DELETE that finds the object gone counts as done")
    func deletesRepeatSafely() {
        #expect(HTTPMethod.delete.repeating == .safeNotFoundIsDone)
        #expect(HTTPMethod.put.repeating == .safe)
        #expect(HTTPMethod.post.repeating == .standard)
    }

    @Test("Backup and export names: no nested folders, a length every disk takes, a fixed calendar")
    func fileNames() {
        #expect(ExportWriter.safeFileName("Site A/B") == "Site A:B")
        let long = String(repeating: "é", count: 300)
        #expect(ExportWriter.safeFileName(long).utf8.count <= 200)
        let date = Date(timeIntervalSince1970: 0)
        #expect(ExportWriter.folderStamp(date).count == "19700101-000000".count)
        #expect(ExportWriter.folderStamp(date).allSatisfy { $0.isASCII })
    }

    @Test("Nothing to run with Blocked rows doesn't say the destination matches")
    func blockedIsNotNothingToDo() {
        let blocked = ObjectPlan(typeKey: "scripts", objectId: "1", name: "A", change: .blocked(reason: "x"))
        let plan = MigrationPlan(mode: .copy, entries: [blocked], typeKeys: ["scripts"])
        #expect(plan.outcomeLine(checkedChanges: 0) == "Nothing to run: 1 object is blocked. Select a type to see why.")
        let clean = MigrationPlan(mode: .copy, entries: [], typeKeys: [])
        #expect(clean.blockedNothingToRunLine == nil)
    }

    @Test("A static group Update says the destination keeps its members")
    func staticGroupUpdateWording() throws {
        let type = try #require(ObjectRegistry.type("staticcomputergroups"))
        guard case .write(let update) = ProTransformer.transform(type: type, json: ["name": "G"],
                                                                  context: TransformContext(action: .update(destId: "2"))),
              case .write(let create) = ProTransformer.transform(type: type, json: ["name": "G"], context: TransformContext()) else {
            Issue.record("expected writes")
            return
        }
        #expect(update.warnings.contains { $0.contains("keeps its members") })
        #expect(create.warnings.contains { $0.contains("created empty") })
    }

    @Test("Single sign-on already on at the destination is called out")
    func ssoOnAtTheDestination() throws {
        let type = try #require(ObjectRegistry.type("sso"))
        var context = TransformContext(action: .update(destId: "1"))
        context.destEnabledFlags = ["ssoEnabled"]
        guard case .write(let object) = ProTransformer.transform(type: type, json: ["ssoEnabled": true], context: context) else {
            Issue.record("expected a write")
            return
        }
        #expect(object.warnings.contains { $0.hasPrefix("Single sign-on is on at the destination") })
    }

    @Test("A large Classic block is still stripped")
    func largeBlockIsStripped() {
        let computers = String(repeating: "<computer><id>1</id><name>Mac</name></computer>\n", count: 20_000)
        let xml = "<advanced_computer_search><name>S</name><computers>\(computers)</computers></advanced_computer_search>"
        let out = ClassicXML.strippingTag("computers", from: xml)
        #expect(!out.contains("<computer>"))
        #expect(out.contains("<name>S</name>"))
    }
}

// MARK: - Delete mode keeps an administrator (decided by Jordy on 2026-12-18)

struct DeletePlanKeepsAnAdministratorTests {

    private static func account(_ id: String, _ name: String, _ access: String, _ privileges: String) -> MockHTTP.Reply {
        MockHTTP.Reply(status: 200, data: MockHTTP.json(
            ["id": id, "username": name, "accessLevel": access, "privilegeLevel": privileges]))
    }

    /// A destination with these accounts (id → detail reply; nil: it can't
    /// be read) and, when `adminsGroupMember` is set, one account group
    /// "Admins" with full access and the Administrator privilege set.
    private static func plan(_ accounts: [(id: String, name: String, detail: MockHTTP.Reply?)],
                             listReadable: Bool = true, groupsReadable: Bool = true, adminsGroupMember: String? = nil,
                             typeKeys: Set<String> = ["jamfusers"]) async -> MigrationPlan {
        let gateway = FakeGateway { _, method, path, _ in
            guard method == "GET" else { return nil }
            if path == "/pro/v1/accounts" {
                guard listReadable else { return MockHTTP.Reply(status: 500) }
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": accounts.count, "results":
                    accounts.map { ["id": $0.id, "username": $0.name] }]))
            }
            if path == "/proclassic/accounts" {
                guard groupsReadable else { return MockHTTP.Reply(status: 500) }
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["accounts": ["users": [Any](), "groups":
                    adminsGroupMember == nil ? [Any]() : [["id": 7, "name": "Admins"]]]]))
            }
            if path == "/proclassic/accounts/groupid/7", let member = adminsGroupMember {
                return MockHTTP.Reply(status: 200, data: Data(
                    "<group><id>7</id><name>Admins</name><access_level>Full Access</access_level><privilege_set>Administrator</privilege_set><members><user><id>9</id><name>\(member)</name></user></members></group>".utf8))
            }
            for account in accounts where path == "/pro/v1/accounts/\(account.id)" {
                return account.detail ?? MockHTTP.Reply(status: 500)
            }
            return nil
        }
        return await MigrationPlanner(source: gateway.source, dest: gateway.dest).planDeletion(typeKeys: typeKeys)
    }

    @Test("An administrator stays: the plan isn't blocked")
    func administratorRemains() async {
        let direct = await Self.plan([("1", "admin", Self.account("1", "admin", "FullAccess", "ADMINISTRATOR")),
                                      ("2", "viewer", Self.account("2", "viewer", "FullAccess", "AUDITOR"))])
        #expect(direct.blockedReason == nil)
        #expect(direct.entries.first { $0.name == "viewer" }?.change == .delete)

        // through a kept group with full access and the Administrator set
        let group = await Self.plan([("3", "helpdesk", Self.account("3", "helpdesk", "GroupBasedAccess", "CUSTOM"))],
                                    adminsGroupMember: "helpdesk")
        #expect(group.blockedReason == nil)
    }

    @Test("No administrator stays: the plan is blocked")
    func noAdministratorRemains() async {
        let custom = await Self.plan([("1", "viewer", Self.account("1", "viewer", "FullAccess", "CUSTOM")),
                                      ("2", "auditor", Self.account("2", "auditor", "FullAccess", "AUDITOR"))])
        #expect(custom.blockedReason == MigrationPlanner.noAdministratorReason)

        // no accounts at all
        let none = await Self.plan([])
        #expect(none.blockedReason == MigrationPlanner.noAdministratorReason)

        // a plan without Jamf user accounts doesn't change them
        let categories = await Self.plan([("1", "viewer", Self.account("1", "viewer", "FullAccess", "CUSTOM"))],
                                         typeKeys: ["categories"])
        #expect(categories.blockedReason == nil)
    }

    @Test("Whether an administrator stays can't be told: the plan is blocked")
    func cannotTell() async {
        let unreadAccount = await Self.plan([("1", "admin", nil),
                                             ("2", "viewer", Self.account("2", "viewer", "FullAccess", "CUSTOM"))])
        #expect(unreadAccount.blockedReason == MigrationPlanner.administratorUnknownReason)

        let unreadList = await Self.plan([("1", "admin", Self.account("1", "admin", "FullAccess", "ADMINISTRATOR"))],
                                         listReadable: false)
        #expect(unreadList.blockedReason == MigrationPlanner.administratorUnknownReason)

        // a group-based account whose groups can't be read
        let unreadGroups = await Self.plan([("3", "helpdesk", Self.account("3", "helpdesk", "GroupBasedAccess", "CUSTOM"))],
                                           groupsReadable: false)
        #expect(unreadGroups.blockedReason == MigrationPlanner.administratorUnknownReason)
    }

    @Test("One administrator is enough; an unknown one never counts")
    func rule() {
        #expect(MigrationPlanner.administratorBlockReason([.no, .unknown, .yes]) == nil)
        #expect(MigrationPlanner.administratorBlockReason([.no, .unknown]) == MigrationPlanner.administratorUnknownReason)
        #expect(MigrationPlanner.administratorBlockReason([.no]) == MigrationPlanner.noAdministratorReason)
        #expect(MigrationPlanner.administratorBlockReason([]) == MigrationPlanner.noAdministratorReason)
    }
}

struct BlockedPlanWordingTests {

    @Test("A plan Blocked as a whole doesn't invite a Run")
    func outcomeLine() {
        var plan = MigrationPlan(mode: .delete, typeKeys: ["jamfusers"])
        #expect(plan.outcomeLine(checkedChanges: 1).hasSuffix("then Run."))
        plan.blockedReason = MigrationPlanner.noAdministratorReason
        #expect(!plan.outcomeLine(checkedChanges: 1).contains("Run"))
    }
}

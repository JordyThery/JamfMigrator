//
//  PreStageUpdateTests.swift
//  JamfMigratorTests
//
//  PreStages: the device names' id and used, the local admin password, and an
//  update Jamf answers with a server error although it may have been saved.
//

import Foundation
import JTKit
import Testing
@testable import JamfMigrator

private let computers = ObjectRegistry.type("computerprestages")!
private let mobiles = ObjectRegistry.type("mobiledeviceprestages")!

private func written(_ type: ObjectType, _ json: [String: Any], _ context: TransformContext) throws -> (object: TransformedObject, json: [String: Any]) {
    guard case .write(let object) = ProTransformer.transform(type: type, json: json, context: context) else {
        throw LiveFailure("expected .write")
    }
    return (object, try #require(try JSONSerialization.jsonObject(with: object.body) as? [String: Any]))
}

private func compare(_ type: ObjectType, source: [String: Any], destination: [String: Any]?,
                     secrets: [String: String] = [:]) -> ObjectPlan {
    MigrationPlanner.compare(
        type, ref: ObjectRef(id: "1", name: "X"), sourcePayload: .json(source),
        destId: destination == nil ? nil : "8", destPayload: destination.map { .json($0) },
        inputs: MigrationPlanner.ComparisonInputs(destIdsByName: [:], destNamesById: [:], sourceNamesById: [:],
                                                  plannedCreates: [:], secrets: secrets, included: [type.key],
                                                  mappings: TenantMappings()))
}

// MARK: - Device names

struct PreStageDeviceNameTests {

    private func entry(_ name: String, _ id: String, _ used: Bool) -> [String: Any] { ["deviceName": name, "id": id, "used": used] }

    private func preStage(_ entries: [[String: Any]], phone: String = "") -> [String: Any] {
        ["id": "1", "displayName": "X", "siteId": "-1", "supportPhoneNumber": phone,
         "names": ["assignNamesUsing": "List of Names", "manageNames": true, "prestageDeviceNames": entries] as [String: Any]]
    }

    private func sent(_ json: [String: Any]) -> [PreStageDeviceName] { ProTransformer.deviceNames(in: json) }

    @Test("A Create sends -1 and false for every name, never the source's values")
    func create() throws {
        let out = try written(mobiles, preStage([entry("One", "31", true), entry("Two", "32", false)]), TransformContext()).json
        #expect(sent(out) == [.init(name: "One", id: "-1", used: false), .init(name: "Two", id: "-1", used: false)])
    }

    @Test("An Update sends the destination's own values, and -1 and false for a new name")
    func update() throws {
        var context = TransformContext(action: .update(destId: "8"))
        context.destPreStageNames = ProTransformer.deviceNames(in: preStage([entry("Two", "7", true), entry("Gone", "8", true)]))
        let out = try written(mobiles, preStage([entry("One", "31", true), entry("Two", "32", false)]), context).json
        #expect(sent(out) == [.init(name: "One", id: "-1", used: false), .init(name: "Two", id: "7", used: true)])
    }

    @Test("A name that is in the list twice takes each destination entry once")
    func repeatedName() throws {
        var context = TransformContext(action: .update(destId: "8"))
        context.destPreStageNames = [.init(name: "iPad", id: "7", used: true), .init(name: "iPad", id: "9", used: false)]
        let names = (31...33).map { entry("iPad", "\($0)", true) }
        let out = try written(mobiles, preStage(names), context).json
        #expect(sent(out).map(\.id) == ["7", "9", "-1"])
        #expect(sent(out).map(\.used) == [true, false, false])
    }

    @Test("Other ids and used are no difference; another name is")
    func comparison() {
        let source = preStage([entry("One", "31", true)])
        #expect(compare(mobiles, source: source, destination: preStage([entry("One", "7", false)])).change == .unchanged(destId: "8"))
        let differs = compare(mobiles, source: source, destination: preStage([entry("Two", "7", false)]))
        #expect(differs.change == .update(destId: "8"))
        #expect(differs.diff.map(\.path) == ["names/prestageDeviceNames[0]/deviceName"])
    }

    @Test("The order is no difference, as Jamf returns the names by id; how often a name is listed is")
    func order() throws {
        let source = preStage([entry("One", "1", false), entry("New", "2", false), entry("Two", "3", false)])
        let destination = preStage([entry("One", "7", false), entry("Two", "8", false), entry("New", "9", false)])
        #expect(compare(mobiles, source: source, destination: destination).change == .unchanged(destId: "8"))
        let twice = preStage([entry("One", "1", false), entry("One", "2", false)])
        #expect(compare(mobiles, source: twice, destination: preStage([entry("One", "7", false)])).change == .update(destId: "8"))
        // sent in the source's order
        #expect(sent(try written(mobiles, source, TransformContext()).json).map(\.name) == ["One", "New", "Two"])
    }

    @Test("The storage quota's size only counts while the quota is on")
    func storageQuota() {
        func quota(_ on: Bool, _ size: Int) -> [String: Any] {
            preStage([]).merging(["useStorageQuotaSize": on, "storageQuotaSizeMegabytes": size]) { $1 }
        }
        #expect(compare(mobiles, source: quota(false, 4096), destination: quota(false, 1024)).change == .unchanged(destId: "8"))
        #expect(compare(mobiles, source: quota(true, 4096), destination: quota(true, 1024)).change == .update(destId: "8"))
        #expect(compare(mobiles, source: quota(true, 1024), destination: quota(false, 1024)).change == .update(destId: "8"))
    }

    @Test("A mobile device PreStage always has a names block with a list; a computer PreStage never gets one")
    func alwaysABlock() throws {
        let bare: [String: Any] = ["id": "1", "displayName": "X", "siteId": "-1"]
        for source in [bare, bare.merging(["names": NSNull()]) { $1 }, bare.merging(["names": ["assignNamesUsing": "Serial Numbers"]]) { $1 }] {
            let names = try #require(try written(mobiles, source, TransformContext()).json["names"] as? [String: Any])
            #expect((names["prestageDeviceNames"] as? [Any])?.isEmpty == true)
            #expect(names["assignNamesUsing"] is String)
        }
        #expect(try written(computers, bare, TransformContext()).json["names"] == nil)
        // without the block on one side and Jamf's defaults on the other: the same
        let defaults = try written(mobiles, bare, TransformContext()).json
        #expect(compare(mobiles, source: bare, destination: defaults).change == .unchanged(destId: "8"))
    }
}

// MARK: - The local admin password

struct PreStageAdminPasswordTests {

    private static let secret = "Admin-Example-7"
    private static let reason = "Set the PreStage admin password in Settings › Secrets."

    private func preStage(phone: String, admin: Bool = true, lock: Bool = false) -> [String: Any] {
        ["id": "1", "displayName": "X", "siteId": "-1", "supportPhoneNumber": phone, "enableRecoveryLock": lock,
         "recoveryLockPasswordType": "MANUAL",
         "accountSettings": ["id": "4", "versionLock": 1, "localAdminAccountEnabled": admin, "adminUsername": "it"] as [String: Any]]
    }

    @Test func anUpdateWithoutItIsBlocked() {
        #expect(compare(computers, source: preStage(phone: "1"), destination: preStage(phone: "2")).change == .blocked(reason: Self.reason))
        // nothing to update: nothing to block
        #expect(compare(computers, source: preStage(phone: "1"), destination: preStage(phone: "1")).change == .unchanged(destId: "8"))
        // no local admin account: no password needed
        #expect(compare(computers, source: preStage(phone: "1", admin: false), destination: preStage(phone: "2", admin: false)).change
                == .update(destId: "8"))
    }

    @Test func anUpdateWithItSendsIt() throws {
        let plan = compare(computers, source: preStage(phone: "1"), destination: preStage(phone: "2", admin: false),
                           secrets: ["prestageadmin": Self.secret])
        #expect(plan.change == .update(destId: "8"))
        #expect(!plan.diff.contains { "\($0.source ?? "")\($0.destination ?? "")".contains(Self.secret) })

        var context = TransformContext(action: .update(destId: "8"))
        context.secrets = ["prestageadmin": Self.secret]
        let out = try written(computers, preStage(phone: "1"), context)
        #expect((out.json["accountSettings"] as? [String: Any])?["adminPassword"] as? String == Self.secret)
        // never for a PreStage without a local admin account
        let off = try written(computers, preStage(phone: "1", admin: false), context)
        #expect((off.json["accountSettings"] as? [String: Any])?["adminPassword"] == nil)
        #expect(!off.object.warnings.contains { $0.contains("admin password") })
    }

    @Test("Preview says that a new and an updated PreStage get the one password from Secrets")
    func previewSaysWhichPasswordIsWritten() throws {
        let secrets = ["prestageadmin": Self.secret]
        func note(_ plan: ObjectPlan) -> String? { plan.warnings.first { $0.contains("PreStage admin password from Settings › Secrets") } }
        let create = compare(computers, source: preStage(phone: "1"), destination: nil, secrets: secrets)
        let update = compare(computers, source: preStage(phone: "1"), destination: preStage(phone: "2"), secrets: secrets)
        #expect(create.change == .create && update.change == .update(destId: "8"))
        #expect(try #require(note(create)).contains("gets the same password"))
        #expect(try #require(note(update)).contains("also when the destination has another one"))
        #expect(!(create.warnings + update.warnings).contains { $0.contains(Self.secret) || $0.contains("isn’t returned") })
        // nothing is written, or there is no local admin account: no note
        #expect(note(compare(computers, source: preStage(phone: "1"), destination: preStage(phone: "1"), secrets: secrets)) == nil)
        #expect(note(compare(computers, source: preStage(phone: "1", admin: false), destination: nil, secrets: secrets)) == nil)
        // and the new PreStage really gets it
        var context = TransformContext()
        context.secrets = secrets
        #expect((try written(computers, preStage(phone: "1"), context).json["accountSettings"] as? [String: Any])?["adminPassword"] as? String == Self.secret)
    }

    @Test("Without a local admin account there is no password warning", arguments: [true, false])
    func noAccountNoWarning(isUpdate: Bool) throws {
        let context = TransformContext(action: isUpdate ? .update(destId: "8") : .create)
        let out = try written(computers, preStage(phone: "1", admin: false), context)
        #expect(!out.object.warnings.contains { $0.contains("password") })
    }

    @Test func aCreateWithoutItWarns() throws {
        #expect(compare(computers, source: preStage(phone: "1"), destination: nil).change == .create)
        let out = try written(computers, preStage(phone: "1"), TransformContext())
        #expect(out.object.warnings.contains { $0.contains("admin password") })
        #expect((out.json["accountSettings"] as? [String: Any])?["adminPassword"] == nil)
    }

    @Test func bothMissingPasswordsAreNamed() {
        let plan = compare(computers, source: preStage(phone: "1", lock: true), destination: preStage(phone: "2", lock: true))
        #expect(plan.change == .blocked(reason: Self.reason + " Set the Recovery Lock password in Settings › Secrets."))
    }

    @MainActor @Test func settingsHasTheField() {
        #expect(AppState.serviceSecretKeys.contains { $0.key == "prestageadmin" && $0.label == "PreStage admin password" })
    }
}

// MARK: - An update without a clear answer

struct PreStageUpdateAnswerTests {

    /// How the destination treats the first PUT, and the reads after it.
    struct Behavior: Sendable {
        var saves = true
        var answer = 500
        var readable = true
    }

    /// One PreStage on both tenants, differing in its phone number. As in
    /// Jamf Pro, a PUT with an old versionLock is refused (409).
    private final class Tenants: Sendable {
        let destination: Locked<[String: Any]>
        let puts = Locked(0)
        let behavior: Locked<Behavior>
        let key: String

        init(_ key: String, _ behavior: Behavior) {
            self.key = key
            self.behavior = Locked(behavior)
            destination = Locked(Self.preStage(key, phone: "old", lock: 3))
        }

        static func preStage(_ key: String, phone: String, lock: Int) -> [String: Any] {
            var json: [String: Any] = ["id": "8", "displayName": "X", "siteId": "-1", "supportPhoneNumber": phone, "versionLock": lock, "profileUuid": "U"]
            if key == "mobiledeviceprestages" {
                json["names"] = ["assignNamesUsing": "List of Names", "prestageDeviceNames": [["deviceName": "One", "id": "\(lock)", "used": true]]] as [String: Any]
            }
            return json
        }

        func gateway() -> FakeGateway {
            let list = "/pro/v3/" + (key == "computerprestages" ? "computer-prestages" : "mobile-device-prestages")
            return FakeGateway { [self] env, method, path, body in
                let isSource = env == "src"
                if method == "GET", path == list {
                    return .init(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "8", "displayName": "X"]]]))
                }
                guard path == list + "/8" else { return nil }
                if method == "GET" {
                    if isSource { return .init(status: 200, data: MockHTTP.json(Self.preStage(key, phone: "new", lock: 9))) }
                    if puts.value > 0, !behavior.value.readable { return .init(status: 403) }
                    return .init(status: 200, data: MockHTTP.json(destination.value))
                }
                guard method == "PUT", let body, let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
                puts.withLock { $0 += 1 }
                guard json["versionLock"] as? Int == destination.value["versionLock"] as? Int else { return .init(status: 409) }
                if behavior.value.saves {
                    destination.withLock {
                        $0 = json
                        $0["id"] = "8"; $0["profileUuid"] = "U"; $0["versionLock"] = 4
                    }
                }
                return .init(status: behavior.value.answer, data: Data("{}".utf8))
            }
        }
    }

    private func run(_ key: String, _ behavior: Behavior) async throws -> (Tenants, RunReportEntry, RunReport) {
        let tenants = Tenants(key, behavior)
        let gateway = tenants.gateway()
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal()).migrate(typeKeys: [key])
        return (tenants, try #require(report.entries.first), report)
    }

    @Test("Saved although Jamf answered with an error: updated, with a note, sent once",
          arguments: ["computerprestages", "mobiledeviceprestages"], [500, 502, 504])
    func saved(key: String, answer: Int) async throws {
        let (tenants, entry, report) = try await run(key, Behavior(answer: answer))
        #expect(entry.status == .updated(destId: "8"))
        #expect(entry.warnings.contains { $0.hasPrefix("Jamf answered HTTP \(answer), but the update was saved") })
        #expect(tenants.puts.value == 1, "a repeat would fail on the version lock")
        #expect(report.retryableFailures.isEmpty)
        if key == "mobiledeviceprestages" {
            #expect(ProTransformer.deviceNames(in: tenants.destination.value) == [.init(name: "One", id: "3", used: true)])
        }
    }

    @Test("Not saved: failed, with Jamf's error", arguments: ["computerprestages", "mobiledeviceprestages"])
    func notSaved(key: String) async throws {
        let (tenants, entry, _) = try await run(key, Behavior(saves: false))
        guard case .failed(let reason) = entry.status else { Issue.record("\(entry.status)"); return }
        #expect(reason.contains("500") && reason.contains("isn’t the same as planned (supportPhoneNumber)"))
        #expect(tenants.puts.value == 1)
    }

    @Test("Can't be read back: not confirmed, and it may have been saved", arguments: ["computerprestages", "mobiledeviceprestages"])
    func unreadable(key: String) async throws {
        let (_, entry, report) = try await run(key, Behavior(readable: false))
        guard case .notConfirmed(let reason) = entry.status else { Issue.record("\(entry.status)"); return }
        #expect(reason.contains("may have been saved"))
        #expect(report.retryableFailures.count == 1)
        let outcome = await AppState.runOutcome(report, mode: .copy)
        #expect(outcome.isProblem && outcome.text == "Run finished with 1 object not confirmed. Resume Run checks again.")
        let file = RunReportFile(report: report, mode: .copy, sourceName: "A", destinationName: "B",
                                 started: Date(), finished: Date(), wasStopped: false)
        #expect(file.text.contains("## Not Confirmed") && file.text.contains("Failed 0 · Not confirmed 1"))
        #expect(!file.text.contains("## Failed"))
    }

    @Test("Resume Run checks a not confirmed update again", arguments: [true, false])
    func resume(saves: Bool) async throws {
        let tenants = Tenants("computerprestages", Behavior(saves: saves, readable: false))
        let gateway = tenants.gateway()
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest).plan(typeKeys: ["computerprestages"])
        let first = await engine.run(plan, including: plan.runnableIds)
        #expect(first.entries.first?.status.isNotConfirmed == true)

        tenants.behavior.value = Behavior(answer: 200)
        let second = await engine.run(plan, including: plan.runnableIds)
        #expect(second.stopReason == nil)
        #expect(second.entries.first?.status == .updated(destId: "8"))
        // saved the first time: not sent again
        #expect(tenants.puts.value == (saves ? 1 : 2))
    }

    @Test("Resume Run stops when a not confirmed PreStage is neither as before nor as planned")
    func resumeAfterAnotherChange() async throws {
        let tenants = Tenants("computerprestages", Behavior(saves: false, readable: false))
        let gateway = tenants.gateway()
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal())
        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest).plan(typeKeys: ["computerprestages"])
        _ = await engine.run(plan, including: plan.runnableIds)
        tenants.destination.value = Tenants.preStage("computerprestages", phone: "someone else’s", lock: 5)
        tenants.behavior.value = Behavior(answer: 200)
        let second = await engine.run(plan, including: plan.runnableIds)
        #expect(second.stopReason?.contains("changed on the destination since Preview") == true)
        #expect(tenants.puts.value == 1, "nothing written")
    }

    @Test("Another type's PUT is still repeated after a server error, and not read back")
    func otherTypes() async throws {
        let puts = Locked(0)
        let gateway = FakeGateway { env, method, path, _ in
            if path == "/pro/v1/buildings" { return .init(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "8", "name": "HQ"]]])) }
            guard path == "/pro/v1/buildings/8" else { return nil }
            if method == "PUT" { return .init(status: puts.withLock { $0 += 1; return $0 } == 1 ? 500 : 200, data: Data("{}".utf8)) }
            return .init(status: 200, data: MockHTTP.json(["id": "8", "name": "HQ", "city": env == "src" ? "Ghent" : "Bruges"]))
        }
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal()).migrate(typeKeys: ["buildings"])
        #expect(report.entries.first?.status == .updated(destId: "8"))
        #expect(report.entries.first?.warnings.isEmpty == true)
        #expect(puts.value == 2)
    }

    @Test("A refusal that repeats the admin password keeps it out of the reason, the report and the export")
    func adminPasswordStaysHidden() async throws {
        let secret = "Admin-Example-7"
        func preStage(_ phone: String) -> [String: Any] {
            ["id": "8", "displayName": "X", "siteId": "-1", "supportPhoneNumber": phone, "versionLock": 1,
             "accountSettings": ["id": "4", "versionLock": 1, "localAdminAccountEnabled": true, "adminUsername": "it"] as [String: Any]]
        }
        let source = MockHTTP.json(preStage("new")), destination = MockHTTP.json(preStage("old"))
        let gateway = FakeGateway { env, method, path, _ in
            if path == "/pro/v3/computer-prestages" { return .init(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "8", "displayName": "X"]]])) }
            guard path == "/pro/v3/computer-prestages/8" else { return nil }
            if method == "PUT" {
                return .init(status: 400, data: MockHTTP.json(["httpStatus": 400, "errors": [["code": "INVALID", "field": "adminPassword", "description": "Bad value \(secret)"]]]))
            }
            return .init(status: 200, data: env == "src" ? source : destination)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "PreStage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal(),
                                           export: ExportWriter(root: folder), secrets: ["prestageadmin": secret])
            .migrate(typeKeys: ["computerprestages"])
        let sent = try #require(gateway.writes(to: "dst").first?.body)
        #expect(String(decoding: sent, as: UTF8.self).contains(secret))
        guard case .failed(let reason) = report.entries.first?.status else { Issue.record("\(report.entries)"); return }
        #expect(!reason.contains(secret))
        #expect(!String(decoding: try JSONEncoder().encode(report), as: UTF8.self).contains(secret))
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).filter { !$0.hasDirectoryPath }
        #expect(files.count == 2)
        for file in files { #expect(!(try String(contentsOf: file, encoding: .utf8)).contains(secret)) }
    }

    @MainActor @Test("Failed and not confirmed rows are both counted and explained")
    func mixedWording() {
        func entry(_ id: String, _ status: ObjectStatus) -> RunReportEntry {
            RunReportEntry(type: "computerprestages", objectId: id, objectName: id, status: status)
        }
        var report = RunReport()
        report.entries = [entry("1", .failed(reason: "f")), entry("2", .notConfirmed(reason: "n")), entry("3", .blocked(reason: "b"))]
        #expect(AppState.runOutcome(report, mode: .copy).text == "Run finished with 1 object not written and 1 not confirmed. Resume Run retries them.")
        #expect(NotDoneRow.blockedNote(report)?.hasSuffix("only the failed and not confirmed ones.") == true)
        #expect(NotDoneRow.heading(.copy, report) == "Not Written or Not Confirmed")
        #expect(ReportSummary.summary(for: report.entries) == "1 blocked, 1 failed, 1 not confirmed")
    }

    @Test("A clear refusal stays a failure without a read back")
    func refused() async throws {
        let (tenants, entry, _) = try await run("computerprestages", Behavior(saves: false, answer: 400))
        guard case .failed(let reason) = entry.status else { Issue.record("\(entry.status)"); return }
        #expect(!reason.contains("read back"))
        #expect(tenants.puts.value == 1)
    }

    @Test("Only a server error or a dropped connection may have been saved")
    func mayHaveBeenSaved() {
        func error(_ kind: JamfPlatform.APIError.Kind) -> JamfPlatform.APIError { JamfPlatform.APIError(kind) }
        #expect(MigrationEngine.mayHaveBeenSaved(error(.status(503, body: nil, text: nil, method: "PUT", path: "p"))))
        #expect(MigrationEngine.mayHaveBeenSaved(error(.transport(method: "PUT", path: "p", code: .networkConnectionLost, message: ""))))
        #expect(!MigrationEngine.mayHaveBeenSaved(error(.transport(method: "PUT", path: "p", code: .notConnectedToInternet, message: ""))))
        #expect(!MigrationEngine.mayHaveBeenSaved(error(.status(409, body: nil, text: nil, method: "PUT", path: "p"))))
        #expect(!MigrationEngine.mayHaveBeenSaved(error(.signIn(status: 500, body: nil, text: nil))))
    }

    @Test("A connection error only counts as not saved when the update certainly never reached Jamf")
    func neverReached() {
        func mayBeSaved(_ code: URLError.Code, path: String = "pro/v3/computer-prestages/8") -> Bool {
            MigrationEngine.mayHaveBeenSaved(JamfPlatform.APIError(.transport(method: "PUT", path: path, code: code, message: "")))
        }
        for code: URLError.Code in [.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
                                    .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                                    .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired,
                                    .appTransportSecurityRequiresSecureConnection, .badURL, .unsupportedURL] {
            #expect(!mayBeSaved(code), "\(code)")
        }
        // these can happen after the update was sent
        for code: URLError.Code in [.timedOut, .networkConnectionLost, .cancelled, .secureConnectionFailed, .badServerResponse, .unknown] {
            #expect(mayBeSaved(code), "\(code)")
        }
        // the sign-in got no answer: the update was refused or never sent
        #expect(!mayBeSaved(.timedOut, path: "/auth/token"))
        #expect(!mayBeSaved(.networkConnectionLost, path: "/api/v1/oauth/token?x=1"))
    }

    @Test("The note says when a password couldn't be checked, never the password")
    func passwordNote() {
        let error = JamfPlatform.APIError(.status(500, body: nil, text: nil, method: "PUT", path: "p"))
        let note = MigrationEngine.savedDespiteError(error, body: Data(#"{"adminPassword":"Example-7"}"#.utf8))
        #expect(note.contains("couldn’t be checked") && !note.contains("Example-7"))
        #expect(!MigrationEngine.savedDespiteError(error, body: Data("{}".utf8)).contains("password"))
    }

    @Test("A journal with a not confirmed update can be read back")
    func journalKeepsIt() throws {
        let status = ObjectStatus.notConfirmed(reason: "r")
        #expect(try JSONDecoder().decode(ObjectStatus.self, from: JSONEncoder().encode(status)) == status)
        #expect(!status.isDone && status.destId == nil)
    }
}

//
//  ReviewFixTests.swift
//  JamfMigratorTests
//
//  The 1.2.0 review's findings: Stop and the waits before a retry (1–4),
//  Settings › Secrets saving only a change (5), icon redirects (6), Run and
//  Verify saying why they didn't start (7), a stale mapping load (8), and
//  tests that leave no preferences behind (10). Finding 9 is in
//  RegressionTests (changedMappingsTurnRunOff).
//

import Foundation
import JTKit
import JTKitTestSupport
import Testing
@testable import JamfMigrator

/// A server for both tenants on one mocked session, told apart by the
/// X-Environment-Id header ("src", "dst"); a GET it doesn't answer is an
/// empty list. Every request is noted.
final class TwoTenantServer: @unchecked Sendable {
    let requests = Locked<[(env: String, method: String, path: String, body: Data?)]>([])
    let session: URLSession

    init(_ handler: @escaping @Sendable (_ env: String, _ method: String, _ path: String, _ body: Data?) -> MockHTTP.Reply?) {
        let requests = requests
        session = MockHTTP.session { request in
            let path = request.url?.path ?? ""
            if path == "/auth/token" { return MockHTTP.tokenJSON() }
            let env = switch request.value(forHTTPHeaderField: "X-Environment-Id") {
            case TestEnvironment.source?: "src"
            case TestEnvironment.destination?: "dst"
            default: ""
            }
            let method = request.httpMethod ?? ""
            requests.withLock { $0.append((env, method, path, request.bodyData)) }
            if let reply = handler(env, method, path, request.bodyData) { return reply }
            if method == "GET" {
                return MockHTTP.Reply(status: 200, data: FakeGateway.emptyList(at: path)
                                      ?? (path.hasPrefix("/proclassic/") ? Data("{}".utf8) : Data(#"{"totalCount":0,"results":[]}"#.utf8)))
            }
            return MockHTTP.Reply(status: 404)
        }
    }

    /// A client that really waits before a retry, shown in `waits`.
    func waitingClient(_ environment: String, waits: RequestWaits) -> JamfPlatform.Client {
        let recorder = RequestRecorder(session: session, log: nil, service: "Jamf Platform API", waits: waits)
        let tokens = JamfPlatform.TokenProvider(tokenURL: JamfRegion.us.gatewayURL.appending(path: "auth/token"),
                                                method: .apiClient(clientID: "id"), secret: { "secret" }, recorder: recorder)
        // the Environment IDs tests use are UUIDs, so this can't throw
        return try! JamfPlatform.Client(baseURL: JamfRegion.us.gatewayURL, scope: .environment(environment),
                                        tokens: tokens, recorder: recorder)
    }

    func writes(_ env: String) -> [(method: String, path: String, body: Data?)] {
        requests.value.filter { $0.env == env && $0.method != "GET" }.map { ($0.method, $0.path, $0.body) }
    }
}

/// "Jamf asked to wait 50 s": a 429 with Retry-After.
let rateLimited = MockHTTP.Reply(status: 429, headers: ["Retry-After": "50"])

/// A Keychain that can be locked during a test.
private final class LockableKeychain: SecretStore, @unchecked Sendable {
    let isLocked = Locked(false)
    let values = Locked<[String: String]>([:])
    let writes = Locked(0)
    func secret(for account: String) -> String? { values.value[account] }
    func readSecret(for account: String) throws -> String? {
        if isLocked.value { throw SecretStoreError(status: errSecInteractionNotAllowed) }
        return values.value[account]
    }
    func setSecret(_ secret: String?, for account: String) -> Bool {
        writes.withLock { $0 += 1 }
        values.withLock { $0[account] = secret }
        return true
    }
}

@MainActor
final class ReviewFixTests {

    private let suites = Locked<[String]>([])

    deinit {
        for name in suites.value { RegressionTests.removeDefaults(named: name) }
    }

    private func waitUntil(_ condition: () -> Bool, timeout: Duration = .seconds(30),
                           _ what: String = "Timed out") async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            guard clock.now < deadline else {
                Issue.record(Comment(rawValue: what))
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// An app whose two tenants (Platform API, source and destination) are
    /// answered by `server`, with the app's own tenant store: its clients
    /// really wait before a retry, in `tenantStore.waits`.
    private func app(_ server: TwoTenantServer, serviceSecrets: any SecretStore = InMemorySecretStore()) throws -> AppState {
        let name = "jamfmigrator-review-\(UUID().uuidString)"
        suites.withLock { $0.append(name) }
        let defaults = UserDefaults(suiteName: name)!
        let mode = DemoMode(key: "demoMode", defaults: defaults, arguments: ["app", "-JTKitSandbox", "YES"])
        let secrets = InMemorySecretStore()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Review-\(UUID().uuidString)")
        let store = TenantStore(directory: directory, secrets: secrets, log: nil, session: server.session, demo: mode,
                                storage: InMemoryConnectionStorage<Tenant>(), savedTenantGuard: nil)
        let source = Tenant(connection: Connection(name: "A", service: .jamfPlatform, region: .us,
                                                   environmentID: TestEnvironment.source, clientID: "a"))
        let dest = Tenant(connection: Connection(name: "B", service: .jamfPlatform, region: .us,
                                                 environmentID: TestEnvironment.destination, clientID: "b"))
        try store.connections.save(source, secrets: [.main: "secret-a"])
        try store.connections.save(dest, secrets: [.main: "secret-b"])
        let app = AppState(tenantStore: store, secretStore: serviceSecrets, demo: mode, defaults: defaults)
        app.sourceTenantID = source.id
        app.destTenantID = dest.id
        return app
    }

    // MARK: Finding 1 (and 10: a real wait)

    @Test("Stop ends the app's real wait, stays clickable, and ends a wait that begins after it")
    func stopEndsWaitsThatBeginLater() async throws {
        let server = TwoTenantServer { env, method, path, _ in
            env == "dst" && method == "GET" && path == "/pro/v1/categories" ? rateLimited : nil
        }
        let app = try app(server)
        let client = app.tenantStore.client(for: try #require(app.destTenant))
        app.isRunning = true
        defer { app.isRunning = false }

        let firstDone = Locked(false)
        let first = Task { _ = try? await client.send(.get, "pro/v1/categories"); firstDone.withLock { $0 = true } }
        try await waitUntil({ !app.tenantStore.waits.current.isEmpty }, timeout: .seconds(10), "The first request didn't wait")
        #expect(app.tenantStore.waits.statusText == "Jamf asked to wait 50 s")

        app.cancel()
        #expect(app.isStopping)
        #expect(app.canStop, "Stop is off while the run stops")
        try await waitUntil({ firstDone.value }, timeout: .seconds(5), "Stop didn't end the wait")

        // the object being written retries after Stop: its wait ends at once
        let secondDone = Locked(false)
        let second = Task { _ = try? await client.send(.get, "pro/v1/categories"); secondDone.withLock { $0 = true } }
        try await waitUntil({ secondDone.value }, timeout: .seconds(5), "A wait that began after Stop wasn't ended")
        #expect(app.tenantStore.waits.current.isEmpty)
        first.cancel()
        second.cancel()
    }

    // MARK: Finding 2

    @Test("Stop tells the engine before it ends the waits: the next object isn't written")
    func stopTellsTheEngineFirst() async throws {
        let server = TwoTenantServer { env, method, path, body in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 2, "results": [
                    ["id": "5", "name": "Alpha"], ["id": "6", "name": "Beta"]]]))
            case ("src", "GET", "/pro/v1/categories/5"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "5", "name": "Alpha", "priority": 9]))
            case ("src", "GET", "/pro/v1/categories/6"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "6", "name": "Beta", "priority": 9]))
            case ("dst", "POST", "/pro/v1/categories"):
                let name = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["name"] as? String
                return name == "Alpha" ? rateLimited : MockHTTP.Reply(status: 201, data: MockHTTP.json(["id": "77"]))
            default:
                return nil
            }
        }
        let app = try app(server)
        app.selectedTypeKeys = ["categories"]
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.canRun)
        #expect(app.run())
        try await waitUntil({ !app.tenantStore.waits.current.isEmpty }, timeout: .seconds(10), "Alpha's write didn't wait")
        app.cancel()
        try await waitUntil({ !app.isRunning }, timeout: .seconds(10), "The run didn't stop")

        let posts = server.writes("dst").compactMap { $0.body }
            .compactMap { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["name"] as? String }
        #expect(posts == ["Alpha"], "Stop wrote another object after the current one: \(posts)")
        let entries = app.report?.entries ?? []
        #expect(entries.map(\.objectName) == ["Alpha"])
        #expect(entries.first?.status == .failed(reason: MigrationEngine.stoppedDuringWait))
    }

    @Test("Stop's order: the waits end only once every engine knows it stopped")
    func stopOrder() async {
        let steps = Locked<[String]>([])
        await AppState.stop(cancelEngines: {
            // an engine busy for a moment before it takes the Stop
            try? await Task.sleep(for: .milliseconds(100))
            steps.withLock { $0.append("engines") }
        }, endWaits: {
            steps.withLock { $0.append("waits") }
        })
        #expect(steps.value == ["engines", "waits"])
    }

    // MARK: Finding 3

    @Test("Delete mode: Stop during a wait says so, not a raw CancellationError")
    func deleteStoppedDuringAWait() async throws {
        let server = TwoTenantServer { env, method, path, _ in
            switch (env, method, path) {
            case ("dst", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "5", "name": "Tools"]]]))
            case ("dst", "DELETE", "/pro/v1/categories/5"):
                return rateLimited
            default:
                return nil
            }
        }
        let waits = RequestWaits()
        let client = server.waitingClient(TestEnvironment.destination, waits: waits)
        let plan = await MigrationPlanner(source: client, dest: client).planDeletion(typeKeys: ["categories"])
        let engine = DeleteEngine(client: client, journal: makeJournal(mode: .delete))
        let run = Task { await engine.run(plan, including: plan.runnableIds) }
        try await waitUntil({ !waits.current.isEmpty }, timeout: .seconds(10), "The delete didn't wait")
        await engine.cancel()
        waits.cancelAll()
        let report = await run.value
        #expect(report.entries.map(\.objectName) == ["Tools"])
        #expect(report.entries.first?.status == .failed(reason: DeleteEngine.stoppedDuringWait))
    }

    // MARK: Finding 4

    @Test("A benchmark Replace stopped during the recreate's wait still says it was deleted")
    func benchmarkReplaceStoppedDuringTheRecreate() async throws {
        let server = TwoTenantServer { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C1", "title": "CIS Level 1"]]]))
            case ("src", "GET", "/compliance-benchmarks/v1/benchmarks/C1"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(
                    ["id": "C1", "title": "CIS Level 1", "baselineId": "cis-l1", "rules": [["id": "r1", "enabled": true]]]))
            case ("dst", "GET", "/compliance-benchmarks/v1/benchmarks"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["benchmarks": [["id": "C9", "title": "CIS Level 1"]]]))
            case ("dst", "DELETE", "/compliance-benchmarks/v1/benchmarks/C9"):
                return MockHTTP.Reply(status: 204)
            case ("dst", "POST", "/compliance-benchmarks/v1/benchmarks"):
                return rateLimited
            default:
                return nil
            }
        }
        let waits = RequestWaits()
        let source = JamfPlatform.Client.fake(environmentId: TestEnvironment.source, session: server.session)
        let dest = server.waitingClient(TestEnvironment.destination, waits: waits)
        let engine = MigrationEngine(source: source, dest: dest, journal: makeJournal())
        let run = Task { await engine.migrate(typeKeys: ["compliancebenchmarks"]) }
        try await waitUntil({ !waits.current.isEmpty }, timeout: .seconds(10), "The recreate didn't wait")
        await engine.cancel()
        waits.cancelAll()
        let report = await run.value
        guard case .failed(let reason)? = report.entries.first?.status else {
            Issue.record("expected .failed, got \(String(describing: report.entries.first?.status))")
            return
        }
        #expect(reason.hasPrefix("Deleted on the destination"), "\(reason)")
    }

    // MARK: Finding 5

    @Test("Settings › Secrets saves only a changed value: opening the tab writes nothing")
    func secretsSaveOnlyAChange() throws {
        let keychain = LockableKeychain()
        keychain.values.withLock { $0["service-ldap"] = "hunter2" }
        let app = try app(TwoTenantServer { _, _, _, _ in nil }, serviceSecrets: keychain)
        var stored: String? = try app.serviceSecret("ldap")
        #expect(app.saveServiceSecretIfChanged("hunter2", for: "ldap", stored: &stored) == nil)
        #expect(keychain.writes.value == 0, "Showing the stored value saved it")
        #expect(app.saveServiceSecretIfChanged("hunter3", for: "ldap", stored: &stored) == true)
        #expect(keychain.writes.value == 1 && stored == "hunter3")
        // a value that couldn't be read is saved once something is typed
        var unread: String? = nil
        #expect(app.saveServiceSecretIfChanged("", for: "bind", stored: &unread) == nil)
        #expect(app.saveServiceSecretIfChanged("s3cret", for: "bind", stored: &unread) == true)
    }

    // MARK: Finding 6

    @Test("An icon whose address redirects over https, also to another host, is downloaded; http is refused")
    func iconRedirects() async throws {
        let session = MockHTTP.session { request in
            switch request.url?.absoluteString {
            case "https://icons.example.test/icon/hash_1":
                return MockHTTP.Reply(status: 302, headers: ["Location": "https://cdn.example.test/icon/1.png"])
            case "https://cdn.example.test/icon/1.png":
                return MockHTTP.Reply(status: 200, data: Data("PNG".utf8))
            case "https://icons.example.test/icon/hash_2":
                return MockHTTP.Reply(status: 302, headers: ["Location": "http://cdn.example.test/icon/2.png"])
            case "https://icons.example.test/icon/loop":
                return MockHTTP.Reply(status: 302, headers: ["Location": "https://icons.example.test/icon/loop"])
            default:
                return MockHTTP.Reply(status: 404)
            }
        }
        let recorder = RequestRecorder(session: session, log: nil)
        let data = try await IconMigrator.download(URL(string: "https://icons.example.test/icon/hash_1")!, recorder: recorder)
        #expect(String(decoding: data, as: UTF8.self) == "PNG")
        await #expect(throws: (any Error).self) {
            _ = try await IconMigrator.download(URL(string: "https://icons.example.test/icon/hash_2")!, recorder: recorder)
        }
        await #expect(throws: (any Error).self) {
            _ = try await IconMigrator.download(URL(string: "https://icons.example.test/icon/loop")!, recorder: recorder)
        }
    }

    // MARK: Finding 7

    @Test("Run and Verify say they didn't start when Settings › Secrets can't be read")
    func runAndVerifyReportAKeychainError() async throws {
        let server = TwoTenantServer { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "5", "name": "Tools"]]]))
            case ("src", "GET", "/pro/v1/categories/5"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "5", "name": "Tools", "priority": 9]))
            default:
                return nil
            }
        }
        let keychain = LockableKeychain()
        let app = try app(server, serviceSecrets: keychain)
        app.selectedTypeKeys = ["categories"]
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.canRun)
        keychain.isLocked.withLock { $0 = true }
        #expect(app.run() == false, "Run says it started")
        #expect(!app.isRunning)
        #expect(app.lastError?.message.contains("Keychain couldn’t be read") == true, "\(app.lastError?.message ?? "")")
        app.lastError = nil
        #expect(app.verify() == false, "Verify says it started")
        #expect(!app.isVerifying && app.lastError != nil)
        #expect(server.writes("dst").isEmpty)
    }

    // MARK: Finding 8

    @Test("A mapping load for tenants changed since is dropped, not applied to the new pair")
    func staleMappingLoadIsDropped() async throws {
        let name = "jamfmigrator-review-\(UUID().uuidString)"
        suites.withLock { $0.append(name) }
        let defaults = UserDefaults(suiteName: name)!
        let mode = DemoMode(key: "demoMode", defaults: defaults, arguments: ["app", "-JTKitSandbox", "YES", "-JTKitDemo", "YES"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Review-\(UUID().uuidString)")
        let store = TenantStore(directory: directory, secrets: InMemorySecretStore(), log: nil, demo: mode,
                                storage: InMemoryConnectionStorage<Tenant>())
        let app = AppState(tenantStore: store, secretStore: InMemorySecretStore(), demo: mode, defaults: defaults)
        #expect(app.demo.isOn)

        app.loadMappingCandidates()
        // the Connection menu, while Prepare loads: another source
        app.sourceDemo.selectedID = Connection.demoJamfProDestination.id
        try await waitUntil { !app.isLoadingMappings }
        #expect(app.mappings.adeInstances.isEmpty, "The old pair's proposal became the new pair's: \(app.mappings.adeInstances)")

        // a load for the pair as it is now still applies
        app.sourceDemo.selectedID = Connection.demoJamfProSource.id
        app.loadMappingCandidates()
        try await waitUntil { !app.isLoadingMappings }
        #expect(app.mappings.adeInstances == ["1": "4"])
    }

    // MARK: Finding 10

    @Test("A test's preference suite is removed when the test ends")
    func preferenceSuitesAreRemoved() {
        let name = "jamfmigrator-review-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(true, forKey: "check")
        #expect(UserDefaults.standard.persistentDomain(forName: name)?["check"] as? Bool == true)
        RegressionTests.removeDefaults(named: name)
        #expect((UserDefaults.standard.persistentDomain(forName: name) ?? [:]).isEmpty)
        #expect(UserDefaults(suiteName: name)?.object(forKey: "check") == nil)
    }
}

/// Jamf Pro 11.34.x and 11.35.x drop the Self Service notification settings
/// of a policy or macOS profile on save (decided by Jordy on 2026-11-02,
/// widened to 11.35 on 2026-11-16): Preview and the run report say so once,
/// only when the source has notifications turned on, and only for such a
/// destination. With notifications off, the fields count as absent when
/// compared (decided by Jordy on 2026-11-16).
struct SelfServiceNotificationWarningTests {

    /// Turned on: true, or a subject or message. Jamf's defaults: false,
    /// type "Self Service", nothing else.
    private static func profile(_ selfService: String) -> String {
        "<os_x_configuration_profile><general><id>3</id><name>Wi-Fi</name><uuid>SRC-UUID</uuid></general>"
            + "<self_service>\(selfService)</self_service><payloads>PayloadUUID SRC-UUID</payloads></os_x_configuration_profile>"
    }

    private static func policy(_ selfService: String) -> String {
        "<policy><general><id>8</id><name>Install Notes</name><enabled>false</enabled></general>"
            + "<scope><all_computers>false</all_computers></scope>"
            + "<self_service><use_for_self_service>true</use_for_self_service>\(selfService)</self_service></policy>"
    }

    private static let profileOn = profile("<notification>true</notification><notification>Self Service</notification>")
    private static let profileWorded = profile("<notification>false</notification><notification>Self Service</notification><notification_subject>Wi-Fi</notification_subject>")
    private static let profileDefaults = profile("<notification>false</notification><notification>Self Service</notification><notification_subject/><notification_message/>")
    private static let policyOn = policy("<notification>true</notification><notification_type>Self Service</notification_type>")
    private static let policyWorded = policy("<notification>false</notification><notification_type>Self Service</notification_type><notification_message>Notes is installed</notification_message>")
    private static let policyDefaults = policy("<notification>false</notification><notification_type>Self Service</notification_type>")

    private enum Kind { case profile, policy }

    private func gateway(_ kind: Kind, _ xml: String) -> FakeGateway {
        FakeGateway { env, method, path, _ in
            switch (kind, env, method, path) {
            case (.profile, "src", "GET", "/proclassic/osxconfigurationprofiles"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["os_x_configuration_profiles": [["id": 3, "name": "Wi-Fi"]]]))
            case (.profile, "src", "GET", "/proclassic/osxconfigurationprofiles/id/3"),
                 (.policy, "src", "GET", "/proclassic/policies/id/8"):
                return MockHTTP.Reply(status: 200, data: Data(xml.utf8))
            case (.policy, "src", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 8, "name": "Install Notes"]]]))
            case (.profile, "dst", "POST", "/proclassic/osxconfigurationprofiles/id/0"):
                return MockHTTP.Reply(status: 201, data: Data("<os_x_configuration_profile><id>13</id></os_x_configuration_profile>".utf8))
            case (.policy, "dst", "POST", "/proclassic/policies/id/0"):
                return MockHTTP.Reply(status: 201, data: Data("<policy><id>18</id></policy>".utf8))
            default:
                return nil
            }
        }
    }

    private let warning = ClassicTransformer.selfServiceNotificationsWarning

    private func typeKey(_ kind: Kind) -> String { kind == .profile ? "osxconfigurationprofiles" : "policies" }

    @Test("Notifications on, to an 11.34.x or 11.35.x destination: one warning on the row and in the run report, for a policy and a profile")
    func warnsWhenNotificationsAreOn() async throws {
        let cases: [(Kind, String)] = [(.profile, Self.profileOn), (.profile, Self.profileWorded),
                                       (.policy, Self.policyOn), (.policy, Self.policyWorded)]
        for (kind, xml) in cases {
            for version in ["11.34.0-t1793383479089", "11.34.0-b.1.t1791987365570", "11.34.2", "11.35.0-b.1.t1794410213471"] {
                let gateway = gateway(kind, xml)
                let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest, destinationVersion: version)
                    .plan(typeKeys: [typeKey(kind)])
                let entry = try #require(plan.entries.first { $0.typeKey == typeKey(kind) })
                #expect(entry.warnings.filter { $0 == warning }.count == 1, "\(kind) \(version): \(entry.warnings)")

                let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal(),
                                                   destinationVersion: version)
                    .run(plan, including: plan.runnableIds)
                #expect(report.entries.first?.warnings.filter { $0 == warning }.count == 1,
                        "\(kind) \(version): \(report.entries.first?.status as Any) \(report.entries.first?.warnings ?? [])")
            }
        }
    }

    @Test("Jamf's defaults (notifications off), another version or an unknown one: no warning, for a policy and a profile")
    func noWarningOtherwise() async throws {
        let cases: [(Kind, String, String?)] = [
            (.profile, Self.profileDefaults, "11.34.0-t1793383479089"), (.policy, Self.policyDefaults, "11.34.0-t1793383479089"),
            (.profile, Self.profileOn, "11.33.3-t1793127642444"), (.policy, Self.policyOn, "11.36.0"),
            (.profile, Self.profileOn, nil), (.policy, Self.policyOn, nil),
        ]
        for (kind, xml, version) in cases {
            let gateway = gateway(kind, xml)
            let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest, destinationVersion: version)
                .plan(typeKeys: [typeKey(kind)])
            let entry = try #require(plan.entries.first { $0.typeKey == typeKey(kind) })
            #expect(!entry.warnings.contains(warning), "\(kind) \(String(describing: version)): \(entry.warnings)")
        }
    }

    /// The source against a same-named destination object: Preview's change.
    private func change(_ kind: Kind, source: String, destination: String) async throws -> PlannedChange {
        let (list, root) = kind == .profile ? ("/proclassic/osxconfigurationprofiles", "os_x_configuration_profiles")
                                            : ("/proclassic/policies", "policies")
        let name = kind == .profile ? "Wi-Fi" : "Install Notes"
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", list):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json([root: [["id": kind == .profile ? 3 : 8, "name": name]]]))
            case ("dst", "GET", list):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json([root: [["id": 23, "name": name]]]))
            case ("src", "GET", list + "/id/\(kind == .profile ? 3 : 8)"):
                return MockHTTP.Reply(status: 200, data: Data(source.utf8))
            case ("dst", "GET", list + "/id/23"):
                return MockHTTP.Reply(status: 200, data: Data(destination.utf8))
            default:
                return nil
            }
        }
        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest, destinationVersion: "11.35.0-b.1.t1794410213471")
            .plan(typeKeys: [typeKey(kind)])
        return try #require(plan.entries.first { $0.typeKey == typeKey(kind) }).change
    }

    @Test("Notifications off on both sides: Jamf's defaults and missing fields compare as the same, for a policy and a profile")
    func defaultsAndMissingFieldsAreUnchanged() async throws {
        let profileWithout = Self.profile("")
        let profileShown = Self.profile("<self_service_display_name>Wi-Fi</self_service_display_name>")
        let policyWithout = Self.policy("")
        let cases: [(Kind, String, String)] = [
            (.profile, Self.profileDefaults, profileWithout),
            (.profile, Self.profile("<self_service_display_name>Wi-Fi</self_service_display_name><notification>false</notification><notification>Self Service</notification>"), profileShown),
            (.profile, Self.profileDefaults, Self.profile("<notification>false</notification><notification>Self Service</notification>")),
            (.policy, Self.policyDefaults, policyWithout),
            (.policy, policyWithout, Self.policyDefaults),
        ]
        for (kind, source, destination) in cases {
            let change = try await change(kind, source: source, destination: destination)
            guard case .unchanged = change else {
                Issue.record("\(kind): expected Unchanged, got \(change)"); continue
            }
        }
    }

    @Test("Notifications on on one side: the difference still shows, for a policy and a profile")
    func notificationsOnStillDiffer() async throws {
        let cases: [(Kind, String, String)] = [
            (.profile, Self.profileOn, Self.profile("")),
            (.profile, Self.profileWorded, Self.profileDefaults),
            (.profile, Self.profileDefaults, Self.profileOn),
            (.policy, Self.policyOn, Self.policy("")),
            (.policy, Self.policyWorded, Self.policyDefaults),
            (.policy, Self.policy(""), Self.policyOn),
        ]
        for (kind, source, destination) in cases {
            let change = try await change(kind, source: source, destination: destination)
            guard case .update = change else {
                Issue.record("\(kind): expected Update, got \(change)"); continue
            }
        }
    }
}

/// Jamf Pro 11.34 and later accept a policy's Maintenance › Fix Disk
/// Permissions turned on but store it off (confirmed by Jamf on 2026-11-14):
/// Preview and the run report say so once, only when the source has it on and
/// the destination runs 11.34 or later. Turned off, the field counts as absent
/// when compared; turned on, a real difference still shows (decided by Jordy
/// on 2026-11-23).
struct FixDiskPermissionsTests {

    private static func policy(_ maintenance: String) -> String {
        "<policy><general><id>8</id><name>Repair Disk</name><enabled>false</enabled></general>"
            + "<scope><all_computers>false</all_computers></scope>"
            + "<maintenance>\(maintenance)</maintenance></policy>"
    }

    private static let on = policy("<recon>false</recon><permissions>true</permissions><byhost>false</byhost>")
    private static let off = policy("<recon>false</recon><permissions>false</permissions><byhost>false</byhost>")
    private static let without = policy("<recon>false</recon><byhost>false</byhost>")
    private static let onlyOff = policy("<permissions>false</permissions>")
    private static let onAsOne = policy("<recon>false</recon><permissions>1</permissions><byhost>false</byhost>")

    private let warning = ClassicTransformer.fixDiskPermissionsWarning

    private func gateway(_ xml: String) -> FakeGateway {
        FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 8, "name": "Repair Disk"]]]))
            case ("src", "GET", "/proclassic/policies/id/8"):
                return MockHTTP.Reply(status: 200, data: Data(xml.utf8))
            case ("dst", "POST", "/proclassic/policies/id/0"):
                return MockHTTP.Reply(status: 201, data: Data("<policy><id>18</id></policy>".utf8))
            default:
                return nil
            }
        }
    }

    @Test("Versions: 11.34 and later keep it off; earlier ones and an unknown one don't")
    func versions() {
        for version in ["11.34.0-t1793383479089", "11.34.0-b.1.t1791987365570", "11.35.0-b.1.t1794410213471", "11.36.2", "12.0.0"] {
            #expect(ClassicTransformer.dropsFixDiskPermissions(version), "\(version)")
        }
        for version in ["11.33.3-t1793127642444", "11.9.0", "10.50.0", "", "unknown"] {
            #expect(!ClassicTransformer.dropsFixDiskPermissions(version), "\(version)")
        }
        #expect(!ClassicTransformer.dropsFixDiskPermissions(nil))
    }

    @Test("Turned on, to an 11.34 or later destination: one warning on the row and in the run report")
    func warnsWhenOn() async throws {
        for (xml, version) in [(Self.on, "11.34.0-t1793383479089"), (Self.on, "11.35.0-b.1.t1794410213471"),
                               (Self.on, "12.0.0"), (Self.onAsOne, "11.34.0-t1793383479089")] {
            let gateway = gateway(xml)
            let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest, destinationVersion: version)
                .plan(typeKeys: ["policies"])
            let entry = try #require(plan.entries.first { $0.typeKey == "policies" })
            #expect(entry.warnings.filter { $0 == warning }.count == 1, "\(version): \(entry.warnings)")

            let report = await MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal(),
                                               destinationVersion: version)
                .run(plan, including: plan.runnableIds)
            #expect(report.entries.first?.warnings.filter { $0 == warning }.count == 1,
                    "\(version): \(report.entries.first?.status as Any) \(report.entries.first?.warnings ?? [])")
        }
    }

    @Test("Turned off, an earlier version or an unknown one: no warning")
    func noWarningOtherwise() async throws {
        let cases: [(String, String?)] = [
            (Self.off, "11.34.0-t1793383479089"), (Self.without, "11.35.0-b.1.t1794410213471"),
            (Self.on, "11.33.3-t1793127642444"), (Self.on, nil),
        ]
        for (xml, version) in cases {
            let gateway = gateway(xml)
            let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest, destinationVersion: version)
                .plan(typeKeys: ["policies"])
            let entry = try #require(plan.entries.first { $0.typeKey == "policies" })
            #expect(!entry.warnings.contains(warning), "\(String(describing: version)): \(entry.warnings)")
        }
    }

    /// The source against a same-named destination policy: Preview's change.
    private func change(source: String, destination: String) async throws -> PlannedChange {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 8, "name": "Repair Disk"]]]))
            case ("dst", "GET", "/proclassic/policies"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["policies": [["id": 23, "name": "Repair Disk"]]]))
            case ("src", "GET", "/proclassic/policies/id/8"):
                return MockHTTP.Reply(status: 200, data: Data(source.utf8))
            case ("dst", "GET", "/proclassic/policies/id/23"):
                return MockHTTP.Reply(status: 200, data: Data(destination.utf8))
            default:
                return nil
            }
        }
        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest, destinationVersion: "11.34.0-t1793383479089")
            .plan(typeKeys: ["policies"])
        return try #require(plan.entries.first { $0.typeKey == "policies" }).change
    }

    @Test("Off on both sides: off and a missing field compare as the same, also when it's the only maintenance field")
    func offAndMissingAreUnchanged() async throws {
        let cases: [(String, String)] = [
            (Self.off, Self.without), (Self.without, Self.off), (Self.off, Self.off),
            (Self.onlyOff, Self.policy("")), (Self.policy(""), Self.onlyOff),
        ]
        for (source, destination) in cases {
            let change = try await change(source: source, destination: destination)
            guard case .unchanged = change else {
                Issue.record("expected Unchanged, got \(change)"); continue
            }
        }
    }

    @Test("On on one side: the difference still shows")
    func onStillDiffers() async throws {
        let cases: [(String, String)] = [(Self.on, Self.off), (Self.on, Self.without), (Self.off, Self.on),
                                         (Self.onAsOne, Self.without)]
        for (source, destination) in cases {
            let change = try await change(source: source, destination: destination)
            guard case .update = change else {
                Issue.record("expected Update, got \(change)"); continue
            }
        }
    }
}

//
//  TenantStoreTests.swift
//  JamfMigratorTests
//

import Foundation
import JTKit
import JTKitTestSupport
import Testing
@testable import JamfMigrator

@MainActor
struct TenantStoreTests {

    /// tenants.json as JamfMigrator 1.x writes it (the shape of a real file,
    /// with made-up values): gateway tenants, a direct one with a username,
    /// and a direct one with an API client.
    static let existingFile = """
    [
      {
        "clientId" : "client-a",
        "environmentId" : "11111111-2222-3333-4444-555555555555",
        "id" : "AAAAAAAA-0000-0000-0000-000000000001",
        "isProtected" : true,
        "name" : "Tenant A",
        "region" : "us"
      },
      {
        "clientId" : "client-b",
        "environmentId" : "env-b",
        "id" : "AAAAAAAA-0000-0000-0000-000000000002",
        "isProtected" : false,
        "name" : "Tenant B",
        "region" : "eu"
      },
      {
        "clientId" : "client-c",
        "environmentId" : "env-c",
        "id" : "AAAAAAAA-0000-0000-0000-000000000003",
        "isProtected" : false,
        "name" : "Tenant C",
        "region" : "us",
        "serverURL" : "https:\\/\\/direct.example.test",
        "username" : "admin-example"
      },
      {
        "clientId" : "client-d",
        "environmentId" : "",
        "id" : "AAAAAAAA-0000-0000-0000-000000000004",
        "isProtected" : true,
        "name" : "Tenant D",
        "region" : "apac",
        "serverURL" : "https:\\/\\/jamf.example.com"
      }
    ]
    """

    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TenantStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeExistingFile(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("tenants.json")
        try Data(Self.existingFile.utf8).write(to: url)
        return url
    }

    @Test func tenantsSurviveAReload() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let sandbox = Tenant(name: "Tenant A", region: .us, environmentId: "env-a", clientId: "client-a", isProtected: true)
        let demo = Tenant(name: "Tenant B", region: .eu, environmentId: "env-b", clientId: "client-b")

        let store = TenantStore(directory: directory, secrets: InMemorySecretStore())
        try store.connections.save(sandbox)
        try store.connections.save(demo)

        let reloaded = TenantStore(directory: directory, secrets: InMemorySecretStore())
        #expect(reloaded.tenants == [sandbox, demo])
        #expect(reloaded.tenant(id: sandbox.id)?.isProtected == true)
    }

    // MARK: Existing data

    @Test func anExistingFileLoadsAndSavesBackByteForByte() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try writeExistingFile(in: directory)

        let store = TenantStore(directory: directory, secrets: InMemorySecretStore())
        #expect(store.connections.problem == nil)
        #expect(store.tenants.map(\.name) == ["Tenant A", "Tenant B", "Tenant C", "Tenant D"])

        // saving each tenant as the editor would, with nothing changed
        for tenant in store.tenants {
            var edited = tenant
            edited.connection = tenant.connection
            try store.connections.save(edited)
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == Self.existingFile)
        // and the first save left the one-time backup
        #expect(try String(contentsOf: url.appendingPathExtension("backup"), encoding: .utf8) == Self.existingFile)
    }

    @Test func eachKindOfTenantIsTheRightConnection() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try writeExistingFile(in: directory)
        let connections = TenantStore(directory: directory, secrets: InMemorySecretStore()).tenants.map(\.connection)

        #expect(connections[0].service == .jamfPlatform)
        #expect(connections[0].signIn == .apiClient)
        #expect(connections[0].environmentID == "11111111-2222-3333-4444-555555555555")
        #expect(connections[1].region == .eu)
        #expect(connections[2].service == .jamfPro)
        #expect(connections[2].signIn == .usernamePassword)
        #expect(connections[2].username == "admin-example")
        #expect(connections[2].serverURL == "https://direct.example.test")
        #expect(connections[3].service == .jamfPro)
        #expect(connections[3].signIn == .apiClient)
        #expect(connections[3].region == .apac)
    }

    @Test func editingTheConnectionChangesOnlyConnectionFields() {
        var tenant = Tenant(name: "Tenant B", region: .us, environmentId: "env", clientId: "client", isProtected: true)

        // gateway → Jamf Pro server with a username
        var connection = tenant.connection
        connection.service = .jamfPro
        connection.signIn = .usernamePassword
        connection.serverURL = "https://direct.example.test"
        connection.username = "admin"
        tenant.connection = connection
        #expect(tenant.serverURL == "https://direct.example.test")
        #expect(tenant.username == "admin")
        #expect(tenant.isProtected)
        #expect(!tenant.usesGateway)

        // back to an API client drops the username, as the old editor did
        connection.signIn = .apiClient
        tenant.connection = connection
        #expect(tenant.username == nil)

        // back to the gateway
        connection.service = .jamfPlatform
        tenant.connection = connection
        #expect(tenant.usesGateway)
        #expect(tenant.serverURL == nil)
        #expect(tenant.environmentId == "env")
    }

    @Test func aNewJamfProTenantStaysAJamfProTenant() {
        let tenant = Tenant(connection: Connection(name: "New tenant", service: .jamfPro))
        #expect(tenant.serverURL == "https://")
        #expect(!tenant.usesGateway)
        #expect(tenant.connection.service == .jamfPro)
    }

    // MARK: Sign-in kind (nil = API client, "" = username and password not typed yet)

    @Test func choosingUsernameAndPasswordStaysChosenWithAnEmptyUsername() {
        var tenant = Tenant(connection: Connection(name: "New tenant", service: .jamfPro))
        var connection = tenant.connection
        connection.signIn = .usernamePassword
        tenant.connection = connection

        #expect(tenant.username == "")
        #expect(tenant.connection.signIn == .usernamePassword)
        // setting back what was read keeps the choice
        tenant.connection = tenant.connection
        #expect(tenant.connection.signIn == .usernamePassword)
    }

    @Test func switchingBackToAPIClientClearsTheUsername() {
        var tenant = Tenant(connection: Connection(name: "New tenant", service: .jamfPro))
        var connection = tenant.connection
        connection.signIn = .usernamePassword
        tenant.connection = connection
        #expect(tenant.username == "")

        connection.signIn = .apiClient
        tenant.connection = connection
        #expect(tenant.username == nil)
        #expect(tenant.connection.signIn == .apiClient)
    }

    @Test func aSavedTenantWithAnEmptyUsernameLoadsAsAPIClient() throws {
        let json = #"""
        {"clientId":"client-e","environmentId":"","id":"AAAAAAAA-0000-0000-0000-000000000005","isProtected":false,"name":"Tenant E","region":"us","serverURL":"https:\/\/jamf.example.com","username":""}
        """#
        let tenant = try JSONDecoder().decode(Tenant.self, from: Data(json.utf8))
        #expect(tenant.username == nil)
        #expect(tenant.connection.service == .jamfPro)
        #expect(tenant.connection.signIn == .apiClient)
    }

    @Test func aTenantWithAUsernameRoundTripsUnchanged() throws {
        let tenant = Tenant(name: "Tenant C", region: .eu, environmentId: "", clientId: "",
                            serverURL: "https://direct.example.test", username: "admin-example", isProtected: true)
        let decoded = try JSONDecoder().decode(Tenant.self, from: JSONEncoder().encode(tenant))
        #expect(decoded == tenant)

        var edited = tenant
        edited.connection = tenant.connection
        #expect(edited == tenant)
        #expect(edited.connection.signIn == .usernamePassword)
        #expect(edited.connection.username == "admin-example")
    }

    @Test func switchingToTheGatewayStillClearsTheServerURL() {
        var tenant = Tenant(name: "Tenant D", serverURL: "https://jamf.example.com", username: "")
        var connection = tenant.connection
        connection.service = .jamfPlatform
        tenant.connection = connection
        #expect(tenant.serverURL == nil)
        #expect(tenant.usesGateway)
        #expect(tenant.connection.signIn == .apiClient)
    }

    @Test func anEmptyUsernameAndNoUsernameMakeDifferentConnectionKeys() {
        let apiClient = Tenant(name: "Tenant D", serverURL: "https://jamf.example.com")
        var notTyped = apiClient
        notTyped.username = ""
        #expect(AppState.connectionKey(apiClient) != AppState.connectionKey(notTyped))
        // and the signed-in account rule treats both as no account
        #expect(!MigrationPlanner.isSignedIn("", nil))
        #expect(!MigrationPlanner.isSignedIn("", ""))
    }

    @Test func anUnreadableFileIsKeptAndNotOverwritten() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("tenants.json")
        let damaged = #"[{"id":"AAAAAAAA-0000-0000-0000-000000000001","name":"Tenant A"}]"#
        try Data(damaged.utf8).write(to: url)

        let store = TenantStore(directory: directory, secrets: InMemorySecretStore())
        #expect(store.connections.problem != nil)
        #expect(throws: (any Error).self) { try store.connections.save(Tenant(name: "New tenant")) }
        #expect(try String(contentsOf: url, encoding: .utf8) == damaged)
    }

    // MARK: Secrets

    @Test func secretsStayUnderTheTenantIdAndDeletingRemovesThem() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let secrets = InMemorySecretStore()
        let store = TenantStore(directory: directory, secrets: secrets)

        var tenant = Tenant(name: "Tenant A")
        try store.connections.save(tenant, secrets: [.main: "hunter2"])
        #expect(secrets.all == [tenant.id.uuidString: "hunter2"])

        tenant.name = "Golden master"
        try store.connections.save(tenant)
        #expect(store.tenants.count == 1)
        #expect(store.tenants.first?.name == "Golden master")
        #expect(secrets.secret(for: tenant.id.uuidString) == "hunter2")

        try store.connections.delete(id: tenant.id)
        #expect(store.tenants.isEmpty)
        #expect(secrets.all.isEmpty)
    }

    @Test func theKeychainKeepsItsServiceAndAccessibility() {
        let keychain = TenantStore.keychain()
        #expect(keychain.service == "JamfMigrator-tenant")
        #expect(keychain.accessibility == .afterFirstUnlock)
        #expect(keychain.movesItemsFromDataProtectionKeychain)
    }

    @Test func clientWithoutASecretFailsAtTokenTime() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = TenantStore(directory: directory, secrets: InMemorySecretStore())
        let tenant = Tenant(name: "Tenant B", environmentId: TestEnvironment.id, clientId: "client-1")
        try store.connections.save(tenant)

        let client = store.client(for: tenant)
        #expect(client.scope == .environment(TestEnvironment.id))
        await #expect {
            _ = try await client.send(.get, "pro/v1/sites")
        } throws: { error in
            error is MissingSecret && error.localizedDescription.contains("Settings › Connections")
        }
    }

    /// An Environment ID that isn't a UUID still gives the tenant a client;
    /// its first request says what's wrong, and nothing is sent.
    @Test func anInvalidEnvironmentIDFailsAtTheFirstRequest() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sent = Locked(0)
        let session = MockHTTP.session { _ in
            sent.withLock { $0 += 1 }
            return MockHTTP.tokenJSON()
        }

        let store = TenantStore(directory: directory, secrets: InMemorySecretStore(), log: nil, session: session)
        let tenant = Tenant(name: "Tenant B", environmentId: "env-1", clientId: "client-1")
        try store.connections.save(tenant)

        await #expect {
            _ = try await store.client(for: tenant).send(.get, "pro/v1/sites")
        } throws: { error in
            guard let error = error as? JamfPlatform.APIError, case .invalidEnvironmentID("env-1") = error.kind else { return false }
            return error.message().contains("The Environment ID isn’t a UUID (8-4-4-4-12 hexadecimal characters). Copy it from Jamf Account.")
        }
        #expect(sent.value == 0)
    }
}

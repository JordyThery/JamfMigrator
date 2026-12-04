//
//  Release140Tests.swift
//  JamfMigratorTests
//
//  1.4.0: Stop for Preview, the connection check, Verify and Backup
//  (FLOW-002), the last run's results after the run sheet closes
//  (FLOW-004), and the main window's layout (NAV-008).
//

import Foundation
import JTKit
import JTKitTestSupport
import Testing
@testable import JamfMigrator

@MainActor
final class Release140Tests {

    private let scratch = ScratchDefaults()

    /// An app on a fresh sandbox, in demo mode: the two demo tenants.
    private func demoApp() -> AppState {
        let defaults = scratch.make("release140")
        let mode = DemoMode(key: "demoMode", defaults: defaults, arguments: ["app", "-JTKitSandbox", "YES", "-JTKitDemo", "YES"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Release140-\(UUID().uuidString)")
        let store = TenantStore(directory: directory, secrets: InMemorySecretStore(), log: nil, demo: mode,
                                storage: InMemoryConnectionStorage<Tenant>())
        return AppState(tenantStore: store, secretStore: InMemorySecretStore(), demo: mode, defaults: defaults)
    }

    private func waitUntil(_ condition: () -> Bool, timeout: Duration = .seconds(60)) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            guard clock.now < deadline else {
                Issue.record("Timed out")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Long enough for a stopped read to have ended on its own.
    private func settle() async throws {
        try await Task.sleep(for: .seconds(2))
    }

    // MARK: FLOW-002: Stop for the reads

    @Test("Stop ends a Preview at once; its late result and progress are dropped; Preview Again works")
    func stopPreview() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories", "scripts", "policies"]
        app.preview()
        #expect(app.isPlanning)
        app.stopPlanning()
        #expect(!app.isPlanning)
        #expect(app.previewStopped)
        #expect(app.planningStatus.isEmpty)
        #expect(app.canPreview, "Preview can start again at once")
        try await settle()
        #expect(app.plan == nil, "a stopped Preview's plan never shows")
        #expect(app.planningStatus.isEmpty, "a stopped Preview's progress doesn't come back")
        #expect(!app.canRun)

        app.preview()
        #expect(!app.previewStopped, "Preview Again clears the stopped state")
        try await waitUntil { !app.isPlanning }
        #expect(app.plan != nil)
    }

    @Test("Stop ends Clone Tenant's connection check; a stopped check leaves no result")
    func stopConnectionCheck() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        app.runPreflight()
        #expect(app.isPlanning)
        app.stopPlanning()
        #expect(!app.isPlanning)
        #expect(app.connectionCheckStopped)
        #expect(!app.previewStopped, "a stopped connection check isn't a stopped Preview")
        try await settle()
        #expect(app.preflight == nil)

        app.runPreflight()
        #expect(!app.connectionCheckStopped)
        try await waitUntil { !app.isPlanning }
        #expect(app.preflight != nil)
    }

    @Test("Stop ends Verify; no result is shown, and Verify starts again")
    func stopVerify() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        #expect(app.verify())
        #expect(app.isVerifying)
        app.stopVerify()
        #expect(!app.isVerifying)
        #expect(app.verifyStopped)
        try await settle()
        #expect(app.verifyReport == nil, "a stopped Verify's report never shows")

        #expect(app.verify())
        #expect(!app.verifyStopped)
        try await waitUntil { !app.isVerifying }
        #expect(app.verifyReport != nil)
    }

    @Test("A stopped Backup leaves no backup: Wipe's backup gate stays closed")
    func stopBackup() async throws {
        let app = demoApp()
        app.mode = .delete
        app.selectedTypeKeys = ["categories"]
        let name = try #require(app.destTenant?.name)
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.plan != nil)

        app.backup()
        #expect(app.isBackingUp)
        let stoppedRoot = try #require(app.activeBackupRoot)
        app.stopBackup()
        #expect(!app.isBackingUp)
        #expect(app.backupStopped)
        #expect(app.backupResult == nil)
        #expect(!app.wipeGatesPass(typedName: name, backupSkipped: false))
        try await settle()
        #expect(app.backupResult == nil, "the stopped backup's result never counts")
        #expect(!app.wipeGatesPass(typedName: name, backupSkipped: false))
        #expect(!FileManager.default.fileExists(atPath: stoppedRoot.path), "a stopped backup's files stay behind")

        // a complete backup for this Preview opens the gate again
        app.backup()
        #expect(!app.backupStopped)
        try await waitUntil { !app.isBackingUp }
        let result = try #require(app.backupResult)
        defer { try? FileManager.default.removeItem(at: result.root) }
        #expect(app.wipeGatesPass(typedName: name, backupSkipped: false), "\(result.errors)")
    }

    @Test("A backup started right after Stop gets its own folder, which the stopped one never removes")
    func backupAgainAtOnce() async throws {
        let app = demoApp()
        app.mode = .delete
        app.selectedTypeKeys = ["categories"]
        let name = try #require(app.destTenant?.name)
        app.preview()
        try await waitUntil { !app.isPlanning }

        app.backup()
        let stoppedRoot = try #require(app.activeBackupRoot)
        app.stopBackup()
        app.backup()
        let newRoot = try #require(app.activeBackupRoot)
        #expect(newRoot != stoppedRoot, "two backups in the same second share a folder")
        try await waitUntil { !app.isBackingUp }
        try await settle()
        let result = try #require(app.backupResult)
        defer { try? FileManager.default.removeItem(at: result.root) }
        #expect(result.root == newRoot)
        #expect(FileManager.default.fileExists(atPath: newRoot.path), "the stopped backup removed the new one")
        #expect(!FileManager.default.fileExists(atPath: stoppedRoot.path))
        #expect(app.wipeGatesPass(typedName: name, backupSkipped: false))
    }

    @Test("A read doesn't start while another one is going")
    func oneReadAtATime() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        app.preview()
        #expect(!app.verify(), "Verify started during Preview")
        app.backup()
        #expect(!app.isBackingUp, "Backup started during Preview")
        app.stopPlanning()
    }

    @Test("Close in a wizard stops whichever read is going")
    func closeStopsReads() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        app.preview()
        app.stopReading()
        #expect(!app.isReading)
        #expect(app.previewStopped)
        #expect(app.verify())
        app.stopReading()
        #expect(!app.isReading)
        #expect(app.verifyStopped)
        app.stopReading()
        #expect(!app.isReading, "Stop with nothing going does nothing")
    }

    @Test("Stop for a read never touches a run")
    func stopDoesNotStopRuns() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.run())
        app.stopPlanning()
        app.stopReading()
        #expect(app.isRunning, "a run goes on")
        #expect(!app.isStopping)
        try await waitUntil { !app.isRunning }
    }

    @Test("A tenant or mode change drops a read for the old tenants without calling it stopped")
    func tenantChangeDropsReads() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        #expect(app.verify())
        app.mode = .delete
        #expect(!app.isVerifying)
        #expect(!app.verifyStopped)
        try await settle()
        #expect(app.verifyReport == nil, "Verify's report for the old mode never shows")
    }

    // MARK: FLOW-004: the last run's results

    @Test("After a run finishes its plan, its report stays for the same tenants, and nothing can run from it")
    func lastRunResultsStay() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.lastRunResults == nil, "a plan, not results")
        #expect(app.run())
        #expect(app.lastRunResults == nil, "not while it runs")
        try await waitUntil { !app.isRunning }
        #expect(app.plan == nil, "the finished run clears its plan before it counts as ended")
        let results = try #require(app.lastRunResults)
        #expect(!results.entries.isEmpty)
        #expect(!app.canRun)
        #expect(!app.canResume)
        #expect(RunFinishedView.description(results).hasSuffix("Preview again to plan the next run."))
        #expect(RunFinishedView.description(results).contains("created") || RunFinishedView.description(results).contains("updated"))

        // another mode: the results are for other tenants and mode
        app.mode = .delete
        #expect(app.lastRunResults == nil)
    }

    @Test("A new Preview replaces the last run's results")
    func previewClearsResults() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.run())
        try await waitUntil { !app.isRunning }
        #expect(app.lastRunResults != nil)
        app.preview()
        #expect(app.lastRunResults == nil)
        try await waitUntil { !app.isPlanning }
        #expect(app.lastRunResults == nil)
    }

    @Test("Run Finished's counts are the run sheet's per-type counts, for the whole run")
    func resultCounts() {
        var report = RunReport()
        report.entries = [
            RunReportEntry(type: "categories", objectId: "1", objectName: "A", status: .created(destId: "9")),
            RunReportEntry(type: "categories", objectId: "2", objectName: "B", status: .created(destId: "9")),
            RunReportEntry(type: "scripts", objectId: "3", objectName: "C", status: .updated(destId: "9")),
            RunReportEntry(type: "scripts", objectId: "4", objectName: "D", status: .unchanged(destId: "9")),
        ]
        #expect(ReportSummary.summary(for: report.entries) == "2 created, 1 updated, 1 unchanged")
        #expect(RunFinishedView.description(report) == "2 created, 1 updated, 1 unchanged. Preview again to plan the next run.")
    }

    // MARK: NAV-008: the window fits all three columns

    @Test("The window's minimum width fits the sidebar, the list and the diff column")
    func windowMinimum() {
        #expect(ContentView.minimumWidth >= 240 + 320 + 360)
    }
}

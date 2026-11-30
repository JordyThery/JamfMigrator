//
//  HIGReviewFixTests.swift
//  JamfMigratorTests
//
//  The fixes of the Apple HIG review (1.3.0): a Preview that couldn't read
//  everything never reads as "Nothing to do", what the screens and
//  VoiceOver say, undo for checks within one Preview, the run's file
//  problems, the alerts' titles and actions, and Clone Tenant's step.
//

import Foundation
import JTKit
import JTKitTestSupport
import Testing
@testable import JamfMigrator

// MARK: - FLOW-001: read failures

struct ReadFailureTests {

    private func plan(_ entries: [ObjectPlan], mode: RunMode = .copy) -> MigrationPlan {
        MigrationPlan(mode: mode, entries: entries, typeKeys: Set(entries.map(\.typeKey)))
    }

    private func unread(_ typeKey: String, _ reason: String = "No response.") -> ObjectPlan {
        var entry = ObjectPlan(typeKey: typeKey, objectId: "-", name: "(all objects)", change: .blocked(reason: reason))
        entry.isReadFailure = true
        return entry
    }

    @Test("A Preview that couldn't read a type never says the destination already matches")
    func unreadTypeIsNotNothingToDo() {
        let plan = plan([unread("scripts", "403 BAD_PERMISSIONS"),
                         ObjectPlan(typeKey: "categories", objectId: "1", name: "Apps", change: .unchanged(destId: "4"))])
        #expect(plan.hasReadFailures)
        #expect(plan.unreadTypeKeys == ["scripts"])
        #expect(plan.firstReadFailure == "Scripts: 403 BAD_PERMISSIONS")
        #expect(plan.readFailureLine?.contains("Scripts") == true)
        let line = plan.outcomeLine(checkedChanges: 0)
        #expect(!line.contains("Nothing to do"))
        #expect(!line.contains("already matches"))
        #expect(line.contains("couldn’t read"))
    }

    @Test("In delete mode, a complete Preview with nothing to delete says “Nothing to delete.”")
    func deleteModeWording() {
        #expect(plan([], mode: .delete).outcomeLine(checkedChanges: 0) == "Nothing to delete.")
        #expect(!plan([unread("scripts")], mode: .delete).outcomeLine(checkedChanges: 0).contains("Nothing to delete."))
        #expect(plan([], mode: .copy).outcomeLine(checkedChanges: 0) == "Nothing to do — the destination already matches.")
    }

    @Test("Every change unchecked reads as unchecked, not as matching")
    func everythingUnchecked() {
        let plan = plan([ObjectPlan(typeKey: "scripts", objectId: "1", name: "A", change: .create)])
        #expect(plan.outcomeLine(checkedChanges: 0).contains("unchecked"))
        #expect(plan.outcomeLine(checkedChanges: 1).contains("then Run"))
    }

    @Test("An object that couldn't be fetched counts as a read failure of its type")
    func unreadObject() {
        var entry = ObjectPlan(typeKey: "policies", objectId: "7", name: "Install", change: .blocked(reason: "Timed out."))
        entry.isReadFailure = true
        let plan = plan([entry])
        #expect(plan.unreadTypeKeys == ["policies"])
        #expect(plan.firstReadFailure == "Policies › “Install”: Timed out.")
    }

    @Test("By-design Blocked rows are not read failures")
    func blockedIsNotUnread() {
        let plan = plan([ObjectPlan(typeKey: "scripts", objectId: "1", name: "A", change: .blocked(reason: "Two source objects."))])
        #expect(!plan.hasReadFailures)
        #expect(plan.readFailureLine == nil)
    }

    @Test("Clone Tenant's Preview doesn't continue on a plan it couldn't read that has nothing to run")
    func cloneContinue() {
        #expect(!CloneWizard.canContinue(plan: nil, canRun: false))
        #expect(!CloneWizard.canContinue(plan: plan([unread("scripts")]), canRun: false))
        #expect(CloneWizard.canContinue(plan: plan([]), canRun: false), "a complete plan with nothing to do goes on")
        #expect(CloneWizard.canContinue(plan: plan([unread("scripts")]), canRun: true), "Run can carry out the rest")
    }

    @Test("The planner marks a type it couldn't list, and the summary says so")
    func plannerUnreadType() async {
        let gateway = FakeGateway { env, method, path, _ in
            if env == "src", method == "GET", path.contains("categories") { return MockHTTP.Reply(status: 403) }
            return nil
        }
        let plan = await MigrationPlanner(source: gateway.source, dest: gateway.dest).plan(typeKeys: ["categories"])
        #expect(plan.unreadTypeKeys == ["categories"])
        #expect(plan.changeCount == 0)
        #expect(!plan.outcomeLine(checkedChanges: 0).contains("Nothing to do"))
    }

    @Test("The sidebar says which tenant didn't answer, never “? → ?”")
    func unreachableTenant() {
        func report(_ source: PreflightReport.TenantCheck, _ dest: PreflightReport.TenantCheck) -> PreflightReport {
            PreflightReport(source: source, destination: dest, sourcePermissions: [:], destinationPermissions: [:],
                            destinationCounts: [:])
        }
        let down = PreflightReport.TenantCheck(reachable: false, version: nil, error: "The request timed out.")
        let older = PreflightReport.TenantCheck(reachable: true, version: "11.33.1", error: nil)
        let newer = PreflightReport.TenantCheck(reachable: true, version: "11.34.0", error: nil)
        #expect(PreflightSummary.unreachableLine(report(down, newer)) == "Source unreachable: The request timed out.")
        #expect(PreflightSummary.unreachableLine(report(older, newer)) == nil)
        #expect(PreflightSummary.spokenVersionLine(report(older, newer)) == "Jamf Pro 11.33.1 to 11.34.0")
    }
}

// MARK: - The app in demo mode, for the fixes that need a Preview

@MainActor
final class HIGReviewAppTests {

    private let scratch = ScratchDefaults()

    /// An app on a fresh sandbox, in demo mode: the two demo tenants.
    private func demoApp() -> AppState {
        let defaults = scratch.make("higfix")
        let mode = DemoMode(key: "demoMode", defaults: defaults, arguments: ["app", "-JTKitSandbox", "YES", "-JTKitDemo", "YES"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HIGFix-\(UUID().uuidString)")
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

    /// A Preview of the demo's Categories, with an undo manager like the window's.
    private func previewedApp() async throws -> (AppState, UndoManager) {
        let app = demoApp()
        let undo = UndoManager()
        undo.groupsByEvent = false
        app.undoManager = undo
        app.selectedTypeKeys = ["categories"]
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.plan != nil)
        return (app, undo)
    }

    /// One user action, as one undo group.
    private func action(_ undo: UndoManager, _ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    // MARK: FLOW-006: undo for checks

    @Test("Undo puts back an unchecked object, and Redo unchecks it again")
    func undoOneCheck() async throws {
        let (app, undo) = try await previewedApp()
        let entry = try #require(app.plan?.entries.first { $0.change.isRunnable })
        action(undo) { app.setIncluded(false, entry) }
        #expect(!app.isIncluded(entry))
        #expect(undo.canUndo)
        #expect(undo.undoActionName.contains("Uncheck"))
        undo.undo()
        #expect(app.isIncluded(entry))
        undo.redo()
        #expect(!app.isIncluded(entry))
    }

    @Test("Undo of Uncheck All puts back exactly the checks made on this plan")
    func undoUncheckAll() async throws {
        let (app, undo) = try await previewedApp()
        let before = app.includedObjectIds
        action(undo) { app.setAllIncluded(false, typeKey: "categories") }
        #expect(app.effectiveChangeCount == 0)
        #expect(undo.undoActionName == "Uncheck All Categories")
        undo.undo()
        #expect(app.includedObjectIds == before)
    }

    @Test("A new Preview clears undo: checks from an earlier Preview never come back")
    func newPreviewClearsUndo() async throws {
        let (app, undo) = try await previewedApp()
        action(undo) { app.setAllIncluded(false, typeKey: "categories") }
        #expect(undo.canUndo)
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(!undo.canUndo, "the new Preview starts with nothing to undo")
        #expect(!undo.canRedo)
    }

    @Test("An undo whose Preview is gone does nothing")
    func undoOfAnotherPlanIsIgnored() async throws {
        let (app, undo) = try await previewedApp()
        action(undo) { app.setAllIncluded(false, typeKey: "categories") }
        // another plan in place without clearing undo (belt and braces)
        var other = try #require(app.plan)
        other.id = UUID()
        app.plan = other
        app.includedObjectIds = [:]
        undo.undo()
        #expect(app.includedObjectIds.values.allSatisfy { $0.isEmpty }, "checks from the earlier plan came back")
    }

    @Test("Undo doesn't change the checks while a run is going")
    func noUndoDuringRun() async throws {
        let (app, undo) = try await previewedApp()
        action(undo) { app.setAllIncluded(false, typeKey: "categories") }
        let duringRun = app.includedObjectIds
        app.isRunning = true
        undo.undo()
        #expect(app.includedObjectIds == duringRun, "⌘Z changed what a Resume Run would carry out")
        app.isRunning = false
    }

    @Test("Undo only puts back rows Run can carry out")
    func undoKeepsToRunnableRows() {
        let plan = MigrationPlan(mode: .copy, entries: [
            ObjectPlan(typeKey: "scripts", objectId: "1", name: "A", change: .create),
            ObjectPlan(typeKey: "scripts", objectId: "2", name: "B", change: .unchanged(destId: "9")),
        ], typeKeys: ["scripts"])
        #expect(AppState.restricted(["scripts": ["1", "2", "3"]], to: plan) == ["scripts": ["1"]])
        #expect(AppState.restricted(["scripts": ["1"]], to: nil) == ["scripts": []])
    }

    @Test("The sidebar's Uncheck All of the types can be undone")
    func undoTypeSelection() {
        let app = demoApp()
        let undo = UndoManager()
        undo.groupsByEvent = false
        app.undoManager = undo
        app.selectedTypeKeys = ["categories", "scripts"]
        action(undo) { app.setAllTypesSelected(false) }
        #expect(app.selectedTypeKeys.isEmpty)
        #expect(undo.undoActionName == "Uncheck All Object Types")
        undo.undo()
        #expect(app.selectedTypeKeys == ["categories", "scripts"])
        action(undo) { app.setTypeSelected(false, typeKey: "scripts") }
        #expect(app.selectedTypeKeys == ["categories"])
        undo.undo()
        #expect(app.selectedTypeKeys == ["categories", "scripts"])
    }

    @Test("A mode switch clears undo too")
    func modeSwitchClearsUndo() async throws {
        let (app, undo) = try await previewedApp()
        action(undo) { app.setAllIncluded(false, typeKey: "categories") }
        app.mode = .delete
        #expect(!undo.canUndo)
        app.mode = .copy
    }

    // MARK: Review of the fixes

    @Test("A new Preview drops the last Verify result, and Clone goes on from its Preview step")
    func previewClearsVerify() async throws {
        let (app, _) = try await previewedApp()
        #expect(app.verify())
        try await waitUntil { !app.isVerifying }
        #expect(app.verifyReport != nil)
        app.cloneStep = .verify
        app.preview()
        #expect(app.verifyReport == nil)
        #expect(app.cloneStep == .preview)
        try await waitUntil { !app.isPlanning }
    }

    @Test("Preview waits while Verify reads the tenants")
    func noPreviewDuringVerify() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories"]
        #expect(app.canPreview)
        #expect(app.verify())
        #expect(!app.canPreview)
        try await waitUntil { !app.isVerifying }
        #expect(app.canPreview)
    }

    @Test("Undo shows its result: the type whose checks it put back")
    func undoShowsTheType() async throws {
        let (app, undo) = try await previewedApp()
        action(undo) { app.setAllIncluded(false, typeKey: "categories") }
        app.selectedTypeKey = AppState.summaryKey
        undo.undo()
        #expect(app.selectedTypeKey == "categories")
    }

    @Test("A finished run leaves nothing to undo")
    func finishedRunClearsUndo() async throws {
        let (app, undo) = try await previewedApp()
        let entry = try #require(app.plan?.entries.first { $0.change.isRunnable })
        action(undo) { app.setIncluded(false, entry) }
        action(undo) { app.setIncluded(true, entry) }
        #expect(app.run())
        try await waitUntil { !app.isRunning }
        #expect(app.plan == nil, "the run finished cleanly")
        #expect(!undo.canUndo)
    }

    // MARK: NAV-001: Clone Tenant's step

    @Test("Clone Tenant keeps its step while the plan is loaded, and starts again after the tenants or mode change")
    func cloneStepIsKept() async throws {
        let (app, _) = try await previewedApp()
        app.cloneStep = .preview
        // a new Preview keeps the step: the wizard reopens where it was
        app.preview()
        try await waitUntil { !app.isPlanning }
        #expect(app.cloneStep == .preview)
        app.mode = .delete
        #expect(app.cloneStep == .connect)
    }

    // MARK: NAV-004 and NAV-006

    @Test("The filter clears when another type is picked")
    func filterClearsOnTypeChange() {
        let app = demoApp()
        app.selectedTypeKey = "scripts"
        app.searchText = "Install"
        app.selectedTypeKey = "scripts"
        #expect(app.searchText == "Install", "picking the same type keeps it")
        app.selectedTypeKey = "policies"
        #expect(app.searchText.isEmpty)
    }

    @Test("Migration › Check All in This Type acts only on a planned type's list")
    func listedType() async throws {
        let app = demoApp()
        app.selectedTypeKey = "categories"
        #expect(app.listedTypeKey == nil, "no plan yet")
        let (planned, _) = try await previewedApp()
        planned.selectedTypeKey = "categories"
        #expect(planned.listedTypeKey == "categories")
        planned.selectedTypeKey = AppState.summaryKey
        #expect(planned.listedTypeKey == nil)
        planned.selectedTypeKey = "scripts"
        #expect(planned.listedTypeKey == nil, "not in this Preview")
    }

    // MARK: FLOW-010: Verify counts types

    @Test("Verify counts the types it checks, like Preview")
    func verifyCountsTypes() async throws {
        let app = demoApp()
        app.selectedTypeKeys = ["categories", "scripts"]
        #expect(app.verify())
        #expect(app.planningTotal == 2)
        try await waitUntil { !app.isVerifying }
        #expect(app.planningStep == 2)
        #expect(app.verifyReport != nil)
    }

    // MARK: A11Y-001 and FLOW-011: what is announced and shown after a run

    @Test("A finished demo run is described in one line; Preview's outcome is announced in words")
    func runAndPreviewAnnouncements() async throws {
        let (app, _) = try await previewedApp()
        let plan = try #require(app.plan)
        #expect(AppState.previewAnnouncement(plan).hasPrefix("Preview finished"))
        #expect(app.run())
        try await waitUntil { !app.isRunning }
        let report = try #require(app.report)
        let outcome = AppState.runOutcome(report, mode: .copy)
        #expect(outcome.text.hasPrefix("Run finished"))
        #expect(!outcome.isProblem)
    }
}

// MARK: - Wording, the problems, the run's files

@MainActor
struct HIGReviewWordingTests {

    private func entry(_ status: ObjectStatus, type: String = "scripts", id: String = "1", name: String = "Install") -> RunReportEntry {
        RunReportEntry(type: type, objectId: id, objectName: name, status: status)
    }

    // MARK: FLOW-008

    @Test("Each problem names itself and offers its next step")
    func problems() {
        let secrets = AppProblem.secretsUnreadable("The Keychain couldn’t be read.")
        #expect(secrets.title == "Secrets Couldn’t Be Read")
        #expect(secrets.action == .openSettings(tab: "Secrets"))
        #expect(secrets.message.contains("The Keychain couldn’t be read."))
        #expect(AppProblem.tenantChangedDuringPreview.action == .previewAgain)
        let protected = AppProblem.protected("Golden Master")
        #expect(protected.title == "Golden Master Is Protected")
        #expect(protected.action == .openSettings(tab: SettingsTabName.connections))
        #expect(protected.action?.title == "Open Connections Settings")
        let saved = AppProblem.notSaved(title: "The Verification Report", what: "The verification report", "Disk full.")
        #expect(saved.action == nil, "nothing to do: only OK")
        #expect(saved.title == "The Verification Report Couldn’t Be Saved")
        #expect(saved.message == "The verification report couldn’t be saved: Disk full.")
    }

    // MARK: FLOW-003, FLOW-011, FLOW-012

    @Test("A run with failures says how many weren't written, and Resume retries them")
    func runOutcomeWithFailures() {
        var report = RunReport()
        report.entries = [entry(.created(destId: "4")), entry(.failed(reason: "403"), id: "2")]
        let outcome = AppState.runOutcome(report, mode: .copy)
        #expect(outcome.text == "Run finished with 1 object not written. Resume Run retries them.")
        #expect(outcome.isProblem)
        #expect(AppState.runOutcome(report, mode: .delete).text.contains("not deleted"))
        report.wasStopped = true
        report.checkedCount = 3
        #expect(AppState.runOutcome(report, mode: .copy).text.hasPrefix("Run stopped: 1 of 3 done"))
        report.stopReason = "Scripts › “A”: changed since Preview."
        #expect(AppState.runOutcome(report, mode: .copy).text == report.stopReason)
    }

    @Test("Blocked rows in the list are explained: Resume Run retries only the failed ones")
    func blockedNote() {
        var report = RunReport()
        report.entries = [entry(.failed(reason: "403"))]
        #expect(NotDoneRow.blockedNote(report) == nil)
        report.entries.append(entry(.blocked(reason: "Admin account."), id: "2"))
        #expect(NotDoneRow.blockedNote(report)?.contains("retries only the failed ones") == true)
    }

    @Test("Objects a run didn't finish have one name everywhere, with the type and Jamf's reason")
    func notDoneWording() {
        #expect(NotDoneRow.heading(.copy) == "Not Written")
        #expect(NotDoneRow.heading(.delete) == "Not Deleted")
        #expect(NotDoneRow.title(entry(.failed(reason: "x"))) == "Scripts › Install")
        #expect(NotDoneRow.title(entry(.failed(reason: "x"), name: "")) == "Scripts › (unnamed)")
        #expect(NotDoneRow.reason(.failed(reason: "403 BAD_PERMISSIONS")) == "403 BAD_PERMISSIONS")
        #expect(NotDoneRow.reason(.blocked(reason: "Two source objects.")) == "Two source objects.")
        #expect(NotDoneRow.reason(.created(destId: "1")) == nil)
    }

    // MARK: FLOW-007 and FLOW-012: Verify

    @Test("Verify's exported report names the types as the screen does")
    func verifyExport() {
        var report = VerifyReport()
        var result = VerifyReport.TypeResult(typeKey: "compliancebenchmarks", sourceCount: 2, destCount: 1)
        result.discrepancies = ["“CIS Level 1” is missing"]
        report.types = [result]
        let text = report.exportText(date: Date(timeIntervalSince1970: 0))
        #expect(text.contains("Compliance Benchmarks: 2 source / 1 destination"))
        #expect(!text.contains("compliancebenchmarks"))
        #expect(!report.isClean)
        #expect(report.summaryLine == "1 object differs or is missing.")
        #expect(VerifyReport().summaryLine == "Verified: a second run would write nothing.")
    }

    // MARK: FLOW-005: the run's files

    @Test("A run report saved by 1.2.3 still loads, with no file problems")
    func oldReportLoads() throws {
        let json = #"""
        {"checkedCount":2,"entries":[{"objectId":"5","objectName":"Utilities","status":{"created":{"destId":"77"}},"type":"categories","warnings":[]}],"wasStopped":false}
        """#
        let report = try JSONDecoder().decode(RunReport.self, from: Data(json.utf8))
        #expect(report.entries.count == 1)
        #expect(report.checkedCount == 2)
        #expect(report.fileProblems.isEmpty)
        // and a 1.3.0 report keeps them
        var newer = report
        newer.fileProblems = [RunReport.journalProblem("Disk full.")]
        let decoded = try JSONDecoder().decode(RunReport.self, from: JSONEncoder().encode(newer))
        #expect(decoded.fileProblems == newer.fileProblems)
    }

    @Test("The saved run report notes the files that couldn't be written")
    func reportFileNotesProblems() {
        var report = RunReport()
        report.fileProblems = [RunReport.exportProblem(count: 2, folder: "20261130-120000")]
        let text = RunReportFile(report: report, mode: .copy, sourceName: "A", destinationName: "B",
                                 started: Date(), finished: Date(), wasStopped: false).text
        #expect(text.contains("Note: 2 export files couldn’t be written to 20261130-120000."))
    }

    @Test("A journal that can't be saved keeps the first reason")
    func journalSaveError() async throws {
        // a folder where a file is: nothing can be written inside it
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("HIGFix-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let journal = JournalStore(url: blocker.appendingPathComponent("journal.json"), mode: .copy)
        #expect(await journal.saveError == nil)
        await journal.record(type: "scripts", objectId: "1", status: .created(destId: "2"))
        #expect(await journal.saveError != nil)
        #expect(RunReport.journalProblem("Disk full.").contains("Resume Run may stop and ask for a new Preview."))
    }

    @Test("Payloads that couldn't be exported are on the run's report, not only in the log")
    func exportFailuresReported() async throws {
        let gateway = FakeGateway { env, method, path, _ in
            switch (env, method, path) {
            case ("src", "GET", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["totalCount": 1, "results": [["id": "5", "name": "Utilities"]]]))
            case ("src", "GET", "/pro/v1/categories/5"):
                return MockHTTP.Reply(status: 200, data: MockHTTP.json(["id": "5", "name": "Utilities", "priority": 9]))
            case ("dst", "POST", "/pro/v1/categories"):
                return MockHTTP.Reply(status: 201, data: MockHTTP.json(["id": "77"]))
            default:
                return nil
            }
        }
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("HIGFix-\(UUID().uuidString)")
        try Data("x".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let engine = MigrationEngine(source: gateway.source, dest: gateway.dest, journal: makeJournal(),
                                     export: ExportWriter(root: blocker.appendingPathComponent("export")))
        let report = await engine.migrate(typeKeys: ["categories"])
        #expect(report.entries.first?.status == .created(destId: "77"), "the run itself goes on")
        #expect(report.fileProblems.count == 1)
        #expect(report.fileProblems.first?.contains("export files couldn’t be written") == true)
    }

    // MARK: A11Y-001, A11Y-002, FLOW-009

    @Test("Spoken lines use words, not “·”, “—” or “→”")
    func spokenLines() {
        let entries = [ObjectPlan(typeKey: "scripts", objectId: "1", name: "A", change: .create),
                       ObjectPlan(typeKey: "scripts", objectId: "2", name: "B", change: .update(destId: "3"))]
        let spoken = TypeCounts.spokenSummary(entries, checked: 2, shown: 2)
        #expect(spoken == "1 to create, 1 to update; 2 of 2 checked")
        #expect(!spoken.contains("·") && !spoken.contains("—"))
        #expect(PlanSummaryView.spokenRow("Scripts", "1 to create · 1 to update") == "Scripts: 1 to create, 1 to update")
        #expect(CloneWizard.stepAnnouncement(.preview) == "Step 3 of 5: Preview")
    }

    @Test("The object list says when a filter matches nothing, or a type wasn't in this Preview")
    func listEmptyStates() {
        let plan = MigrationPlan(mode: .copy, entries: [], typeKeys: ["scripts"])
        #expect(ObjectListView.listContent(plan: plan, typeKey: nil, search: "", matches: 0) == .summary)
        #expect(ObjectListView.listContent(plan: plan, typeKey: "policies", search: "", matches: 0) == .notInPreview)
        #expect(ObjectListView.listContent(plan: plan, typeKey: "scripts", search: "zz", matches: 0) == .noMatches)
        #expect(ObjectListView.listContent(plan: plan, typeKey: "scripts", search: "", matches: 0) == .objects,
                "a planned type with no objects keeps “No objects”")
    }

    @Test("The connection check's outcome is announced in words")
    func preflightAnnouncement() {
        let down = PreflightReport.TenantCheck(reachable: false, version: nil, error: "No response.")
        let up = PreflightReport.TenantCheck(reachable: true, version: "11.34.0", error: nil)
        let report = PreflightReport(source: down, destination: up, sourcePermissions: [:], destinationPermissions: [:],
                                     destinationCounts: [:])
        #expect(AppState.preflightAnnouncement(report) == "Connection check finished. Source unreachable: No response.")
    }
}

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

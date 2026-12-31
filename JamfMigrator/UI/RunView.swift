//
//  RunView.swift
//  JamfMigrator
//
//  The run sheet: live progress per object while the engine works, then the
//  results report.
//

import AppKit
import SwiftUI

struct RunView: View {

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    /// Resume Run confirms with the tenant's name and the counts, as Run does.
    @State private var showResumeConfirmation = false

    private var wasStopped: Bool {
        !appState.isRunning && appState.report?.wasStopped == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(appState.isRunning ? "Running…" : wasStopped ? "Stopped" : "Results")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            // how the run ended, in one line: finished, with failures, or stopped
            if !appState.isRunning, let report = appState.report {
                RunOutcomeLine(report: report, mode: appState.mode)
                    .font(.callout)
                RunFileProblems(report: report)
            }

            if !appState.isRunning {
                RunReportSaveProblem()
            }

            if appState.isRunning {
                RunProgress(showsCount: true)
            }

            if let report = appState.report {
                ReportSummary(report: report, mode: appState.mode)
            } else {
                EventLog(events: appState.runEvents)
            }

            // the sheet's buttons at the bottom, the default one last
            HStack {
                if !appState.isRunning, let url = appState.reportFileURL {
                    Button("Show Report in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .help("The report of this run is saved in \(appState.runReportsLocation).")
                }
                Spacer()
                if appState.isRunning {
                    StopButton()
                } else {
                    if appState.canResume {
                        // what's left to do is the next step, so it goes last
                        Button("Close") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                        Button("Resume Run") { showResumeConfirmation = true }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!appState.canRun)
                    } else {
                        Button("Close") { dismiss() }
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding()
        .frame(minWidth: 520, minHeight: 400)
        .confirmationDialog(appState.runConfirmationTitle, isPresented: $showResumeConfirmation) {
            Button(appState.runConfirmationButton, role: appState.mode == .delete ? .destructive : nil) {
                appState.run()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(appState.runConfirmationMessage)
        }
    }
}

/// A run's progress: the object being written, then, after Stop, that the
/// run stops once it is written; and any wait before a retry ("Jamf asked
/// to wait 40 s"), which Stop ends at once.
struct RunProgress: View {
    @Environment(AppState.self) private var appState
    /// Shows "(3/10)" after the object's name.
    var showsCount = false
    /// Put before the type's name, e.g. "Deleting".
    var verb: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let latest = appState.runEvents.last {
                let typeName = ObjectRegistry.type(latest.type)?.displayName ?? latest.type
                let what = [verb, "\(typeName): \(latest.objectName)"].compactMap { $0 }.joined(separator: " ")
                ProgressView(value: Double(latest.completed), total: Double(max(latest.total, 1))) {
                    Text(showsCount ? "\(what) (\(latest.completed)/\(latest.total))" : what)
                        .lineLimit(1)
                        .help(what)
                }
            } else {
                ProgressView("Starting…")
            }
            if appState.isStopping {
                Label("Stopping after the current object…", systemImage: "stop.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let wait = appState.tenantStore.waits.statusText {
                Label(wait, systemImage: "hourglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("Stop ends the wait at once; the request isn’t sent again.")
            }
        }
    }
}

/// Stop for a run: the object being written finishes; off once pressed.
struct StopButton: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        // stays clickable while stopping: a second click ends any wait again
        // stopping is the safe choice, so it isn't shown as destructive
        Button(appState.isStopping ? "Stopping…" : "Stop") { appState.cancel() }
            .disabled(!appState.canStop)
            .help("Stops after the object being written. A wait before a retry ends at once.")
    }
}

private struct EventLog: View {
    let events: [ProgressEvent]

    var body: some View {
        List(Array(events.enumerated()), id: \.offset) { _, event in
            // append-only log: the offset is stable because rows are never
            // reordered or removed while the sheet is up
            HStack {
                Text(event.objectName.isEmpty ? "(unnamed)" : event.objectName)
                    .lineLimit(1)
                    .help(event.objectName.isEmpty ? "(unnamed)" : event.objectName)
                Spacer()
                RunStatusBadge(status: event.status)
            }
        }
    }
}

/// How a finished run ended, in one line with its symbol: the run sheet,
/// Clone Tenant and Wipe Tenant say it the same way.
struct RunOutcomeLine: View {
    let report: RunReport
    let mode: RunMode

    var body: some View {
        let outcome = AppState.runOutcome(report, mode: mode)
        if report.stopReason != nil {
            Label(outcome.text, systemImage: "exclamationmark.octagon.fill")
                .symbolRenderingMode(.multicolor)
        } else if report.wasStopped {
            StatusLabel(outcome.text, systemImage: "pause.circle.fill", color: .orange)
        } else {
            StatusLabel(outcome.text, systemImage: outcome.isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                        color: outcome.isProblem ? .orange : .green)
        }
    }
}

/// That the run report couldn't be saved, with why: the run sheet and both
/// wizards say it, never only the activity log.
struct RunReportSaveProblem: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let problem = appState.reportSaveError {
            Label("The run report couldn’t be saved: \(problem)", systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// Where a finished run's report is (Show Report in Finder), or that it
/// couldn't be saved: for Clone Tenant and Wipe Tenant.
struct RunReportLine: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let url = appState.reportFileURL {
            Button("Show Report in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .help("The report of this run is saved in \(appState.runReportsLocation).")
        }
        RunReportSaveProblem()
    }
}

/// Files a run couldn't write (the run journal, payload exports): shown
/// with the outcome, never only in the activity log.
struct RunFileProblems: View {
    let report: RunReport

    var body: some View {
        ForEach(report.fileProblems, id: \.self) { problem in
            StatusLabel(problem, systemImage: "exclamationmark.triangle.fill", color: .orange)
                .font(.callout)
                .textSelection(.enabled)
        }
    }
}

/// One object a run didn't write or delete: its name, badge and Jamf's
/// reason. The run sheet, Clone Tenant and Wipe Tenant use the same row.
struct NotDoneRow: View {
    let entry: RunReportEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(Self.title(entry))
                Spacer()
                RunStatusBadge(status: entry.status)
            }
            if let reason = Self.reason(entry.status) {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Scripts › Install Rosetta"
    static func title(_ entry: RunReportEntry) -> String {
        let type = ObjectRegistry.type(entry.type)?.displayName ?? entry.type
        return "\(type) › \(entry.objectName.isEmpty ? "(unnamed)" : entry.objectName)"
    }

    static func reason(_ status: ObjectStatus) -> String? {
        switch status {
        case .failed(let reason), .blocked(let reason), .notConfirmed(let reason): reason
        default: nil
        }
    }

    /// Under the heading when Blocked rows are listed too: Resume Run
    /// retries only the failed ones.
    static func blockedNote(_ report: RunReport) -> String? {
        guard report.failures.contains(where: { if case .blocked = $0.status { true } else { false } }) else { return nil }
        let unconfirmed = report.failures.contains { $0.status.isNotConfirmed }
        return "Blocked objects are left out by design; Resume Run retries only the failed\(unconfirmed ? " and not confirmed" : "") ones."
    }

    /// The section's name for these objects: one phrase in every place.
    static func heading(_ mode: RunMode, _ report: RunReport? = nil) -> String {
        if mode == .delete { return "Not Deleted" }
        return report?.entries.contains { $0.status.isNotConfirmed } == true ? "Not Written or Not Confirmed" : "Not Written"
    }
}

struct ReportSummary: View {
    let report: RunReport
    let mode: RunMode

    var body: some View {
        List {
            Section("Per Type") {
                ForEach(typeKeys, id: \.self) { typeKey in
                    let entries = report.entries(for: typeKey)
                    HStack {
                        Text(ObjectRegistry.type(typeKey)?.displayName ?? typeKey)
                        Spacer()
                        Text(Self.summary(for: entries))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if !report.failures.isEmpty {
                Section {
                    ForEach(report.failures) { entry in
                        NotDoneRow(entry: entry)
                    }
                } header: {
                    Text(NotDoneRow.heading(mode, report))
                } footer: {
                    if let note = NotDoneRow.blockedNote(report) {
                        Text(note)
                    }
                }
            }
            let warned = report.entriesWithWarnings
            if !warned.isEmpty {
                Section("Review After the Run") {
                    ForEach(warned) { entry in
                        VStack(alignment: .leading) {
                            // "Scripts › Install Rosetta", as in Not Written
                            Text(NotDoneRow.title(entry))
                            ForEach(entry.warnings, id: \.self) { warning in
                                Text(warning).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var typeKeys: [String] {
        var seen = [String]()
        for entry in report.entries where !seen.contains(entry.type) {
            seen.append(entry.type)
        }
        return seen
    }

    /// "3 created, 1 updated, 12 unchanged"; "Nothing to do" when empty.
    static func summary(for entries: [RunReportEntry]) -> String {
        var created = 0, updated = 0, unchanged = 0, deleted = 0, failed = 0, blocked = 0, notConfirmed = 0
        for entry in entries {
            switch entry.status {
            case .created: created += 1
            case .updated: updated += 1
            case .unchanged: unchanged += 1
            case .deleted: deleted += 1
            case .failed: failed += 1
            case .notConfirmed: notConfirmed += 1
            case .blocked: blocked += 1
            }
        }
        var parts = [String]()
        if created > 0 { parts.append("\(created) created") }
        if updated > 0 { parts.append("\(updated) updated") }
        if unchanged > 0 { parts.append("\(unchanged) unchanged") }
        if deleted > 0 { parts.append("\(deleted) deleted") }
        if blocked > 0 { parts.append("\(blocked) blocked") }
        if failed > 0 { parts.append("\(failed) failed") }
        if notConfirmed > 0 { parts.append("\(notConfirmed) not confirmed") }
        return parts.isEmpty ? "Nothing to do" : parts.joined(separator: ", ")
    }
}

/// A run outcome's badge.
struct RunStatusBadge: View {
    let status: ObjectStatus

    var body: some View {
        OutcomeBadge(label: label, color: color)
    }

    private var label: String {
        switch status {
        case .created: "Created"
        case .updated: "Updated"
        case .unchanged: "Unchanged"
        case .deleted: "Deleted"
        case .blocked: "Blocked"
        case .failed: "Failed"
        case .notConfirmed: "Not Confirmed"
        }
    }

    private var color: Color? {
        switch status {
        case .created: .green
        case .updated: .blue
        case .unchanged: nil
        case .deleted: .red
        case .blocked: .orange
        case .failed: .red
        case .notConfirmed: .orange
        }
    }
}

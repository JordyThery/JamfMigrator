//
//  WipeWizard.swift
//  JamfMigrator
//
//  The gated Wipe Tenant flow. Every gate must pass, in order: delete mode
//  is on (the button only exists there), the tenant isn't protected, the
//  dry-run preview, a verified backup (skippable only through an extra
//  confirmation), and finally typing the tenant's name before a destructive
//  button that names the tenant and the object count.
//

import SwiftUI

struct WipeWizard: View {

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var typedName = ""
    @State private var backupSkipped = false
    @State private var showSkipBackupConfirmation = false
    @State private var started = false
    /// Resume Run confirms with the tenant's name and the counts, as Run does.
    @State private var showResumeConfirmation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Wipe \(tenantName)", systemImage: "trash.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.red)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding()

            Divider()
            WizardProblem()

            if let tenant = appState.destTenant, tenant.isProtected {
                ContentUnavailableView {
                    Label("\(tenant.name) is protected", systemImage: "lock.fill")
                } description: {
                    Text("\(tenant.name) is protected and can’t be wiped or deleted from. Switch protection off in Settings › Connections first.")
                }
            } else if started || appState.isRunning || appState.report != nil {
                runSection
            } else {
                gatesForm
            }

            if !(started || appState.isRunning || appState.report != nil) {
                WizardFooter {}
                    .padding()
                    .environment(\.wizardNavigation, WizardNavigation(
                        close: {
                            // the Preview or Backup going on (they only read) stops with the wizard;
                            // its problem was shown here, not again as an alert
                            appState.stopReading()
                            appState.lastError = nil
                            dismiss()
                        },
                        canClose: !appState.isRunning))
            }
        }
        .frame(minWidth: 620, minHeight: 500)
        .onAppear {
            // a report from an earlier run must not skip the gates
            if !appState.isRunning {
                appState.report = nil
            }
            if appState.plan == nil && !appState.isPlanning {
                appState.preview()
            }
        }
    }

    private var tenantName: String {
        appState.destTenant?.name ?? "?"
    }

    // MARK: Gates

    private var gatesForm: some View {
        Form {
            Section("1 — Preview") {
                if appState.isPlanning {
                    HStack(alignment: .bottom) {
                        ProgressView(value: Double(appState.planningStep),
                                     total: Double(max(appState.planningTotal, 1))) {
                            Text("Planning… \(appState.planningStatus)")
                        }
                        StopReadingButton { appState.stopPlanning() }
                    }
                } else if let plan = appState.plan, plan.mode == .delete {
                    let counts = plan.counts
                    Label("\(Plural.count(counts.delete, "object")) will be deleted; \(Plural.count(counts.keep, "object")) \(counts.keep == 1 ? "is" : "are") kept.",
                          systemImage: "checkmark.circle.fill")
                    Text("Close the wizard to review the full list in the main window; uncheck anything to keep it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    ReadFailureBanner(plan: plan)
                    if let reason = plan.blockedReason {
                        StatusLabel(reason, systemImage: "exclamationmark.triangle.fill", color: .red)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if appState.previewStopped {
                    Label("Preview stopped. Nothing was changed.", systemImage: "stop.circle")
                    Button("Preview Again") { appState.preview() }
                        .disabled(!appState.canPreview)
                } else {
                    Button("Preview What Will Be Deleted") { appState.preview() }
                }
            }

            Section("2 — Backup") {
                if appState.isBackingUp {
                    // counted per type, like Preview
                    HStack(alignment: .bottom) {
                        ProgressView(value: Double(appState.planningStep),
                                     total: Double(max(appState.planningTotal, 1))) {
                            Text(appState.planningStep == 0 ? "Backing up…"
                                 : "Backing up… \(appState.planningStatus) — type \(appState.planningStep) of \(appState.planningTotal)")
                                .monospacedDigit()
                        }
                        StopReadingButton { appState.stopBackup() }
                    }
                } else if let result = appState.backupResult {
                    if result.isComplete, let plan = appState.plan, !result.covers(plan) {
                        Label("This backup is for an earlier Preview.", systemImage: "exclamationmark.triangle.fill")
                            .statusColor(.orange)
                        Button("Back Up Again") { appState.backup() }
                            .disabled(appState.isPlanning)
                    } else if result.isComplete {
                        Label("Backup complete: \(Plural.count(result.totalObjects, "object")) in \(result.root.lastPathComponent).",
                              systemImage: "checkmark.circle.fill")
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([result.root])
                        }
                    } else {
                        Label("The backup didn’t complete.", systemImage: "xmark.circle.fill")
                            .statusColor(.red)
                        ForEach(result.errors.prefix(5), id: \.self) { error in
                            Text(error).font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Try Again") { appState.backup() }
                    }
                } else if backupSkipped {
                    Label("Backup skipped.", systemImage: "exclamationmark.triangle.fill")
                        .statusColor(.orange)
                } else {
                    if appState.backupStopped {
                        // its files were removed: the wipe still needs a complete backup
                        Label("Backup stopped. No backup was kept.", systemImage: "stop.circle")
                            .statusColor(.orange)
                    }
                    Button("Back Up \(tenantName) First") { appState.backup() }
                        .buttonStyle(.borderedProminent)
                        // the backup is made for the Preview above
                        .disabled(appState.plan == nil || appState.isPlanning)
                    Button("Skip the Backup…", role: .destructive) {
                        showSkipBackupConfirmation = true
                    }
                    .confirmationDialog("Skip the backup?", isPresented: $showSkipBackupConfirmation) {
                        Button("Skip the Backup", role: .destructive) { backupSkipped = true }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Without a backup there is no way to restore anything this wipe deletes.")
                    }
                }
            }

            Section("3 — Confirm") {
                TextField("Type the tenant’s name: \(tenantName)", text: $typedName)
                    .autocorrectionDisabled()
                // the name must match exactly, case and spaces included
                if nameMatches {
                    StatusLabel("Name matches", systemImage: "checkmark.circle.fill", color: .green)
                        .font(.callout)
                } else {
                    Text("Type the name exactly as shown: \(tenantName)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Button("Delete \(Plural.count(deleteCount, "Object")) from \(tenantName)", role: .destructive) {
                    started = appState.run()
                }
                .disabled(!allGatesPass)
                .help(allGatesPass ? "Deletes the checked objects from \(tenantName). This can’t be undone."
                      : appState.plan?.blockedReason ?? "Finish the preview and the backup, and type the tenant’s name exactly.")
                // why Delete is off; the plan's own block shows in section 1
                if !allGatesPass, appState.plan?.blockedReason == nil, let gate = firstUnmetGate {
                    Label(gate, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var deleteCount: Int {
        appState.effectiveCounts.delete
    }

    private var allGatesPass: Bool {
        appState.wipeGatesPass(typedName: typedName, backupSkipped: backupSkipped)
    }

    private var nameMatches: Bool {
        Self.nameMatches(typedName, tenantName: appState.destTenant?.name)
    }

    private var firstUnmetGate: String? {
        Self.firstUnmetGate(plan: appState.plan, backup: appState.backupResult,
                            backupSkipped: backupSkipped, typedName: typedName,
                            tenantName: appState.destTenant?.name)
    }

    /// The typed name matches the tenant's exactly, case and spaces
    /// included, as `AppState.wipeGatesPass` needs.
    static func nameMatches(_ typedName: String, tenantName: String?) -> Bool {
        tenantName.map { typedName == $0 } ?? false
    }

    /// The preview, the backup or the name, whichever comes first and isn't
    /// done yet; nil when those three are done.
    static func firstUnmetGate(plan: MigrationPlan?, backup: BackupResult?, backupSkipped: Bool,
                               typedName: String, tenantName: String?) -> String? {
        guard let plan, plan.mode == .delete else { return "Finish the preview first." }
        if !backupSkipped, backup?.covers(plan) != true {
            return "Make a backup of this preview first, or skip it."
        }
        if !nameMatches(typedName, tenantName: tenantName) { return "Type the tenant’s name to turn on Delete." }
        return nil
    }

    // MARK: Run and leftovers

    private var runSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if appState.isRunning {
                RunProgress(verb: "Deleting")
                Spacer()
                HStack {
                    Spacer()
                    StopButton()
                }
            } else if let report = appState.report {
                let leftovers = report.retryableFailures
                Group {
                    if let reason = report.stopReason {
                        Label(reason, systemImage: "exclamationmark.octagon.fill")
                            .symbolRenderingMode(.multicolor)
                    } else if report.wasStopped {
                        Label("Wipe stopped: \(report.doneOfChecked) deleted. Resume Run carries on where it left off.",
                              systemImage: "pause.circle.fill")
                            .statusColor(.orange)
                    } else {
                        Label(leftovers.isEmpty
                              ? "Wipe finished: \(Plural.count(report.deletedCount, "object")) deleted."
                              : "Wipe finished with \(Plural.count(leftovers.count, "object")) not deleted. Resume Run retries them.",
                              systemImage: leftovers.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .statusColor(leftovers.isEmpty ? .green : .orange)
                    }
                }
                .font(.headline)
                RunFileProblems(report: report)
                RunReportLine()
                if !leftovers.isEmpty {
                    List {
                        Section(NotDoneRow.heading(.delete)) {
                            ForEach(leftovers) { entry in
                                NotDoneRow(entry: entry)
                            }
                        }
                    }
                }
                HStack {
                    Spacer()
                    if appState.canResume {
                        Button("Resume Run", role: .destructive) { showResumeConfirmation = true }
                            .disabled(!appState.canRun)
                    }
                    Button("Done") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding()
        .confirmationDialog(appState.runConfirmationTitle, isPresented: $showResumeConfirmation) {
            Button(appState.runConfirmationButton, role: .destructive) { appState.run() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(appState.runConfirmationMessage)
        }
    }
}

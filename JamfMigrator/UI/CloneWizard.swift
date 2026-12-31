//
//  CloneWizard.swift
//  JamfMigrator
//
//  The one-button Clone Tenant flow: Connect → Checklist & mappings →
//  Preview → Run → Verify. Reuses the planner, engine and journal, so a
//  stopped run resumes where it stopped.
//

import JTKit
import SwiftUI

struct CloneWizard: View {

    enum Step: Int, CaseIterable {
        case connect, prepare, preview, run, verify

        var title: String {
            switch self {
            case .connect: "Connect"
            case .prepare: "Prepare"
            case .preview: "Preview"
            case .run: "Run"
            case .verify: "Verify"
            }
        }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    /// Set by Done, so the step reset as the wizard closes isn't announced.
    @State private var isClosing = false

    /// Kept in AppState, so the wizard reopens on the step it was closed on
    /// while its plan is loaded.
    private var step: Step {
        get { appState.cloneStep }
        nonmutating set { appState.cloneStep = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Clone \(appState.sourceTenant?.name ?? "?") → \(appState.destTenant?.name ?? "?")")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    // without the arrow and question marks, read aloud otherwise
                    .accessibilityLabel("Clone \(appState.sourceTenant?.name ?? "no source chosen") to \(appState.destTenant?.name ?? "no destination chosen")")
                Spacer()
            }
            .padding()

            StepIndicator(current: step)
                .padding(.horizontal)

            Divider().padding(.top, 8)

            Group {
                switch step {
                case .connect: ConnectStep(next: advance)
                case .prepare: PrepareStep(next: advance)
                case .preview: PreviewStep(next: advance)
                case .run: RunStep(next: advance, backToPreview: { step = .preview })
                case .verify: VerifyStep(done: {
                    // the clone is done: next time starts at Connect
                    isClosing = true
                    appState.cloneStep = .connect
                    dismiss()
                })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) { WizardProblem() }
            .environment(\.wizardNavigation, WizardNavigation(
                close: {
                    // a read going on (it only reads) stops with the wizard;
                    // its problem was shown here, not again as an alert
                    appState.stopReading()
                    appState.lastError = nil
                    dismiss()
                },
                back: Self.previous(of: step).map { previous in { step = previous } },
                canClose: !appState.isRunning,
                canGoBack: canGoBack))
        }
        .frame(minWidth: 620, minHeight: 480)
        // the content changes in place: VoiceOver hears which step it is
        .onChange(of: appState.cloneStep) { _, step in
            if !isClosing { AppState.announce(Self.stepAnnouncement(step)) }
        }
    }

    static func stepAnnouncement(_ step: Step) -> String {
        "Step \(step.rawValue + 1) of \(Step.allCases.count): \(step.title)"
    }

    private func advance() {
        if let next = Step(rawValue: step.rawValue + 1) {
            step = next
        }
    }

    /// The step Back goes to; none from the first step.
    static func previous(of step: Step) -> Step? {
        Step(rawValue: step.rawValue - 1)
    }

    /// Close is off only while a run writes (it stops a read); Back also
    /// while a read goes on (Stop first).
    private var canGoBack: Bool {
        !appState.isRunning && !appState.isReading
    }
}

/// Why Run or Verify didn't start (a Keychain that can't be read, a
/// protected tenant), inside the wizard: the main window's alert is behind
/// the sheet.
struct WizardProblem: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let problem = appState.lastError {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(problem.title).fontWeight(.semibold)
                        Text(problem.message).textSelection(.enabled)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                .font(.callout)
                Spacer()
                if let action = problem.action {
                    ProblemActionButton(action: action)
                }
                Button(problem.action == nil ? "OK" : "Dismiss") { appState.lastError = nil }
                    .help("Hides this message.")
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
            .onAppear { AppState.announce("\(problem.title). \(problem.message)", urgent: true) }
            .onChange(of: problem) { _, problem in
                AppState.announce("\(problem.title). \(problem.message)", urgent: true)
            }
        }
    }
}

/// A problem's next step, in the main window's alert and the wizards' banner.
struct ProblemActionButton: View {
    @Environment(AppState.self) private var appState
    let action: AppProblem.Action

    var body: some View {
        switch action {
        case .previewAgain:
            Button(action.title) {
                appState.lastError = nil
                appState.preview()
            }
        case .openSettings(let tab):
            SettingsTabLink(tab) { Text(action.title) }
        }
    }
}

/// Close and Back for a wizard's steps, given by the wizard.
struct WizardNavigation {
    var close: () -> Void = {}
    var back: (() -> Void)?
    /// Off while a run writes.
    var canClose = true
    var canGoBack = true
}

extension EnvironmentValues {
    @Entry var wizardNavigation = WizardNavigation()
}

/// A wizard step's buttons: Close at the leading edge, then Back and the
/// step's own buttons at the trailing edge, the default one last.
struct WizardFooter<Actions: View>: View {
    @Environment(\.wizardNavigation) private var navigation
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack {
            Button("Close", action: navigation.close)
                .keyboardShortcut(.cancelAction)
                .disabled(!navigation.canClose)
            Spacer()
            if let back = navigation.back {
                Button("Back", action: back)
                    .disabled(!navigation.canGoBack)
            }
            actions
        }
    }
}

private struct StepIndicator: View {
    let current: CloneWizard.Step

    var body: some View {
        HStack {
            ForEach(CloneWizard.Step.allCases, id: \.rawValue) { step in
                HStack(spacing: 4) {
                    Image(systemName: step.rawValue < current.rawValue
                          ? "checkmark.circle.fill"
                          : step == current ? "circle.inset.filled" : "circle")
                    Text(step.title)
                        .fontWeight(step == current ? .semibold : .regular)
                }
                .fixedSize()
                .foregroundStyle(step == current ? .primary : .secondary)
                .accessibilityHidden(true)
                if step != .verify {
                    Rectangle().fill(.quaternary).frame(height: 1)
                        .accessibilityHidden(true)
                }
            }
        }
        .font(.callout)
        // one element for VoiceOver: "Step 2 of 5: Prepare"
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current.rawValue + 1) of \(CloneWizard.Step.allCases.count): \(current.title)")
    }
}

// MARK: - 1 Connect

private struct ConnectStep: View {
    @Environment(AppState.self) private var appState
    let next: () -> Void

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            if appState.isPlanning {
                ProgressView("Checking both tenants…")
            } else if appState.connectionCheckStopped, appState.preflight == nil {
                Label("Connection check stopped. Test Connections checks both tenants again.", systemImage: "stop.circle")
                    .foregroundStyle(.secondary)
            } else if let preflight = appState.preflight {
                Label(tenantLabel("Source", preflight.source),
                      systemImage: preflight.source.reachable ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .statusColor(preflight.source.reachable ? .green : .red)
                Label(tenantLabel("Destination", preflight.destination),
                      systemImage: preflight.destination.reachable ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .statusColor(preflight.destination.reachable ? .green : .red)
                if !preflight.unavailableTypes.isEmpty {
                    Label("Skipped: \(PreflightReport.displayNames(preflight.unavailableTypes)). \(PreflightReport.gatewayOnlyReason)",
                          systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                if preflight.flaggedTypes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(PreflightReport.readsEverythingLine, systemImage: "checkmark.circle.fill")
                            .statusColor(.green)
                        // a caveat, not part of the success
                        Text(PreflightReport.writesNotCheckedLine)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 24)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if !preflight.missingPermissionTypes.isEmpty {
                            Label("Missing permission for: \(PreflightReport.displayNames(preflight.missingPermissionTypes)). These types will fail; grant the permission and test again, or leave them out.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .statusColor(.orange)
                            ForEach(preflight.grants, id: \.tenant) { grant in
                                Text("\(grant.tenant): \(grant.text)")
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .padding(.leading, 24)
                            }
                        }
                        if !preflight.notFoundTypes.isEmpty {
                            Label("Not found: \(PreflightReport.displayNames(preflight.notFoundTypes)). A tenant doesn’t have these lists, so these types will fail; leave them out.",
                                  systemImage: "folder.badge.questionmark")
                                .statusColor(.orange)
                        }
                        if !preflight.uncheckedTypes.isEmpty {
                            Label("Couldn’t check: \(PreflightReport.displayNames(preflight.uncheckedTypes)). The check got an error or no answer; these types may still work. Choose Test Again to retry.",
                                  systemImage: "questionmark.circle")
                                .foregroundStyle(.secondary)
                        }
                        let failing = preflight.missingPermissionTypes + preflight.notFoundTypes
                        if !failing.isEmpty {
                            Button(preflight.uncheckedTypes.isEmpty ? "Leave These Types Out" : "Leave Out the Types That Will Fail") {
                                appState.selectedTypeKeys.subtract(failing)
                                runPreflight()
                            }
                            .padding(.leading, 24)
                        }
                    }
                }
                if let contents = preflight.destinationContentsLine {
                    Label("\(contents) Objects with a matching name are updated in place; everything else on the destination is left alone.",
                          systemImage: "exclamationmark.triangle")
                        .statusColor(.orange)
                }
            } else {
                Text("Checks that both tenants answer and can read the selected types.")
                    .foregroundStyle(.secondary)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding()
        }
        // the buttons stay in reach, however long the report
        .safeAreaInset(edge: .bottom) {
            WizardFooter {
                if appState.isPlanning {
                    StopReadingButton { appState.stopPlanning() }
                } else if appState.preflight == nil {
                    Button("Test Connections") { runPreflight() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(appState.destTenant == nil || appState.sourceTenant == nil)
                } else {
                    Button("Test Again") { runPreflight() }
                    // only an unreachable tenant blocks; warnings are the
                    // user's call
                    Button(appState.preflight?.hasWarnings == true ? "Continue Anyway" : "Continue") { next() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!(appState.preflight?.isReady ?? false))
                }
            }
            .padding()
        }
        .onAppear { if appState.preflight == nil && !appState.isPlanning { runPreflight() } }
    }

    private func tenantLabel(_ name: String, _ check: PreflightReport.TenantCheck) -> String {
        check.reachable
            ? "\(name): Jamf Pro \(check.version ?? "?")"
            : "\(name) unreachable: \(check.error ?? "No response.")"
    }

    private func runPreflight() {
        appState.runPreflight()
    }
}

// MARK: - 2 Prepare: checklist, mappings, secrets

private struct PrepareStep: View {
    @Environment(AppState.self) private var appState
    let next: () -> Void

    var body: some View {
        @Bindable var appState = appState
        Form {
            Section("Manual Steps — the API Can’t Copy These") {
                ForEach(PreflightReport.manualChecklist, id: \.self) { item in
                    Label(item, systemImage: "checklist")
                        .font(.callout)
                }
            }

            Section("ADE Instances") {
                if appState.isLoadingMappings {
                    ProgressView().controlSize(.small)
                } else if let problem = appState.mappingReadErrors.sourceADE ?? appState.mappingReadErrors.destADE {
                    MappingReadProblem(what: appState.mappingReadErrors.sourceADE != nil
                                       ? "The source’s ADE instances" : "The destination’s ADE instances",
                                       problem: problem)
                } else if appState.sourceADEInstances.isEmpty {
                    Text("The source has no ADE instances.").foregroundStyle(.secondary)
                } else if appState.destADEInstances.isEmpty {
                    Label("The destination has no ADE instance; PreStages will be Blocked until one exists.",
                          systemImage: "exclamationmark.triangle.fill")
                        .statusColor(.orange)
                } else {
                    ForEach(appState.sourceADEInstances, id: \.id) { instance in
                        Picker(instance.name, selection: mappingBinding(\.adeInstances, sourceId: instance.id)) {
                            Text("Not mapped").tag(String?.none)
                            ForEach(appState.destADEInstances, id: \.id) { dest in
                                Text(dest.name).tag(String?.some(dest.id))
                            }
                        }
                    }
                }
            }

            Section("Distribution Points") {
                if appState.isLoadingMappings {
                    ProgressView().controlSize(.small)
                } else if let problem = appState.mappingReadErrors.sourceDistributionPoints
                            ?? appState.mappingReadErrors.destDistributionPoints {
                    MappingReadProblem(what: appState.mappingReadErrors.sourceDistributionPoints != nil
                                       ? "The source’s distribution points" : "The destination’s distribution points",
                                       problem: problem)
                } else if appState.sourceDistributionPoints.isEmpty {
                    Text("The source has no file-share distribution points.").foregroundStyle(.secondary)
                } else {
                    ForEach(appState.sourceDistributionPoints, id: \.id) { dp in
                        Picker(dp.name, selection: mappingBinding(\.distributionPoints, sourceId: dp.id)) {
                            Text("Not mapped").tag(String?.none)
                            ForEach(appState.destDistributionPoints, id: \.id) { dest in
                                Text(dest.name).tag(String?.some(dest.id))
                            }
                        }
                    }
                }
            }

            Section("Secrets") {
                Text("Passwords the API won’t return are written from Settings › Secrets, or as the “\(placeholderSecret)” placeholder.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                // straight to the Secrets tab, not the last one shown
                SettingsTabLink(SecretsSettings.tabName) {
                    Text("Open Secrets Settings…")
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom) {
            WizardFooter {
                // Preview must use the mappings proposed for this pair
                Button("Continue") { next() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(appState.isLoadingMappings)
                    .help(appState.isLoadingMappings ? "Waiting for the ADE instances and distribution points of both tenants." : "Goes on to Preview with these mappings.")
            }
            .padding()
        }
        .onAppear { appState.loadMappingCandidates() }
    }

    private func mappingBinding(_ keyPath: WritableKeyPath<TenantMappings, [String: String]>,
                                sourceId: String) -> Binding<String?> {
        Binding(
            get: { appState.mappings[keyPath: keyPath][sourceId] },
            set: { appState.mappings[keyPath: keyPath][sourceId] = $0 })
    }
}

/// A mapping list that couldn't be read: why, and a way to read it again.
private struct MappingReadProblem: View {
    @Environment(AppState.self) private var appState
    let what: String
    let problem: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(what) couldn’t be read: \(problem)", systemImage: "exclamationmark.triangle.fill")
                .statusColor(.orange)
                .textSelection(.enabled)
            Button("Load Again") { appState.loadMappingCandidates() }
        }
    }
}

// MARK: - 3 Preview

private struct PreviewStep: View {
    @Environment(AppState.self) private var appState
    let next: () -> Void

    var body: some View {
        Group {
            if appState.isPlanning {
                PlanningProgressView(showsStop: false)
            } else {
                ScrollView {
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            WizardFooter {
                if appState.isPlanning {
                    StopReadingButton { appState.stopPlanning() }
                } else if appState.plan == nil {
                    Button(appState.previewStopped ? "Preview Again" : "Preview") { appState.preview() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!appState.canPreview)
                } else {
                    Button("Preview Again") { appState.preview() }
                    Button("Continue") { next() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!CloneWizard.canContinue(plan: appState.plan, canRun: appState.canRun))
                }
            }
            .padding()
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let plan = appState.plan {
                let counts = plan.counts
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                    countRow("Create", counts.create)
                    countRow("Update", counts.update)
                    if counts.replace > 0 {
                        countRow("Replace", counts.replace)
                    }
                    countRow("Unchanged", counts.unchanged)
                    countRow("Blocked", counts.blocked)
                }
                ReadFailureBanner(plan: plan)
                // why Continue is off, as the Run step says it
                if let reason = appState.runBlockedReason, !CloneWizard.canContinue(plan: plan, canRun: appState.canRun) {
                    Label(reason, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Close the wizard to review every object and its diff in the main window; the plan stays loaded.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if appState.previewStopped {
                Label("Preview stopped. Nothing was changed.", systemImage: "stop.circle")
                    .foregroundStyle(.secondary)
            } else {
                Text("The dry run reads both tenants and changes nothing.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// One count, read by VoiceOver as one item: "12 Create".
    private func countRow(_ label: String, _ value: Int) -> some View {
        GridRow {
            Text(label).fontWeight(.semibold)
            Text("\(value)").monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }
}

extension CloneWizard {
    /// Preview's Continue goes on to Run: a plan Run can carry out, or one
    /// with nothing to change that Preview read completely. A plan whose
    /// types couldn't be read and that has nothing to run stays at Preview,
    /// never reading as "nothing to do".
    static func canContinue(plan: MigrationPlan?, canRun: Bool) -> Bool {
        guard let plan else { return false }
        if canRun { return true }
        return plan.changeCount == 0 && !plan.hasReadFailures
    }
}

// MARK: - 4 Run

private struct RunStep: View {
    @Environment(AppState.self) private var appState
    let next: () -> Void
    /// After a run stopped because something changed since Preview.
    let backToPreview: () -> Void
    /// Run and Resume Run confirm with the tenant's name and the counts,
    /// exactly as the toolbar's Run does.
    @State private var showRunConfirmation = false

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .safeAreaInset(edge: .bottom) {
            footer.padding()
        }
        .confirmationDialog(appState.runConfirmationTitle, isPresented: $showRunConfirmation) {
            Button(appState.runConfirmationButton, role: appState.mode == .delete ? .destructive : nil) {
                // the outcome shows here; a run that didn't start says why
                appState.run()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(appState.runConfirmationMessage)
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if appState.isRunning {
                RunProgress()
                Text("\(Plural.count(appState.runEvents.count, "object")) processed")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if let report = appState.report {
                RunOutcomeLine(report: report, mode: appState.mode)
                RunFileProblems(report: report)
                if !report.failures.isEmpty {
                    // which objects, and Jamf's reason: whether Resume can help
                    VStack(alignment: .leading, spacing: 8) {
                        Text(NotDoneRow.heading(appState.mode, report))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if let note = NotDoneRow.blockedNote(report) {
                            Text(note)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(report.failures) { entry in
                            NotDoneRow(entry: entry)
                            Divider()
                        }
                    }
                }
                RunReportLine()
            } else if let plan = appState.plan, plan.hasReadFailures, appState.effectiveChangeCount == 0 {
                ReadFailureBanner(plan: plan)
            } else if let blocked = appState.plan?.blockedNothingToRunLine {
                Label(blocked, systemImage: "exclamationmark.triangle.fill")
                    .statusColor(.orange)
            } else if appState.plan?.changeCount == 0 {
                Label("Nothing to do — every object is already on the destination.", systemImage: "checkmark.circle.fill")
                    .statusColor(.green)
            } else {
                Text("Copies \(Plural.count(appState.effectiveChangeCount, "change")) to \(appState.destTenant?.name ?? "the destination"), in step order. The run can be stopped and resumed.")
                    .foregroundStyle(.secondary)
            }
            if !appState.isRunning, appState.plan != nil, let reason = appState.runBlockedReason {
                Label(reason, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        WizardFooter {
            if appState.isRunning {
                StopButton()
            } else if appState.report?.stopReason != nil || appState.planIsStale {
                // the run stopped before writing something that changed:
                // the next step is a new Preview
                Button("Preview Again") {
                    backToPreview()
                    appState.preview()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!appState.canPreview)
            } else if appState.canResume {
                // stopped before the end, or objects failed: carrying on comes first
                Button("Continue to Verify") { next() }
                Button("Resume Run") { showRunConfirmation = true }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!appState.canRun)
            } else if appState.report != nil || appState.plan?.changeCount == 0 {
                // a run of this plan ended (also before the wizard was
                // reopened), or there was nothing to run
                Button("Continue to Verify") { next() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Run") { showRunConfirmation = true }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!appState.canRun)
            }
        }
    }
}

// MARK: - 5 Verify

private struct VerifyStep: View {
    @Environment(AppState.self) private var appState
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if appState.isVerifying {
                // counted per type, like Preview
                ProgressView(value: Double(appState.planningStep), total: Double(max(appState.planningTotal, 1))) {
                    Text("Verifying the clone")
                } currentValueLabel: {
                    Text(appState.planningStep == 0 ? "\(appState.planningStatus)…"
                         : "\(appState.planningStatus) — type \(appState.planningStep) of \(appState.planningTotal)")
                        .monospacedDigit()
                }
            } else if let report = appState.verifyReport {
                Label(report.summaryLine,
                      systemImage: report.isClean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .statusColor(report.isClean ? .green : .orange)
                    .font(.headline)
                if !report.isClean {
                    Text(report.discrepancyCount > 0
                         ? "To copy what differs, Preview again and run: go Back to Preview, or use Preview in the main window. Verify Again checks everything once more."
                         : "Verify Again checks everything once more.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                List(report.types, id: \.typeKey) { result in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(ObjectRegistry.type(result.typeKey)?.displayName ?? result.typeKey)
                            Spacer()
                            Text("\(result.sourceCount) source / \(result.destCount.map(String.init) ?? "?") destination")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("\(result.sourceCount) on the source, "
                                                    + (result.destCount.map { "\($0) on the destination" } ?? "destination count unknown"))
                        }
                        if let reason = result.notChecked {
                            Label("Not checked: \(reason)", systemImage: "questionmark.circle")
                                .font(.caption)
                                .statusColor(.orange)
                        }
                        ForEach(result.discrepancies, id: \.self) { item in
                            Label(item, systemImage: "xmark.circle")
                                .font(.caption)
                                .statusColor(.orange)
                        }
                        ForEach(result.blocked, id: \.self) { item in
                            Label(item, systemImage: "hand.raised")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Button("Export Report…") { exportReport(report) }
            } else if appState.verifyStopped {
                Label("Verify stopped. Verify Again checks every object once more.", systemImage: "stop.circle")
                    .foregroundStyle(.secondary)
            } else {
                Text("Plans again and checks that every object is now Unchanged.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            WizardFooter {
                if appState.isVerifying {
                    StopReadingButton { appState.stopVerify() }
                } else if appState.verifyReport == nil {
                    Button(appState.verifyStopped ? "Verify Again" : "Verify") { appState.verify() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    if appState.verifyReport?.isClean == false {
                        Button("Verify Again") { appState.verify() }
                            .disabled(appState.isVerifying)
                    }
                    Button("Done") { done() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding()
    }

    private func exportReport(_ report: VerifyReport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "clone-verify-\(appState.destTenant?.name ?? "report").txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try report.exportText(date: Date()).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            appState.lastError = .notSaved(title: "The Verification Report", what: "The verification report",
                                           error.localizedDescription)
        }
    }
}

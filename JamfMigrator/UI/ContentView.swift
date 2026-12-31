//
//  ContentView.swift
//  JamfMigrator
//
//  The three-part window: sidebar (tenants + object types), object list, and
//  the diff inspector. Delete mode shows a red banner and a red Run button,
//  and every run in delete mode asks for confirmation with the tenant's name
//  and the planned counts.
//

import JTKit
import SwiftUI

struct ContentView: View {

    @Environment(AppState.self) private var appState
    @Environment(UpdateChecker.self) private var updates
    /// The window's Edit › Undo, for checks and the type selection.
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openSettings) private var openSettings
    @State private var showRunConfirmation = false
    @State private var showRunSheet = false
    @State private var showCloneWizard = false
    @State private var showWipeWizard = false
    /// The delete mode banner's height, which grows when its text wraps.
    @State private var bannerHeight: CGFloat = 0

    var body: some View {
        @Bindable var appState = appState
        // the split view doesn't pass the banner's safe area on to its
        // columns: without this it covers their first rows
        let belowBanner = appState.mode == .delete ? bannerHeight : 0

        NavigationSplitView {
            SidebarView()
                .padding(.top, belowBanner)
                .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } content: {
            ObjectListView()
                .padding(.top, belowBanner)
                .navigationSplitViewColumnWidth(min: 320, ideal: 420)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tourAnchor(TourAnchorID.plan)
        } detail: {
            // the diff's three columns stay readable
            InspectorView()
                .padding(.top, belowBanner)
                .navigationSplitViewColumnWidth(min: 360, ideal: 480)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tourAnchor(TourAnchorID.inspector)
        }
        // the three columns' minimums (240 + 320 + 360) and their dividers
        // fit; the height keeps Clone Tenant's and Wipe Tenant's sheets
        // inside the window
        .frame(minWidth: Self.minimumWidth, minHeight: Self.minimumHeight)
        .guidedTour(appState.tour)
        .safeAreaInset(edge: .top, spacing: 0) {
            if appState.mode == .delete {
                DeleteModeBanner()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bannerHeight = $0 }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // why Run is off although there is a plan; also at the top of
            // the object list (ObjectListView)
            RunBlockedNotice(placement: "bottom")
                .background(.bar)
        }
        .toolbar {
            // the mode changes what every other control does: its own item
            ToolbarItem {
                Picker("Mode", selection: $appState.mode) {
                    Label("Copy", systemImage: "doc.on.doc").tag(RunMode.copy)
                    Label("Delete", systemImage: "trash").tag(RunMode.delete)
                }
                .pickerStyle(.segmented)
                .disabled(!appState.canChangeTenants)
                .help("Delete mode stays on for the session (⌘D). The app always launches in Copy mode.")
            }

            ToolbarSpacer(.fixed)

            ToolbarItemGroup {
                if appState.mode == .copy {
                    Button("Clone Tenant", systemImage: "wand.and.stars") {
                        showCloneWizard = true
                    }
                    .disabled(!appState.canClone)
                    .help("Opens the guided clone flow: connect, map, preview, run, and verify.")
                } else {
                    Button("Wipe Tenant", systemImage: "xmark.bin") {
                        showWipeWizard = true
                    }
                    .tint(.red)
                    .disabled(!appState.canWipe)
                    .help("Deletes every selected object type from the tenant, behind gates: a preview, a backup, and typing the tenant’s name.")
                }

                Button("Preview", systemImage: "eye") {
                    appState.preview()
                }
                .disabled(!appState.canPreview)
                .help("Dry run: read both tenants and show what would change.")
            }

            // last, and the only prominent item
            ToolbarItem {
                Button("Run", systemImage: appState.mode == .delete ? "trash.fill" : "play.fill") {
                    showRunConfirmation = true
                }
                .tint(appState.mode == .delete ? .red : nil)
                .buttonStyle(.borderedProminent)
                .disabled(!appState.canRun)
                .help(appState.runBlockedReason ?? "Carries out the plan Preview showed: the checked objects only.")
            }
        }
        // demo mode on or off, or another tenant: the plan is for other tenants
        .onChange(of: appState.demo.isOn) { appState.tenantsChanged(demoSwitched: true) }
        .onChange(of: appState.tenantPairKey) { appState.tenantsChanged(demoSwitched: false) }
        .onChange(of: appState.cloneRequested) { takeMenuRequests() }
        .onChange(of: appState.wipeRequested) { takeMenuRequests() }
        .onChange(of: appState.runRequested) { takeMenuRequests() }
        .onChange(of: appState.showResultsRequested) { takeMenuRequests() }
        // a menu command chosen while the window was closed opens it first
        .onAppear {
            appState.undoManager = undoManager
            takeMenuRequests()
        }
        .onChange(of: undoManager) { appState.undoManager = undoManager }
        .confirmationDialog(runConfirmationTitle, isPresented: $showRunConfirmation) {
            Button(appState.runConfirmationButton, role: appState.mode == .delete ? .destructive : nil) {
                if appState.run() {
                    showRunSheet = true
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(runConfirmationMessage)
        }
        .sheet(isPresented: $showRunSheet) {
            RunView()
        }
        .sheet(isPresented: $showCloneWizard) {
            CloneWizard()
        }
        .sheet(isPresented: $showWipeWizard) {
            WipeWizard()
        }
        .sheet(isPresented: .init(
            get: { updates.isPresented },
            set: { updates.isPresented = $0 })) {
            UpdateView()
                .environment(updates)
        }
        // each problem has its own title, and a button for its next step
        .alert(appState.lastError?.title ?? "", isPresented: .init(
            get: { appState.lastError != nil },
            set: { if !$0 { appState.lastError = nil } }), presenting: appState.lastError) { problem in
            // plain buttons: an alert shows only those; the message names the Settings tab
            switch problem.action {
            case .previewAgain?:
                Button("Preview Again") { appState.preview() }
                Button("Cancel", role: .cancel) {}
            case .openSettings?:
                Button("Open Settings") { openSettings() }
                Button("Cancel", role: .cancel) {}
            case nil:
                Button("OK", role: .cancel) {}
            }
        } message: { problem in
            Text(problem.message)
        }
    }

    /// Migration › Run, Clone Tenant… and Wipe Tenant… from the menu bar:
    /// the same confirmation and wizards as the toolbar buttons.
    private func takeMenuRequests() {
        if appState.cloneRequested {
            appState.cloneRequested = false
            if appState.canClone { showCloneWizard = true }
        }
        if appState.wipeRequested {
            appState.wipeRequested = false
            if appState.canWipe { showWipeWizard = true }
        }
        if appState.runRequested {
            appState.runRequested = false
            if appState.canRun { showRunConfirmation = true }
        }
        if appState.showResultsRequested {
            appState.showResultsRequested = false
            // the run sheet, read-only: the plan is done, so nothing can run
            // from it; not over a wizard, which shows the run itself
            if appState.lastRunResults != nil, !showCloneWizard, !showWipeWizard { showRunSheet = true }
        }
    }

    /// The window's minimum width: the three columns' minimums and the dividers.
    static let minimumWidth: CGFloat = 240 + 320 + 360 + 20
    /// Taller than the Clone Tenant (480) and Wipe Tenant (500) sheets.
    static let minimumHeight: CGFloat = 560

    private var runConfirmationTitle: String { appState.runConfirmationTitle }

    private var runConfirmationMessage: String { appState.runConfirmationMessage }
}

/// Why Run is off although there is a plan, in the same words as Run's
/// tooltip: at the top of the object list and in the bar at the bottom.
struct RunBlockedNotice: View {
    @Environment(AppState.self) private var appState
    /// "top" or "bottom", for the UI tests.
    let placement: String

    var body: some View {
        if !appState.isRunning, !appState.isPlanning, let reason = appState.runBlockedReason {
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.callout)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(reason)
                .accessibilityIdentifier("run-blocked-\(placement)")
        }
    }
}

/// Delete mode's banner across the window: which tenant a run deletes
/// from, and the way back to Copy.
struct DeleteModeBanner: View {
    @Environment(AppState.self) private var appState

    /// #C41E3A in both appearances: white text on it is 5.8:1, where the
    /// system red in dark appearance (#FF453A) gave about 3.4:1.
    static let backgroundRGB: (red: Double, green: Double, blue: Double) = (0xC4 / 255, 0x1E / 255, 0x3A / 255)
    static let background = Color(red: backgroundRGB.red, green: backgroundRGB.green, blue: backgroundRGB.blue)

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash.fill")
                .accessibilityHidden(true)
            Text(message)
                .fontWeight(.semibold)
                .lineLimit(2)
            Spacer()
            Button("Switch to Copy") { appState.mode = .copy }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!appState.canChangeTenants)
                .help("Leaves delete mode (⌘D).")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Self.background, in: .rect)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Delete mode")
    }

    private var message: String {
        if let tenant = appState.destTenant?.name {
            return "Delete mode: a run deletes the checked objects from \(tenant)."
        }
        return "Delete mode: choose the tenant to delete from."
    }
}

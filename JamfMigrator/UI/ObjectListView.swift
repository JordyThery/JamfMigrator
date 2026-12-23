//
//  ObjectListView.swift
//  JamfMigrator
//
//  The middle column: the selected type's objects with their dry-run outcome,
//  a search field, and per-object checkboxes to exclude objects from the run.
//

import JTKit
import SwiftUI

struct ObjectListView: View {

    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState

        Group {
            if appState.isPlanning {
                PlanningProgressView()
            } else if appState.plan == nil, let report = appState.lastRunResults {
                RunFinishedView(report: report)
            } else if appState.plan == nil, appState.previewStopped {
                ContentUnavailableView {
                    Label("Preview Stopped", systemImage: "stop.circle")
                } description: {
                    Text("Nothing was changed. Preview again to see what would change.")
                } actions: {
                    Button("Preview Again") { appState.preview() }
                        .disabled(!appState.canPreview)
                }
            } else if appState.plan == nil {
                ContentUnavailableView("No Preview Yet",
                                       systemImage: "eye",
                                       description: Text("Select the tenants, then click Preview to see what would change."))
            } else if appState.selectedTypeKey == nil || appState.selectedTypeKey == AppState.summaryKey {
                PlanSummaryView()
            } else if let plan = appState.plan,
                      Self.listContent(plan: plan, typeKey: appState.selectedTypeKey, search: "", matches: 0) == .notInPreview {
                // checked after this Preview, or unchecked: not read, not empty
                NotInPreviewView(typeKey: appState.selectedTypeKey ?? "")
            } else {
                // the filter only shows where it filters: a type's objects
                typeList
                    .searchable(text: $appState.searchText, placement: .automatic, prompt: "Filter \(typeTitle)")
            }
        }
        // why Run is off, next to the list it is about (also at the window's bottom)
        .safeAreaBar(edge: .top) {
            RunBlockedNotice(placement: "top")
        }
        .navigationTitle(typeTitle)
        .toolbar {
            if let typeKey = appState.listedTypeKey {
                let name = ObjectRegistry.type(typeKey)?.displayName ?? typeKey
                ToolbarItem {
                    Menu("Select", systemImage: "checklist") {
                        Button("Check All \(name)") {
                            appState.setAllIncluded(true, typeKey: typeKey)
                        }
                        Button("Uncheck All \(name)") {
                            appState.setAllIncluded(false, typeKey: typeKey)
                        }
                    }
                    .help("Check or uncheck every object of this type for the run (Migration menu).")
                }
            }
        }
    }

    @ViewBuilder private var typeList: some View {
        @Bindable var appState = appState
        if let plan = appState.plan,
           Self.listContent(plan: plan, typeKey: appState.selectedTypeKey, search: appState.searchText,
                            matches: filteredEntries.count) == .noMatches {
            ContentUnavailableView.search(text: appState.searchText)
        } else {
            List(selection: $appState.selectedObjectID) {
                Section {
                    ForEach(filteredEntries) { entry in
                        ObjectRow(entry: entry)
                            .tag(entry.id)
                    }
                } header: {
                    if let typeKey = appState.selectedTypeKey {
                        TypeCounts(typeKey: typeKey, shown: filteredEntries.count)
                    }
                }
            }
        }
    }

    /// What the middle column shows for a plan and the selected type.
    enum ListContent: Equatable {
        case summary
        /// A type that wasn't part of this Preview: not read, not empty.
        case notInPreview
        /// A filter that matches none of the type's objects.
        case noMatches
        /// The type's objects (or "No objects" for a type that has none).
        case objects
    }

    static func listContent(plan: MigrationPlan, typeKey: String?, search: String, matches: Int) -> ListContent {
        guard let typeKey, typeKey != AppState.summaryKey else { return .summary }
        guard plan.typeKeys.contains(typeKey) else { return .notInPreview }
        if !search.isEmpty && matches == 0 { return .noMatches }
        return .objects
    }

    private var typeTitle: String {
        guard appState.plan != nil else { return "Objects" }
        if appState.selectedTypeKey == nil || appState.selectedTypeKey == AppState.summaryKey { return "Summary" }
        return appState.selectedTypeKey.flatMap { ObjectRegistry.type($0)?.displayName } ?? "Objects"
    }

    private var filteredEntries: [ObjectPlan] {
        guard let plan = appState.plan, let typeKey = appState.selectedTypeKey else { return [] }
        let entries = plan.entries(for: typeKey)
        guard !appState.searchText.isEmpty else { return entries }
        return entries.filter { $0.name.localizedCaseInsensitiveContains(appState.searchText) }
    }
}

/// After a run that finished its plan: how it went, the run sheet again
/// (read-only), and the next Preview.
struct RunFinishedView: View {
    @Environment(AppState.self) private var appState
    let report: RunReport

    var body: some View {
        ContentUnavailableView {
            Label("Run Finished", systemImage: "checkmark.circle")
        } description: {
            Text(Self.description(report))
        } actions: {
            Button("Show Results") { appState.showResultsRequested = true }
                .help("Opens the run’s results again: per type, and anything to review after the run.")
            Button("Preview Again") { appState.preview() }
                .disabled(!appState.canPreview)
        }
    }

    /// "3 created, 1 updated, 12 unchanged. Preview again to plan the next run."
    static func description(_ report: RunReport) -> String {
        "\(ReportSummary.summary(for: report.entries)). Preview again to plan the next run."
    }
}

/// A type that wasn't part of this Preview: why, and the way to see it.
private struct NotInPreviewView: View {
    @Environment(AppState.self) private var appState
    let typeKey: String

    var body: some View {
        let type = ObjectRegistry.type(typeKey)
        if type?.requiresGateway == true && !appState.gatewayAvailable {
            ContentUnavailableView("Not in This Preview", systemImage: "bolt.horizontal.circle",
                                   description: Text(PreflightReport.gatewayOnlyReason))
        } else {
            ContentUnavailableView {
                Label("Not in This Preview", systemImage: "eye.slash")
            } description: {
                Text(appState.selectedTypeKeys.contains(typeKey)
                     ? "This type was checked after the last Preview. Preview again to see its objects."
                     : "This type isn’t checked. Check it and Preview again to see its objects.")
            } actions: {
                Button(appState.selectedTypeKeys.contains(typeKey) ? "Preview Again" : "Check and Preview") {
                    appState.setTypeSelected(true, typeKey: typeKey)
                    appState.preview()
                }
                .disabled(!appState.canPreview && appState.selectedTypeKeys.contains(typeKey))
            }
        }
    }
}

/// The selected type's outcomes in a line, and how many of its changes
/// are checked: "2 to create · 1 to update · 4 unchanged — 3 of 3 checked".
struct TypeCounts: View {
    @Environment(AppState.self) private var appState
    let typeKey: String
    /// How many rows the filter leaves.
    let shown: Int

    var body: some View {
        let entries = appState.plan?.entries(for: typeKey) ?? []
        let checked = entries.filter(appState.isIncluded).count
        Text(Self.summary(entries, checked: checked, shown: shown))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .textCase(nil)
            .accessibilityLabel(Self.spokenSummary(entries, checked: checked, shown: shown))
    }

    /// The same line for VoiceOver, with commas instead of "·" and "—".
    static func spokenSummary(_ entries: [ObjectPlan], checked: Int, shown: Int) -> String {
        summary(entries, checked: checked, shown: shown)
            .replacingOccurrences(of: " · ", with: ", ")
            .replacingOccurrences(of: " — ", with: "; ")
    }

    static func summary(_ entries: [ObjectPlan], checked: Int, shown: Int) -> String {
        var create = 0, update = 0, replace = 0, delete = 0, unchanged = 0, blocked = 0, kept = 0
        for entry in entries {
            switch entry.change {
            case .create: create += 1
            case .update: update += 1
            case .replace: replace += 1
            case .delete: delete += 1
            case .unchanged: unchanged += 1
            case .blocked: blocked += 1
            case .keep: kept += 1
            }
        }
        var parts = [String]()
        if create > 0 { parts.append("\(create) to create") }
        if update > 0 { parts.append("\(update) to update") }
        if replace > 0 { parts.append("\(replace) to replace") }
        if delete > 0 { parts.append("\(delete) to delete") }
        if unchanged > 0 { parts.append("\(unchanged) unchanged") }
        if blocked > 0 { parts.append("\(blocked) blocked") }
        if kept > 0 { parts.append("\(kept) kept") }
        var line = parts.isEmpty ? "No objects" : parts.joined(separator: " · ")
        let runnable = create + update + replace + delete
        if runnable > 0 { line += " — \(checked) of \(runnable) checked" }
        if shown < entries.count { line += " (\(shown) shown)" }
        return line
    }
}

private struct ObjectRow: View {
    @Environment(AppState.self) private var appState
    let entry: ObjectPlan

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: includedBinding)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("Include \(entry.name.isEmpty ? "this object" : entry.name)")
                .disabled(!entry.change.isRunnable)
                .help("Uncheck to leave this object out of the run.")
            Text(entry.name.isEmpty ? "(unnamed)" : entry.name)
                .lineLimit(1)
                .help(entry.name.isEmpty ? "(unnamed)" : entry.name)
                // the checkbox's label already says the name
                .accessibilityHidden(true)
            if let needing = appState.waitingOn(entry).first {
                StatusLabel("Needed by “\(needing.name)”", systemImage: "link", color: .orange)
                    .font(.caption)
                    .help("A checked object refers to this one, which the run would create. Check it, or uncheck the objects that need it.")
            }
            if !entry.warnings.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .help(entry.warnings.joined(separator: "\n"))
                    .accessibilityLabel("Warnings")
                    .accessibilityValue(entry.warnings.joined(separator: " "))
            }
            Spacer()
            ChangeBadge(change: entry.change)
        }
    }

    private var includedBinding: Binding<Bool> {
        Binding(
            get: { appState.isIncluded(entry) },
            set: { appState.setIncluded($0, entry) })
    }
}

/// A plan or run row's outcome: JTKit's `StatusBadge`, primary text on a
/// wash of the outcome's color (stronger under Increase Contrast), so the
/// word stays readable; nil color: the neutral badge.
struct OutcomeBadge: View {
    let label: String
    let color: Color?

    var body: some View {
        StatusBadge(label, style: color.map { .colored($0) } ?? .neutral)
    }
}

/// Labels below it get their status color on the symbol only; the text
/// stays primary (`StatusLabel` for a single one).
struct StatusIconLabelStyle: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon.foregroundStyle(color)
        }
    }
}

extension View {
    /// The status color on the symbols of the labels below, not their text.
    func statusColor(_ color: Color) -> some View {
        labelStyle(StatusIconLabelStyle(color: color))
    }
}

/// A status line whose symbol carries the color and whose text stays in the
/// primary color, so it reads at full contrast and doesn't rely on color.
struct StatusLabel: View {
    let text: String
    let systemImage: String
    let color: Color

    init(_ text: String, systemImage: String, color: Color) {
        self.text = text
        self.systemImage = systemImage
        self.color = color
    }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(color)
        }
    }
}

/// A planned change's badge.
struct ChangeBadge: View {
    let change: PlannedChange

    var body: some View {
        OutcomeBadge(label: label, color: color)
    }

    private var label: String {
        switch change {
        case .create: "Create"
        case .update: "Update"
        case .replace: "Replace"
        case .unchanged: "Unchanged"
        case .blocked: "Blocked"
        case .delete: "Delete"
        case .keep: "Kept"
        }
    }

    private var color: Color? {
        switch change {
        case .create: .green
        case .update: .blue
        case .replace: .purple
        case .unchanged: nil
        case .blocked: .orange
        case .delete: .red
        case .keep: nil
        }
    }
}

extension PlannedChange {
    /// Whether a run would touch this object at all.
    var isRunnable: Bool {
        switch self {
        case .create, .update, .replace, .delete: true
        case .unchanged, .blocked, .keep: false
        }
    }
}

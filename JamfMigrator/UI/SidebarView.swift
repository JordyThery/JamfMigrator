//
//  SidebarView.swift
//  JamfMigrator
//
//  Source and destination tenants, then the object types grouped by step,
//  each with its selection checkbox and the plan's counts.
//

import JTKit
import SwiftUI

struct SidebarView: View {

    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState

        List(selection: $appState.selectedTypeKey) {
            Section("Tenants") {
                if appState.mode == .copy {
                    TenantPicker(title: "Source", role: appState.sourceRole)
                }
                TenantPicker(title: appState.mode == .copy ? "Destination" : "Tenant", role: appState.destinationRole)
                if appState.tenantStore.tenants.isEmpty {
                    SettingsTabLink(SettingsTabName.connections) { Text("Add tenants in Settings…") }
                        .buttonStyle(.link)
                    if !appState.demo.isOn {
                        Button("Try Demo Mode") { appState.demo.requestSwitch(to: true) }
                            .buttonStyle(.link)
                            .help(DemoMode.helpText)
                    }
                }
                if let preflight = appState.preflight, appState.mode == .copy {
                    PreflightSummary(preflight: preflight)
                }
            }
            .tourAnchor(TourAnchorID.tenants)

            Section {
                if appState.plan != nil {
                    Label("Summary", systemImage: "list.bullet.rectangle")
                        .tag(AppState.summaryKey)
                }
                // a click target of at least 20 pt, apart enough not to hit
                // the wrong one (both can be undone)
                HStack(spacing: 14) {
                    Button {
                        appState.setAllTypesSelected(true)
                    } label: {
                        Text("Check All").frame(minHeight: 20).contentShape(.rect)
                    }
                    .help("Checks every object type for the next Preview.")
                    Button {
                        appState.setAllTypesSelected(false)
                    } label: {
                        Text("Uncheck All").frame(minHeight: 20).contentShape(.rect)
                    }
                    .help("Unchecks every object type. Edit › Undo puts them back.")
                    Spacer()
                }
                .buttonStyle(.link)
                .font(.callout)
            } header: {
                Text("Object Types")
            }
            .tourAnchor(TourAnchorID.objectTypes)

            ForEach(steps, id: \.self) { step in
                Section("Step \(step)") {
                    ForEach(types(in: step)) { type in
                        TypeRow(type: type)
                            .tourAnchor(TourAnchorID.objectTypes)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var steps: [Int] {
        Array(Set(ObjectRegistry.types.map(\.step))).sorted()
    }

    private func types(in step: Int) -> [ObjectType] {
        ObjectRegistry.types.filter { $0.step == step }
    }
}

/// One role's tenant: JTKit's connection picker (the same items as the
/// Connection menu), with Demo Mode below the tenants.
private struct TenantPicker: View {
    @Environment(AppState.self) private var appState
    let title: String
    let role: ConnectionRole

    var body: some View {
        LabeledContent(title) {
            ConnectionPicker(store: appState.tenantStore.connections, role: role, editTitle: "Edit Tenants…") {
                DemoModeToggle(demo: appState.demo)
                    .disabled(appState.isRunning || appState.isPlanning)
            }
            // long names ("Contoso Destination (Demo)") shorten in a narrow sidebar
            .lineLimit(1)
            .truncationMode(.middle)
        }
        // a run keeps the tenants it started with
        .disabled(!appState.canChangeTenants)
    }
}

struct PreflightSummary: View {
    let preflight: PreflightReport

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            let ok = preflight.isReady && preflight.flaggedTypes.isEmpty
            if let unreachable = Self.unreachableLine(preflight) {
                // a tenant that didn't answer says so, never "? → ?"
                Label(unreachable, systemImage: "xmark.circle.fill")
                    .statusColor(.red)
                    .textSelection(.enabled)
            } else {
                Label(Self.versionLine(preflight), systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .statusColor(ok ? .green : .orange)
                    .accessibilityLabel(Self.spokenVersionLine(preflight))
            }
            ForEach([("No permission", preflight.missingPermissionTypes),
                     ("Not found", preflight.notFoundTypes),
                     ("Couldn’t check", preflight.uncheckedTypes)].filter { !$0.1.isEmpty }, id: \.0) { title, keys in
                Text("\(title): \(PreflightReport.displayNames(keys))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(preflight.grants, id: \.tenant) { grant in
                Text("\(grant.tenant): \(grant.text)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if !preflight.destinationIsEmpty {
                Text("The destination isn’t empty.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    /// "Source unreachable: …", for each tenant that didn't answer; nil when both did.
    static func unreachableLine(_ preflight: PreflightReport) -> String? {
        var lines = [String]()
        if !preflight.source.reachable { lines.append("Source unreachable: \(preflight.source.error ?? "No response.")") }
        if !preflight.destination.reachable { lines.append("Destination unreachable: \(preflight.destination.error ?? "No response.")") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    static func versionLine(_ preflight: PreflightReport) -> String {
        "\(preflight.source.version ?? "?") → \(preflight.destination.version ?? "?")"
    }

    /// The version line for VoiceOver, without the arrow.
    static func spokenVersionLine(_ preflight: PreflightReport) -> String {
        "Jamf Pro \(preflight.source.version ?? "unknown") to \(preflight.destination.version ?? "unknown")"
    }
}

private struct TypeRow: View {
    @Environment(AppState.self) private var appState
    let type: ObjectType

    var body: some View {
        @Bindable var appState = appState
        let unavailable = type.requiresGateway && !appState.gatewayAvailable
        HStack {
            Toggle(type.displayName, isOn: .init(
                get: { !unavailable && appState.selectedTypeKeys.contains(type.key) },
                set: { included in appState.setTypeSelected(included, typeKey: type.key) }))
                .toggleStyle(.checkbox)
            Spacer()
            if unavailable {
                Image(systemName: "bolt.horizontal.circle")
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Needs the Jamf Platform API gateway")
            } else if let plan = appState.plan {
                PlanBadge(entries: plan.entries(for: type.key), mode: plan.mode)
            }
        }
        .disabled(unavailable)
        .foregroundStyle(unavailable ? .secondary : .primary)
        .help(unavailable
              ? PreflightReport.gatewayOnlyReason
              : "Check to include \(type.displayName) in Preview; click the row to see its objects.")
        .tag(type.key)
    }
}

/// A type's counts in words: "3 create · 1 update · 7 unchanged" in copy
/// mode, "12 delete" in delete mode; the full sentence in its help.
private struct PlanBadge: View {
    let entries: [ObjectPlan]
    let mode: RunMode

    var body: some View {
        if !entries.isEmpty {
            Text(summary)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(spokenSummary)
                .accessibilityLabel(spokenSummary)
        }
    }

    private var spokenSummary: String {
        var create = 0, update = 0, unchanged = 0, blocked = 0, delete = 0
        for entry in entries {
            switch entry.change {
            case .create: create += 1
            case .update, .replace: update += 1
            case .unchanged: unchanged += 1
            case .blocked: blocked += 1
            case .delete: delete += 1
            case .keep: break
            }
        }
        if mode == .delete { return "\(delete) to delete" }
        return [(create, "to create"), (update, "to update"), (unchanged, "unchanged"), (blocked, "blocked")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    private var summary: String {
        var create = 0, update = 0, unchanged = 0, blocked = 0, delete = 0
        for entry in entries {
            switch entry.change {
            case .create: create += 1
            case .update, .replace: update += 1
            case .unchanged: unchanged += 1
            case .blocked: blocked += 1
            case .delete: delete += 1
            case .keep: break
            }
        }
        if mode == .delete { return "\(delete) delete" }
        var parts = [String]()
        if create > 0 { parts.append("\(create) create") }
        if update > 0 { parts.append("\(update) update") }
        if unchanged > 0 { parts.append("\(unchanged) unchanged") }
        if blocked > 0 { parts.append("\(blocked) blocked") }
        return parts.joined(separator: " · ")
    }
}

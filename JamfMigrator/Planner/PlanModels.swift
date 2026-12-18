//
//  PlanModels.swift
//  JamfMigrator
//
//  What a dry run decides for each object. Nothing here touches the network.
//

import Foundation

/// The planned outcome for one object. `replace`: delete and recreate,
/// Compliance Benchmarks only.
enum PlannedChange: Sendable, Equatable, Codable {
    /// The object isn't on the destination yet.
    case create
    /// The object exists on the destination but differs; see the diff.
    case update(destId: String)
    /// The object exists but can't be updated in place (Compliance Benchmarks
    /// only): it will be deleted and recreated. Needs confirmation.
    case replace(destId: String)
    /// The object exists and is identical. It will be skipped.
    case unchanged(destId: String)
    /// The object can't be migrated; the reason says why.
    case blocked(reason: String)
    /// Delete mode: the object will be removed from the tenant.
    case delete
    /// Delete mode: a built-in that is kept, with the reason.
    case keep(reason: String)
}

/// One field-level difference between the normalized source and destination
/// payloads, e.g. path "general/frequency", source "Once per day", destination
/// "Ongoing".
struct DiffEntry: Sendable, Equatable, Codable {
    let path: String
    let source: String?
    let destination: String?
}

struct ObjectPlan: Sendable, Equatable, Codable, Identifiable {
    let typeKey: String
    let objectId: String
    let name: String
    let change: PlannedChange
    var warnings: [String] = []
    var diff: [DiffEntry] = []
    /// What Preview saw, as a SHA-256 of the object as it was compared: the
    /// source object, and for an update the destination object. Run makes the
    /// same comparison right before writing and stops if either differs.
    var sourceDigest: String? = nil
    var destDigest: String? = nil
    /// Objects this object refers to that the run will create first
    /// (registry key and name), e.g. a script's new category. Unticking one
    /// of them blocks Run while this object stays ticked.
    var plannedDependencies: [PlannedDependency] = []
    /// The object (or the whole type, for "(all objects)") couldn't be read:
    /// Verify reports such a type as not checked, never as passed.
    var isReadFailure = false

    var id: String { "\(typeKey)/\(objectId)" }
}

/// A reference to an object the same run creates.
struct PlannedDependency: Sendable, Hashable, Codable {
    let typeKey: String
    let name: String
}

struct MigrationPlan: Sendable, Codable {
    var mode: RunMode = .copy
    var entries: [ObjectPlan] = []
    /// The types Preview planned; Run carries out these, never the current
    /// selection.
    var typeKeys: Set<String> = []
    /// This Preview: a run journal belongs to one plan, so only Resume Run
    /// of this plan skips what an earlier run of it finished.
    var id = UUID()
    /// Why the whole plan can't run, e.g. a delete plan that would leave no
    /// account with full access and the Administrator privilege set
    /// (`MigrationPlanner.administratorBlockReason`). Nil when it can.
    var blockedReason: String? = nil

    /// Every Create, Update, Replace and Delete row, per registry key: the
    /// ticks right after Preview.
    var runnableIds: [String: Set<String>] {
        var ids = [String: Set<String>]()
        for entry in entries where entry.change.isRunnable { ids[entry.typeKey, default: []].insert(entry.objectId) }
        return ids
    }

    func entries(for typeKey: String) -> [ObjectPlan] {
        entries.filter { $0.typeKey == typeKey }
    }

    /// Counts per change kind, for the sidebar and the confirmation dialogs.
    var counts: (create: Int, update: Int, replace: Int, unchanged: Int, blocked: Int, delete: Int, keep: Int) {
        var create = 0, update = 0, replace = 0, unchanged = 0, blocked = 0, delete = 0, keep = 0
        for entry in entries {
            switch entry.change {
            case .create: create += 1
            case .update: update += 1
            case .replace: replace += 1
            case .unchanged: unchanged += 1
            case .blocked: blocked += 1
            case .delete: delete += 1
            case .keep: keep += 1
            }
        }
        return (create, update, replace, unchanged, blocked, delete, keep)
    }

    /// Everything that would actually change, i.e. what the confirmation shows.
    var changeCount: Int {
        let counts = counts
        return counts.create + counts.update + counts.replace + counts.delete
    }

    // MARK: Read failures

    /// The types Preview couldn't read, wholly or in part (a tenant that
    /// didn't answer, a missing permission, an object that couldn't be
    /// fetched), in registry order. Such a plan can't tell whether the
    /// tenants match, so it never reads as "Nothing to do".
    var unreadTypeKeys: [String] {
        let unread = Set(entries.filter(\.isReadFailure).map(\.typeKey))
        return ObjectRegistry.types.map(\.key).filter(unread.contains)
    }

    var hasReadFailures: Bool { entries.contains(where: \.isReadFailure) }

    /// The first read failure, as "Scripts: <Jamf's reason>".
    var firstReadFailure: String? {
        guard let entry = entries.first(where: \.isReadFailure), case .blocked(let reason) = entry.change else { return nil }
        let type = ObjectRegistry.type(entry.typeKey)?.displayName ?? entry.typeKey
        return entry.objectId == "-" ? "\(type): \(reason)" : "\(type) › “\(entry.name)”: \(reason)"
    }

    /// The read-failure line shown above a plan: which types Preview
    /// couldn't read. Nil when it read everything.
    var readFailureLine: String? {
        let keys = unreadTypeKeys
        guard !keys.isEmpty else { return nil }
        let names = keys.map { ObjectRegistry.type($0)?.displayName ?? $0 }
        return "Preview couldn’t read \(ListFormatter.localizedString(byJoining: names)), so the plan may be incomplete. Fix the reason given, then Preview again."
    }

    /// The plan's outcome in a line, for the summary's header.
    /// - Parameter checkedChanges: the checked Create, Update, Replace and
    ///   Delete rows (`AppState.effectiveChangeCount`).
    func outcomeLine(checkedChanges: Int) -> String {
        if checkedChanges > 0 {
            // a plan Blocked as a whole never runs: the reason shows with Run
            return blockedReason == nil
                ? "Select a type below or in the sidebar to review its objects, then Run."
                : "Select a type below or in the sidebar to review its objects."
        }
        if hasReadFailures {
            // a type that couldn't be read may still hold differences
            return mode == .copy
                ? "Nothing to run, but Preview couldn’t read every type, so it can’t tell whether the destination matches."
                : "Nothing to run, but Preview couldn’t read every type, so it can’t tell what is left to delete."
        }
        if changeCount > 0 {
            return "Every change is unchecked. Check the objects to include in the run."
        }
        if let blocked = blockedNothingToRunLine { return blocked }
        return mode == .copy ? "Nothing to do — the destination already matches." : "Nothing to delete."
    }

    /// A copy plan with nothing to run but Blocked rows: it doesn't say the
    /// destination matches. Nil otherwise.
    var blockedNothingToRunLine: String? {
        let blocked = counts.blocked
        guard mode == .copy, changeCount == 0, blocked > 0 else { return nil }
        return "Nothing to run: \(Plural.count(blocked, "object")) \(blocked == 1 ? "is" : "are") blocked. Select a type to see why."
    }
}

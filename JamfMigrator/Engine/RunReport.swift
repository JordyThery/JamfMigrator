//
//  RunReport.swift
//  JamfMigrator
//
//  The outcome of a migration or delete run, one entry per object.
//

import Foundation
import JTKit

struct RunReportEntry: Codable, Sendable, Equatable, Identifiable {
    let type: String
    let objectId: String
    let objectName: String
    let status: ObjectStatus
    var warnings: [String] = []

    /// Unique in a report: ids repeat across types, and a whole type's row
    /// is "-".
    var id: String { "\(type)/\(objectId)" }
}

struct RunReport: Codable, Sendable {
    var entries: [RunReportEntry] = []
    /// Set when the run stopped because something changed since Preview (an
    /// object, or Settings › Secrets, or the mappings): what, in words. Never
    /// a secret's value.
    var stopReason: String? = nil
    /// Set when Stop ended the run before every checked row was carried
    /// out: the plan and the journal stay, so Resume Run carries on.
    var wasStopped = false
    /// How many checked rows the run was asked to carry out.
    var checkedCount = 0
    /// Files the run couldn't write, in words: the run journal (so Resume
    /// Run may not know what was done) and payload exports. Added in 1.3.0;
    /// a report without it decodes as having none.
    var fileProblems: [String] = []

    /// The journal's save error, as the run sheet and the report say it.
    static func journalProblem(_ reason: String) -> String {
        "The run journal couldn’t be saved: \(reason) Resume Run may stop and ask for a new Preview."
    }

    /// Payload export files (Settings › Export; an object's source and
    /// written payloads are two files) that couldn't be written.
    static func exportProblem(count: Int, folder: String) -> String {
        "\(Plural.count(count, "export file")) couldn’t be written to \(folder). The activity log has the reasons."
    }

    /// The checked rows that are done (created, updated, unchanged or
    /// deleted), also those an earlier, stopped run of this plan finished.
    var doneCount: Int {
        entries.filter { $0.objectId != "-" && $0.status.isDone }.count
    }

    /// "12 of 300", for a stopped run.
    var doneOfChecked: String {
        "\(doneCount) of \(checkedCount)"
    }

    /// Whether a ticked row (registry key, source object id) has no entry
    /// yet: the run ended before it.
    func leftOut(_ ticked: [String: Set<String>]) -> Bool {
        let reported = Set(entries.map(\.id))
        return ticked.contains { key, ids in ids.contains { !reported.contains("\(key)/\($0)") } }
    }

    mutating func add(type: ObjectType, ref: ObjectRef, status: ObjectStatus, warnings: [String] = []) {
        entries.append(RunReportEntry(type: type.key, objectId: ref.id, objectName: ref.name,
                                      status: status, warnings: warnings))
    }

    func entries(for type: String) -> [RunReportEntry] {
        entries.filter { $0.type == type }
    }

    /// Everything that did not finish: failures and by-design blocks.
    var failures: [RunReportEntry] {
        entries.filter { !$0.status.isDone }
    }

    /// Only what a resumed run would retry: the real failures and the writes
    /// that couldn't be confirmed. Blocked entries are by design and must not
    /// keep a journal alive.
    var retryableFailures: [RunReportEntry] {
        entries.filter {
            switch $0.status {
            case .failed, .notConfirmed: true
            default: false
            }
        }
    }

    /// The objects a delete run actually deleted.
    var deletedCount: Int {
        entries.filter { $0.status == .deleted }.count
    }

    var entriesWithWarnings: [RunReportEntry] {
        entries.filter { !$0.warnings.isEmpty }
    }
}

extension RunReport {
    private enum CodingKeys: String, CodingKey {
        case entries, stopReason, wasStopped, checkedCount, fileProblems
    }

    /// Reads a report of any version: fields a version didn't have yet
    /// (`fileProblems` before 1.3.0) take their defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decodeIfPresent([RunReportEntry].self, forKey: .entries) ?? []
        stopReason = try container.decodeIfPresent(String.self, forKey: .stopReason)
        wasStopped = try container.decodeIfPresent(Bool.self, forKey: .wasStopped) ?? false
        checkedCount = try container.decodeIfPresent(Int.self, forKey: .checkedCount) ?? 0
        fileProblems = try container.decodeIfPresent([String].self, forKey: .fileProblems) ?? []
    }
}

/// Live progress, one event per finished object.
struct ProgressEvent: Sendable, Equatable {
    let type: String
    let objectName: String
    let completed: Int
    let total: Int
    let status: ObjectStatus
}

/// A finished run's report as text, saved to Application Support/JamfMigrator/
/// Run Reports, one file per run, so a record of what was created, updated,
/// deleted, skipped and failed survives quitting the app. Stopped runs are
/// saved too. Everything in it goes through JTKit's redaction.
struct RunReportFile {
    var report: RunReport
    var mode: RunMode
    /// Nil in delete mode, which works on one tenant.
    var sourceName: String?
    var destinationName: String
    var started: Date
    var finished: Date
    var wasStopped: Bool
    var appVersion = AppInfo.version

    /// e.g. 20261026-143205-copy.md, the date style of the exports and backups.
    var fileName: String {
        "\(Self.formatted(started, "yyyyMMdd-HHmmss"))-\(mode.rawValue).md"
    }

    /// Writes the report into `folder` and returns where. A second run in
    /// the same second gets a numbered name instead of replacing the first.
    func save(in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = (fileName as NSString).deletingPathExtension
        var url = folder.appendingPathComponent(fileName)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(number).md")
            number += 1
        }
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    var text: String {
        var lines = ["# Jamf Migrator run report"]
        if mode == .copy {
            lines.append("Copy · Source: \(sourceName ?? "?") → Destination: \(destinationName)")
        } else {
            lines.append("Delete · Tenant: \(destinationName)")
        }
        let day = Self.formatted(started, "yyyy-MM-dd")
        let end = Self.formatted(finished, day == Self.formatted(finished, "yyyy-MM-dd") ? "HH:mm:ss" : "yyyy-MM-dd HH:mm:ss")
        lines.append("Started \(Self.formatted(started, "yyyy-MM-dd HH:mm:ss")) · "
                     + "\(wasStopped ? "Stopped" : "Finished") \(end) · Jamf Migrator \(appVersion)")
        if let reason = report.stopReason {
            lines.append("Stopped: \(reason) Objects after that point weren’t touched.")
        } else if wasStopped {
            lines.append("The run was stopped before the end (\(report.doneOfChecked) done); objects after that point weren’t touched. Resume Run carries on where it left off.")
        }
        for problem in report.fileProblems {
            lines.append("Note: \(problem)")
        }

        let created = report.entries.filter { if case .created = $0.status { true } else { false } }
        let updated = report.entries.filter { if case .updated = $0.status { true } else { false } }
        let deleted = report.entries.filter { $0.status == .deleted }
        let skipped = report.entries.filter {
            switch $0.status {
            case .unchanged, .blocked: true
            default: false
            }
        }
        let failed = report.retryableFailures.filter { !$0.status.isNotConfirmed }
        let notConfirmed = report.retryableFailures.filter { $0.status.isNotConfirmed }

        var counts = mode == .copy
            ? ["Created \(created.count)", "Updated \(updated.count)"]
            : ["Deleted \(deleted.count)"]
        counts += ["Skipped \(skipped.count)", "Failed \(failed.count)"]
        if !notConfirmed.isEmpty { counts.append("Not confirmed \(notConfirmed.count)") }
        lines.append(counts.joined(separator: " · "))
        if report.entries.isEmpty {
            lines += ["", "Nothing was done."]
        }

        section("Failed", failed, into: &lines)
        section("Not Confirmed", notConfirmed, into: &lines)
        section("Skipped", skipped, into: &lines)
        section("Created", created, into: &lines)
        section("Updated", updated, into: &lines)
        section("Deleted", deleted, into: &lines)

        let warned = report.entriesWithWarnings
        if !warned.isEmpty {
            lines += ["", "## Review After the Run"]
            for entry in warned {
                for warning in entry.warnings {
                    lines.append("- \(Self.object(entry)): \(warning)")
                }
            }
        }
        return Redaction.text(lines.joined(separator: "\n") + "\n")
    }

    private func section(_ title: String, _ entries: [RunReportEntry], into lines: inout [String]) {
        guard !entries.isEmpty else { return }
        lines += ["", "## \(title)"]
        for entry in entries {
            lines.append("- \(Self.object(entry))\(Self.outcome(entry.status))")
        }
    }

    /// `Scripts › "Install Rosetta" (id 12)`, or `Policies › (all objects)`
    /// for a whole type.
    private static func object(_ entry: RunReportEntry) -> String {
        let type = ObjectRegistry.type(entry.type)?.displayName ?? entry.type
        guard entry.objectId != "-" else { return "\(type) › \(entry.objectName)" }
        let name = entry.objectName.isEmpty ? "(unnamed)" : "“\(entry.objectName)”"
        return "\(type) › \(name) (id \(entry.objectId))"
    }

    private static func outcome(_ status: ObjectStatus) -> String {
        switch status {
        case .created(let destId), .updated(let destId): " → id \(destId) on the destination"
        case .unchanged: ": unchanged"
        case .deleted: ""
        case .blocked(let reason), .failed(let reason), .notConfirmed(let reason): ": \(reason)"
        }
    }

    private static func formatted(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

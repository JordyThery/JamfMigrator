//
//  PayloadDiff.swift
//  JamfMigrator
//
//  Structural comparison of two normalized payloads. Classic XML is parsed
//  into dictionaries first so both API families diff the same way.
//

import Foundation
import JTKit

enum PayloadDiff {

    /// Field-level differences between two JSON-like values. Empty means the
    /// payloads are identical.
    static func diff(source: Any?, destination: Any?, path: String = "") -> [DiffEntry] {
        var entries = [DiffEntry]()
        compare(source, destination, path: path, into: &entries)
        return entries
    }

    /// `entries` with every secret hidden: a field whose name says it holds
    /// a password or secret, or a value that is one of `values` (Settings ›
    /// Secrets), shows JTKit's placeholder instead. The row stays, so the
    /// Inspector still says the field differs.
    static func hidingSecrets(_ entries: [DiffEntry], values: [String]) -> [DiffEntry] {
        let secrets = values.filter { !$0.isEmpty }
        return entries.map { entry in
            let field = entry.path.split(separator: "/").last.map(String.init) ?? entry.path
            let name = field.replacing(/\[\d+\]|#count/, with: "").lowercased()
            let namedSecret = ["password", "passwd", "passcode", "secret"].contains { name.contains($0) }
            func hidden(_ value: String?) -> String? {
                guard let value else { return nil }
                if namedSecret { return Redaction.placeholder }
                return secrets.contains(where: value.contains) ? Redaction.placeholder : value
            }
            return DiffEntry(path: entry.path, source: hidden(entry.source), destination: hidden(entry.destination))
        }
    }

    /// The value as `diff` sees it: every leaf by its path, with empty and
    /// missing left out, true and 1 alike; arrays with their count, and a
    /// mark for each dictionary and array. Two values have the same form
    /// exactly when `diff` finds no difference between them, so Run's check
    /// before writing (a digest of it) treats as equal what Preview does.
    static func comparedForm(_ value: Any?) -> [String: String] {
        var form = [String: String]()
        collect(value, path: "", into: &form)
        return form
    }

    private static func collect(_ value: Any?, path: String, into form: inout [String: String]) {
        switch value {
        case let dictionary as [String: Any]:
            form[path + "#dictionary"] = ""
            for (key, child) in dictionary {
                collect(child, path: path.isEmpty ? key : "\(path)/\(key)", into: &form)
            }
        case let array as [Any]:
            form[path + "#count"] = "\(array.count)"
            for (index, child) in array.enumerated() {
                collect(child, path: "\(path)[\(index)]", into: &form)
            }
        default:
            if let leaf = leaf(value) { form[path] = leaf }
        }
    }

    private static func compare(_ source: Any?, _ destination: Any?, path: String, into entries: inout [DiffEntry]) {
        switch (source, destination) {
        case (nil, nil), (is NSNull, is NSNull):
            return
        case (let a as [String: Any], let b as [String: Any]):
            for key in Set(a.keys).union(b.keys).sorted() {
                compare(a[key], b[key], path: path.isEmpty ? key : "\(path)/\(key)", into: &entries)
            }
        case (let a as [Any], let b as [Any]):
            if a.count != b.count {
                entries.append(DiffEntry(path: "\(path)#count", source: "\(a.count)", destination: "\(b.count)"))
            }
            for index in 0..<min(a.count, b.count) {
                compare(a[index], b[index], path: "\(path)[\(index)]", into: &entries)
            }
        default:
            let a = leaf(source)
            let b = leaf(destination)
            if a != b {
                entries.append(DiffEntry(path: path, source: a, destination: b))
            }
        }
    }

    private static func leaf(_ value: Any?) -> String? {
        switch value {
        case nil, is NSNull:
            return nil
        case let string as String where string.isEmpty:
            // Jamf normalizes absent fields to "" (package manifest fields,
            // for one): treat empty and missing as the same
            return nil
        case let number as NSNumber:
            // normalizes true/1 representations across JSON and XML strings
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : "\(number)"
        default:
            return "\(value!)"
        }
    }
}

/// Parses an XML document into nested dictionaries: text-only elements become
/// strings, repeated element names become arrays. Attributes are ignored —
/// Classic payloads carry data in elements.
final class XMLDictionary: NSObject, XMLParserDelegate {

    private var stack: [[String: Any]] = []
    private var textStack: [String] = []
    private var root: [String: Any] = [:]

    /// XML the parser rejected (a control character in a text field, for
    /// one): never compared as an empty object, which would read as
    /// "Unchanged" or a clean Verify.
    struct Unreadable: LocalizedError {
        let detail: String
        var errorDescription: String? { "The object’s XML couldn’t be read: \(detail)" }
    }

    static func parse(_ xml: String) throws -> [String: Any] {
        let converter = XMLDictionary()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = converter
        let parsed = parser.parse()
        if !parsed || parser.parserError != nil || !converter.didEnd {
            let detail = parser.parserError.map { error in
                "\(error.localizedDescription) (line \(parser.lineNumber), column \(parser.columnNumber))"
            } ?? "the parser stopped before the end"
            throw Unreadable(detail: detail)
        }
        return converter.root
    }

    private var didEnd = false

    func parserDidStartDocument(_ parser: XMLParser) {
        stack = [[:]]
        textStack = [""]
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        stack.append([:])
        textStack.append("")
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textStack[textStack.count - 1] += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        textStack[textStack.count - 1] += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName: String?) {
        let children = stack.removeLast()
        let text = textStack.removeLast().trimmingCharacters(in: .whitespacesAndNewlines)
        let value: Any = children.isEmpty ? text : children

        var parent = stack.removeLast()
        if let existing = parent[elementName] {
            if var array = existing as? [Any] {
                array.append(value)
                parent[elementName] = array
            } else {
                parent[elementName] = [existing, value]
            }
        } else {
            parent[elementName] = value
        }
        stack.append(parent)
    }

    func parserDidEndDocument(_ parser: XMLParser) {
        didEnd = true
        root = stack.last ?? [:]
    }
}

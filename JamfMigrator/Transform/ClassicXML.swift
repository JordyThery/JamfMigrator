//
//  ClassicXML.swift
//  JamfMigrator
//
//  Small string-based XML helpers for Classic API payloads. Payloads are
//  rewritten as strings on purpose: round-tripping through XMLDocument
//  reorders and re-escapes content the server is sensitive about.
//

import Foundation

enum ClassicXML {

    /// Removes every occurrence of `<tag>…</tag>` (and self-closing `<tag/>`).
    static func strippingTag(_ tag: String, from xml: String) -> String {
        // `.` matches newlines here; a plain lazy `.*?` keeps no
        // backtracking state per character, so a very large block (a
        // search listing thousands of computers) is still stripped
        var result = replacing(pattern: "<\(tag)>.*?</\(tag)>", in: xml, with: "")
        result = replacing(pattern: "<\(tag)/>", in: result, with: "")
        result = replacing(pattern: "<\(tag) [^>]*/>", in: result, with: "")
        return result
    }

    /// The unescaped text of the first `<tag>`, for leaf values that are
    /// compared or re-embedded (names, URIs). Use `value(of:)` for subtrees.
    static func text(of tag: String, in xml: String) -> String {
        unescape(value(of: tag, in: xml))
    }

    /// The raw content between the first `<tag>` and `</tag>`, or "".
    static func value(of tag: String, in xml: String) -> String {
        guard let start = xml.range(of: "<\(tag)>"),
              let end = xml.range(of: "</\(tag)>", range: start.upperBound..<xml.endIndex) else {
            return ""
        }
        return String(xml[start.upperBound..<end.lowerBound])
    }

    /// The raw content of every `<tag>` … `</tag>`, in order (Classic XML
    /// may repeat an element, e.g. a profile's `notification`).
    static func values(of tag: String, in xml: String) -> [String] {
        var found = [String]()
        var rest = xml[...]
        while let start = rest.range(of: "<\(tag)>"),
              let end = rest.range(of: "</\(tag)>", range: start.upperBound..<rest.endIndex) {
            found.append(String(rest[start.upperBound..<end.lowerBound]))
            rest = rest[end.upperBound...]
        }
        return found
    }

    /// Regex replace; case-insensitive and `.` matches newlines. The
    /// replacement is literal text: a `$1` or `\` in it (a password from
    /// Settings › Secrets) is written as it is, never read as a capture
    /// group or an escape.
    static func replacing(pattern: String, in xml: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return xml
        }
        return regex.stringByReplacingMatches(in: xml, options: [],
                                              range: NSRange(xml.startIndex..., in: xml),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
    }

    static func escape(_ text: String) -> String {
        var escaped = text.replacingOccurrences(of: "&", with: "&amp;")
        escaped = escaped.replacingOccurrences(of: "<", with: "&lt;")
        escaped = escaped.replacingOccurrences(of: ">", with: "&gt;")
        return escaped
    }

    /// Reverses the XML entity escaping on an extracted text value.
    static func unescape(_ text: String) -> String {
        var unescaped = text.replacingOccurrences(of: "&lt;", with: "<")
        unescaped = unescaped.replacingOccurrences(of: "&gt;", with: ">")
        unescaped = unescaped.replacingOccurrences(of: "&quot;", with: "\"")
        unescaped = unescaped.replacingOccurrences(of: "&apos;", with: "'")
        unescaped = unescaped.replacingOccurrences(of: "&#xA0;", with: "\u{00A0}")
        return unescaped.replacingOccurrences(of: "&amp;", with: "&")
    }
}

import Foundation

/// A GitHub-style pipe table stored as ordinary `<div>` lines.
///
/// `body_text` already writes one div per line, so the placeholder passes the
/// Notes HTML whitelist. The separator row is kept in the note and left out of
/// the CSV. Native cells are a later shortcut, and only when that shortcut is installed.
public enum NotesTable {
    /// Splits encoded CSV rows inside the shortcut. It is not a CSV character.
    public static let rowSeparator = "\u{241E}"

    public struct Placeholder: Equatable {
        public var rows: [[String]]
        public var csv: String
        public var placeholderHTML: String
    }

    struct Span {
        var range: Range<String.Index>
        var placeholder: Placeholder
    }

    /// Note id, then one line of CSV with `rowSeparator` between rows.
    /// The shortcut turns that separator back into newlines for Add Table to Note.
    public static func payload(noteID: String, csv: String) -> String {
        noteID + "\n" + csv.replacingOccurrences(of: "\n", with: rowSeparator) + "\n"
    }

    static func spans(in html: String) -> [Span] {
        let lines = lineRanges(in: html)
        var spans: [Span] = []
        var index = 0
        while index < lines.count {
            guard let header = cells(in: plainInner(String(html[lines[index]]))),
                  !isSeparator(header),
                  index + 1 < lines.count,
                  let separator = cells(in: plainInner(String(html[lines[index + 1]]))),
                  isSeparator(separator),
                  separator.count == header.count else {
                index += 1
                continue
            }
            var rows = [header]
            var last = index + 1
            var cursor = index + 2
            while cursor < lines.count {
                guard let row = cells(in: plainInner(String(html[lines[cursor]]))),
                      !isSeparator(row),
                      row.count == header.count,
                      row.allSatisfy({ !$0.contains(rowSeparator) && !$0.contains("\u{0}") }) else { break }
                rows.append(row)
                last = cursor
                cursor += 1
            }
            if header.contains(where: { $0.contains(rowSeparator) || $0.contains("\u{0}") }) {
                index += 1
                continue
            }
            let range = lines[index].lowerBound..<lines[last].upperBound
            let placeholderHTML = (index...last).map { String(html[lines[$0]]) }.joined(separator: "\n")
            spans.append(Span(
                range: range,
                placeholder: Placeholder(rows: rows, csv: csv(rows), placeholderHTML: placeholderHTML)
            ))
            index = last + 1
        }
        return spans
    }

    static func csv(_ rows: [[String]]) -> String {
        rows.map { row in row.map(csvField).joined(separator: ",") }.joined(separator: "\n")
    }

    static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func lineRanges(in html: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start = html.startIndex
        var index = html.startIndex
        while index < html.endIndex {
            if html[index] == "\n" {
                ranges.append(start..<index)
                index = html.index(after: index)
                start = index
            } else {
                index = html.index(after: index)
            }
        }
        ranges.append(start..<html.endIndex)
        return ranges
    }

    /// Inner text of a single `<div>` or `<p>` with no nested tags.
    private static func plainInner(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        for tag in ["div", "p"] {
            let open = "<\(tag)>"
            let close = "</\(tag)>"
            guard lower.hasPrefix(open), lower.hasSuffix(close) else { continue }
            let inner = trimmed.dropFirst(open.count).dropLast(close.count)
            if inner.contains("<") || inner.contains(">") || inner.contains("\r") { return nil }
            return NotesPlaceholder.unescape(String(inner))
        }
        return nil
    }

    /// Cells of a pipe row. A leading pipe is required. `\|` is a literal pipe.
    /// One-column lines are ignored so a stray pipe in prose is not a table.
    private static func cells(in line: String?) -> [String]? {
        guard var text = line?.trimmingCharacters(in: .whitespaces), text.hasPrefix("|") else { return nil }
        text.removeFirst()
        if text.hasSuffix("|") { text.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for character in text {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
                continue
            }
            if character == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                continue
            }
            current.append(character)
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        guard cells.count >= 2 else { return nil }
        return cells
    }

    private static func isSeparator(_ cells: [String]) -> Bool {
        !cells.isEmpty && cells.allSatisfy { cell in
            cell.range(of: #"^:?-{3,}:?$"#, options: .regularExpression) != nil
        }
    }
}

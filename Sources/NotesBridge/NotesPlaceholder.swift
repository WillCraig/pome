import Foundation

/// Checklist lines written into an AppleScript HTML body.
///
/// A placeholder is one block whose text is `[ ] ` or `[x] ` plus the item.
/// `[x]` is the checked marker. Markdown task lines (`- [ ]`, `- [x]`, `- [X]`,
/// and the `*` forms) become those same lines. The characters are ordinary text,
/// so the Notes HTML whitelist accepts them. They are not native checklist items.
public enum NotesPlaceholder {
    public static let uncheckedMarker = "[ ] "
    public static let checkedMarker = "[x] "

    public struct Plan: Equatable {
        public var placeholderHTML: String
        public var items: [NotesChecklistItem]
        /// HTML before the first placeholder. Empty when the body starts with a checklist line.
        public var prefixHTML: String
        public var following: [Step]
    }

    public enum Step: Equatable {
        /// One headless shortcut input: checklist append, or a plain line appended as Markdown.
        case shortcut(text: String, kind: String, state: String)
        /// Rich HTML that stays on the AppleScript append path.
        case appendHTML(String)
    }

    public static func html(fromPlainText text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                if let item = item(inLine: String(line)) {
                    return placeholderDiv(text: item.text, checked: item.checked)
                }
                let escaped = escape(String(line))
                return "<div>" + (escaped.isEmpty ? "<br>" : escaped) + "</div>"
            }
            .joined(separator: "\n")
    }

    public static func placeholderDiv(text: String, checked: Bool) -> String {
        "<div>\(checked ? checkedMarker : uncheckedMarker)\(escape(text))</div>"
    }

    public static func plan(html: String) -> Plan {
        let pattern = "<(div|p)>\\[([ xX])\\] ([^<\\n]+)</\\1>"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return Plan(placeholderHTML: html, items: [], prefixHTML: html, following: [])
        }
        let range = NSRange(html.startIndex..., in: html)
        let matches = expression.matches(in: html, options: [], range: range)
        var items: [NotesChecklistItem] = []
        var prefix = html
        var following: [Step] = []
        var cursor = html.startIndex
        var sawChecklist = false
        for match in matches {
            guard let whole = Range(match.range, in: html),
                  let mark = Range(match.range(at: 2), in: html),
                  let textRange = Range(match.range(at: 3), in: html) else { continue }
            let raw = String(html[textRange])
            let text = unescape(raw)
            if text.trimmingCharacters(in: .whitespaces).isEmpty || text.contains("\n") { continue }
            let checked = html[mark].lowercased() == "x"
            let chunk = String(html[cursor..<whole.lowerBound])
            if !sawChecklist {
                prefix = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
                sawChecklist = true
            } else {
                following.append(contentsOf: steps(inHTMLChunk: chunk))
            }
            items.append(NotesChecklistItem(text: text, checked: checked))
            following.append(.shortcut(
                text: text,
                kind: "checklist",
                state: checked ? "checked" : "unchecked"
            ))
            cursor = whole.upperBound
        }
        if !sawChecklist {
            return Plan(placeholderHTML: html, items: [], prefixHTML: html, following: [])
        }
        following.append(contentsOf: steps(inHTMLChunk: String(html[cursor...])))
        return Plan(placeholderHTML: html, items: items, prefixHTML: prefix, following: following)
    }

    /// Four lines for `shortcuts run`: note id, item text, kind, state.
    /// The id is the x-coredata id from Notes. The title is not sent.
    public static func payload(noteID: String, text: String, kind: String, state: String) -> String {
        "\(noteID)\n\(text)\n\(kind)\n\(state)\n"
    }

    public static func item(inLine line: String) -> (checked: Bool, text: String)? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        let prefixes: [(String, Bool)] = [
            ("- [ ] ", false), ("- [x] ", true), ("- [X] ", true),
            ("* [ ] ", false), ("* [x] ", true), ("* [X] ", true),
            ("[ ] ", false), ("[x] ", true), ("[X] ", true)
        ]
        for (prefix, checked) in prefixes where trimmed.hasPrefix(prefix) {
            let text = String(trimmed.dropFirst(prefix.count))
            if text.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
            return (checked, text)
        }
        return nil
    }

    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#x27;")
            .replacingOccurrences(of: "\t", with: "&#9;")
    }

    /// Matches `escapeHTML` in `scripts/notes.applescript`, which writes the note title.
    static func scriptTitleEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func unescape(_ value: String) -> String {
        var result = value
        let pairs = [("&#9;", "\t"), ("&#x27;", "'"), ("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
        for (entity, character) in pairs {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }

    /// Content Notes stored under the title heading, suitable to pass back as `body_html`.
    /// Returns nil when the stored HTML does not start with that title, so a rollback does not invent a body.
    public static func rollbackBody(storedHTML: String, title: String) -> String? {
        var html = storedHTML.trimmingCharacters(in: .whitespacesAndNewlines)
        if let inner = innerBody(html) {
            html = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let heading = "<h1>\(scriptTitleEscape(title))</h1>"
        guard html.hasPrefix(heading) else { return nil }
        var rest = html.dropFirst(heading.count)
        if rest.hasPrefix("\n") { rest = rest.dropFirst() }
        return String(rest)
    }

    private static func innerBody(_ html: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: "(?is)<body[^>]*>(.*)</body>", options: []) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = expression.firstMatch(in: html, options: [], range: range),
              let body = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[body])
    }

    /// Plain `<div>text</div>` lines become Markdown shortcut steps.
    /// A line with nested tags stays on the AppleScript append path, grouped with its neighbors.
    /// Blank break divs are skipped.
    private static func steps(inHTMLChunk chunk: String) -> [Step] {
        let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        var steps: [Step] = []
        var rich: [String] = []
        func flushRich() {
            let html = rich.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            rich.removeAll()
            if !html.isEmpty { steps.append(.appendHTML(html)) }
        }
        for rawLine in trimmed.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || isBlankBreakDiv(line) { continue }
            if let text = plainDivText(line) {
                flushRich()
                steps.append(.shortcut(text: text, kind: "markdown", state: "unchecked"))
            } else {
                rich.append(line)
            }
        }
        flushRich()
        return steps
    }

    private static func plainDivText(_ line: String) -> String? {
        guard line.hasPrefix("<div>"), line.hasSuffix("</div>") else { return nil }
        let inner = line.dropFirst("<div>".count).dropLast("</div>".count)
        if inner.contains("<") { return nil }
        let text = unescape(String(inner))
        if text.contains("\n") || text.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        return text
    }

    private static func isBlankBreakDiv(_ line: String) -> Bool {
        line == "<div><br></div>" || line == "<div><br/></div>" || line == "<div><br /></div>"
    }
}

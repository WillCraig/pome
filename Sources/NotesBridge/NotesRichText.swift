import Foundation

/// Experimental Markdown subset for Apple Notes. Not used by `notes_create_note`,
/// `notes_update_note`, or `notes_append_note`. Those tools keep the existing
/// plain-text and basic-HTML contract.
///
/// `basicHTML` is the fragment the AppleScript body whitelist can carry.
/// Checklist rows are placeholder lines, `<div>[ ] …</div>` and `<div>[x] …</div>`,
/// in document order. Images stay out of that HTML. Pipe tables are placeholders
/// on the production `body_text` path, not in this experimental planner. `markdown` keeps
/// `- [ ]` / `- [x]` for the shortcut's Interpret as Markdown action.
enum NotesRichText {
    static func plan(markdown source: String) -> NotesRichTextPlan {
        let document = parse(source)
        return NotesRichTextPlan(
            markdown: renderMarkdown(document),
            basicHTML: renderBasicHTML(document),
            omissions: omissions(in: document),
            checklistItems: checklistItems(in: document)
        )
    }

    static func parse(_ source: String) -> NotesRichDocument {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        var blocks: [NotesRichBlock] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("```") {
                let (block, next) = parseCode(lines, from: index)
                blocks.append(block)
                index = next
                continue
            }
            if isTableRow(line), let (table, next) = parseTable(lines, from: index) {
                blocks.append(table)
                index = next
                continue
            }
            if let image = imageLine(line) {
                blocks.append(.image(alt: image.alt, url: image.url))
                index += 1
                continue
            }
            if let item = listItem(line) {
                let (run, next) = parseList(lines, from: index, kind: item.kind)
                blocks.append(contentsOf: run)
                index = next
                continue
            }
            if line.hasPrefix("> ") || line == ">" {
                let (quote, next) = parseQuote(lines, from: index)
                blocks.append(quote)
                index = next
                continue
            }
            if let heading = heading(line) {
                blocks.append(.heading(level: heading.level, inlines: parseInlines(heading.text)))
                index += 1
                continue
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                continue
            }
            var paragraph = line
            index += 1
            while index < lines.count {
                let next = lines[index]
                if next.trimmingCharacters(in: .whitespaces).isEmpty || startsBlock(next) { break }
                paragraph += " " + next.trimmingCharacters(in: .whitespaces)
                index += 1
            }
            blocks.append(.paragraph(parseInlines(paragraph)))
        }
        return NotesRichDocument(blocks: blocks)
    }
}

struct NotesRichTextPlan: Equatable {
    var markdown: String
    var basicHTML: String
    var omissions: [NotesRichOmission]
    var checklistItems: [NotesChecklistItem]
}

struct NotesRichDocument: Equatable {
    var blocks: [NotesRichBlock]
}

public struct NotesChecklistItem: Equatable {
    public var text: String
    public var checked: Bool
    public init(text: String, checked: Bool) {
        self.text = text
        self.checked = checked
    }
}

struct NotesRichOmission: Equatable {
    var kind: String
    var count: Int
}

enum NotesRichBlock: Equatable {
    case heading(level: Int, inlines: [NotesRichInline])
    case paragraph([NotesRichInline])
    case bullet([NotesRichInline])
    case numbered(Int, [NotesRichInline])
    case checklist(checked: Bool, inlines: [NotesRichInline])
    case quote([NotesRichInline])
    case code(String)
    case table([[String]])
    case image(alt: String, url: String)
}

enum NotesRichInline: Equatable {
    case text(String)
    case bold([NotesRichInline])
    case italic([NotesRichInline])
    case strike([NotesRichInline])
    case code(String)
    case link(text: [NotesRichInline], url: String)
}

private enum ListKind: Equatable {
    case bullet
    case numbered(Int)
    case checklist(Bool)
}

private func checklistItems(in document: NotesRichDocument) -> [NotesChecklistItem] {
    document.blocks.compactMap { block in
        guard case .checklist(let checked, let inlines) = block else { return nil }
        return NotesChecklistItem(text: plainText(inlines), checked: checked)
    }
}

private func omissions(in document: NotesRichDocument) -> [NotesRichOmission] {
    var counts: [String: Int] = [:]
    for block in document.blocks {
        switch block {
        case .table:
            counts["table", default: 0] += 1
        case .image:
            counts["image", default: 0] += 1
        default:
            break
        }
    }
    return counts.keys.sorted().map { NotesRichOmission(kind: $0, count: counts[$0] ?? 0) }
}

private func renderMarkdown(_ document: NotesRichDocument) -> String {
    var lines: [String] = []
    var previousWasList = false
    for block in document.blocks {
        let isList: Bool
        switch block {
        case .bullet, .numbered, .checklist:
            isList = true
        default:
            isList = false
        }
        if !lines.isEmpty && !(previousWasList && isList) {
            lines.append("")
        }
        switch block {
        case .heading(let level, let inlines):
            lines.append(String(repeating: "#", count: min(max(level, 1), 6)) + " " + renderMarkdownInlines(inlines))
        case .paragraph(let inlines):
            lines.append(renderMarkdownInlines(inlines))
        case .bullet(let inlines):
            lines.append("- " + renderMarkdownInlines(inlines))
        case .numbered(let number, let inlines):
            lines.append("\(number). " + renderMarkdownInlines(inlines))
        case .checklist(let checked, let inlines):
            lines.append("- [\(checked ? "x" : " ")] " + renderMarkdownInlines(inlines))
        case .quote(let inlines):
            lines.append("> " + renderMarkdownInlines(inlines))
        case .code(let text):
            lines.append("```")
            lines.append(contentsOf: text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
            lines.append("```")
        case .table(let rows):
            guard let header = rows.first else { break }
            lines.append("| " + header.joined(separator: " | ") + " |")
            lines.append("| " + header.map { _ in "---" }.joined(separator: " | ") + " |")
            for row in rows.dropFirst() {
                lines.append("| " + row.joined(separator: " | ") + " |")
            }
        case .image(let alt, let url):
            lines.append("![\(alt)](\(url))")
        }
        previousWasList = isList
    }
    return lines.joined(separator: "\n")
}

private func renderBasicHTML(_ document: NotesRichDocument) -> String {
    var chunks: [String] = []
    var index = 0
    let blocks = document.blocks
    while index < blocks.count {
        switch blocks[index] {
        case .heading(let level, let inlines):
            let tag = "h\(min(max(level, 1), 6))"
            chunks.append("<\(tag)>\(renderHTMLInlines(inlines))</\(tag)>")
            index += 1
        case .paragraph(let inlines):
            chunks.append("<div>\(renderHTMLInlines(inlines))</div>")
            index += 1
        case .bullet:
            let (html, next) = renderHTMLList(blocks, from: index, ordered: false)
            chunks.append(html)
            index = next
        case .numbered:
            let (html, next) = renderHTMLList(blocks, from: index, ordered: true)
            chunks.append(html)
            index = next
        case .quote(let inlines):
            chunks.append("<blockquote><div>\(renderHTMLInlines(inlines))</div></blockquote>")
            index += 1
        case .code(let text):
            let rows = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                let escaped = notesRichHTMLEscape(String(line))
                return "<div><font face=\"Menlo\">" + (escaped.isEmpty ? "<br>" : escaped) + "</font></div>"
            }
            chunks.append(rows.joined(separator: "\n"))
            index += 1
        case .checklist(let checked, let inlines):
            chunks.append(NotesPlaceholder.placeholderDiv(text: plainText(inlines), checked: checked))
            index += 1
        case .table, .image:
            index += 1
        }
    }
    return chunks.joined(separator: "\n")
}

private func renderHTMLList(_ blocks: [NotesRichBlock], from start: Int, ordered: Bool) -> (String, Int) {
    var items: [String] = []
    var index = start
    while index < blocks.count {
        if ordered, case .numbered(_, let inlines) = blocks[index] {
            items.append("<li>\(renderHTMLInlines(inlines))</li>")
        } else if !ordered, case .bullet(let inlines) = blocks[index] {
            items.append("<li>\(renderHTMLInlines(inlines))</li>")
        } else {
            break
        }
        index += 1
    }
    let tag = ordered ? "ol" : "ul"
    return ("<\(tag)>\n" + items.joined(separator: "\n") + "\n</\(tag)>", index)
}

private func renderHTMLInlines(_ inlines: [NotesRichInline]) -> String {
    inlines.map { inline in
        switch inline {
        case .text(let text):
            return notesRichHTMLEscape(text)
        case .bold(let children):
            return "<b>\(renderHTMLInlines(children))</b>"
        case .italic(let children):
            return "<i>\(renderHTMLInlines(children))</i>"
        case .strike(let children):
            return "<s>\(renderHTMLInlines(children))</s>"
        case .code(let text):
            return "<font face=\"Menlo\">\(notesRichHTMLEscape(text))</font>"
        case .link(let text, let url):
            guard let href = notesRichSafeHref(url) else { return renderHTMLInlines(text) }
            return "<a href=\"\(notesRichHTMLEscape(href))\">\(renderHTMLInlines(text))</a>"
        }
    }.joined()
}

private func renderMarkdownInlines(_ inlines: [NotesRichInline]) -> String {
    inlines.map { inline in
        switch inline {
        case .text(let text):
            return text
        case .bold(let children):
            return "**" + renderMarkdownInlines(children) + "**"
        case .italic(let children):
            return "*" + renderMarkdownInlines(children) + "*"
        case .strike(let children):
            return "~~" + renderMarkdownInlines(children) + "~~"
        case .code(let text):
            return "`\(text)`"
        case .link(let text, let url):
            return "[\(renderMarkdownInlines(text))](\(url))"
        }
    }.joined()
}

private func plainText(_ inlines: [NotesRichInline]) -> String {
    inlines.map { inline in
        switch inline {
        case .text(let text), .code(let text):
            return text
        case .bold(let children), .italic(let children), .strike(let children):
            return plainText(children)
        case .link(let text, _):
            return plainText(text)
        }
    }.joined()
}

private func notesRichHTMLEscape(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

private func notesRichSafeHref(_ url: String) -> String? {
    let trimmed = url.trimmingCharacters(in: .whitespaces)
    guard let schemeEnd = trimmed.range(of: ":") else { return nil }
    let scheme = trimmed[..<schemeEnd.lowerBound].lowercased()
    guard scheme == "https" || scheme == "http" || scheme == "mailto" else { return nil }
    guard !trimmed.contains("\""), !trimmed.contains("<"), !trimmed.contains(">") else { return nil }
    return trimmed
}

private func startsBlock(_ line: String) -> Bool {
    if line.hasPrefix("```") || line.hasPrefix("> ") || line == ">" || isTableRow(line) || imageLine(line) != nil || heading(line) != nil {
        return true
    }
    return listItem(line) != nil
}

private func heading(_ line: String) -> (level: Int, text: String)? {
    var level = 0
    var rest = line[...]
    while rest.first == "#" && level < 6 {
        level += 1
        rest = rest.dropFirst()
    }
    guard level > 0, rest.first == " " else { return nil }
    return (level, String(rest.dropFirst()))
}

private func listItem(_ line: String) -> (kind: ListKind, text: String)? {
    if let checklist = checklistItem(line) { return checklist }
    if line.hasPrefix("- ") || line.hasPrefix("* ") {
        return (.bullet, String(line.dropFirst(2)))
    }
    guard let dot = line.firstIndex(of: ".") else { return nil }
    let numberText = line[..<dot]
    guard !numberText.isEmpty, numberText.allSatisfy(\.isNumber), line.index(after: dot) < line.endIndex, line[line.index(after: dot)] == " " else {
        return nil
    }
    guard let number = Int(numberText), number > 0 else { return nil }
    let text = String(line[line.index(dot, offsetBy: 2)...])
    return (.numbered(number), text)
}

private func checklistItem(_ line: String) -> (kind: ListKind, text: String)? {
    let prefixes = ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "* [X] "]
    for prefix in prefixes where line.hasPrefix(prefix) {
        let checked = prefix.contains("x") || prefix.contains("X")
        return (.checklist(checked), String(line.dropFirst(prefix.count)))
    }
    return nil
}

private func parseList(_ lines: [String], from start: Int, kind: ListKind) -> ([NotesRichBlock], Int) {
    var blocks: [NotesRichBlock] = []
    var index = start
    while index < lines.count {
        guard let item = listItem(lines[index]) else { break }
        switch (kind, item.kind) {
        case (.bullet, .bullet), (.numbered, .numbered), (.checklist, .checklist):
            break
        default:
            return (blocks, index)
        }
        let inlines = parseInlines(item.text)
        switch item.kind {
        case .bullet:
            blocks.append(.bullet(inlines))
        case .numbered(let number):
            blocks.append(.numbered(number, inlines))
        case .checklist(let checked):
            blocks.append(.checklist(checked: checked, inlines: inlines))
        }
        index += 1
    }
    return (blocks, index)
}

private func parseQuote(_ lines: [String], from start: Int) -> (NotesRichBlock, Int) {
    var text: [String] = []
    var index = start
    while index < lines.count {
        let line = lines[index]
        if line.hasPrefix("> ") {
            text.append(String(line.dropFirst(2)))
        } else if line == ">" {
            text.append("")
        } else {
            break
        }
        index += 1
    }
    return (.quote(parseInlines(text.joined(separator: " "))), index)
}

private func parseCode(_ lines: [String], from start: Int) -> (NotesRichBlock, Int) {
    var body: [String] = []
    var index = start + 1
    while index < lines.count {
        if lines[index].hasPrefix("```") { return (.code(body.joined(separator: "\n")), index + 1) }
        body.append(lines[index])
        index += 1
    }
    return (.code(body.joined(separator: "\n")), index)
}

private func isTableRow(_ line: String) -> Bool {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    return trimmed.hasPrefix("|") && trimmed.contains("|")
}

private func isTableSeparator(_ line: String) -> Bool {
    let cells = tableCells(line)
    return !cells.isEmpty && cells.allSatisfy { cell in
        let stripped = cell.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "").trimmingCharacters(in: .whitespaces)
        return stripped.isEmpty && cell.contains("-")
    }
}

private func tableCells(_ line: String) -> [String] {
    var trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("|") { trimmed.removeFirst() }
    if trimmed.hasSuffix("|") { trimmed.removeLast() }
    return trimmed.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
}

private func parseTable(_ lines: [String], from start: Int) -> (NotesRichBlock, Int)? {
    guard start + 1 < lines.count, isTableSeparator(lines[start + 1]) else { return nil }
    var rows = [tableCells(lines[start])]
    var index = start + 2
    while index < lines.count && isTableRow(lines[index]) && !isTableSeparator(lines[index]) {
        rows.append(tableCells(lines[index]))
        index += 1
    }
    return (.table(rows), index)
}

private func imageLine(_ line: String) -> (alt: String, url: String)? {
    guard line.hasPrefix("!["), let closeAlt = line.range(of: "]("), let end = line.lastIndex(of: ")"), closeAlt.upperBound <= end else {
        return nil
    }
    let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<closeAlt.lowerBound])
    let url = String(line[closeAlt.upperBound..<end])
    return (alt, url)
}

private func parseInlines(_ source: String) -> [NotesRichInline] {
    var inlines: [NotesRichInline] = []
    var buffer = ""
    var index = source.startIndex
    func flush() {
        if !buffer.isEmpty {
            inlines.append(.text(buffer))
            buffer = ""
        }
    }
    while index < source.endIndex {
        if source[index...].hasPrefix("**"), let (children, next) = delimited(source, from: source.index(index, offsetBy: 2), delimiter: "**") {
            flush()
            inlines.append(.bold(children))
            index = next
            continue
        }
        if source[index...].hasPrefix("~~"), let (children, next) = delimited(source, from: source.index(index, offsetBy: 2), delimiter: "~~") {
            flush()
            inlines.append(.strike(children))
            index = next
            continue
        }
        if source[index] == "`", let (literal, next) = literalCode(source, from: source.index(after: index)) {
            flush()
            inlines.append(.code(literal))
            index = next
            continue
        }
        if source[index] == "[", let (link, next) = linkInline(source, from: index) {
            flush()
            inlines.append(link)
            index = next
            continue
        }
        if source[index] == "*", let (children, next) = delimited(source, from: source.index(after: index), delimiter: "*") {
            flush()
            inlines.append(.italic(children))
            index = next
            continue
        }
        buffer.append(source[index])
        index = source.index(after: index)
    }
    flush()
    return inlines
}

private func delimited(_ source: String, from start: String.Index, delimiter: String) -> ([NotesRichInline], String.Index)? {
    guard let range = source.range(of: delimiter, range: start..<source.endIndex), !source[start..<range.lowerBound].isEmpty else {
        return nil
    }
    if delimiter == "*" && source[start..<range.lowerBound].contains("*") { return nil }
    return (parseInlines(String(source[start..<range.lowerBound])), range.upperBound)
}

private func literalCode(_ source: String, from start: String.Index) -> (String, String.Index)? {
    guard let range = source.range(of: "`", range: start..<source.endIndex), start < range.lowerBound else { return nil }
    return (String(source[start..<range.lowerBound]), range.upperBound)
}

private func linkInline(_ source: String, from start: String.Index) -> (NotesRichInline, String.Index)? {
    guard let labelEnd = source.range(of: "](", range: start..<source.endIndex),
          let urlEnd = source.range(of: ")", range: labelEnd.upperBound..<source.endIndex) else { return nil }
    let label = String(source[source.index(after: start)..<labelEnd.lowerBound])
    let url = String(source[labelEnd.upperBound..<urlEnd.lowerBound])
    guard !label.isEmpty, !url.isEmpty else { return nil }
    return (.link(text: parseInlines(label), url: url), urlEnd.upperBound)
}

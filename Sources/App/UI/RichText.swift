import AppKit
import SwiftUI

// MARK: - Markdown

/// Descriptions and comments are stored as Markdown, so the CLI, agents and search read plain text. Each line is a
/// paragraph and may start with a list, checkbox, heading or quote marker; inside a line go **bold**, *italic*,
/// ~~strikethrough~~, `code` and [links](https://…). The editor and the comments show it formatted.
enum Markdown {
    enum Block: String {
        case body, bullet, number, check, checked, heading1, heading2, quote

        /// Indented, with a marker drawn before it.
        var marked: Bool { Self.markedBlocks.contains(self) }
        static let markedBlocks: Set<Block> = [.bullet, .number, .check, .checked, .quote]
        /// What Return starts: the same list, an open checkbox after a ticked one, plain text after a heading.
        var next: Block { Self.nextBlocks[self] ?? self }
        static let nextBlocks: [Block: Block] = [.checked: .check, .heading1: .body, .heading2: .body]
        var isCheck: Bool { self == .check || self == .checked }
    }

    /// Line markers, a longer one before the one it starts with.
    static let markers: [(String, Block)] = [("- [ ] ", .check), ("- [x] ", .checked), ("- [X] ", .checked), ("* [ ] ", .check),
                                             ("* [x] ", .checked), ("- ", .bullet), ("* ", .bullet), ("+ ", .bullet),
                                             ("### ", .heading2), ("## ", .heading2), ("# ", .heading1), ("> ", .quote)]
    /// The marker each block is written with (numbers are counted).
    static let written: [Block: String] = [.bullet: "- ", .check: "- [ ] ", .checked: "- [x] ", .heading1: "# ", .heading2: "## ", .quote: "> "]

    /// A line's block and the text after its marker.
    static func line(_ text: String) -> (block: Block, content: String) {
        if let found = markers.first(where: { text.hasPrefix($0.0) }) {
            return (found.1, String(text.dropFirst(found.0.count)))
        }
        return numbered(text).map { (Block.number, $0) } ?? (.body, text)
    }

    /// The text after "12. ", when the line starts with a number and a full stop.
    static func numbered(_ text: String) -> String? {
        let digits = text.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count < 10, text.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return String(text.dropFirst(digits.count + 2))
    }

    /// The block a paragraph's start turns into when a space is typed after it: "-", "1.", "[]", "#", ">".
    static func shortcut(_ typed: String) -> Block? {
        if typed == "[] " { return .check }
        let parsed = line(typed)
        return parsed.block != .body && parsed.content.isEmpty ? parsed.block : nil
    }

    /// Each line's block and text, with its number in a numbered list (from 1 in each run of numbered lines).
    static func lines(_ text: String) -> [(block: Block, content: String, number: Int)] {
        var number = 0
        return normalized(text).components(separatedBy: "\n").map { raw in
            let parsed = line(raw)
            number = parsed.block == .number ? number + 1 : 0
            return (parsed.block, parsed.content, number)
        }
    }

    /// Ticks or unticks the checkbox on the given line.
    static func toggleCheck(_ text: String, line index: Int) -> String {
        var all = normalized(text).components(separatedBy: "\n")
        guard all.indices.contains(index), line(all[index]).block.isCheck else { return text }
        let parsed = line(all[index])
        all[index] = (parsed.block == .check ? "- [x] " : "- [ ] ") + parsed.content
        return all.joined(separator: "\n")
    }

    /// Windows and old Mac line breaks as "\n" (text from the CLI or an agent may have them).
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: Reading

    static let inlineOptions = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)

    /// One line's inline Markdown: bold, italic, strikethrough, code and links.
    static func parsedInline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: inlineOptions)) ?? AttributedString(text)
    }

    static let intents: [(InlinePresentationIntent, InlineStyle)] = [(.stronglyEmphasized, .bold), (.emphasized, .italic),
                                                                     (.strikethrough, .strike), (.code, .code)]

    static func style(_ intent: InlinePresentationIntent?) -> InlineStyle {
        InlineStyle(intents.filter { intent?.contains($0.0) == true }.map(\.1))
    }

    /// The text for the editor: each paragraph carries its block, each run its inline style and link.
    static func attributed(_ text: String) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let all = lines(text)
        for (index, entry) in all.enumerated() {
            let start = result.length
            append(parsedInline(entry.content), to: result)
            if index < all.count - 1 {
                result.append(NSAttributedString(string: "\n"))
            }
            result.addAttribute(.block, value: entry.block.rawValue, range: NSRange(location: start, length: result.length - start))
        }
        return result
    }

    static func append(_ inline: AttributedString, to result: NSMutableAttributedString) {
        for run in inline.runs {
            var attributes: [NSAttributedString.Key: Any] = [.inlineStyle: style(run.inlinePresentationIntent).rawValue]
            let text = String(inline[run.range].characters)
            // A bare address the parser linked by itself is found again when shown, and written back as typed.
            attributes[.link] = run.link.flatMap { $0.absoluteString.hasSuffix(text) ? nil : $0 }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }
    }

    // MARK: Writing

    /// The editor's text as Markdown, one line per paragraph.
    static func markdown(_ text: NSAttributedString) -> String {
        var location = 0
        var number = 0
        return text.string.components(separatedBy: "\n").map { line -> String in
            let range = NSRange(location: location, length: (line as NSString).length)
            location += range.length + 1
            let block = Self.block(in: text, at: range.location)
            number = block == .number ? number + 1 : 0
            return marker(block, number) + escapeStart(inline(text.attributedSubstring(from: range)), block)
        }.joined(separator: "\n")
    }

    /// The block of the paragraph starting at `location`; plain past the end.
    static func block(in text: NSAttributedString, at location: Int) -> Block {
        guard location < text.length else { return .body }
        return Block(rawValue: text.attribute(.block, at: location, effectiveRange: nil) as? String ?? "") ?? .body
    }

    static func marker(_ block: Block, _ number: Int) -> String {
        block == .number ? "\(number). " : written[block] ?? ""
    }

    /// A plain line that would read as a marker ("- ", "1. ") gets a backslash, so it stays plain.
    static func escapeStart(_ content: String, _ block: Block) -> String {
        guard block == .body, line(content).block != .body else { return content }
        let digits = content.prefix { $0.isASCII && $0.isNumber }
        return digits.isEmpty ? "\\" + content : digits + "\\" + content.dropFirst(digits.count)
    }

    /// One paragraph's runs as inline Markdown.
    static func inline(_ text: NSAttributedString) -> String {
        var writer = InlineWriter()
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let part = (text.string as NSString).substring(with: range)
            writer.write(part, style: InlineStyle(rawValue: attributes[.inlineStyle] as? Int ?? 0), link: explicitLink(attributes, part),
                         verbatim: attributes[.autoLink] != nil)
        }
        return writer.finish()
    }

    /// A link the user made. A detected address or task ID, or a link whose text is its own address, stays text.
    static func explicitLink(_ attributes: [NSAttributedString.Key: Any], _ text: String) -> URL? {
        guard attributes[.autoLink] == nil, let url = attributes[.link] as? URL else { return nil }
        return url.absoluteString == text ? nil : url
    }

    static let delimiters: [(InlineStyle, String)] = [(.bold, "**"), (.italic, "*"), (.strike, "~~"), (.code, "`")]

    static func delimiter(_ flag: InlineStyle) -> String {
        delimiters.first { $0.0 == flag }?.1 ?? ""
    }

    static let escaped: Set<Character> = ["\\", "*", "`", "[", "]", "~"]

    /// Backslashes before characters that would otherwise start formatting.
    static func escape(_ text: String) -> String {
        let chars = Array(text)
        return chars.indices.map { (needsEscape(chars, $0) ? "\\" : "") + String(chars[$0]) }.joined()
    }

    /// Markdown's own characters; an underscore only between words would be read as italics.
    static func needsEscape(_ chars: [Character], _ index: Int) -> Bool {
        escaped.contains(chars[index]) || (chars[index] == "_" && !inWord(chars, index))
    }

    static func inWord(_ chars: [Character], _ index: Int) -> Bool {
        guard index > 0, index + 1 < chars.count else { return false }
        return isWordCharacter(chars[index - 1]) && isWordCharacter(chars[index + 1])
    }

    static func isWordCharacter(_ char: Character) -> Bool {
        char.isLetter || char.isNumber
    }

    // MARK: Links

    static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Web and mail addresses and task IDs ("DD-2") in the text, with where each goes.
    static func autoLinks(in text: String) -> [(NSRange, URL)] {
        let urls = (detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []).compactMap { match in
            match.url.map { (match.range, $0) }
        }
        let tasks = TaskLinks.mentions(in: text).compactMap { range, id in
            URL(string: "\(TaskLinks.scheme)://\(id)").map { (NSRange(range, in: text), $0) }
        }
        return urls + tasks
    }

    /// A line for SwiftUI: inline formatting, addresses and task IDs as links, links in the accent ink.
    static func display(_ content: String) -> AttributedString {
        var result = parsedInline(content)
        let plain = String(result.characters)
        for (range, url) in autoLinks(in: plain) {
            if let bounds = attributedRange(range, in: plain, of: result), result[bounds].link == nil {
                result[bounds].link = url
            }
        }
        for run in result.runs where run.link != nil {
            result[run.range].foregroundColor = Theme.accentInk
        }
        for run in result.runs where run.inlinePresentationIntent?.contains(.code) == true {
            result[run.range].backgroundColor = Theme.sunken
        }
        return result
    }

    static func attributedRange(_ range: NSRange, in plain: String, of text: AttributedString) -> Range<AttributedString.Index>? {
        guard let bounds = Range(range, in: plain), let lower = AttributedString.Index(bounds.lowerBound, within: text),
              let upper = AttributedString.Index(bounds.upperBound, within: text) else { return nil }
        return lower..<upper
    }
}

/// Bold, italic, strikethrough and code on a run of text.
struct InlineStyle: OptionSet, Hashable {
    let rawValue: Int
    static let bold = InlineStyle(rawValue: 1)
    static let italic = InlineStyle(rawValue: 2)
    static let strike = InlineStyle(rawValue: 4)
    static let code = InlineStyle(rawValue: 8)

    func setting(_ flag: InlineStyle, _ on: Bool) -> InlineStyle {
        on ? union(flag) : subtracting(flag)
    }
}

extension NSAttributedString.Key {
    /// An `InlineStyle` raw value.
    static let inlineStyle = NSAttributedString.Key("DayDoInlineStyle")
    /// A `Markdown.Block` raw value, the same over a whole paragraph.
    static let block = NSAttributedString.Key("DayDoBlock")
    /// Marks a link found in the text (an address or a task ID) rather than made by the user.
    static let autoLink = NSAttributedString.Key("DayDoAutoLink")
}

/// Writes runs as inline Markdown, opening and closing delimiters only where the style changes, and keeping
/// spaces outside them (`** bold**` would not read as bold). A link's formatting goes outside its brackets
/// (`**[text](url)**`): macOS 12 drops formatting written inside them, and code cannot hold a link.
struct InlineWriter {
    private var out = ""
    private var open: [InlineStyle] = []
    private var pending = ""
    private var link: URL?

    /// `verbatim`: a detected address, written as typed (the parser does not unescape addresses).
    mutating func write(_ text: String, style: InlineStyle, link newLink: URL?, verbatim: Bool = false) {
        if newLink != link {
            endLink()
            if let url = newLink {
                return startLink(url, text, style.subtracting(.code))
            }
        }
        guard link == nil else { return out += Markdown.escape(text) }
        writePlain(text, style, verbatim: verbatim)
    }

    /// Code holding a backtick is written as plain text: a single-backtick span cannot hold one.
    mutating func writePlain(_ text: String, _ given: InlineStyle, verbatim: Bool) {
        let style = text.contains("`") ? given.subtracting(.code) : given
        let lead = text.prefix(while: \.isWhitespace).count
        guard lead < text.count else { return pending += text }
        let trail = text.reversed().prefix(while: \.isWhitespace).count
        close(keeping: style)
        out += pending + text.prefix(lead)
        pending = String(text.suffix(trail))
        openStyles(style)
        let core = String(text.dropFirst(lead).dropLast(trail))
        out += style.contains(.code) || verbatim ? core : Markdown.escape(core)
    }

    mutating func startLink(_ url: URL, _ text: String, _ style: InlineStyle) {
        close(keeping: style)
        out += pending
        pending = ""
        openStyles(style)
        out += "[" + Markdown.escape(text)
        link = url
    }

    mutating func endLink() {
        out += link.map { "](\($0.absoluteString))" } ?? ""
        link = nil
    }

    /// Closes the open delimiters from the first one the style drops; code also closes before anything opens,
    /// since nothing is formatted inside it.
    mutating func close(keeping style: InlineStyle) {
        var keep = style
        if !style.subtracting(InlineStyle(open)).isEmpty {
            keep.remove(.code)
        }
        guard let first = open.firstIndex(where: { !keep.contains($0) }) else { return }
        out += open[first...].reversed().map(Markdown.delimiter).joined()
        open.removeSubrange(first...)
    }

    mutating func openStyles(_ style: InlineStyle) {
        for (flag, delimiter) in Markdown.delimiters where style.contains(flag) && !open.contains(flag) {
            out += delimiter
            open.append(flag)
        }
    }

    mutating func finish() -> String {
        endLink()
        close(keeping: [])
        return out + pending
    }
}

// MARK: - Styling

/// How formatted text looks in the editor: fonts, colours and indents from each run's block and inline style, and
/// the markers drawn before list items.
enum RichStyle {
    static let size: CGFloat = 13
    /// Room for a list marker or checkbox.
    static let indent: CGFloat = 22
    static let headingSizes: [Markdown.Block: CGFloat] = [.heading1: 17, .heading2: 15]

    static func font(_ block: Markdown.Block, _ style: InlineStyle) -> NSFont {
        let size = headingSizes[block] ?? Self.size
        if style.contains(.code) {
            return .monospacedSystemFont(ofSize: size - 1, weight: .regular)
        }
        let font = NSFont.systemFont(ofSize: size, weight: style.contains(.bold) || headingSizes[block] != nil ? .semibold : .regular)
        return style.contains(.italic) ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
    }

    static func paragraph(_ block: Markdown.Block) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacingBefore = headingSizes[block] == nil ? 0 : 4
        style.firstLineHeadIndent = block.marked ? indent : 0
        style.headIndent = style.firstLineHeadIndent
        return style
    }

    /// Ticked items and quotes are grey.
    static func color(_ block: Markdown.Block) -> NSColor {
        NSColor(block == .checked || block == .quote ? Theme.inkSoft : Theme.ink)
    }

    /// Everything a run shows with, from its block, style and link, and nothing else (pasted colours go).
    static func attributes(_ block: Markdown.Block, _ style: InlineStyle, link: Any?, auto: Bool) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [.font: font(block, style), .paragraphStyle: paragraph(block), .block: block.rawValue,
                                                     .foregroundColor: color(block), .inlineStyle: style.rawValue]
        result.merge(decorations(block, style)) { $1 }
        result[.link] = link
        result[.autoLink] = link != nil && auto ? true : nil
        return result
    }

    static func decorations(_ block: Markdown.Block, _ style: InlineStyle) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [:]
        result[.strikethroughStyle] = style.contains(.strike) || block == .checked ? NSUnderlineStyle.single.rawValue : nil
        result[.backgroundColor] = style.contains(.code) ? NSColor(Theme.sunken) : nil
        return result
    }

    /// Underlined, so what a click opens is plain to see; the pointing hand only while a click opens it (not editing).
    static func linkAttributes(editing: Bool) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor(Theme.accentInk), .underlineStyle: NSUnderlineStyle.single.rawValue]
        result[.cursor] = editing ? nil : NSCursor.pointingHand
        return result
    }

    static func attributes(for old: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        attributes(Markdown.Block(rawValue: old[.block] as? String ?? "") ?? .body, InlineStyle(rawValue: old[.inlineStyle] as? Int ?? 0),
                   link: old[.link], auto: old[.autoLink] != nil)
    }

    /// Gives each paragraph its first character's block, finds addresses and task IDs again, and sets every run's
    /// look from its block, style and link.
    static func restyle(_ storage: NSTextStorage) {
        storage.beginEditing()
        for range in paragraphs(storage) where range.length > 0 {
            storage.addAttribute(.block, value: Markdown.block(in: storage, at: range.location).rawValue, range: range)
        }
        relink(storage)
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, _ in
            storage.setAttributes(Self.attributes(for: attributes), range: range)
        }
        storage.endEditing()
    }

    /// Each paragraph's range with its line break; the last one is empty when the text ends with a line break.
    static func paragraphs(_ text: NSAttributedString) -> [NSRange] {
        var location = 0
        return text.string.components(separatedBy: "\n").map { line in
            let length = (line as NSString).length
            defer { location += length + 1 }
            return NSRange(location: location, length: min(length + 1, text.length - location))
        }
    }

    static func relink(_ storage: NSMutableAttributedString) {
        storage.enumerateAttribute(.autoLink, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil {
                storage.removeAttribute(.link, range: range)
                storage.removeAttribute(.autoLink, range: range)
            }
        }
        for (range, url) in Markdown.autoLinks(in: storage.string) where !hasLink(storage, range) {
            storage.addAttributes([.link: url, .autoLink: true], range: range)
        }
    }

    /// A link anywhere in the range; with `madeOnly`, only one the user made.
    static func hasLink(_ text: NSAttributedString, _ range: NSRange, madeOnly: Bool = false) -> Bool {
        var found = false
        text.enumerateAttributes(in: range) { attributes, _, stop in
            found = attributes[.link] != nil && !(madeOnly && attributes[.autoLink] != nil)
            stop.pointee = ObjCBool(found)
        }
        return found
    }

    /// True when every character in the range has the style.
    static func all(_ text: NSAttributedString, _ range: NSRange, have flag: InlineStyle) -> Bool {
        var all = true
        text.enumerateAttribute(.inlineStyle, in: range) { value, _, stop in
            all = InlineStyle(rawValue: value as? Int ?? 0).contains(flag)
            stop.pointee = ObjCBool(!all)
        }
        return all
    }

    /// The paragraphs that get a marker, with their number in a numbered list.
    static func marks(_ text: NSAttributedString) -> [(range: NSRange, block: Markdown.Block, number: Int)] {
        var number = 0
        return paragraphs(text).compactMap { range in
            let block = Markdown.block(in: text, at: range.location)
            number = block == .number ? number + 1 : 0
            return block.marked && range.length > 0 ? (range, block, number) : nil
        }
    }

    static let markAttributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor(Theme.inkSoft)]

    /// A paragraph's marker in its indent: `line` is its first line, `paragraph` all of it (for a quote's bar).
    static func drawMark(_ block: Markdown.Block, number: Int, line: NSRect, paragraph: NSRect) {
        switch block {
        case .bullet: ("•" as NSString).draw(at: NSPoint(x: line.minX + 6, y: line.minY), withAttributes: markAttributes)
        case .number: drawNumber(number, line)
        case .quote: drawQuoteBar(line, paragraph)
        default: drawCheck(block == .checked, line)
        }
    }

    static func drawNumber(_ number: Int, _ line: NSRect) {
        let text = "\(number)." as NSString
        let width = text.size(withAttributes: markAttributes).width
        text.draw(at: NSPoint(x: line.minX + indent - 7 - width, y: line.minY), withAttributes: markAttributes)
    }

    static func drawQuoteBar(_ line: NSRect, _ paragraph: NSRect) {
        NSColor(Theme.inkFaint).setFill()
        NSBezierPath(roundedRect: NSRect(x: line.minX + 4, y: paragraph.minY, width: 3, height: paragraph.height), xRadius: 1.5, yRadius: 1.5).fill()
    }

    /// A rounded box; ticked, it is filled with the accent and carries a white tick.
    static func drawCheck(_ on: Bool, _ line: NSRect) {
        let box = NSRect(x: line.minX + 1, y: line.minY + 2.5, width: 12, height: 12)
        let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.6, dy: 0.6), xRadius: 3, yRadius: 3)
        path.lineWidth = 1.2
        NSColor(on ? Theme.accent : Theme.inkSoft).set()
        on ? path.fill() : path.stroke()
        if on {
            drawTick(in: box)
        }
    }

    static func drawTick(in box: NSRect) {
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: box.minX + 3, y: box.midY))
        tick.line(to: NSPoint(x: box.minX + 5.2, y: box.maxY - 3.2))
        tick.line(to: NSPoint(x: box.maxX - 2.8, y: box.minY + 3.2))
        tick.lineWidth = 1.6
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        NSColor.white.setStroke()
        tick.stroke()
    }
}

/// Draws list bullets, numbers, checkboxes and quote bars in the indent before each paragraph.
final class MarkerLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        let marks = RichStyle.marks(storage)
        for mark in marks {
            drawMark(mark.block, mark.number, glyphRange(forCharacterRange: mark.range, actualCharacterRange: nil), origin)
        }
        drawTrailingMark(after: marks.last, length: storage.length, origin)
    }

    func drawMark(_ block: Markdown.Block, _ number: Int, _ glyphs: NSRange, _ origin: NSPoint) {
        guard let container = textContainers.first, glyphs.length > 0 else { return }
        let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
        let paragraph = boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
        RichStyle.drawMark(block, number: number, line: line, paragraph: paragraph)
    }

    /// The marker of an empty last line just started as a list item (it has no character to carry its block).
    func drawTrailingMark(after last: (range: NSRange, block: Markdown.Block, number: Int)?, length: Int, _ origin: NSPoint) {
        guard let block = (firstTextView as? RichTextView)?.trailingBlock, block.marked else { return }
        let line = extraLineFragmentRect.offsetBy(dx: origin.x, dy: origin.y)
        RichStyle.drawMark(block, number: Self.number(after: last, length: length), line: line, paragraph: line)
    }

    /// A new last item's number: one more than the numbered item right before it, or 1.
    static func number(after last: (range: NSRange, block: Markdown.Block, number: Int)?, length: Int) -> Int {
        guard let last = last, last.block == .number, last.range.upperBound == length else { return 1 }
        return last.number + 1
    }
}

// MARK: - Editor

/// The formatted text editor behind descriptions and comments. It holds Markdown (`load`, `markdown`) and shows
/// it formatted. ⌘B ⌘I ⌘U ⌘E ⌘K format; "- ", "1. ", "[] ", "# ", "## " and "> " at a line's start make it a list,
/// checkbox, heading or quote; Return continues a list and ends it on an empty item; a click on a checkbox ticks it.
/// Selecting text shows a bar of the same actions above it.
final class RichTextView: NSTextView {
    /// A checkbox ticked while the text is not being edited: the new Markdown, to save.
    var toggled: (String) -> Void = { _ in }
    /// Opens a link (from the link bar); set by the text area.
    var openLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// The block of an empty last line, which has no character to carry it.
    private(set) var trailingBlock: Markdown.Block?
    private var loaded: String?
    private var bar: FormatBar?

    var storage: NSTextStorage { textStorage ?? NSTextStorage() }
    var markdown: String { Markdown.markdown(storage) }
    /// The Markdown as of the last change or load, without writing it out again.
    var currentMarkdown: String { loaded ?? markdown }

    /// A scroll view holding a formatted editor, set up like `NSTextView.scrollableTextView()`.
    static func scrollable() -> NSScrollView {
        let view = RichTextView(frame: .zero)
        view.textContainer?.replaceLayoutManager(MarkerLayoutManager())
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.importsGraphics = false
        view.linkTextAttributes = RichStyle.linkAttributes(editing: false)
        let scroll = NSScrollView()
        scroll.documentView = view
        return scroll
    }

    /// Shows the Markdown, unless the view holds it already (it is the text being typed).
    func load(_ markdown: String) {
        guard markdown != loaded else { return }
        loaded = markdown
        trailingBlock = nil
        storage.setAttributedString(Markdown.attributed(markdown))
        restyle()
    }

    func restyle() {
        RichStyle.restyle(storage)
        typingAttributes = typingAttributes
        needsDisplay = true
    }

    override func didChangeText() {
        if storage.length > 0, !string.hasSuffix("\n") {
            trailingBlock = nil
        }
        // Text being composed (Japanese, Chinese…) keeps its underline until it is committed.
        if !hasMarkedText() {
            restyle()
        }
        loaded = markdown
        super.didChangeText()
        updateBar()
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        hideBar()
    }

    /// Typing goes on in the caret's paragraph's block, never continues a link, and looks like the text around it.
    override var typingAttributes: [NSAttributedString.Key: Any] {
        get { super.typingAttributes }
        set { super.typingAttributes = RichStyle.attributes(caretBlock, InlineStyle(rawValue: newValue[.inlineStyle] as? Int ?? 0), link: nil, auto: false) }
    }

    var caretParagraph: NSRange {
        (string as NSString).paragraphRange(for: NSRange(location: min(selectedRange().location, storage.length), length: 0))
    }

    var caretBlock: Markdown.Block {
        let paragraph = caretParagraph
        return paragraph.length > 0 ? Markdown.block(in: storage, at: paragraph.location) : trailingBlock ?? .body
    }

    // MARK: Blocks

    /// Makes the selected paragraphs (or the empty last line) the block.
    func setBlock(_ block: Markdown.Block, in range: NSRange? = nil) {
        let paragraphs = (string as NSString).paragraphRange(for: range ?? selectedRange())
        if paragraphs.length == 0 {
            trailingBlock = block
        } else if shouldChangeText(in: paragraphs, replacementString: nil) {
            storage.addAttribute(.block, value: block.rawValue, range: paragraphs)
            didChangeText()
        }
        typingAttributes = typingAttributes
        needsDisplay = true
    }

    /// The block, or plain text when every selected paragraph is that block already.
    func toggleBlock(_ block: Markdown.Block) {
        setBlock(isBlock(block) ? .body : block)
    }

    func isBlock(_ block: Markdown.Block) -> Bool {
        selectionBlocks().allSatisfy { $0 == block }
    }

    func selectionBlocks() -> [Markdown.Block] {
        let paragraphs = (string as NSString).paragraphRange(for: selectedRange())
        guard paragraphs.length > 0 else { return [caretBlock] }
        var blocks: [Markdown.Block] = []
        storage.enumerateAttribute(.block, in: paragraphs) { value, _, _ in
            blocks.append(Markdown.Block(rawValue: value as? String ?? "") ?? .body)
        }
        return blocks
    }

    /// A space after "-", "1.", "[]", "#" or ">" at a paragraph's start makes it that block.
    override func insertText(_ text: Any, replacementRange: NSRange) {
        guard text as? String == " ", let marker = markerBeforeCaret() else {
            return super.insertText(text, replacementRange: replacementRange)
        }
        if shouldChangeText(in: marker.1, replacementString: "") {
            storage.replaceCharacters(in: marker.1, with: "")
            didChangeText()
        }
        setBlock(marker.0)
    }

    func markerBeforeCaret() -> (Markdown.Block, NSRange)? {
        let caret = selectedRange()
        let paragraph = caretParagraph
        guard caret.length == 0, caret.location > paragraph.location else { return nil }
        let typed = NSRange(location: paragraph.location, length: caret.location - paragraph.location)
        return Markdown.shortcut((string as NSString).substring(with: typed) + " ").map { ($0, typed) }
    }

    /// Return on an empty list item ends the list; otherwise the next line goes on in the list (plain after a heading).
    override func insertNewline(_ sender: Any?) {
        let block = caretBlock
        let paragraph = caretParagraph
        let empty = paragraph.length == 0 || (string as NSString).substring(with: paragraph) == "\n"
        if block.marked, empty {
            return setBlock(.body)
        }
        super.insertNewline(sender)
        setBlock(block.next)
    }

    /// Backspace at the start of a list item, heading or quote makes it plain text first.
    override func deleteBackward(_ sender: Any?) {
        let caret = selectedRange()
        if caret.length == 0, caret.location == caretParagraph.location, caretBlock != .body {
            return setBlock(.body)
        }
        super.deleteBackward(sender)
    }

    // MARK: Inline

    /// Bold, italic, strikethrough or code on the selection, or off when all of it has it; with nothing selected,
    /// for what is typed next.
    func toggle(_ flag: InlineStyle) {
        let range = selectedRange()
        guard range.length > 0 else { return toggleTyping(flag) }
        let on = !RichStyle.all(storage, range, have: flag)
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        storage.enumerateAttribute(.inlineStyle, in: range) { value, part, _ in
            storage.addAttribute(.inlineStyle, value: InlineStyle(rawValue: value as? Int ?? 0).setting(flag, on).rawValue, range: part)
        }
        didChangeText()
    }

    func toggleTyping(_ flag: InlineStyle) {
        var attributes = typingAttributes
        attributes[.inlineStyle] = InlineStyle(rawValue: attributes[.inlineStyle] as? Int ?? 0).symmetricDifference(flag).rawValue
        typingAttributes = attributes
    }

    func has(_ flag: InlineStyle) -> Bool {
        selectedRange().length > 0 && RichStyle.all(storage, selectedRange(), have: flag)
    }

    /// ⌘K: removes the selection's link, or links it to the copied address (or to itself, when it is one);
    /// otherwise asks for the address under the selection.
    func toggleLink() {
        let range = selectedRange()
        guard range.length > 0 else { return NSSound.beep() }
        if RichStyle.hasLink(storage, range, madeOnly: true) {
            return setLink(nil, range)
        }
        guard let target = linkTarget(range) else { return askLink(range) }
        setLink(target, range)
    }

    /// A small card under the selection with an address field; Return links, Esc or a click elsewhere cancels.
    func askLink(_ range: NSRange) {
        hideBar()
        var panel: FloatingPanel?
        let prompt = LinkPrompt { [weak self] text in
            panel?.dismiss()
            self?.linkTyped(text, range)
        }
        let selection = firstRect(forCharacterRange: range, actualRange: nil)
        panel = FloatingPanel.presentCard(AnyView(prompt), NSPoint(x: selection.minX, y: selection.minY - 4), window) {}
    }

    /// Links the range to the typed address ("example.com" is taken as https), back in editing with it selected.
    func linkTyped(_ text: String, _ range: NSRange) {
        guard let url = Self.url(from: text) ?? Self.url(from: "https://" + text), NSMaxRange(range) <= storage.length else { return }
        window?.makeFirstResponder(self)
        setSelectedRange(range)
        setLink(url, range)
    }

    /// The copied address, or the selected text when it is one.
    func linkTarget(_ range: NSRange) -> URL? {
        Self.url(from: pasteboard.string(forType: .string)) ?? Self.url(from: (string as NSString).substring(with: range))
    }

    /// Where paste and ⌘K read from; tests use a pasteboard of their own.
    var pasteboard = NSPasteboard.general

    func setLink(_ url: URL?, _ range: NSRange) {
        guard shouldChangeText(in: range, replacementString: nil) else { return }
        storage.removeAttribute(.autoLink, range: range)
        storage.removeAttribute(.link, range: range)
        url.map { storage.addAttribute(.link, value: $0, range: range) }
        didChangeText()
    }

    /// A web or mail address that is the whole of the text.
    static func url(from text: String?) -> URL? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.contains(" "), let url = URL(string: trimmed), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    /// Pasting an address over selected text links it; other text goes in with its Markdown formatted.
    override func paste(_ sender: Any?) {
        pasteText(pasteboard.string(forType: .string) ?? "")
    }

    func pasteText(_ text: String) {
        let range = selectedRange()
        if range.length > 0, let url = Self.url(from: text) {
            return setLink(url, range)
        }
        insertMarkdown(text)
    }

    func insertMarkdown(_ text: String) {
        let pasted = Markdown.attributed(text)
        if pasted.length > 0, Markdown.block(in: pasted, at: 0) == .body {
            // The first line joins the paragraph it is pasted into.
            let first = (pasted.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
            pasted.addAttribute(.block, value: caretBlock.rawValue, range: first)
        }
        insertText(pasted, replacementRange: selectedRange())
    }

    static let shortcuts: [String: (RichTextView) -> Void] = ["b": { $0.toggle(.bold) }, "i": { $0.toggle(.italic) }, "u": { $0.toggle(.strike) },
                                                              "e": { $0.toggle(.code) }, "k": { $0.toggleLink() }]

    /// ⌘ and a letter, with no other modifier.
    static func shortcut(for event: NSEvent) -> ((RichTextView) -> Void)? {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return nil }
        return event.charactersIgnoringModifiers.flatMap { shortcuts[$0.lowercased()] }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, let action = Self.shortcut(for: event) else { return super.performKeyEquivalent(with: event) }
        action(self)
        return true
    }

    // MARK: Checkboxes

    override func mouseDown(with event: NSEvent) {
        if !toggleCheck(at: convert(event.locationInWindow, from: nil)) {
            super.mouseDown(with: event)
        }
    }

    /// A click in a checkbox item's indent ticks or unticks it.
    @discardableResult
    func toggleCheck(at point: NSPoint) -> Bool {
        guard let paragraph = indentParagraph(at: point) else { return false }
        let block = Markdown.block(in: storage, at: paragraph.location)
        guard block.isCheck else { return false }
        flip(block == .check ? .checked : .check, paragraph)
        return true
    }

    /// The paragraph whose indent (where its marker is) holds the point.
    func indentParagraph(at point: NSPoint) -> NSRange? {
        let inner = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard inner.x < RichStyle.indent, storage.length > 0, let layout = layoutManager, let container = textContainer else { return nil }
        let glyph = layout.glyphIndex(for: inner, in: container)
        // Below the last line the nearest glyph is still the last one: only a click on the line itself counts.
        guard layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).contains(NSPoint(x: 1, y: inner.y)) else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        return (string as NSString).paragraphRange(for: NSRange(location: min(index, storage.length - 1), length: 0))
    }

    /// While editing the tick is an edit like any other; otherwise it is saved at once.
    func flip(_ block: Markdown.Block, _ paragraph: NSRange) {
        if window?.firstResponder === self {
            return setBlock(block, in: paragraph)
        }
        // Only that line changes: the rest of the stored text stays exactly as it was.
        let line = (string as NSString).substring(to: paragraph.location).filter { $0 == "\n" }.count
        let changed = Markdown.toggleCheck(currentMarkdown, line: line)
        load(changed)
        toggled(changed)
    }

    // MARK: Format bar

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting {
            updateBar()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        linkTextAttributes = RichStyle.linkAttributes(editing: became)
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        linkTextAttributes = RichStyle.linkAttributes(editing: !resigned)
        hideBar()
        return resigned
    }

    // MARK: Links while editing

    /// While editing, a click in a link puts the caret there so its text can be edited; ⌘-click opens it.
    override func clicked(onLink link: Any, at charIndex: Int) {
        guard window?.firstResponder === self, !NSEvent.modifierFlags.contains(.command) else {
            return super.clicked(onLink: link, at: charIndex)
        }
        let point = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
    }

    /// The link at a character, with its whole range and whether the user made it (not a detected address).
    func link(at index: Int) -> (url: URL, range: NSRange, made: Bool)? {
        guard index >= 0, index < storage.length else { return nil }
        var range = NSRange()
        let url = storage.attribute(.link, at: index, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) as? URL
        return url.map { ($0, range, storage.attribute(.autoLink, at: index, effectiveRange: nil) == nil) }
    }

    /// The link the caret is in (or just after), with nothing selected.
    func caretLink() -> (url: URL, range: NSRange, made: Bool)? {
        let caret = selectedRange()
        guard caret.length == 0 else { return nil }
        return link(at: caret.location) ?? link(at: caret.location - 1)
    }

    /// Shows the bar while editing: the format icons above selected text, or the link bar above the link the caret
    /// is in; hides it otherwise.
    func updateBar() {
        guard let range = barRange(), let window = window, window.firstResponder === self else { return hideBar() }
        let bar = self.bar ?? FormatBar(view: self)
        self.bar = bar
        bar.refresh()
        Self.presentBar(bar, firstRect(forCharacterRange: range, actualRange: nil), window)
    }

    func barRange() -> NSRange? {
        selectedRange().length > 0 ? selectedRange() : caretLink()?.range
    }

    func hideBar() {
        bar?.hide()
    }

    /// Shows the bar above the selection (screen). Tests swap it, so no bar opens.
    static var presentBar: (FormatBar, NSRect, NSWindow) -> Void = { bar, selection, window in bar.show(above: selection, in: window) }
}

// MARK: - Format bar

/// The icons over selected text: bold, italic, strikethrough, code, link, heading, lists, checklist and quote.
/// It never takes the keys, so the text stays in editing, and it moves with the window.
final class FormatBar: NSPanel {
    weak var view: RichTextView?
    private let host = FirstClickHostingView(rootView: AnyView(EmptyView()))
    private var monitor: Any?

    typealias Action = (icon: String, help: String, run: (RichTextView) -> Void, on: (RichTextView) -> Bool)

    static let actions: [Action] = [
        ("bold", "Bold  ⌘B", { $0.toggle(.bold) }, { $0.has(.bold) }),
        ("italic", "Italic  ⌘I", { $0.toggle(.italic) }, { $0.has(.italic) }),
        ("strikethrough", "Strikethrough  ⌘U", { $0.toggle(.strike) }, { $0.has(.strike) }),
        ("chevron.left.forwardslash.chevron.right", "Code  ⌘E", { $0.toggle(.code) }, { $0.has(.code) }),
        ("link", "Link to the copied address  ⌘K", { $0.toggleLink() }, { RichStyle.hasLink($0.storage, $0.selectedRange(), madeOnly: true) }),
        ("textformat.size", "Heading", { $0.toggleBlock(.heading1) }, { $0.isBlock(.heading1) }),
        ("list.bullet", "Bulleted list", { $0.toggleBlock(.bullet) }, { $0.isBlock(.bullet) }),
        ("list.number", "Numbered list", { $0.toggleBlock(.number) }, { $0.isBlock(.number) }),
        ("checklist", "Checklist", { $0.toggleBlock(.check) }, { $0.isBlock(.check) }),
        ("text.quote", "Quote", { $0.toggleBlock(.quote) }, { $0.isBlock(.quote) })
    ]

    init(view: RichTextView) {
        self.view = view
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        appearance = NSAppearance(named: .aqua)
        contentView = host
        refresh()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Redraws the icons, the ones that apply to the selection tinted; with the caret in a link, the link bar.
    func refresh() {
        guard let view = view else { return }
        let formats = AnyView(FormatBarView(on: Self.actions.map { $0.on(view) }) { [weak self] in self?.run($0) })
        host.rootView = view.caretLink().map { link in AnyView(Self.linkBar(link, view)) } ?? formats
        setContentSize(host.fittingSize)
    }

    static func linkBar(_ link: (url: URL, range: NSRange, made: Bool), _ view: RichTextView) -> LinkBarView {
        LinkBarView(url: link.url, removable: link.made, open: { [weak view] in view?.openLink(link.url) },
                    remove: { [weak view] in view?.setLink(nil, link.range) })
    }

    func run(_ index: Int) {
        view.map(Self.actions[index].run)
        refresh()
    }

    /// Above the selection (screen) and inside the screen; below the selection when there is no room above.
    static func frame(_ size: NSSize, above selection: NSRect, in screen: NSRect?) -> NSRect {
        let bounds = screen ?? .infinite
        let above = selection.maxY + 6
        let y = above + size.height <= bounds.maxY ? above : selection.minY - 6 - size.height
        let x = min(max(selection.minX, bounds.minX), bounds.maxX - size.width)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Shown as a child of the window, so it moves with it; a scroll hides it (it would be left behind).
    func show(above selection: NSRect, in window: NSWindow) {
        setFrame(Self.frame(frame.size, above: selection, in: window.screen?.visibleFrame), display: true)
        window.addChildWindow(self, ordered: .above)
        monitor = monitor ?? NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.hide()
            return event
        }
    }

    func hide() {
        parent?.removeChildWindow(self)
        orderOut(nil)
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }
}

/// Over the link the caret is in while editing: its address (a click opens it, like ⌘-click) and, for a link
/// the user made, × to remove it.
struct LinkBarView: View {
    let url: URL
    let removable: Bool
    let open: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button(action: open) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.right.square").font(.system(size: 12))
                    Text(Self.shown(url)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .leading)
                }
                .font(.system(size: 12.5))
                .foregroundColor(Theme.accentInk)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(ClickableButtonStyle())
            .help("Open  ⌘-click")
            if removable {
                Rectangle().fill(Theme.border).frame(width: 1, height: 16).padding(.horizontal, 2)
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24) }
                    .buttonStyle(ClickableButtonStyle())
                    .foregroundColor(Theme.inkSoft)
                    .help("Remove link")
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        .fixedSize()
    }

    /// The address without its scheme; a task link as its ID.
    static func shown(_ url: URL) -> String {
        TaskLinks.task(in: url).map(TaskID.format) ?? url.absoluteString.replacingOccurrences(of: "^(https?://|mailto:)", with: "", options: .regularExpression)
    }
}

/// Takes the first click even though its window is never key, so the bar's buttons work at once.
final class FirstClickHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct FormatBarView: View {
    let on: [Bool]
    let run: (Int) -> Void

    var body: some View {
        HStack(spacing: 1) {
            ForEach(FormatBar.actions.indices, id: \.self) { index in
                if index == 5 {
                    Rectangle().fill(Theme.border).frame(width: 1, height: 16).padding(.horizontal, 3)
                }
                Button { run(index) } label: {
                    Image(systemName: FormatBar.actions[index].icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(on[index] ? Theme.accentInk : Theme.ink)
                        .frame(width: 26, height: 24)
                        .background(RoundedRectangle(cornerRadius: 5).fill(on[index] ? Theme.accentSoft : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(ClickableButtonStyle())
                .help(FormatBar.actions[index].help)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        .fixedSize()
    }
}

/// The address field the link icon asks with.
struct LinkPrompt: View {
    let done: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "link").font(.system(size: 12)).foregroundColor(Theme.inkSoft)
            TextInput(placeholder: "Paste or type an address", text: $text, boxed: false, autofocus: true) { done(text) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 300)
    }
}

// MARK: - Showing Markdown

/// Markdown shown formatted (a comment): lists, checkboxes, headings, quotes, inline formatting and links.
/// `toggle` ticks the checkbox on the given line.
struct MarkdownText: View {
    let text: String
    var toggle: (Int) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(Markdown.lines(text).enumerated()), id: \.offset) { index, line in
                MarkdownLine(block: line.block, content: line.content, number: line.number) { toggle(index) }
            }
        }
        // Links in the accent ink, as in the editor (macOS 12 draws them in the tint colour).
        .accentColor(Theme.accentInk)
    }
}

struct MarkdownLine: View {
    let block: Markdown.Block
    let content: String
    let number: Int
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if block.marked {
                mark.frame(width: RichStyle.indent, alignment: .leading)
            }
            Text(Markdown.display(content.isEmpty ? " " : content))
                .font(Self.font(block))
                .strikethrough(block == .checked)
                .foregroundColor(Color(RichStyle.color(block)))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, RichStyle.headingSizes[block] == nil ? 0 : 4)
        .overlay(quoteBar, alignment: .leading)
    }

    static func font(_ block: Markdown.Block) -> Font {
        .system(size: RichStyle.headingSizes[block] ?? RichStyle.size, weight: RichStyle.headingSizes[block] == nil ? .regular : .semibold)
    }

    @ViewBuilder var mark: some View {
        switch block {
        case .bullet: Text("•").foregroundColor(Theme.inkSoft).padding(.leading, 6)
        case .number: Text("\(number).").foregroundColor(Theme.inkSoft).frame(width: RichStyle.indent - 7, alignment: .trailing)
        case .quote: Color.clear.frame(height: 1)
        default:
            Button(action: toggle) { CheckMark(on: block == .checked) }
                .buttonStyle(ClickableButtonStyle())
                .padding(.leading, 1)
        }
    }

    @ViewBuilder var quoteBar: some View {
        if block == .quote {
            RoundedRectangle(cornerRadius: 1.5).fill(Theme.inkFaint).frame(width: 3).padding(.leading, 4)
        }
    }
}

/// The editor's checkbox, in SwiftUI.
struct CheckMark: View {
    let on: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(on ? Theme.accent : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(on ? Theme.accent : Theme.inkSoft, lineWidth: 1.2))
            .overlay(Image(systemName: "checkmark").font(.system(size: 7.5, weight: .heavy)).foregroundColor(.white).opacity(on ? 1 : 0))
            .frame(width: 12, height: 12)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1.5 }
    }
}

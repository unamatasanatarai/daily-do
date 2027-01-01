import AppKit
import SwiftUI

/// The formatted editor for descriptions and comments: Markdown in and out, typing shortcuts, formatting keys,
/// checkboxes, the format bar and the comment view. Nothing opens on screen.
enum RichTextTests {
    static func run(testRunner test: TestRunner) {
        test("A row under the task panel is not pointed at; links in the editor are underlined") {
            let row = NSView()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
            window.contentView = NSHostingView(rootView: ZStack(alignment: .trailing) {
                Probe(view: row)
                Color.white.frame(width: 150)
            }.frame(width: 400, height: 100))
            window.contentView?.layoutSubtreeIfNeeded()
            let move = { (x: CGFloat) in
                NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: x, y: 50), modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            }
            try expect(row.isTopmost(at: move(100)), "the row where nothing covers it")
            try expect(!row.isTopmost(at: move(350)), "not where the panel covers it")
            try expect(NSView().isTopmost(at: move(1)), "a view in no window")
            let task = TaskRowView(frame: NSRect(x: 0, y: 0, width: 400, height: 36))
            task.mouseMoved(with: move(10))
            task.mouseEntered(with: move(10))
            task.cursorUpdate(with: move(10))
            try expect(task.hovered)
            try expectEqual(task.view(task, stringForToolTip: 0, point: NSPoint(x: 5, y: 5), userData: nil), "")
            let links = (editor("").linkTextAttributes ?? [:])[.underlineStyle] as? Int
            try expectEqual(links, NSUnderlineStyle.single.rawValue)
        }

        test("While editing: a click in a link edits it, ⌘-click opens it; the link card works on the right range") {
            let view = editor("see [site](https://a.com) and https://b.com")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
            window.contentView = view.enclosingScrollView
            try expect(window.makeFirstResponder(view))
            try expect(view.linkTextAttributes?[.cursor] == nil, "no pointing hand over links while editing")
            try expect(view.linkTextAttributes?[.underlineStyle] != nil)
            view.clicked(onLink: URL(string: "https://a.com")!, at: 5)
            try expect(view.selectedRange().length == 0, "the click puts the caret, it does not open")
            view.setSelectedRange(NSRange(location: 6, length: 0))
            try expectEqual(view.linkRange(), NSRange(location: 4, length: 4))
            try expectEqual(view.madeLink(at: 6)?.url.absoluteString, "https://a.com")
            try expect(FormatBar.actions[FormatBar.linkIndex].on(view), "the link icon is tinted in a link")
            view.setSelectedRange(NSRange(location: 8, length: 0))
            try expectEqual(view.linkRange(), NSRange(location: 4, length: 4))
            view.setSelectedRange(NSRange(location: 5, length: 2))
            try expectEqual(view.linkRange(), NSRange(location: 4, length: 4))
            view.setSelectedRange(NSRange(location: 4, length: 8))
            try expectEqual(view.linkRange(), NSRange(location: 4, length: 8))
            view.setSelectedRange(NSRange(location: 20, length: 0))
            try expect(view.linkRange() == nil && view.madeLink(at: 20) == nil, "a detected address is not a link to edit")
            view.setSelectedRange(NSRange(location: 0, length: 3))
            try expectEqual(view.linkRange(), NSRange(location: 0, length: 3))
            try expect(view.link(at: -1) == nil)
            try expect(RichTextView.address("")?.url == nil && RichTextView.address("") != nil, "empty: unlink")
            try expect(RichTextView.address("foo bar") == nil && RichTextView.address("a.com")?.url?.absoluteString == "https://a.com")
            try expect(window.makeFirstResponder(nil))
            try expect(view.linkTextAttributes?[.cursor] != nil, "not editing: the pointing hand, a click opens")
        }

        test("Markdown lines read as lists, checkboxes, headings and quotes, numbered from 1 in each run") {
            try expect(Markdown.line("- a") == (.bullet, "a") && Markdown.line("* a").block == .bullet && Markdown.line("+ a").block == .bullet)
            try expect(Markdown.line("- [ ] a") == (.check, "a") && Markdown.line("- [x] a") == (.checked, "a") && Markdown.line("- [X] a").block == .checked)
            try expect(Markdown.line("# T") == (.heading1, "T") && Markdown.line("## T").block == .heading2 && Markdown.line("### T").block == .heading2)
            try expect(Markdown.line("> q") == (.quote, "q") && Markdown.line("12. x") == (.number, "x"))
            try expect(Markdown.line("12.x").block == .body && Markdown.line("-a").block == .body && Markdown.line("#T").block == .body)
            try expectEqual(Markdown.numbered("1234567890. x"), nil)
            try expectEqual(Markdown.lines("1. a\n2. b\nc\n1. d").map(\.number), [1, 2, 0, 1])
            try expect(Markdown.shortcut("- ") == .bullet && Markdown.shortcut("1. ") == .number && Markdown.shortcut("[] ") == .check)
            try expect(Markdown.shortcut("# ") == .heading1 && Markdown.shortcut("> ") == .quote)
            try expect(Markdown.shortcut("a ") == nil && Markdown.shortcut("- a ") == nil)
            try expectEqual(Markdown.toggleCheck("x\n- [ ] a\n- [x] b", line: 1), "x\n- [x] a\n- [x] b")
            try expectEqual(Markdown.toggleCheck("- [x] b", line: 0), "- [ ] b")
            try expectEqual(Markdown.toggleCheck("plain", line: 0), "plain")
            try expectEqual(Markdown.toggleCheck("plain", line: 4), "plain")
            try expect(Markdown.Block.checked.next == .check && Markdown.Block.heading1.next == .body && Markdown.Block.bullet.next == .bullet)
            try expect(Markdown.Block.quote.marked && !Markdown.Block.heading2.marked)
        }

        test("Markdown goes into the editor and comes back out the same") {
            let samples = [
                "plain text",
                "Line one\nline two\n\nafter a blank line\n",
                "- a\n- b\n1. one\n2. two\n- [ ] todo\n- [x] done\n# Title\n## Sub\n> quote",
                "**bold** and *it* and ~~gone~~ and `co*de` end",
                "**a*b***",
                "***both*** end",
                "[site](https://example.com) and **[bold link](https://example.com/b)** and *[c d](https://c.com)*",
                "5 \\* 3 and snake_case and \\_under\\_",
                "\\- not a list and",
                "1\\. not numbered",
                "\\# not a heading",
                "`a` **b**"
            ]
            for sample in samples {
                try expectEqual(Markdown.markdown(Markdown.attributed(sample)), sample)
            }
            for sample in ["https://github.com/a/b/blob/main/__init__.py and https://x.com/~u?q=*x*", "go to www.x.com/a now"] {
                let once = Markdown.markdown(styled(sample))
                try expectEqual(once, sample)
                try expectEqual(Markdown.markdown(styled(once)), sample)
            }
            try expectEqual(Markdown.lines("- a\r\n- b\rc").map(\.content), ["a", "b", "c"])
            try expectEqual(Markdown.markdown(styled("- a\r\n- b")), "- a\n- b")
            let tick = NSMutableAttributedString(string: "a`b")
            tick.addAttribute(.inlineStyle, value: InlineStyle.code.rawValue, range: NSRange(location: 0, length: 3))
            try expectEqual(Markdown.inline(tick), "a\\`b")
            // Addresses and task IDs are found again when shown, so they stay plain text.
            try expectEqual(Markdown.markdown(styled("see https://example.com/a_b and DD-3")), "see https://example.com/a_b and DD-3")
        }

        test("Formatting is written with delimiters only where it changes, spaces outside them") {
            let text = NSMutableAttributedString(string: "bold  then code")
            text.addAttribute(.inlineStyle, value: InlineStyle.bold.rawValue, range: NSRange(location: 0, length: 6))
            text.addAttribute(.inlineStyle, value: InlineStyle([.code, .bold]).rawValue, range: NSRange(location: 11, length: 4))
            try expectEqual(Markdown.inline(text), "**bold**  then **`code`**")
            let both = NSMutableAttributedString(string: "ab")
            both.addAttribute(.inlineStyle, value: InlineStyle.code.rawValue, range: NSRange(location: 0, length: 1))
            both.addAttribute(.inlineStyle, value: InlineStyle([.code, .italic]).rawValue, range: NSRange(location: 1, length: 1))
            try expectEqual(Markdown.inline(both), "`a`*`b`*")
            let linked = NSMutableAttributedString(string: "https://a.com")
            linked.addAttribute(.link, value: URL(string: "https://a.com")!, range: NSRange(location: 0, length: 13))
            try expectEqual(Markdown.inline(linked), "https://a.com")
            try expectEqual(Markdown.escape("a*b_c [x] ~ `q` \\ _d"), "a\\*b_c \\[x\\] \\~ \\`q\\` \\\\ \\_d")
            try expect(!Markdown.inWord(Array("_a"), 0) && Markdown.inWord(Array("a_b"), 1))
            try expectEqual(Markdown.style([.stronglyEmphasized, .code]), [.bold, .code])
            try expectEqual(Markdown.style(nil), [])
            try expect(InlineStyle.bold.setting(.code, true) == [.bold, .code] && InlineStyle([.bold, .code]).setting(.bold, false) == .code)
        }

        test("Addresses and task IDs become links when shown") {
            let links = Markdown.autoLinks(in: "see DD-2 and https://x.com")
            try expectEqual(links.map(\.1.absoluteString).sorted(), ["daydo-task://2", "https://x.com"])
            let shown = Markdown.display("**see** DD-2, https://x.com and [y](https://y.com)")
            try expectEqual(shown.runs.compactMap(\.link).map(\.absoluteString), ["daydo-task://2", "https://x.com", "https://y.com"])
            try expect(shown.runs.filter { $0.link != nil }.allSatisfy { $0.foregroundColor == Theme.accentInk })
        }

        test("The editor's look comes from each run's block and style; pasted colours go") {
            let text = styled("# Big\n- [x] done **b** `c`\n> q")
            let heading = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            try expect(heading?.pointSize == 17, "a heading is larger")
            let done = (text.string as NSString).range(of: "done")
            try expect(text.attribute(.strikethroughStyle, at: done.location, effectiveRange: nil) != nil, "a ticked item is struck through")
            let code = (text.string as NSString).range(of: "c", options: .backwards)
            try expect((text.attribute(.font, at: code.location, effectiveRange: nil) as? NSFont)?.isFixedPitch == true)
            try expect(text.attribute(.backgroundColor, at: code.location, effectiveRange: nil) != nil)
            try expectEqual((text.attribute(.paragraphStyle, at: done.location, effectiveRange: nil) as? NSParagraphStyle)?.headIndent, RichStyle.indent)
            try expectEqual(RichStyle.color(.quote), NSColor(Theme.inkSoft))
            let italic = RichStyle.font(.body, .italic)
            try expect(NSFontManager.shared.traits(of: italic).contains(.italicFontMask))
            let pasted = NSTextStorage(string: "x", attributes: [.foregroundColor: NSColor.red, .block: "body"])
            RichStyle.restyle(pasted)
            try expectEqual(pasted.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, NSColor(Theme.ink))
            let joined = NSTextStorage(attributedString: Markdown.attributed("- a\nb"))
            joined.deleteCharacters(in: NSRange(location: 1, length: 1))
            RichStyle.restyle(joined)
            try expectEqual(Markdown.markdown(joined), "- ab")
            try expectEqual(RichStyle.marks(Markdown.attributed("1. a\n2. b\nc\n- d")).map(\.number), [1, 2, 0])
            try expectEqual(RichStyle.paragraphs(NSAttributedString(string: "a\n")), [NSRange(location: 0, length: 2), NSRange(location: 2, length: 0)])
        }

        test("Typing \"- \", \"1. \", \"[] \", \"# \" makes a block; Return continues a list and ends it on an empty item") {
            let view = editor("")
            type(view, "-")
            view.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
            try expect(view.caretBlock == .bullet && view.trailingBlock == .bullet && view.string.isEmpty, "the marker goes, the line is a bullet")
            type(view, "a")
            try expectEqual(view.markdown, "- a")
            view.insertNewline(nil)
            try expect(view.trailingBlock == .bullet, "Return starts the next bullet")
            view.insertNewline(nil)
            try expect(view.trailingBlock == .body, "Return on the empty bullet ends the list")
            try expectEqual(view.markdown, "- a\n")
            type(view, "1.")
            view.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
            type(view, "n")
            type(view, "\n")
            type(view, "[]")
            view.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
            type(view, "todo")
            try expectEqual(view.markdown, "- a\n1. n\n- [ ] todo")
            view.deleteBackward(nil)
            try expectEqual(view.markdown, "- a\n1. n\n- [ ] tod")
            view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: "tod").location, length: 0))
            view.deleteBackward(nil)
            try expectEqual(view.markdown, "- a\n1. n\ntod")
            let heading = editor("# Title")
            heading.setSelectedRange(NSRange(location: 5, length: 0))
            heading.insertNewline(nil)
            try expect(heading.trailingBlock == .body, "after a heading the text is plain")
            let middle = editor("- [x] a\n- b")
            middle.setSelectedRange(NSRange(location: 1, length: 0))
            middle.insertNewline(nil)
            try expectEqual(middle.markdown, "- [x] a\n- [ ] \n- b")
            try expect(editor("a b").markerBeforeCaret() == nil)
        }

        test("⌘B ⌘I ⌘U ⌘E format the selection or what is typed next; ⌘K links and unlinks") {
            let view = editor("one two")
            view.setSelectedRange(NSRange(location: 0, length: 3))
            view.toggle(.bold)
            try expect(view.markdown == "**one** two" && view.has(.bold))
            view.toggle(.bold)
            try expectEqual(view.markdown, "one two")
            view.setSelectedRange(NSRange(location: 7, length: 0))
            view.toggle(.italic)
            type(view, "!")
            try expectEqual(view.markdown, "one two*!*")
            try expect(!view.has(.italic), "nothing selected")
            view.setSelectedRange(NSRange(location: 0, length: 3))
            view.setLink(URL(string: "https://a.com"), NSRange(location: 0, length: 3))
            try expectEqual(view.markdown, "[one](https://a.com) two*!*")
            view.linkTyped("", NSRange(location: 0, length: 3))
            try expectEqual(view.markdown, "one two*!*")
            let board = NSPasteboard(name: NSPasteboard.Name("DayDoTests-\(UUID().uuidString)"))
            defer { board.releaseGlobally() }
            view.pasteboard = board
            board.clearContents()
            board.setString("https://b.com", forType: .string)
            view.linkTyped("https://b.com", NSRange(location: 0, length: 3))
            try expectEqual(view.markdown, "[one](https://b.com) two*!*")
            view.setSelectedRange(NSRange(location: 4, length: 3))
            view.paste(nil)
            try expectEqual(view.markdown, "[one](https://b.com) [two](https://b.com)*!*")
            board.clearContents()
            board.setString("- x", forType: .string)
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.paste(nil)
            try expectEqual(view.markdown, "- x[one](https://b.com) [two](https://b.com)*!*")
            board.clearContents()
            let asked = editor("word")
            asked.pasteboard = board
            var presented: AnyView?
            let present = FloatingPanel.presentCard
            FloatingPanel.presentCard = { card, _, _, _ in presented = card; return nil }
            defer { FloatingPanel.presentCard = present }
            asked.setSelectedRange(NSRange(location: 0, length: 4))
            asked.editLink()
            try expect(presented != nil, "the link icon always asks, never links by itself")
            try expectEqual(asked.markdown, "word")
            presented = nil
            asked.linkTyped("a.com", NSRange(location: 0, length: 4))
            asked.setSelectedRange(NSRange(location: 2, length: 0))
            asked.editLink()
            try expect(presented != nil, "the caret in a link edits that link")
            asked.linkTyped("", NSRange(location: 0, length: 4))
            try expectEqual(asked.markdown, "word")
            try expect(render(LinkPrompt(initial: "a.com", existing: true, apply: { _ in }, open: {}, remove: {}), width: 360, height: 40) != nil)
            asked.linkTyped("example.com/a", NSRange(location: 0, length: 4))
            try expectEqual(asked.markdown, "[word](https://example.com/a)")
            asked.linkTyped("not an address", NSRange(location: 0, length: 4))
            asked.linkTyped("https://x.com", NSRange(location: 2, length: 9))
            try expectEqual(asked.markdown, "[word](https://example.com/a)")
            let bare = editor("see https://c.com")
            bare.pasteboard = board
            bare.setSelectedRange(NSRange(location: 4, length: 13))
            try expectEqual(bare.linkTarget(NSRange(location: 4, length: 13)), URL(string: "https://c.com"))
            try expect(RichTextView.url(from: " https://a.com ") != nil && RichTextView.url(from: "mailto:x@y.z") != nil)
            try expect(RichTextView.url(from: "a b") == nil && RichTextView.url(from: "file:///etc") == nil && RichTextView.url(from: nil) == nil)
            let key = { (chars: String, flags: NSEvent.ModifierFlags) in
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                 characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 11)!
            }
            view.load("one two")
            view.setSelectedRange(NSRange(location: 4, length: 3))
            RichTextView.shortcut(for: key("e", .command))?(view)
            try expectEqual(view.markdown, "one `two`")
            for letter in ["b", "i", "u", "k"] {
                try expect(RichTextView.shortcut(for: key(letter, .command)) != nil)
            }
            try expect(RichTextView.shortcut(for: key("b", [.command, .shift])) == nil && RichTextView.shortcut(for: key("z", .command)) == nil)
            try expect(!view.performKeyEquivalent(with: key("b", .command)), "not the focused text: the key goes on")
        }

        test("Pasted Markdown comes in formatted; the first line joins the paragraph it lands in") {
            let view = editor("- x")
            view.setSelectedRange(NSRange(location: 1, length: 0))
            view.insertMarkdown("**y** z\n- [ ] w")
            try expectEqual(view.markdown, "- x**y** z\n- [ ] w")
        }

        test("Lists and headings from the bar apply to every selected line and come off again") {
            let view = editor("a\nb")
            view.setSelectedRange(NSRange(location: 0, length: 3))
            view.toggleBlock(.number)
            try expect(view.markdown == "1. a\n2. b" && view.isBlock(.number))
            view.toggleBlock(.number)
            try expectEqual(view.markdown, "a\nb")
            try expectEqual(editor("").selectionBlocks(), [.body])
        }

        test("A click on a checkbox ticks it and saves at once when not editing") {
            let view = editor("- [ ] todo\nplain *a* \\_b_")
            var saved = ""
            view.toggled = { saved = $0 }
            let origin = view.textContainerOrigin
            try expect(view.toggleCheck(at: NSPoint(x: origin.x + 5, y: origin.y + 6)))
            try expectEqual(saved, "- [x] todo\nplain *a* \\_b_")
            try expect(!view.toggleCheck(at: NSPoint(x: origin.x + 60, y: origin.y + 6)), "a click on the text itself edits")
            try expect(!view.toggleCheck(at: NSPoint(x: origin.x + 5, y: origin.y + 24)), "a plain line has no box")
            try expect(!editor("").toggleCheck(at: .zero))
            let event = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: origin.x + 5, y: 200 - origin.y - 6), modifierFlags: [],
                                           timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            view.mouseDown(with: event)
            try expectEqual(saved, "- [ ] todo\nplain *a* \\_b_")
            try expect(!view.toggleCheck(at: NSPoint(x: origin.x + 5, y: origin.y + 150)), "a click below the text ticks nothing")
        }

        test("Markers draw before list items, numbers, checkboxes, quotes and a new empty item") {
            let view = editor("- a\n1. b\n2. c\n- [ ] d\n- [x] e\n> f\n# g\n1. h\n")
            view.setSelectedRange(NSRange(location: view.string.count, length: 0))
            view.setBlock(.number)
            try expect(view.trailingBlock == .number)
            let last = (range: NSRange(location: 0, length: 4), block: Markdown.Block.number, number: 3)
            try expect(MarkerLayoutManager.number(after: last, length: 4) == 4 && MarkerLayoutManager.number(after: last, length: 9) == 1)
            try expect(MarkerLayoutManager.number(after: nil, length: 0) == 1)
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            try expect(bitmap != nil)
            bitmap.map { view.cacheDisplay(in: view.bounds, to: $0) }
            try expect(render(MarkdownText(text: "- a\n1. b\n- [ ] c\n- [x] d\n> e\n# f\n## g\n\nplain DD-2"), width: 300, height: 300) != nil)
            try expect(render(CheckMark(on: true), width: 20, height: 20) != nil)
        }

        test("The toolbar shows while editing, tints what applies, runs its actions, and clicks on it keep the focus") {
            let view = editor("one two")
            let state = FormatToolbarState()
            view.toolbar = state
            state.view = view
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
            window.contentView = host
            view.enclosingScrollView.map(host.addSubview)
            try expect(window.makeFirstResponder(view))
            view.updateBar()
            try expect(state.editing, "shown while editing")
            view.setSelectedRange(NSRange(location: 0, length: 3))
            state.run(0)
            state.run(1)
            try expectEqual(view.markdown, "***one*** two")
            try expectEqual(state.on, [true, true, false, false, false, false, false, false, false, false])
            try expect(state.enabled.allSatisfy { $0 })
            view.setSelectedRange(NSRange(location: 7, length: 0))
            try expect(!state.enabled[FormatBar.linkIndex], "nothing to link: the link icon is greyed")
            let present = FloatingPanel.presentCard
            var asked = false
            FloatingPanel.presentCard = { _, _, _, _ in asked = true; return nil }
            defer { FloatingPanel.presentCard = present }
            view.setSelectedRange(NSRange(location: 0, length: 3))
            for index in FormatBar.actions.indices { FormatBar.actions[index].run(view) }
            try expect(asked, "the link icon opens the link card (swapped: nothing opens)")
            // A click on the toolbar's own host keeps the text in editing; anywhere else ends it.
            let bar = ToolbarHostingView(rootView: AnyView(FormatToolbarView(state: state)))
            bar.frame = NSRect(x: 0, y: 170, width: 300, height: 30)
            host.addSubview(bar)
            try expect(!bar.acceptsFirstResponder && bar.acceptsFirstMouse(for: nil))
            bar.layoutSubtreeIfNeeded()
            try expect(FocusOut.keepsFocus(window, NSPoint(x: 150, y: 185)) && !FocusOut.keepsFocus(window, NSPoint(x: 350, y: 180)))
            try expect(!FocusOut.endEditing(in: window, at: NSPoint(x: 150, y: 185)) && window.firstResponder === view)
            try expect(window.makeFirstResponder(nil))
            view.updateBar()
            try expect(!state.editing, "hidden when editing ends")
            state.view = nil
            state.run(0)
            try expect(render(FormatToolbar(state: state), width: 320, height: 40) != nil)
            try expect(render(TextArea(placeholder: "x", text: .constant("- a")), width: 320, height: 120) != nil)
        }

        test("The text area holds Markdown: loads it, reports edits, saves a tick and opens links") {
            var text = "- [ ] a"
            var focus: [Bool] = []
            var opened: URL?
            let field = TextAreaField(text: Binding(get: { text }, set: { text = $0 }), rich: true, openURL: { opened = $0 }) { focus.append($0) }
            let coordinator = field.makeCoordinator()
            coordinator.save("- [x] a")
            try expect(text == "- [x] a" && focus == [false], "a tick saves like leaving the input")
            let scroll = RichTextView.scrollable()
            let view = TextAreaField.textView(of: scroll)
            try expect(view is RichTextView && view.isRichText)
            TextAreaField.sync(view, to: "**x**")
            try expectEqual((view as? RichTextView)?.markdown, "**x**")
            try expect(coordinator.textView(view, clickedOnLink: URL(string: "daydo-task://2")!, at: 0) && opened?.host == "2")
            try expect(!coordinator.textView(view, clickedOnLink: "nope", at: 0))
            let typed = RichTextView.scrollable().documentView as! RichTextView
            typed.string = "- b"
            coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: typed))
            try expectEqual(text, "\\- b")
        }
    }

    /// A plain AppKit view placed by SwiftUI, like a list row.
    struct Probe: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    /// Markdown restyled as the editor shows it.
    static func styled(_ markdown: String) -> NSTextStorage {
        let storage = NSTextStorage(attributedString: Markdown.attributed(markdown))
        RichStyle.restyle(storage)
        return storage
    }

    /// An editor off screen holding the Markdown, laid out, caret at the end.
    static func editor(_ markdown: String) -> RichTextView {
        let scroll = RichTextView.scrollable()
        scroll.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let view = scroll.documentView as! RichTextView
        view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        view.load(markdown)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        return view
    }

    static func type(_ view: RichTextView, _ text: String) {
        for char in text {
            if char == "\n" {
                view.insertNewline(nil)
            } else {
                view.insertText(String(char), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
    }

    static func render<V: View>(_ view: V, width: CGFloat, height: CGFloat) -> NSBitmapImageRep? {
        UITests.render(view, width: width, height: height)
    }
}

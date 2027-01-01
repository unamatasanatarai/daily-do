import AppKit
import SwiftUI

enum UITests {
    static let today = "2027-01-06"  // a Wednesday

    static func run(testRunner: TestRunner) {
        runFormatting(testRunner)
        runShell(testRunner)
        runRendering(testRunner)
        runInputs(testRunner)
    }

    /// The shared input components: menus are built and driven without being shown, text views stay light.
    static func runInputs(_ test: TestRunner) {
        test("Projects have 15 warm pastels of their own, apart from the 7 field colours") {
            try expectEqual(MenuItem.projectColorNames.count, 15)
            try expectEqual(Set(MenuItem.projectColorNames).intersection(MenuItem.colorNames).count, 0)
            try expect(Theme.projectPastels.count == 15 && Theme.projectInks.count == 15 && Theme.projectChipInks.count == 15)
            try expectEqual(Theme.project(0), Theme.projectBase)
            try expectEqual(Theme.project(-1), Theme.projectBase + 14)
            try expectEqual(Theme.project(16), Theme.projectBase + 1)
            try expect(Theme.pastel(Theme.project(3)) == Theme.projectPastels[3] && Theme.pastelInk(Theme.project(3)) == Theme.projectInks[3])
            try expect(Theme.chipFill(Theme.project(5)) == Theme.projectPastels[5] && Theme.chipInk(Theme.project(5)) == Theme.projectChipInks[5])
            try expect(Theme.chipFill(7) == Theme.sunken && Theme.chipInk(7) == Theme.inkSoft, "slot 7 stays the neutral grey")
            try expect(Theme.pastel(2) == Theme.pastels[2])
            var picked = -1
            let fern = MenuItem.projectColorItems { picked = $0 }
            if case let .action(_, icon, _, _, _, run) = fern[13] {
                try expectEqual(icon, .color(Theme.project(13)))
                run()
            }
            try expectEqual(picked, 13)
            if case let .action(title, icon, _, _, _, _) = MenuItem.colorItems { _ in }[1] {
                try expect(title == "Mint" && icon == .color(1))
            }
        }

        test("Every menu icon exists on macOS 12") {
            let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/App/UI")
            let sources = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
                .map { try String(contentsOf: folder.appendingPathComponent($0)) }.joined()
            let regex = try NSRegularExpression(pattern: #"\.symbol\("([^"\\]+)"\)"#)
            let literals = regex.matches(in: sources, range: NSRange(sources.startIndex..., in: sources))
                .compactMap { Range($0.range(at: 1), in: sources).map { String(sources[$0]) } }
            let tables = Array(AppModel.sortIcons.values) + WorkloadZoom.allCases.map(\.icon) + ViewMode.allCases.map(\.icon)
                + FieldType.allCases.map(\.icon) + ["project", "none", "field:Status"].map(WorkloadOptions.colorByIcon)
                + [DirectionMenu.icon(blockedBy: true), DirectionMenu.icon(blockedBy: false)] + FormatBar.actions.map(\.icon) + ["arrow.up.right.square"]
            try expect(literals.count > 15, "the sources were read")
            let missing = Set(literals + tables).filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
            try expectEqual(missing.sorted(), [])
        }

        test("Drop-down menus build every kind of entry and run the chosen action") {
            var ran = ""
            var closed = 0
            let items: [MenuItem] = [.header("Pick"), .action("One", icon: .symbol("1.circle"), checked: true) { ran += "one" }, .divider,
                                     .action("Off", icon: .symbol("nosign"), enabled: false) { ran += "off" },
                                     .action("Two", icon: .color(2), danger: true) { ran += "two" }]
            let menu = MenuState(items)
            menu.close = { closed += 1 }
            try expectEqual(items.map(\.choosable), [false, true, false, false, true])
            try expect(menu.handle(keyCode: 125) && menu.highlighted == 1 && menu.followed == 1, "↓ goes to the first entry that can be chosen")
            try expect(menu.handle(keyCode: 125) && menu.highlighted == 4, "and skips the divider and the greyed-out entry")
            try expect(menu.handle(keyCode: 125) && menu.highlighted == 1, "round the end")
            try expect(menu.handle(keyCode: 126) && menu.highlighted == 4)
            try expect(menu.handle(keyCode: 36) && ran == "two" && closed == 1, "Return chooses and closes")
            menu.choose(3)
            menu.choose(0)
            try expect(ran == "two" && closed == 1, "headers and greyed-out entries do nothing")
            try expect(menu.handle(keyCode: 53) && closed == 2, "Esc closes")
            try expect(!menu.handle(keyCode: 0))
            try expect(MenuState.next(from: nil, by: -1, in: [true, false, true]) == 2 && MenuState.next(from: 0, by: 1, in: [false]) == nil)
            try expect(MenuRow.ink(enabled: false, danger: true) == Theme.inkFaint && MenuRow.ink(enabled: true, danger: true) == Theme.danger)
            try expect(render(MenuList(state: menu), width: 240, height: 200) != nil)

            // The panel, built but never shown: keys, where it goes, closing.
            let panel = MenuPanel.make(items, at: NSPoint(x: 100, y: 500), owner: nil, screen: NSRect(x: 0, y: 0, width: 800, height: 600))
            try expect(panel.frame.maxY == 500 && panel.frame.minX == 100 && panel.frame.width >= 180 && panel.canBecomeKey && !panel.canBecomeMain)
            let key = { (code: UInt16, type: NSEvent.EventType) in
                NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "",
                                 charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
            }
            panel.sendEvent(key(125, .keyDown))
            try expectEqual(panel.entries.highlighted, 1)
            panel.sendEvent(key(125, .keyUp))
            MenuPanel.shown = panel
            panel.resignKey()
            panel.closeUnlessChildIsKey()
            try expect(MenuPanel.shown == nil)
            try expect(FloatingPanel.justClosed(at: NSPoint(x: 100, y: 500)), "a second click on the same button closes it")
            try expect(!FloatingPanel.justClosed(at: NSPoint(x: 100, y: 500), now: ProcessInfo.processInfo.systemUptime + 1))
            try expect(!FloatingPanel.justClosed(at: NSPoint(x: 1, y: 1)))
            panel.dismiss()

            // A menu taller than the room scrolls; Esc closes any panel; a popover card follows its content's size.
            let long = (0..<60).map { index in MenuItem.action("Project \(index)", icon: .color(index)) {} }
            let tall = MenuPanel.make(long, at: NSPoint(x: 0, y: 400), owner: nil, screen: NSRect(x: 0, y: 0, width: 800, height: 600))
            try expect(tall.frame.height <= 392 && tall.frame.minY >= 0, "no taller than the room below or above the point")
            try expectEqual(FloatingPanel.maxHeight(at: NSPoint(x: 0, y: 400), in: NSRect(x: 0, y: 0, width: 800, height: 600)), 392)
            try expect(FloatingPanel.maxHeight(at: .zero, in: nil) > 10_000)
            try expect(render(MenuList(state: MenuState(long), scrollSize: CGSize(width: 200, height: 120)), width: 220, height: 140) != nil)
            var cardClosed = false
            let card = FloatingPanel.makeCard(AnyView(Text("Card").padding(14)), at: NSPoint(x: 50, y: 300), owner: nil,
                                              screen: NSRect(x: 0, y: 0, width: 800, height: 600)) { cardClosed = true }
            try expect(card.frame.maxY == 300 && card.frame.width > 20)
            card.fit(CGSize(width: 240, height: 100))
            try expect(card.frame.maxY == 300 && card.frame.height == 100 && card.frame.width == 240, "it grows down from its top edge")
            card.fit(.zero)
            try expectEqual(card.frame.height, 100)
            card.watch()
            try expect(card.isOwn(card) && !card.isOwn(nil))
            let child = MenuPanel([])
            child.owner = card
            try expect(card.isOwn(child), "a drop-down opened from the popover is its own")
            card.scrolled(in: child)
            try expect(!cardClosed, "scrolling its own drop-down keeps it open")
            card.sendEvent(key(53, .keyDown))
            try expect(cardClosed, "Esc closes it and says so")
            try expect(!FloatingPanel.justClosed(at: NSPoint(x: 50, y: 300)), "a close by Esc or a choice does not block reopening")
            // A click elsewhere closes a child menu and the popover it came from.
            var parentClosed = false
            let parent = FloatingPanel.makeCard(AnyView(Text("P")), at: NSPoint(x: 10, y: 300), owner: nil, screen: nil) { parentClosed = true }
            let menuChild = MenuPanel.make([], at: NSPoint(x: 20, y: 280), owner: parent, screen: nil)
            menuChild.closeUnlessChildIsKey()
            try expect(parentClosed && FloatingPanel.justClosed(at: NSPoint(x: 10, y: 300)))
            var scrolledAway = false
            let other = FloatingPanel.makeCard(AnyView(Text("S")), at: .zero, owner: nil, screen: nil) { scrolledAway = true }
            other.scrolled(in: nil)
            try expect(scrolledAway, "a scroll anywhere else closes it")
            try expect(render(PopoverCard(content: Text("x").padding(10)), width: 80, height: 40) != nil)
            let tallCard = FloatingPanel.makeCard(AnyView(Color.red.frame(width: 100, height: 900)), at: NSPoint(x: 0, y: 300), owner: nil,
                                                  screen: NSRect(x: 0, y: 0, width: 800, height: 600)) {}
            try expect(tallCard.frame.height <= 292 && tallCard.frame.minY >= 0, "a popover taller than the room scrolls")
            try expectEqual(PanelPopover<EmptyView>.target(CGRect(x: 100, y: 50, width: 400, height: 36), anchor: CGRect(x: 20, y: 4, width: 80, height: 28)),
                            CGRect(x: 120, y: 54, width: 80, height: 28))
            try expectEqual(PanelPopover<EmptyView>.target(CGRect(x: 1, y: 2, width: 3, height: 4), anchor: nil), CGRect(x: 1, y: 2, width: 3, height: 4))
            try expectEqual(MenuPanel.frame(NSSize(width: 200, height: 100), at: NSPoint(x: 750, y: 50), in: NSRect(x: 0, y: 0, width: 800, height: 600)),
                            NSRect(x: 600, y: 50, width: 200, height: 100))
            try expectEqual(MenuPanel.frame(NSSize(width: 200, height: 100), at: NSPoint(x: 10, y: 50), in: nil), NSRect(x: 10, y: -50, width: 200, height: 100))
            try expectEqual(MenuPanel.frame(NSSize(width: 200, height: 900), at: NSPoint(x: 10, y: 300), in: NSRect(x: 0, y: 0, width: 800, height: 600)).minY, 0,
                            line: #line)
            try expect(!MenuPanel.plainKey(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                                             context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                                             keyCode: 125)!), "⌘↓ is not the menu's")

            // Right-clicks and control-clicks open it; other clicks pass through.
            var shownItems: [String] = []
            let present = MenuPanel.present
            MenuPanel.present = { items, _, _ in shownItems = items.compactMap { if case let .action(t, _, _, _, _, _) = $0 { return t } else { return nil } } }
            let area = RightClickView()
            area.items = { items }
            let click = { (type: NSEvent.EventType, flags: NSEvent.ModifierFlags) in
                NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                   eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            try expect(RightClickView.takes(click(.rightMouseDown, [])) && RightClickView.takes(click(.leftMouseDown, .control)))
            try expect(!RightClickView.takes(click(.leftMouseDown, [])) && !RightClickView.takes(nil) && area.hitTest(.zero) == nil)
            area.mouseDown(with: click(.leftMouseDown, .control))
            try expectEqual(shownItems, ["One", "Off", "Two"])
            shownItems = []
            DropMenu(items: { items }) { Text("Open") }.open()
            try expectEqual(shownItems.count, 3)
            MenuPanel.present = present
            try expect(render(Text("x").rightClickMenu { items }, width: 40, height: 20) != nil)
            try expectEqual(WorkloadOptions.colorByTitle("project"), "Project")
            try expect(RootView.detailOverlays(800) && !RootView.detailOverlays(1200))
            try expectEqual(RootView.detailWidth(800), 440)
            try expectEqual(RootView.detailWidth(300), 300)
            try expectEqual(RootView.detailWidth(1000), 450)
            try expectEqual(RootView.detailWidth(2000), 900)
            try expect(RootView.compactToolbar(1000, needs: 0) && !RootView.compactToolbar(1300, needs: 0))
            try expect(RootView.compactToolbar(1300, needs: 1400) && !RootView.compactToolbar(1300, needs: 1200), "measured: words only when they fit")
            try expectEqual(WorkloadOptions.colorByTitle("field:Status"), "Status")
            try expectEqual(ToolbarLabel<Text>.fill(active: true, hovering: false), Theme.accentSoft)
            try expectEqual(ToolbarLabel<Text>.fill(active: false, hovering: true), Theme.hover)
            try expectEqual(ToolbarLabel<Text>.fill(active: false, hovering: false), Color.clear)
        }

        test("A click outside the input being edited ends editing; Escape in a text area puts the text back") {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
            defer { window.close() }
            window.isReleasedWhenClosed = false
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
            window.contentView?.addSubview(scroll)
            let text = TextAreaField.textView(of: scroll)
            var value = "old", focus: [Bool] = []
            let coordinator = TextAreaField.Coordinator(text: Binding(get: { value }, set: { value = $0 })) { focus.append($0) }
            text.delegate = coordinator
            try expect(FocusOut.editingInput(window) == nil)
            try expect(!FocusOut.endEditing(in: window, at: NSPoint(x: 300, y: 250)))
            window.makeFirstResponder(text)
            try expect(FocusOut.editingInput(window) === scroll)
            try expect(!FocusOut.endEditing(in: window, at: NSPoint(x: 50, y: 50)), "a click inside keeps editing")
            try expect(FocusOut.endEditing(in: window, at: NSPoint(x: 300, y: 250)))
            try expect(FocusOut.editingInput(window) == nil)
            coordinator.textDidBeginEditing(Notification(name: NSText.didBeginEditingNotification))
            value = "typed"
            text.string = "typed"
            window.makeFirstResponder(text)
            try expect(coordinator.textView(text, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            try expect(value == "old" && text.string == "old")
            try expect(window.firstResponder !== text)
            try expect(!coordinator.textView(text, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            FocusOut.install()
            FocusOut.install()
            try expect(focus.contains(true))
        }

        test("Workload grips, day numbers and the total row draw") {
            try withModel { model, ids in
                try expect(DayNumbers.number("2027-01-06", dayWidth: 40, today: today, working: true) != DayNumbers.number("2027-01-06", dayWidth: 10, today: "", working: false))
                try show(DayNumbers(dates: model.workloadDates, dayWidth: 40), model, width: 4000, height: 34)
                try show(LoadColumns(days: model.workloadDays(), dayWidth: 40, chartHeight: 90, scale: 8, showsNumbers: true, hovered: today), model, width: 4000, height: 130)
            }
        }

        test("List rows are drawn and clicked by AppKit: layout, clicks, hover, tooltips, drawing and editors") {
            try withModel { model, ids in
                _ = try model.store.createField(name: "Notes", type: .text)
                _ = try model.store.createField(name: "Review", type: .date)
                _ = try model.store.createField(name: "Points", type: .number)
                model.reload()
                model.setField(ids[0], "Review", today)
                model.setField(ids[0], "Notes", "Long note")
                ["blockedBy", "blocking", "created", "completed"].forEach(model.toggleColumn)
                let alpha = model.task(ids[0])!, bravo = model.task(ids[1])!, charlie = model.task(ids[2])!
                let view = TaskRowView(frame: NSRect(x: 0, y: 0, width: 3000, height: 36))
                view.show(task: alpha, model: model, columns: model.listColumns, nameWidth: 340, editing: nil)
                let cells = view.cells()
                func cell(_ id: String) -> CGRect { TaskRowView.content(cells[model.listColumns.firstIndex { $0.id == id }!]) }
                func centre(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.minX + 4, y: rect.midY) }

                // Kinds of cells.
                try expectEqual(CellKind.of("due", alpha, field: nil), .edit(.due))
                try expectEqual(CellKind.of("project", alpha, field: nil), .project)
                try expectEqual(CellKind.of("priority", alpha, field: nil), .stamp("")) // an unknown column is an empty cell
                try expectEqual(CellKind.of("blocking", alpha, field: nil), .refs([ids[1]]))
                try expect(CellKind.of("created", alpha, field: nil) != .stamp(""))
                try expectEqual(CellKind.of("field:Status", alpha, field: model.field("Status")), .edit(.select("Status")))
                try expectEqual(CellKind.of("field:Review", alpha, field: model.field("Review")), .edit(.date("Review")))
                try expectEqual(CellKind.of("field:Points", alpha, field: model.field("Points")), .edit(.text("Points")))
                try expect(RowEdit(kind: .title, rect: .zero).typed && RowEdit(kind: .text("Notes"), rect: .zero).typed)
                try expect(!RowEdit(kind: .due, rect: .zero).typed && !RowEdit(kind: .select("Status"), rect: .zero).typed)
                try expectEqual(TaskRowView.typedValue(.title, alpha), "Alpha")
                try expectEqual(TaskRowView.typedValue(.text("Estimate"), alpha), "4") // typed as stored; shown as 4h
                try expectEqual(TaskRowView.typedValue(.text("Estimate"), model.task(ids[3])!), "")
                try expectEqual(TaskRowView.typedValue(.text("Notes"), alpha), "Long note")
                try expectEqual(TaskRowView.typedValue(.due, alpha), "")

                // The name column: circle, hourglass when blocked, comments before the ›.
                let layout = TaskRowView.nameLayout(alpha, nameWidth: 340)
                try expect(layout.blocked == nil && layout.comments != nil && layout.title.minX == 46 && layout.title.maxX < layout.comments!.minX)
                let blocked = TaskRowView.nameLayout(bravo, nameWidth: 340)
                try expect(blocked.blocked != nil && blocked.comments == nil && blocked.title.minX == 62 && blocked.title.maxX == 340 - 28 - 6)

                // Clicks.
                try expectEqual(view.click(at: centre(layout.circle), count: 1), .complete)
                try expectEqual(view.click(at: CGPoint(x: 100, y: 18), count: 1), .select)
                try expectEqual(view.click(at: CGPoint(x: 100, y: 18), count: 2), .edit(RowEdit(kind: .title, rect: layout.title)))
                try expectEqual(view.click(at: centre(cell("due")), count: 1), .edit(RowEdit(kind: .due, rect: cell("due"))))
                try expectEqual(view.click(at: centre(cell("project")), count: 1), .projectMenu(cell("project")))
                try expectEqual(view.click(at: centre(cell("blocking")), count: 1), .open(ids[1]))
                try expectEqual(view.click(at: CGPoint(x: cell("blocking").maxX - 2, y: 18), count: 1), .select)
                try expectEqual(view.click(at: centre(cell("created")), count: 1), .select)
                try expectEqual(view.click(at: CGPoint(x: 2990, y: 18), count: 1), .select)
                var edits: [RowEdit] = []
                view.edit = { edits.append($0) }
                var menus = 0
                let popUp = TaskRowView.popUp
                TaskRowView.popUp = { items, _, _ in menus += items.count }
                view.perform(.edit(RowEdit(kind: .due, rect: .zero)))
                view.perform(.projectMenu(cell("project")))
                TaskRowView.popUp = popUp
                view.perform(.open(ids[2]))
                try expectEqual(model.selectedID, ids[2])
                view.perform(.select)
                try expectEqual(model.selectedID, ids[0])
                try expect(edits.count == 1 && menus == model.projects.count + 2)
                view.perform(.complete)
                try expect(model.task(ids[0])?.completed == true)
                view.perform(.complete)
                func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                       eventNumber: 0, clickCount: clicks, pressure: 0)!
                }
                model.selectedID = nil
                view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 100, y: 18)))
                view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 101, y: 18)))
                view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 100, y: 18)))
                try expectEqual(model.selectedID, ids[0])
                try expect(view.startsDrag(at: CGPoint(x: 110, y: 18)) && !view.startsDrag(at: CGPoint(x: 120, y: 18)), "a drag starts once")
                view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 100, y: 18)))
                try expect(view.snapshot().size.width == 3000)

                // Hover, the green circle, selection, tooltips.
                view.updateTrackingAreas()
                view.updateTrackingAreas()
                // One for the pointer, one for the tooltip; set up again, they are replaced, not added.
                try expectEqual(view.trackingAreas.count, 2)
                try expect(view.trackingAreas.contains { $0.options.contains(.inVisibleRect) && $0.options.contains(.cursorUpdate) })
                let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                   context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
                model.selectedID = nil
                view.mouseEntered(with: enter)
                view.cursorUpdate(with: enter)
                try expect(view.hovered && view.fill == RowColors.hover)
                view.mouseMoved(with: mouse(.mouseMoved, centre(layout.circle)))
                try expect(view.overCircle)
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                view.mouseExited(with: enter)
                try expect(!view.hovered && !view.overCircle)
                model.selectedID = ids[0]
                try expect(view.selected && view.fill == RowColors.accentSoft)
                view.cacheDisplay(in: view.bounds, to: bitmap)
                model.selectedID = nil
                try expect(!view.selected && view.fill == RowColors.surface)
                try expectEqual(view.tooltip(at: centre(layout.circle)), "Mark task complete")
                try expectEqual(view.tooltip(at: centre(cell("blocking"))), "Bravo")
                try expectEqual(view.tooltip(at: centre(cell("due"))), "06.01.2027 – 07.01.2027")
                try expect(view.tooltip(at: centre(cell("project"))) == nil && view.tooltip(at: CGPoint(x: 100, y: 18)) == nil)
                try expectEqual(view.view(view, stringForToolTip: 0, point: CGPoint(x: 100, y: 18), userData: nil), "")

                // Drawing every kind of row: blocked and overdue, completed, empty; a cell under a text field is left blank.
                for task in [bravo, charlie, model.task(ids[3])!] {
                    view.show(task: task, model: model, columns: model.listColumns, nameWidth: 340, editing: cell("field:Estimate"))
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                }
                try expectEqual(view.tooltip(at: centre(blocked.blocked!)), nil)
                view.show(task: bravo, model: model, columns: model.listColumns, nameWidth: 340, editing: blocked.title)
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try expectEqual(view.tooltip(at: centre(blocked.blocked!)), "Blocked")
                view.show(task: charlie, model: model, columns: [], nameWidth: 340, editing: nil)
                try expectEqual(view.tooltip(at: centre(layout.circle)), "Mark task incomplete")
                let orphan = TaskRowView()
                orphan.perform(.select)
                orphan.drawSelect("Status", in: .zero)
                orphan.drawProject(in: .zero)

                // Editors: typed cells save, popovers render.
                ListRow.commit(.title, "Renamed", task: alpha, model: model)
                ListRow.commit(.text("Estimate"), "3h", task: alpha, model: model)
                ListRow.commit(.text("Notes"), "", task: alpha, model: model)
                ListRow.commit(.due, "x", task: alpha, model: model)
                let saved = model.task(ids[0])!
                try expect(saved.title == "Renamed" && saved.estimateHours == 3 && saved.fields["Notes"] == nil)
                for kind: RowEdit.Kind in [.title, .text("Estimate"), .text("Notes"), .due, .select("Status"), .date("Review")] {
                    try show(ListRow(task: saved, editing: RowEdit(kind: kind, rect: CGRect(x: 400, y: 0, width: 100, height: 36))), model, width: 3000, height: 36)
                    try show(RowPopover(task: saved, kind: kind) {}, model)
                }
                try show(RowPopover(task: saved, kind: .select("Missing")) {}, model)
                try show(RowPopover(task: saved, kind: .date("Missing")) {}, model)
                var closed = 0
                let editor = RowTextEditor(value: "a", font: .body, commit: { _ in closed += 10 }, close: { closed += 1 })
                editor.finish()
                editor.cancel()
                try expectEqual(closed, 2)
                try show(editor, model, width: 200, height: 36)
                try expect(Symbols.image("calendar", size: 11, weight: .regular, color: .red) === Symbols.image("calendar", size: 11, weight: .regular, color: .red))
            }
        }

        test("Board cards are drawn by AppKit: height from title, chips and footer; footer pieces; tooltips; selection") {
            try withModel { model, ids in
                let alpha = model.task(ids[0])!, bravo = model.task(ids[1])!, charlie = model.task(ids[2])!, delta = model.task(ids[3])!
                // A short title is one line, a long one stops at three.
                let one = TaskCardView.titleHeight("Short", width: 200)
                try expect(one > 10 && TaskCardView.titleHeight(String(repeating: "word ", count: 80), width: 200) <= one * 3 + 1)
                let bare = TaskCardView.layout(delta, chips: [], footer: false, width: 270)
                try expect(bare.chipRows.isEmpty && bare.footer == nil && bare.height == 12 + 16 + 12)
                let full = TaskCardView.layout(alpha, chips: [100, 100, 100, 100], footer: true, width: 270)
                try expectEqual(full.chipRows.count, 2)
                try expectEqual(full.rowChips, [0..<2, 2..<4])
                try expectEqual(TaskCardView.flow([50, 50, 50, 300, 20], in: 222), [0..<3, 3..<4, 4..<5]) // a wide one gets its own row
                try expectEqual(TaskCardView.flow([], in: 222), [])
                try expect(full.footer!.minY > full.chipRows[1].maxY && full.height == full.footer!.maxY + 12)
                try expectEqual(TaskCardView.height(delta, model: model, width: 270), TaskCardView.layout(delta, chips: model.chips(for: delta).map(TaskCardView.chipWidth),
                                footer: TaskCardView.hasFooter(delta, model), width: 270).height)
                let view = TaskCardView(frame: NSRect(x: 0, y: 0, width: 270, height: 140))
                view.show(task: alpha, model: model, width: 270)
                try expect(view.circle == view.layout.circle && view.hourglass == nil && view.footer.due != nil && view.footer.estimate == "4h")
                try expectEqual(view.click(at: CGPoint(x: 20, y: 20), count: 1), .complete)
                try expectEqual(view.click(at: CGPoint(x: 200, y: 20), count: 1), .select)
                try expectEqual(view.tooltip(at: CGPoint(x: 20, y: 20)), "Mark task complete")
                try expect(view.tooltip(at: CGPoint(x: 200, y: 20)) == nil)
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                model.selectedID = ids[0]
                try expect(view.selected)
                view.cacheDisplay(in: view.bounds, to: bitmap)
                model.selectedID = nil
                // Blocked with no comment: the hourglass sits at the right end; a comment moves it left of the count.
                view.show(task: bravo, model: model, width: 270)
                let hourglass = view.hourglass!
                try expectEqual(view.tooltip(at: CGPoint(x: hourglass.midX, y: hourglass.midY)), "Blocked")
                view.cacheDisplay(in: view.bounds, to: bitmap)
                var commented = bravo
                commented.comments = alpha.comments
                view.show(task: commented, model: model, width: 270)
                try expect(view.hourglass!.maxX < hourglass.maxX && view.commentsWidth > 0)
                view.cacheDisplay(in: view.bounds, to: bitmap)
                for task in [charlie, delta] {
                    view.show(task: task, model: model, width: 270)
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                }
                model.toggleColumn("due")
                model.toggleColumn("field:Estimate")
                view.show(task: alpha, model: model, width: 270)
                try expect(view.footer.due == nil && view.footer.estimate == nil)
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try show(CardCanvas(task: alpha, model: model, width: 270), model, width: 270, height: 140)
                try expect(TaskView().circle == .zero && TaskView().tooltip(at: .zero) == nil)
            }
        }

        test("Workload bars are drawn and dragged by one AppKit view: layout, hover and grips, clicks, moves, resizes, menu") {
            try withModel { model, ids in
                // Runs what was queued on the main queue: with nothing attached the run loop would return at once.
                func drain() {
                    RunLoop.current.add(Timer(timeInterval: 0.02, repeats: false) { _ in }, forMode: .default)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
                }
                let alpha = model.task(ids[0])!, bravo = model.task(ids[1])!
                let bars: [(bar: WorkloadBar, lane: Int)] = [(WorkloadBar(task: alpha, first: 0, last: 3), 0), (WorkloadBar(task: bravo, first: 0, last: 0), 1)]
                let view = BarLanesView(frame: NSRect(x: 0, y: 0, width: 520, height: 90))
                view.show(bars: bars, model: model, dayWidth: 60)
                view.show(bars: bars, model: model, dayWidth: 60)
                // Alpha spans four days with its title inside; Bravo is a pill with its label after it.
                try expectEqual(view.barRect(bars[0]), CGRect(x: 2, y: 10, width: 236, height: 28))
                try expectEqual(view.barRect(bars[1]).minY, 46)
                try expect(view.area(bars[0]) == view.barRect(bars[0]) && view.area(bars[1]).width > view.barRect(bars[1]).width + 40)
                try expectEqual(view.placed(at: CGPoint(x: 100, y: 20))?.bar.id, alpha.id)
                try expect(view.placed(at: CGPoint(x: 400, y: 20)) == nil)
                try expect(view.hitTest(CGPoint(x: 400, y: 20)) == nil && view.catches(CGPoint(x: 100, y: 20)))
                let holder = NSView(frame: view.frame)
                holder.addSubview(view)
                try expect(holder.hitTest(CGPoint(x: 100, y: 70)) === view && holder.hitTest(CGPoint(x: 400, y: 70)) === holder)
                // Pressing and moving: under 3 points it is still a click; past it, a move; on a grip 2 points do.
                view.setPress(BarLanesView.Press(id: bravo.id, start: CGPoint(x: 10, y: 10)))
                view.moved(to: CGPoint(x: 12, y: 11))
                try expect(view.press?.moving == false && view.press?.translation == 2)
                view.setPress(BarLanesView.Press(id: bravo.id, grip: .end, start: CGPoint(x: 10, y: 10)))
                view.moved(to: CGPoint(x: 12.5, y: 10))
                try expect(view.press?.moving == true && model.draggingBar == nil)
                view.setPress(nil)
                view.moved(to: .zero)
                try expect(view.press == nil)
                // Hover shows the grips; their ends are grips, the middle is not.
                try expect(view.grip(at: CGPoint(x: 5, y: 20), of: bars[0]) == nil)
                view.point(at: CGPoint(x: 100, y: 20))
                try expect(view.hoveredID == alpha.id && view.showsGrips(alpha.id) && !view.showsGrips(bravo.id))
                try expectEqual(view.grip(at: CGPoint(x: 5, y: 20), of: bars[0]), .start)
                try expectEqual(view.grip(at: CGPoint(x: 235, y: 20), of: bars[0]), .end)
                try expect(view.grip(at: CGPoint(x: 100, y: 20), of: bars[0]) == nil)
                view.point(at: nil)
                try expect(view.hoveredID == nil)
                // A click opens the task; the selection redraws the outline.
                view.finish(BarLanesView.Press(id: bravo.id, start: .zero), toTray: false, snap: true)
                try expectEqual(model.selectedID, bravo.id)
                try expectEqual(view.selectedID, bravo.id)
                model.selectedID = nil
                // A moved bar follows the pointer; a dragged end stretches.
                let move = BarLanesView.Press(id: alpha.id, start: .zero, translation: 60, moving: true)
                view.setPress(move)
                try expectEqual(view.offset(alpha.id), 60)
                try expect(view.stretch(alpha.id) == (0, 0) && view.offset(bravo.id) == 0)
                model.timelineEdges = 0...2000
                view.setPress(BarLanesView.Press(id: alpha.id, start: .zero))
                view.moved(to: CGPoint(x: 60, y: 0))
                try expect(model.draggingBar == alpha.id)
                view.drag(move, x: 700)
                try expect(model.draggingBar == alpha.id && model.dropColumn == 1)
                var stretch = BarLanesView.Press(id: alpha.id, grip: .end, start: .zero, translation: 60, moving: true)
                view.setPress(stretch)
                try expect(view.stretch(alpha.id) == (0, 60) && view.offset(alpha.id) == 0 && view.showsGrips(alpha.id))
                try expectEqual(view.barRect(bars[0]).width, 296)
                stretch.grip = .start
                view.setPress(stretch)
                try expectEqual(view.barRect(bars[0]).minX, 62)
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                view.setPress(nil)
                // Letting go: the change itself is queued until the mouse is up (resizeBar and finishMove are tested
                // with the model); what happens at once is that a move ends the model's bar drag.
                view.finish(stretch, toTray: false, snap: false)
                try expectEqual(model.draggingBar, alpha.id)
                view.finish(move, toTray: true, snap: false)
                try expect(model.draggingBar == nil && model.dropColumn == nil)
                // Outside a window there is no timeline to measure against.
                try expect(view.timelineX(NSPoint(x: 5, y: 5)) == Double(WorkloadView.labelWidth) && !view.belowTimeline(.zero))
                try expectEqual(view.menu(bravo.id)?.compactMap { if case let .action(t, _, _, _, _, _) = $0 { return t } else { return nil } },
                                ["Open details", "Clear dates"])
                try expect(BarLanesView().menu(1) == nil && BarLanesView().hitTest(.zero) == nil)
                BarLanesView().finish(move, toTray: false, snap: true)
                let present = MenuPanel.present
                var opened = 0
                MenuPanel.present = { _, _, _ in opened += 1 }
                let control = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: 0,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                view.mouseDown(with: control)
                view.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                MenuPanel.present = present
                try expectEqual(opened, 0, line: #line)
                try expectEqual(BarLanesView.badgeText(TaskItem(id: 1, title: "")), "–")
                try show(LanesCanvas(bars: bars, model: model, dayWidth: 60), model, width: 520, height: 90)
            }
        }

        test("Selecting a task changes nothing the whole model publishes; each row hears only its own answer") {
            try withModel { model, ids in
                var publishes = 0
                var heard: [Bool] = []
                let subscriptions = [model.objectWillChange.sink { publishes += 1 },
                                     model.selection.isSelected(ids[1]).sink { heard.append($0) }]
                model.selectedID = ids[0]
                model.selectedID = ids[1]
                model.selectedID = ids[2]
                model.selectedID = ids[0]
                try expectEqual(publishes, 0)
                try expectEqual(heard, [false, true, false])
                try expectEqual(model.selectedTask?.id, ids[0])
                _ = subscriptions
            }
        }

        test("The text area keeps palette colours, syncs outside changes and reports typing and focus") {
            var text = "old"
            var focus: [Bool] = []
            let field = TextAreaField(text: Binding(get: { text }, set: { text = $0 })) { focus.append($0) }
            let scroll = NSTextView.scrollableTextView()
            let view = TextAreaField.textView(of: scroll)
            try expect(!view.drawsBackground && !view.isRichText)
            try expectEqual(view.textColor, NSColor(Theme.ink))
            TextAreaField.sync(view, to: "new")
            try expectEqual(view.string, "new")
            TextAreaField.sync(view, to: "new")
            let coordinator = field.makeCoordinator()
            coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
            try expectEqual(text, "new")
            coordinator.textDidBeginEditing(Notification(name: NSText.didBeginEditingNotification))
            coordinator.textDidEndEditing(Notification(name: NSText.didEndEditingNotification))
            try expectEqual(focus, [true, false])
            var submitted = 0
            coordinator.singleLine = true
            coordinator.submit = { submitted += 1 }
            view.string = "two\nlines"
            coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
            try expect(text == "two lines" && view.string == "two lines", "a one-line input turns pasted breaks into spaces")
            try expect(coordinator.textView(view, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            try expectEqual(submitted, 1)
            try expectEqual(TextAreaField.Coordinator.oneLine("a\r\nb"), "a b")
            try expect(Font.Weight(.semibold) == .semibold && Font.Weight(.light) == .regular)
            Theme.handCursor(true)
            Theme.handCursor(false)
            render(Button("Go") {}.buttonStyle(ClickableButtonStyle()))
            let big = TextAreaField.textView(of: NSTextView.scrollableTextView(), font: .systemFont(ofSize: 21, weight: .semibold))
            try expectEqual(big.font?.pointSize, 21)
            var title = ""
            render(WrappingInput(placeholder: "Task name", text: Binding(get: { title }, set: { title = $0 }), size: 21, weight: .semibold))
            title = "A long title that wraps over more than one line in a narrow box"
            render(WrappingInput(placeholder: "Task name", text: Binding(get: { title }, set: { title = $0 })))
        }

        test("Every input component renders off-screen") {
            try withModel { model, _ in
                var on = true
                var choice = "a"
                var text = ""
                let toggle = Binding(get: { on }, set: { on = $0 })
                try show(VStack {
                    Toggle("Check", isOn: toggle).toggleStyle(CheckToggleStyle())
                    Toggle("Tab", isOn: toggle).toggleStyle(TabToggleStyle())
                    SegmentedChoice(options: [("a", "A"), ("b", "B")], selection: Binding(get: { choice }, set: { choice = $0 }))
                    TextInput(placeholder: "Boxed", text: Binding(get: { text }, set: { text = $0 }), autofocus: true)
                    TextInput(placeholder: "Bare", text: Binding(get: { text }, set: { text = $0 }), boxed: false)
                    TextArea(placeholder: "Area", text: Binding(get: { text }, set: { text = $0 }))
                    DropMenu(items: { [] }) { Text("Menu") }.buttonStyle(ToolbarButtonStyle())
                }, model)
                try show(VStack {
                    Button("Primary") {}.buttonStyle(PrimaryButtonStyle())
                    Button("Done") {}.buttonStyle(OutlineButtonStyle(filled: true))
                    IconButton(symbol: "xmark", help: "Close") {}
                    ColorSwatches(selected: 1) { _ in }
                    CheckBox(on: false)
                }, model)
                try show(WorkloadOptions(), model)
            }
        }
    }

    /// A model over a fresh store with a few tasks: A (In progress, range, blocks B), B (To do, overdue), C (done), D (no status).
    static func withModel(_ body: (AppModel, [Int64]) throws -> Void) throws {
        try withStore { store in
            var changes = TaskChanges()
            changes.fields = ["Status": "In progress", "Estimate": "4", "Priority": "High"]
            changes.startDate = "2027-01-06"
            changes.dueDate = "2027-01-07"
            changes.project = "Work"
            let a = try store.createTask(title: "Alpha", changes).id
            changes = TaskChanges()
            changes.dueDate = "2027-01-01"
            changes.fields = ["Estimate": "1"]
            let b = try store.createTask(title: "Bravo", changes).id
            changes = TaskChanges()
            changes.completed = true
            let c = try store.createTask(title: "Charlie", changes).id
            changes = TaskChanges()
            changes.fields = ["Status": nil]
            let d = try store.createTask(title: "Delta", changes).id
            try store.link(blocker: a, blocks: b)
            try store.addComment(to: a, body: "Note", author: "ai")
            try body(AppModel(store: store, today: today), [a, b, c, d])
        }
    }

    // MARK: - Formatting and theme

    static func runFormatting(_ test: TestRunner) {
        test("Format gives due labels, ranges, hours and authors") {
            try expectEqual(Format.dueLabel(today, today: today), "06.01.2027")
            try expectEqual(Format.dueLabel("2028-12-20"), "20.12.2028")
            try expectEqual(Format.dueLabel("soon", today: today), "soon")
            try expectEqual(Format.dueSubtitle(today, today: today), "Due 06.01.2027")
            var task = TaskItem(id: 1, title: "T")
            try expect(Format.dueText(task, today: today) == nil)
            task.dueDate = "2027-01-07"
            try expectEqual(Format.dueText(task, today: today), "07.01.2027")
            task.startDate = "2027-01-05"
            try expectEqual(Format.dueText(task, today: today), "05.01.2027 – 07.01.2027")
            try expectEqual(Format.shortDate("2027-01-05"), "05.01.2027")
            try expectEqual(Format.shortDate("soon"), "soon")
            try expectEqual(Format.month("2027-01-05"), "January 2027")
            try expectEqual(Format.month("x"), "x")
            try expectEqual(Format.longDate("2027-01-05"), "05.01.2027")
            try expectEqual(Format.displayDates("changed the due date to 2026-12-23"), "changed the due date to 23.12.2026")
            try expectEqual(Format.displayDates("no dates, DD-12"), "no dates, DD-12")
            try expectEqual(Format.parseDay(" 31.01.2027 "), "2027-01-31")
            try expectEqual(Format.parseDay("1.2.2027"), "2027-02-01")
            try expectEqual(Format.parseDay("2027-01-31"), "2027-01-31")
            try expect(Format.parseDay("31.02.2027") == nil && Format.parseDay("31.01.27") == nil && Format.parseDay("x") == nil)
            try expectEqual(Format.longDate("x"), "x")
            try expectEqual(Format.dayNumber("2027-01-06"), "6")
            try expectEqual(Format.dayNumber("2027-01-16"), "16")
            try expectEqual(Format.number(2), "2")
            try expectEqual(Format.number(2.5), "2.5")
            try expectEqual(Format.number(8.0 / 3), "2.7")
            try expectEqual(Format.number(1.0 / 3), "0.3")
            try expectEqual(Format.number(3.96), "4")
            try expectEqual(Format.hours(1 / 3), "0.3h")
            try expectEqual(Format.author("me"), "You")
            try expectEqual(Format.author("bot"), "bot")
        }

        test("Relative times count minutes, hours and days, then show the date") {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let iso = { (seconds: Double) in ISO8601DateFormatter().string(from: now.addingTimeInterval(-seconds)) }
            try expectEqual(Format.relative(iso(10), now: now), "Just now")
            try expectEqual(Format.relative(iso(600), now: now), "10m ago")
            try expectEqual(Format.relative(iso(7_200), now: now), "2h ago")
            try expectEqual(Format.relative(iso(259_200), now: now), "3d ago")
            try expect(Format.relative(iso(2_000_000), now: now).hasSuffix("2026"))
            try expectEqual(Format.relative("garbage", now: now), "garbage")
        }

        test("Day helpers know weekdays, weekends, offsets and weeks") {
            try expectEqual(Day.weekday("2027-01-06"), 4)
            try expect(Day.isWeekend("2027-01-09"))
            try expect(!Day.isWeekend("2027-01-06"))
            try expect(!Day.isWeekend("bad"))
            try expectEqual(Day.offset(from: "2027-01-06", to: "2027-01-02"), -4)
            try expect(Day.offset(from: "bad", to: "2027-01-02") == nil)
            try expectEqual(Day.mondayOfWeek("2027-01-06"), "2027-01-04")
            try expectEqual(Day.mondayOfWeek("2027-01-10"), "2027-01-04")
            try expectEqual(Day.string(Day.date("2027-03-01") ?? Date()), "2027-03-01")
        }

        test("Board cards follow Show on cards as it changes") {
            try withModel { model, _ in
                model.mode = .board
                let host = NSHostingView(rootView: RootView().environmentObject(model))
                host.frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
                func settle() {
                    for _ in 0..<4 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)); host.layoutSubtreeIfNeeded() }
                    _ = host.bitmapImageRepForCachingDisplay(in: host.bounds).map { host.cacheDisplay(in: host.bounds, to: $0) }
                }
                func cards(_ v: NSView) -> [TaskCardView] { (v as? TaskCardView).map { [$0] } ?? v.subviews.flatMap(cards) }
                func created() -> Bool { cards(host).contains { $0.chips.contains { $0.icon == "calendar.badge.plus" } } }
                settle()
                try expect(!created())
                model.toggleColumn("created")
                settle()
                try expect(created(), "turning Created on shows it on the cards")
                let card = cards(host).first { !$0.chipTips.isEmpty }
                let tip = card.flatMap { $0.tooltip(at: CGPoint(x: $0.chipTips[0].rect.midX, y: $0.chipTips[0].rect.midY)) }
                try expect(tip?.hasPrefix("Created on ") == true, "hovering the chip names it")
                model.toggleColumn("created")
                settle()
                try expect(!created(), "and turning it off takes it away")
            }
        }

        test("Theme picks pastel slots, chips, load levels and day fills") {
            try expectEqual(Theme.pastel(9), Theme.pastel(2))
            try expectEqual(Theme.pastelInk(-1), Theme.pastelInk(1))
            try expectEqual(Theme.load(hours: 0, capacity: 8), .free)
            try expectEqual(Theme.load(hours: 6, capacity: 8), .light)
            try expectEqual(Theme.load(hours: 7, capacity: 8), .full)
            try expectEqual(Theme.load(hours: 9, capacity: 8), .over)
            try expectEqual(Theme.loadColor(.over), Theme.danger)
            try expectEqual(Theme.loadFill(.over), Theme.pastel(5))
            try expectEqual(Theme.chipFill(7), Theme.sunken)
            try expectEqual(Theme.chipFill(1), Theme.pastel(1))
            try expectEqual(Theme.chipInk(7), Theme.inkSoft)
            try expectEqual(Theme.chipInk(1), Theme.chipInks[1])
            try expectEqual(Theme.barFill(nil, completed: false), Theme.sunken)
            try expectEqual(Theme.barFill(2, completed: true), Theme.pastel(2))
            try expectEqual(Theme.barFill(2, completed: false), Theme.pastel(2))
            try expectEqual(Theme.barBorder(2, completed: false), Theme.pastelInk(2).opacity(0.35))
            try expectEqual(Theme.barBorder(nil, completed: false), Theme.border)
            try expectEqual(Theme.barBorder(2, completed: true), Theme.pastelInk(2).opacity(0.35))
            try expectEqual(Theme.titleColor(completed: true), Theme.inkFaint)
            try expectEqual(Theme.dayFill(working: true, today: true), Theme.accentSoft.opacity(0.45))
            try expectEqual(Theme.dayFill(working: false, today: false), Theme.sunken)
            try expectEqual(Theme.dayFill(working: true, today: false), Theme.surface)
            try expectEqual(Theme.channel(0x00FF00, 8), 1)
            try expectEqual(dueColor(TaskItem(id: 1, title: "T", completed: true), today: today), Theme.inkSoft)
            var late = TaskItem(id: 2, title: "U")
            late.dueDate = "2027-01-01"
            try expectEqual(dueColor(late, today: today), Theme.danger)
            try expectEqual(dueColor(TaskItem(id: 3, title: "V"), today: today), Theme.ink)
        }

        test("View helpers: month grids, date roles, hover, feed order and option moves") {
            let weeks = MonthGrid.weeks("2027-01-01")
            try expectEqual(weeks.count, 6)
            try expectEqual(weeks[0].first, "2026-12-28")
            try expectEqual(MonthGrid.shift("2027-01-01", by: -1), "2026-12-01")
            try expectEqual(MonthGrid.shift("2027-12-01", by: 1), "2028-01-01")
            try expectEqual(MonthGrid.shift("bad", by: 1), "bad")
            try expectEqual(MonthGrid.day(at: CGPoint(x: 5, y: 5), width: 280, month: "2027-01-01"), "2026-12-28")
            try expectEqual(MonthGrid.day(at: CGPoint(x: 279, y: 179), width: 280, month: "2027-01-01"), "2027-02-07")
            try expectEqual(MonthGrid.day(at: CGPoint(x: 130, y: 70), width: 280, month: "2027-01-01"), "2027-01-14")
            try expect(MonthGrid.day(at: CGPoint(x: 290, y: 5), width: 280, month: "2027-01-01") == nil)
            try expect(MonthGrid.day(at: CGPoint(x: 5, y: 200), width: 280, month: "2027-01-01") == nil)
            try expect(MonthGrid.day(at: CGPoint(x: -1, y: 5), width: 280, month: "2027-01-01") == nil)
            try expect(MonthGrid.ordered("2027-01-09", "2027-01-03") == ("2027-01-03", "2027-01-09"))
            let dragged = MonthGrid.days(from: CGPoint(x: 130, y: 70), to: CGPoint(x: 5, y: 40), width: 280, month: "2027-01-01")
            try expect(dragged?.from == "2027-01-14" && dragged?.to == "2027-01-04")
            try expect(MonthGrid.days(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 900, y: 5), width: 280, month: "2027-01-01") == nil)
            var picked: [String] = []
            MonthGrid.release(dragged, pick: { picked.append("pick " + $0) }, range: { picked.append("range \($0) \($1)") })
            MonthGrid.release(("2027-01-05", "2027-01-05"), pick: { picked.append("pick " + $0) }, range: { picked.append("range \($0) \($1)") })
            MonthGrid.release(nil, pick: { picked.append("pick " + $0) }, range: { picked.append("range \($0) \($1)") })
            try expectEqual(picked, ["range 2027-01-04 2027-01-14", "pick 2027-01-05"])
            try expect(CommentView.edited("  ", over: "a") == nil && CommentView.edited("a", over: "a") == nil)
            try expectEqual(CommentView.edited("b", over: "a"), "b")
            try expectEqual(DirectionMenu.icon(blockedBy: true), "hourglass")
            try expectEqual(DirectionMenu.icon(blockedBy: false), "minus.circle")
            try expectEqual(MonthGrid.role("2027-01-05", start: "2027-01-05", due: "2027-01-08"), .end)
            try expectEqual(MonthGrid.role("2027-01-06", start: "2027-01-05", due: "2027-01-08"), .between)
            try expectEqual(MonthGrid.role("2027-01-09", start: "2027-01-05", due: "2027-01-08"), .none)
            try expectEqual(MonthGrid.role("2027-01-06", start: nil, due: "2027-01-08"), .none)
            try expectEqual(TimelineHeader.label("2027-01-06", dayWidth: 64), "6")
            try expectEqual(TimelineHeader.label("2027-01-06", dayWidth: 7), "")
            try expectEqual(TimelineHeader.label("2027-01-04", dayWidth: 7), "4")
            try expect(LoadChart.hovered("a", "b", inside: true, enabled: false) == nil)
            try expectEqual(LoadChart.hovered(nil, "b", inside: true, enabled: true), "b")
            try expect(LoadChart.hovered("b", "b", inside: false, enabled: true) == nil)
            try expectEqual(LoadChart.hovered("a", "b", inside: false, enabled: true), "a")
            try expectEqual(LoadChart.scale([], capacity: 8), 10)
            let comment = TaskComment(id: 1, author: "me", body: "x", createdAt: "2027-01-02T00:00:00Z")
            let entry = ActivityEntry(id: 1, taskID: 1, author: "ai", summary: "did", createdAt: "2027-01-01T00:00:00Z")
            try expectEqual(FeedItem.feed(comments: [comment], activity: [entry], all: true, newestFirst: false).map(\.id), ["a1", "c1"])
            try expectEqual(FeedItem.feed(comments: [comment], activity: [entry], all: true, newestFirst: true).map(\.id), ["c1", "a1"])
            try expectEqual(FeedItem.feed(comments: [comment], activity: [entry], all: false, newestFirst: true).count, 1)
            let options = [FieldSheet.OptionDraft(name: "A", color: 0), FieldSheet.OptionDraft(name: "B", color: 1)]
            try expectEqual(FieldSheet.moved(options, options[1].id, by: -1).map(\.name), ["B", "A"])
            try expectEqual(FieldSheet.moved(options, options[1].id, by: 1).map(\.name), ["A", "B"])
            var bare = TaskItem(id: 1, title: "Bare")
            try expect(!CardFooter.shows(bare, today: today))
            bare.estimateHours = 2
            try expect(CardFooter.shows(bare, today: today))
            try expectEqual(InlineText.committed("b", over: "a", editing: true), "b")
            try expect(InlineText.committed("a", over: "a", editing: true) == nil)
            try expect(InlineText.committed("b", over: "a", editing: false) == nil)
            var single = TaskItem(id: 1, title: "T")
            single.dueDate = today
            try expectEqual(BarLanesView.subtitle(single, today: today), "Due 06.01.2027")
            try expectEqual(BarLanesView.width(WorkloadBar(task: single, first: 0, last: 0), dayWidth: 64, stretch: 0), 60)
            try expectEqual(BarLanesView.width(WorkloadBar(task: single, first: 0, last: 0), dayWidth: 64, stretch: 64), 124)
            try expect(!BarLanesView.labelInside(60) && BarLanesView.labelInside(124))
            single.startDate = "2027-01-05"
            try expect(BarLanesView.subtitle(single, today: today) == nil)
            try expectEqual(BarLanesView.width(WorkloadBar(task: single, first: 0, last: 1), dayWidth: 64, stretch: -200), 8)
            try expectEqual(DayCell(day: today, inMonth: false, today: true, role: .none).ringWidth, 1.2)
            try expectEqual(DayCell(day: today, inMonth: true, today: true, role: .end).ink, .white)
        }
    }

    // MARK: - App shell

    static func runShell(_ test: TestRunner) {
        test("App delegate opens the model, hosts the UI and wires menus (off-screen)") {
            try withStore { store in
                let delegate = AppDelegate()
                delegate.openModel { store }
                let model = delegate.model
                try expect(model?.isWatching == true)
                let window = delegate.createWindow()
                try expect(window.contentView != nil && !(window.contentView is NSHostingView<StartupErrorView>))
                try expect(!window.isVisible)
                try expectEqual(AppDelegate.makeEditMenu().items.count, 7)
                let viewMenu = delegate.makeViewMenu()
                try expectEqual(viewMenu.items.prefix(3).map(\.title), ["List", "Board", "Workload"])
                delegate.showView(viewMenu.items[2])
                try expectEqual(model?.mode, .workload)
                delegate.toggleCompleted(nil)
                try expectEqual(model?.state.completed, "all")
                model?.pendingDeleteID = model?.tasks.first?.id ?? 1
                delegate.newTask(nil)
                delegate.openSettings(nil)
                try expect(model?.draft == nil && model?.settingsOpen == false, "⌘N and ⌘, wait behind a question")
                model?.cancelConfirmation()
                delegate.newTask(nil)
                try expectEqual(model?.draft?.atTop, true)
                delegate.reloadTasks(nil)
                delegate.openSettings(nil)
                try expect(model?.settingsOpen == true)
                try expectEqual(delegate.makeTaskMenu().items.map(\.keyEquivalent), ["n", "r"])
                try expectEqual(AppDelegate.submenuItem(viewMenu).title, "View")
                let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53)
                try expect(key.flatMap(delegate.handleKey) == nil && model?.settingsOpen == false, "Escape closes Settings first")
                try expect(key.flatMap(delegate.handleKey) == nil, "Escape cancels the new task")
                try expect(key.flatMap(delegate.handleKey) != nil, "with nothing to close, Escape goes on to the window")
                try expect(model?.handle(nil) == false)
                model?.stopWatching()
            }
        }

        test("App delegate shows a startup error when the database cannot open") {
            let delegate = AppDelegate()
            delegate.openModel { throw AppError("disk full") }
            try expect(delegate.model == nil)
            let view = delegate.makeContentView()
            try expect(view is NSHostingView<StartupErrorView>)
            render(StartupErrorView(message: "disk full"))
        }
    }

    // MARK: - Rendering (off-screen: views are laid out and drawn into a bitmap, no window)

    @discardableResult
    static func render<V: View>(_ view: V, width: CGFloat = 1440, height: CGFloat = 900) -> NSBitmapImageRep? {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        bitmap.map { host.cacheDisplay(in: host.bounds, to: $0) }
        return bitmap
    }

    static func show<V: View>(_ view: V, _ model: AppModel, width: CGFloat = 600, height: CGFloat = 500) throws {
        try expect(render(view.environmentObject(model), width: width, height: height) != nil)
    }

    static func runRendering(_ test: TestRunner) {
        test("Every view renders off-screen in every mode and grouping, with details, drafts and errors") {
            try withModel { model, ids in
                model.search = "a"
                try show(SearchField(), model, width: 300, height: 40)
                SearchField.leave()
                model.search = ""
                _ = try model.store.createField(name: "Notes", type: .text)
                _ = try model.store.createField(name: "Review", type: .date)
                _ = try model.store.createField(name: "Points", type: .number)
                model.reload()
                model.setField(ids[0], "Review", today)
                model.state.completed = "all"
                for mode in ViewMode.allCases {
                    model.mode = mode
                    model.state.completed = "all"
                    model.selectedID = ids[mode == .list ? 1 : 0]
                    try show(RootView(), model, width: 1440, height: 900)
                    model.setGrouping(.project)
                    model.startDraft(in: nil)
                    model.errorMessage = "Something went wrong"
                    try show(RootView(), model, width: 1440, height: 900)
                    model.setGrouping(.none)
                    model.toggleCollapsed(model.columns()[0])
                    model.selectedID = nil
                    try show(RootView(), model, width: 1440, height: 900)
                    model.cancelDraft()
                    model.errorMessage = nil
                }
                model.mode = .list
                model.selectedID = nil
                AppModel.hiddenByDefault.forEach(model.toggleColumn)
                try model.store.link(blocker: ids[0], blocks: ids[1])
                model.reload()
                try show(RootView(), model, width: 2400, height: 900)
                model.state.zoom = WorkloadZoom.months.rawValue
                model.mode = .workload
                try show(RootView(), model, width: 1440, height: 900)
                model.newTaskID = ids[0]
                model.addComment(ids[0], "Second")
                try show(TaskDetailView(task: model.task(ids[0]) ?? TaskItem(id: 0, title: "")), model, height: 1200)
                try expect(model.newTaskID == nil || model.newTaskID == ids[0])
            }
        }

        test("Popovers, sheets, cells and workload parts render off-screen") {
            try withModel { model, ids in
                let task = model.task(ids[0]) ?? TaskItem(id: 0, title: "")
                let status = model.field("Status") ?? CustomField(id: 0, name: "", type: .select, options: [])
                model.state.fieldFilters = ["Status": ["Done"]]
                try show(FilterPopover(), model)
                try show(OptionsPopover(), model)
                model.mode = .workload
                model.saveSettings(WorkSettings(daysOff: ["2027-01-08"]))
                try show(OptionsPopover(), model)
                try show(DatePopover(task: task), model)
                try show(DatePopover(task: TaskItem(id: 99, title: "Empty")), model)
                try show(SelectPopover(options: [("A", 1)], selected: "A", choose: { _ in }), model)
                try show(DependencyPicker(task: task, blockedBy: true, replacing: nil) { _ in }, model)
                try show(DependencyPicker(task: task, blockedBy: false, replacing: Dependency(other: ids[1], blockedBy: false), open: {}) { _ in }, model)
                try show(DependencyRow(task: task, dependency: Dependency(other: ids[1], blockedBy: false)), model)
                try show(FieldSheet(field: status), model)
                try show(FieldSheet(field: nil), model)
                let priced = CustomField(id: 99, name: "Price", type: .number, options: [], prefix: "£", suffix: " net",
                                         projects: ["Work"])
                try show(FieldSheet(field: priced), model, height: 700)
                try show(TextValueCell(task: TaskItem(id: 5, title: "P", fields: ["Price": "4"]), field: priced), model)
                try show(NameSheet(prompt: .renameProject("Work")), model)
                try show(SettingsSheet(), model, width: 560, height: 560)
                model.settingsOpen = true
                model.confirmation = Confirmation(title: "Delete Work?", message: "Its tasks stay.", action: "Delete") {}
                try show(ModalLayer(), model, width: 700, height: 700)
                model.cancelConfirmation()
                model.settingsOpen = false
                model.namePrompt = .newView(.board)
                try show(ModalLayer(), model, width: 700, height: 700)
                model.namePrompt = nil
                model.pendingDeleteID = ids[0]
                try show(ModalLayer(), model, width: 700, height: 700)
                model.pendingDeleteID = nil
                try show(ProjectSettings(), model)
                try show(FieldSettings(), model)
                try show(CapacitySettings(), model)
                let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 300), styleMask: [], backing: .buffered, defer: true)
                let point = DropMenu<EmptyView>.screenPoint(under: CGRect(x: 10, y: 20, width: 50, height: 30), in: window)
                try expectEqual(point, NSPoint(x: 110, y: 346))
                // A title bar is not part of the content the button's frame is measured in.
                let titled = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
                try expectEqual(DropMenu<EmptyView>.screenPoint(under: CGRect(x: 10, y: 20, width: 50, height: 30), in: titled), NSPoint(x: 110, y: 346))
                try expect(MenuPanel.keyWindowAfter(titled) !== titled, "a window that is not on screen does not get the keys back")
                _ = DropMenu<EmptyView>.screenPoint(under: .zero, in: nil)
                try show(ShortcutSettings(), model)
                model.setShortcut(.help, "")
                try show(ShortcutSettings(), model)
                try show(ShortcutKeyButton(key: "c", recording: false, start: {}, caught: { _ in }), model)
                try show(ShortcutKeyButton(key: "", recording: false, start: {}, caught: { _ in }), model)
                try show(ShortcutKeyButton(key: " ", recording: true, start: {}, caught: { _ in }), model)
                model.resetShortcuts()
                model.fieldSheet = FieldSheetRequest(field: nil)
                try show(SettingsSheet(), model, width: 560, height: 560)
                model.fieldSheet = nil
                try show(Toolbar().environment(\.compactToolbar, true), model, width: 500, height: 60)
                let entries = [WorkloadEntry(task: TaskItem(id: 7, title: "Loose"), hours: 2), WorkloadEntry(task: task, hours: 8)]
                try show(DayLoadCard(day: WorkloadDay(date: today, hours: 10, entries: entries, capacity: 8)), model)
                try show(CommentView(comment: TaskComment(id: 1, author: "ai", body: "Hi", createdAt: "x", editedAt: "y")), model)
                try show(ActivityLine(entry: ActivityEntry(id: 1, taskID: 1, author: "cli", summary: "did", createdAt: "x")), model)
                try show(TrayChip(task: TaskItem(id: 9, title: "Free")), model)
                try show(DateValueCell(task: task, field: model.field("Review") ?? status), model)
                try show(DraftCard(), model)
                try show(InlineText(value: "", placeholder: "Type") { _ in }, model)
                try show(DashedIcon(symbol: "calendar"), model)
                try show(Chip(text: "Faded", color: 2, faded: true), model)
            }
        }
    }
}

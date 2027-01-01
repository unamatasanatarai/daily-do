import AppKit

/// The window's decisions: grouping, filters, sorting, sections, drafts, dragging, the workload and keys.
enum ModelTests {
    static func run(testRunner: TestRunner) {
        runSections(testRunner)
        runFiltersAndSort(testRunner)
        runEditing(testRunner)
        runDragging(testRunner)
        runWorkload(testRunner)
        runKeys(testRunner)
    }

    static func column(_ model: AppModel, _ title: String) -> BoardColumn {
        model.columns().first { $0.title == title } ?? BoardColumn(id: "?", title: title, value: nil, colorIndex: 0, tasks: [])
    }

    // MARK: - Sections

    static func runSections(_ test: TestRunner) {
        test("Sections follow the grouping: a field's options, projects, or one list") {
            try UITests.withModel { model, ids in
                try expectEqual(model.columns().map(\.title), ["No Status", "To do", "In progress", "Waiting", "Done"])
                try expectEqual(column(model, "In progress").tasks.map(\.id), [ids[0]])
                try expectEqual(column(model, "In progress").hours, 4)
                try expectEqual(model.columns()[0].colorIndex, 7)
                try expectEqual(model.groupingTitle, "Status")
                model.setGrouping(.project)
                try expectEqual(model.grouping, .project)
                try expectEqual(model.groupingTitle, "Project")
                try expectEqual(model.columns().map(\.title), ["No project", "Work"])
                model.setGrouping(.none)
                try expectEqual(model.groupingTitle, "None")
                try expectEqual(model.columns().map(\.title), ["All tasks"])
                try expect(!model.canClearGrouping)
                model.mode = .board
                try expectEqual(model.grouping, .field("Status"))
                try expect(!model.canClearGrouping)
                model.state.grouping = "field:Missing"
                try expectEqual(model.grouping, .field("Status"))
                try expect(model.column("option:Done") != nil)
            }
        }

        test("Grouping by Priority or by any field; only projects and select options are editable sections") {
            try UITests.withModel { model, ids in
                _ = try model.store.createField(name: "Points", type: .number)
                _ = try model.store.createField(name: "Due", type: .date)
                var changes = TaskChanges()
                changes.fields = ["Points": "10", "Due": "2027-02-01"]
                _ = try model.store.updateTask(ids[0], changes)
                changes.fields = ["Points": "9"]
                _ = try model.store.updateTask(ids[1], changes)
                model.reload()
                try expect(model.sectionsEditable)
                model.setGrouping(.field("Priority"))
                try expectEqual(model.groupingTitle, "Priority")
                try expectEqual(model.columns().map(\.title), ["No Priority", "Urgent", "High", "Medium", "Low"])
                try expectEqual(model.column("option:High")?.tasks.map(\.id), [ids[0]])
                try expect(model.sectionsEditable, "Priority is a select field, so its options are editable sections")
                try expect(model.chips(for: model.task(ids[0])!).allSatisfy { $0.text != "High" })
                try expectEqual(model.sectionChange(to: model.column("option:Low")!).fields["Priority"], "Low")
                try expect(model.sectionChange(to: model.columns()[0]).fields.keys.contains("Priority"), "No Priority clears it")
                model.setGrouping(.field("Points"))
                try expectEqual(model.columns().map(\.title), ["No Points", "9", "10"])
                try expectEqual(model.sectionChange(to: model.column("option:9")!).fields["Points"], "9")
                model.setGrouping(.field("Due"))
                try expectEqual(model.columns().map(\.title), ["No Due", "01.02.2027"])
                try expect(!model.sectionsEditable)
                try expectEqual(Grouping("field:Priority").key, "field:Priority")
                try expect(Grouping.forColumn("project") == .project && Grouping.forColumn("priority") == nil)
                try expect(Grouping.forColumn("field:Points") == .field("Points") && Grouping.forColumn("due") == nil)
                model.state.colorBy = "field:Priority"
                try expectEqual(model.colorIndex(of: model.task(ids[0])!), 2)
                try expectEqual(WorkloadOptions.colorByTitle("field:Priority"), "Priority")
                var old = ViewState()
                old.grouping = "priority"
                old.sortKey = "estimate"
                old.colorBy = "priority"
                old.hiddenColumns = ["priority", "due"]
                old.columnOrder = ["estimate", "project"]
                old.widths = ["estimate": 90, "field:Estimate": 80, "due": 70]
                let upgraded = old.upgraded()
                try expectEqual(upgraded.grouping, "field:Priority")
                try expectEqual(upgraded.sortKey, "field:Estimate")
                try expectEqual(upgraded.colorBy, "field:Priority")
                try expectEqual(upgraded.hiddenColumns, ["field:Priority", "due"])
                try expectEqual(upgraded.columnOrder, ["field:Estimate", "project"])
                try expectEqual(upgraded.widths.count, 2) // two widths for one column: one is kept
                try expectEqual(upgraded.widths["due"], 70)
                model.setGrouping(.none)
                try expect(model.sectionChange(to: model.columns()[0]).project == nil)
                model.setGrouping(.project)
                model.projectFilter = nil
                let work = model.newTaskChanges(in: model.column("project:Work")!)
                try expect(work.project == .some("Work"))
            }
        }

        test("Without select fields the board groups by project") {
            try UITests.withModel { model, _ in
                try model.store.deleteField("Status")
                try model.store.deleteField("Priority")
                model.reload()
                model.mode = .board
                try expectEqual(model.grouping, .project)
                try expect(model.fieldColumns([], nil).isEmpty)
                try expectEqual(Grouping("none"), Grouping.none)
                try expectEqual(Grouping("field:X").key, "field:X")
            }
        }

        test("Sections can be added, renamed, recoloured, moved, collapsed and deleted") {
            try UITests.withModel { model, ids in
                model.addSection("  Review ")
                model.addSection(" ")
                try expectEqual(model.field("Status")?.options.last, "Review")
                model.renameSection(column(model, "Review"), to: "QA")
                model.renameSection(column(model, "No Status"), to: "Nope")
                try expectEqual(model.field("Status")?.options.last, "QA")
                model.moveSection("QA", before: "To do")
                try expectEqual(model.field("Status")?.options.first, "QA")
                model.moveSection("QA", before: "QA")
                model.toggleCollapsed(column(model, "QA"))
                try expect(model.isCollapsed(column(model, "QA")))
                model.deleteSection(column(model, "In progress"))
                model.deleteSection(column(model, "No Status"))
                try expect(model.task(ids[0])?.fields["Status"] == nil)
                try expect(model.field("Status")?.options.contains("In progress") == false)
                model.setGrouping(.project)
                model.addSection("Home")
                try expectEqual(model.projects.map(\.name), ["Home", "Work"])
                model.renameSection(column(model, "Home"), to: "House")
                model.moveSection("House", before: "Work")
                model.deleteSection(column(model, "House"))
                try expectEqual(model.projects.map(\.name), ["Work"])
            }
        }

        test("Chips follow the column order and leave out the grouped field and the hours field") {
            try UITests.withModel { model, ids in
                _ = try model.store.createField(name: "Size", type: .select, options: ["S", "L"])
                model.reload()
                model.setField(ids[0], "Size", "L")
                let task = model.task(ids[0]) ?? TaskItem(id: 0, title: "")
                try expectEqual(model.chips(for: task).map(\.text), ["Work", "High", "L"])
                model.setGrouping(.project)
                try expectEqual(model.chips(for: task).map(\.text), ["In progress", "High", "L"])
                try expectEqual(model.hoursText(task), "4h")
                try expect(model.showsHours && model.hoursTitle == "Estimate")
                model.toggleColumn("field:Size")
                model.toggleColumn("blocking")
                model.toggleColumn("created")
                try expect(!model.chips(for: task).contains { $0.text == "L" }, "a hidden field is not on the card")
                try expect(model.chips(for: task).contains { $0.text.hasPrefix("DD-") && $0.color == 7 && $0.icon == "hand.raised" })
                try expect(model.chips(for: task).contains { $0.icon == "calendar.badge.plus" && !$0.text.hasPrefix("Created") })
                try expect(model.chips(for: task).allSatisfy { $0.icon == nil || AppModel.chipLabel(icon: $0.icon!) != nil })
                try expectEqual(AppModel.chipLabel(icon: "pencil"), "Last modified on")
                try expect(AppModel.chipLabel(icon: "nope") == nil)
                try expect(AppModel.readOnlyChip("blockedBy", task) == nil && AppModel.readOnlyChip("due", task) == nil)
                try expect(AppModel.readOnlyChip("completed", task) == nil)
                _ = try model.store.createField(name: "Due", type: .date)
                model.reload()
                model.setField(ids[0], "Due", "2027-02-01")
                try expect(model.chips(for: model.task(ids[0])!).contains { $0.text == "01.02.2027" && $0.color == 7 })
                try expect(CardFooter.shows(task, today: UITests.today, due: false, estimate: false) == (task.isBlocked || !task.comments.isEmpty))
                model.toggleColumn("field:Size")
                model.toggleColumn("blocking")
                model.toggleColumn("created")
                try expectEqual(model.colorIndex(of: task), model.projectColor("Work"))
                model.state.colorBy = "none"
                try expect(model.colorIndex(of: task) == nil)
                model.state.colorBy = "field:Status"
                try expectEqual(model.colorIndex(of: task), model.field("Status")?.color(of: "In progress"))
            }
        }
    }

    // MARK: - Filters and sort

    static func runFiltersAndSort(_ test: TestRunner) {
        test("Filters hide completed tasks, pick due dates, blocked tasks and field values") {
            try UITests.withModel { model, ids in
                try expect(!model.visibleTasks.contains { $0.id == ids[2] })
                model.state.completed = "recent"
                try expect(model.visibleTasks.contains { $0.id == ids[2] })
                model.toggleShowCompleted()
                try expectEqual(model.state.completed, "hide")
                model.toggleShowCompleted()
                try expectEqual(model.state.completed, "all")
                model.toggleDueFilter(.overdue)
                try expectEqual(model.visibleTasks.map(\.id), [ids[1]])
                model.toggleDueFilter(.overdue)
                model.toggleDueFilter(.none)
                try expectEqual(model.visibleTasks.map(\.id), [ids[2], ids[3]])
                model.clearFilters()
                model.state.blockedOnly = true
                try expectEqual(model.visibleTasks.map(\.id), [ids[1]])
                model.state.blockedOnly = false
                model.toggleFieldFilter("Status", "In progress")
                try expectEqual(model.visibleTasks.map(\.id), [ids[0]])
                try expectEqual(model.activeFilterCount, 1)
                model.clearFilters()
                try expectEqual(model.activeFilterCount, 0)
                model.projectFilter = "Work"
                try expectEqual(model.visibleTasks.map(\.id), [ids[0]])
            }
        }

        test("Due filters know today, this week and next week") {
            try UITests.withModel { model, _ in
                var task = TaskItem(id: 1, title: "T")
                task.dueDate = UITests.today
                try expect(model.matches(task, .today) && model.matches(task, .thisWeek) && !model.matches(task, .nextWeek))
                try expect(!model.matches(task, .none) && !model.matches(task, .overdue))
                task.dueDate = "2027-01-12"
                try expect(model.matches(task, .nextWeek))
                model.state.due = ["Bogus"]
                try expect(!model.passesDue(task))
            }
        }

        test("Sorting by a key keeps empty values last and flips on a second click") {
            try UITests.withModel { model, ids in
                model.setGrouping(.none)
                model.state.completed = "all"
                try expect(model.isManualSort)
                try expectEqual(model.sortLabel, "Sort")
                model.setSort("due")
                try expectEqual(model.columns()[0].tasks.map(\.id), [ids[1], ids[0], ids[2], ids[3]])
                try expectEqual(model.sortLabel, "Sort: Due date ↑")
                model.setSort("due")
                try expectEqual(model.columns()[0].tasks.map(\.id), [ids[0], ids[1], ids[2], ids[3]])
                try expectEqual(model.sortLabel, "Sort: Due date ↓")
                model.setSort("field:Status")
                try expectEqual(model.sortTitle, "Status")
                try expectEqual(model.columns()[0].tasks.last?.id, ids[3])
                model.state.sortKey = "manual"
                try expectEqual(model.sortTitle, "Manual")
                let task = model.task(ids[0]) ?? TaskItem(id: 0, title: "")
                for key in AppModel.sortKeys {
                    _ = AppModel.builtInSortValue(task, key)
                }
                try expectEqual(AppModel.builtInSortValue(task, "created"), String(format: "%012lld", ids[0]))
                _ = try model.store.createField(name: "Points", type: .number)
                _ = try model.store.createField(name: "Note", type: .text)
                model.reload()
                model.setField(ids[0], "Points", "5")
                model.setField(ids[0], "Note", "Hello")
                let edited = model.task(ids[0]) ?? task
                try expect(model.fieldSortValue(edited, "Points")?.hasSuffix("0000000005.0000") == true)
                try expectEqual(model.fieldSortValue(edited, "Note"), "hello")
                try expect(model.fieldSortValue(edited, "Missing") == nil)
            }
        }
    }

    // MARK: - Editing

    static func runEditing(_ test: TestRunner) {
        test("Model edits tasks, relations and comments, and reports errors") {
            try UITests.withModel { model, ids in
                model.toggleCompleted(ids[1])
                try expect(model.task(ids[1])?.completed == true)
                model.rename(ids[1], "Bravo two")
                model.rename(ids[1], " ")
                try expectEqual(model.task(ids[1])?.title, "Bravo two")
                model.setDescription(ids[1], "Words")
                model.setDescription(ids[1], "Words")
                try expectEqual(model.task(ids[1])?.description, "Words")
                model.setField(ids[1], "Priority", "low")
                try expectEqual(model.task(ids[1])?.fields["Priority"], "Low")
                model.setProject(ids[1], "Work")
                model.setField(ids[1], "Estimate", "2,5")
                try expectEqual(model.task(ids[1])?.estimateHours, 2.5)
                model.setField(ids[1], "Estimate", nil)
                try expect(model.task(ids[1])?.estimateHours == nil)
                model.unlink(blocker: ids[0], blocked: ids[1])
                model.addDependency(ids[1], ids[3], blockedBy: true)
                model.addDependency(ids[1], ids[0], blockedBy: false)
                try expectEqual(model.task(ids[1])?.blockedBy, [ids[3]])
                try expectEqual(model.task(ids[1])?.blocks, [ids[0]])
                let bravo = model.task(ids[1]) ?? TaskItem(id: 0, title: "")
                try expectEqual(model.dependencyCandidates(for: bravo, blockedBy: true, query: "").map(\.id), [ids[2]])
                let blocking = Dependency(other: ids[0], blockedBy: false)
                try expectEqual(AppModel.dependencies(of: model.task(ids[1]) ?? bravo), [Dependency(other: ids[3], blockedBy: true), blocking])
                model.changeDependency(ids[1], from: blocking, to: Dependency(other: ids[0], blockedBy: true))
                try expectEqual(model.task(ids[1])?.blockedBy.sorted(), [ids[0], ids[3]].sorted())
                try expect(model.task(ids[1])?.blocks.isEmpty == true)
                model.changeDependency(ids[1], from: Dependency(other: ids[0], blockedBy: true), to: Dependency(other: ids[2], blockedBy: true))
                try expectEqual(model.task(ids[1])?.blockedBy.sorted(), [ids[2], ids[3]].sorted())
                model.changeDependency(ids[1], from: Dependency(other: ids[2], blockedBy: true), to: Dependency(other: ids[2], blockedBy: true))
                model.errorMessage = nil
                model.link(blocker: ids[1], blocked: ids[0])
                model.changeDependency(ids[1], from: Dependency(other: ids[2], blockedBy: true), to: Dependency(other: ids[0], blockedBy: true))
                try expect(model.errorMessage != nil, "a loop is refused")
                try expect(model.task(ids[1])?.blockedBy.contains(ids[2]) == true, "and the old dependency stays")
                let edited = model.task(ids[1]) ?? bravo
                try expect(model.dependencyCandidates(for: edited, blockedBy: false, query: "", replacing: Dependency(other: ids[3], blockedBy: true)).contains { $0.id == ids[2] } == false)
                model.changeDependency(ids[1], from: Dependency(other: ids[2], blockedBy: true), to: nil)
                try expect(model.task(ids[1])?.blockedBy.contains(ids[2]) == false)
                model.errorMessage = nil
                model.addComment(ids[1], "Hi")
                let comment = model.task(ids[1])?.comments.first
                model.editComment(comment?.id ?? 0, "Hello")
                try expectEqual(model.task(ids[1])?.comments.first?.body, "Hello")
                model.deleteComment(comment?.id ?? 0)
                try expectEqual(model.task(ids[1])?.comments.count, 0)
                try expect(model.activity(for: ids[1]).count > 3)
                model.link(blocker: ids[0], blocked: ids[0])
                try expectEqual(model.errorMessage, "A task cannot block itself")
            }
        }

        test("Dragging a bar highlights the column under its left end, and stops when the drag ends") {
            try UITests.withModel { model, ids in
                let width = model.zoom.dayWidth
                model.beginBarDrag(ids[0])
                model.hoverColumn(first: 3, offset: width * 2.4)
                try expectEqual(model.dropColumn, 5)
                model.hoverColumn(first: 3, offset: -width * 0.6)
                try expectEqual(model.dropColumn, 2)
                _ = model.endBarDrag(0)
                try expect(model.dropColumn == nil)
            }
        }

        test("Model duplicates, copies, and deletes after confirmation") {
            try UITests.withModel { model, ids in
                model.duplicate(ids[0])
                try expectEqual(model.selectedTask?.title, "Copy of Alpha")
                try expectEqual(model.selectedTask?.estimateHours, 4)
                model.duplicate(999)
                model.followUp(ids[0])
                try expectEqual(model.selectedTask?.title, "Followup on: Alpha")
                try expectEqual(model.selectedTask?.estimateHours, 4)
                try expectEqual(model.selectedTask?.blockedBy, [ids[0]])
                try expectEqual(model.task(ids[0])?.blocks.contains(model.selectedID ?? 0), true)
                let board = NSPasteboard(name: NSPasteboard.Name("daydo-test-\(UUID().uuidString)"))
                model.copyID(ids[0], to: board)
                try expectEqual(board.string(forType: .string), TaskID.format(ids[0]))
                board.releaseGlobally()
                model.selectedID = ids[1]
                model.pendingDeleteID = ids[1]
                try expect(model.modalOpen && model.shownConfirmation?.action == "Delete")
                try expect(model.shownConfirmation?.message.contains(model.task(ids[1])?.title ?? "?") == true)
                model.confirm()
                try expect(model.task(ids[1]) == nil && model.selectedID == nil && model.pendingDeleteID == nil)
                model.pendingDeleteID = ids[3]
                try expect(model.handle(.escape) && model.pendingDeleteID == nil && model.task(ids[3]) != nil, "Esc cancels")
                var removed = false
                model.settingsOpen = true
                model.confirmation = Confirmation(title: "Delete Work?", message: "", action: "Delete") { removed = true }
                try expect(model.shownConfirmation?.title == "Delete Work?")
                model.backdropClicked()
                try expect(model.confirmation == nil && model.settingsOpen && !removed, "a click beside the question cancels only it")
                model.confirmation = Confirmation(title: "Delete Work?", message: "", action: "Delete") { removed = true }
                model.confirm()
                try expect(removed && model.confirmation == nil && model.settingsOpen)
                model.backdropClicked()
                try expect(!model.settingsOpen)
            }
        }

        test("Model creates, renames, recolours and deletes projects and fields") {
            try UITests.withModel { model, _ in
                model.submit(.newProject, "Home")
                try expectEqual(model.projectFilter, "Home")
                model.submit(.renameProject("Home"), "House")
                try expectEqual(model.projectFilter, "House")
                model.renameProject("Work", to: "Job")
                try expectEqual(model.projectFilter, "House")
                model.setProjectColor("House", 4)
                try expectEqual(model.projectColor("House"), Theme.project(4))
                model.deleteProject("Job")
                model.deleteProject("House")
                try expect(model.projectFilter == nil && model.projects.isEmpty)
                model.saveField(original: nil, name: "Size", type: .select, options: ["S", "M"], colors: [1, 2])
                model.saveField(original: "Size", name: "Tier", type: .select, options: ["S", "M", "L"], colors: [1, 2, 3])
                try expectEqual(model.field("Tier")?.options, ["S", "M", "L"])
                model.saveField(original: nil, name: "Price", type: .number, options: [], colors: [], prefix: "£", suffix: "",
                                projects: nil)
                try expectEqual(model.field("Price")?.prefix, "£")
                model.saveField(original: "Price", name: "Price", type: .number, options: [], colors: [], prefix: "", suffix: " zł")
                try expectEqual(model.field("Price")?.shown("3"), "3 zł")
                model.deleteField("Price")
                model.deleteField("Tier")
                try expect(model.field("Tier") == nil)
                model.submit(.newSection, "Later")
                try expectEqual(model.field("Status")?.options.last, "Later")
                model.submit(.renameSection(column(model, "Later")), "Someday")
                try expectEqual(model.field("Status")?.options.last, "Someday")
                try expect(model.namePrompt == nil)
                try expectEqual(NamePrompt.renameProject("X").initial, "X")
                try expectEqual(NamePrompt.newSection.id, "New section")
                try expectEqual(NamePrompt.renameSection(column(model, "Done")).title, "Rename section")
                try expectEqual(NamePrompt.newProject.initial, "")
            }
        }

        test("Dates are picked, ranged and cleared; numbers take their prefix or suffix, or none") {
            try UITests.withModel { model, ids in
                let id = ids[3]
                model.setDates(id, start: nil, due: "2027-01-09")
                try expectEqual(model.task(id)?.dueDate, "2027-01-09")
                model.setDates(id, start: "2027-01-10", due: "2027-01-10")
                try expect(model.task(id)?.startDate == nil && model.task(id)?.dueDate == "2027-01-10")
                model.clearDates(id)
                try expect(model.task(id)?.dueDate == nil)
                model.setField(id, "Estimate", "6h")
                try expectEqual(model.task(id)?.estimateHours, 6)
                model.setField(id, "Estimate", "1,5 H")
                try expectEqual(model.task(id)?.estimateHours, 1.5)
                model.setField(id, "Estimate", "lots")
                try expectEqual(model.task(id)?.estimateHours, 1.5)
                try expectEqual(model.errorMessage, "'Estimate' needs a number, got 'lots'")
                model.errorMessage = nil
                let before = AppModel.pick("2027-01-03", start: "2027-01-05", due: "2027-01-08", editingStart: false)
                try expect(before.start == "2027-01-03" && before.due == "2027-01-03", "the due date never goes before the start")
                let start = AppModel.pick("2027-01-03", start: nil, due: "2027-01-08", editingStart: true)
                try expect(start.start == "2027-01-03" && start.due == "2027-01-08")
                let due = AppModel.pick("2027-01-09", start: "2027-01-05", due: "2027-01-08", editingStart: false)
                try expect(due.start == "2027-01-05" && due.due == "2027-01-09")
                let editing = AppModel.pick("2027-01-10", start: nil, due: "2027-01-08", editingStart: true)
                try expect(editing.start == "2027-01-10" && editing.due == "2027-01-10")
                let fresh = AppModel.pick("2027-01-10", start: nil, due: nil, editingStart: true)
                try expect(fresh.start == "2027-01-10" && fresh.due == "2027-01-10")
            }
        }

        test("A new-task row opens its collapsed section, stays where it was asked for, and says where to scroll") {
            try UITests.withModel { model, _ in
                model.toggleCollapsed(column(model, "Waiting"))
                try expect(model.isCollapsed(column(model, "Waiting")))
                try expect(model.draftPlace == nil && TaskListView.target(nil) == nil)
                model.startDraft(in: column(model, "Waiting"), atTop: true)
                try expect(!model.isCollapsed(column(model, "Waiting")), "a new task opens its collapsed section")
                try expectEqual(model.draftPlace, "option:Waiting|true|4")
                try expect(TaskListView.target(model.draft).map { $0.id == "option:Waiting" && $0.anchor == .top } == true)
                model.draft?.title = "Top one"
                model.commitDraft(keepOpen: true)
                try expect(model.draft?.atTop == true, "the next one opens in the same place")
                try expectEqual(model.draftPlace, "option:Waiting|true|5")
                model.cancelDraft()
                model.startDraft(in: column(model, "Waiting"))
                try expect(TaskListView.target(model.draft).map { $0.id == "option:Waiting:end" && $0.anchor == .bottom } == true)
                try expectEqual(ColumnLines.edges(300, [100, 50]), [300, 400, 450])
                model.cancelDraft()
            }
        }

        test("Drafts create tasks in their section, at the top or the end") {
            try UITests.withModel { model, ids in
                model.startDraft(in: column(model, "Waiting"))
                model.draft?.title = "Wait for paint"
                model.commitDraft(keepOpen: true)
                try expectEqual(model.draft?.columnID, "option:Waiting")
                try expectEqual(column(model, "Waiting").tasks.map(\.title), ["Wait for paint"])
                model.commitDraft(keepOpen: false)
                try expect(model.draft == nil)
                model.commitDraft(keepOpen: false)
                model.startDraft(in: column(model, "In progress"), atTop: true)
                model.draft?.title = "First"
                model.commitDraft(keepOpen: false)
                try expectEqual(column(model, "In progress").tasks.map(\.title), ["First", "Alpha"])
                model.projectFilter = "Work"
                model.setGrouping(.project)
                model.startDraft(in: nil, atTop: true)
                model.draft?.title = "In project"
                model.commitDraft(keepOpen: false)
                try expect(model.tasks.contains { $0.title == "In project" && $0.project == "Work" })
                model.startDraft(in: nil)
                model.cancelDraft()
                try expect(model.draft == nil)
                _ = ids
            }
        }

        test("List columns hide, resize, reorder and name their sort") {
            try UITests.withModel { model, _ in
                try expectEqual(model.listColumns.map(\.id), ["due", "project", "field:Status", "field:Priority", "field:Estimate"])
                try expect(!model.shows("blockedBy") && !model.shows("completed"), "the read-only columns start hidden")
                model.toggleColumn("blockedBy")
                model.toggleColumn("created")
                try expectEqual(model.listColumns.map(\.id).filter { AppModel.hiddenByDefault.contains($0) }, ["blockedBy", "created"])
                model.toggleColumn("blockedBy")
                model.toggleColumn("created")
                try expect(model.allListColumns.count == 10)
                var linked = TaskItem(id: 9, title: "L")
                linked.blockedBy = [7, 3]
                try expectEqual(AppModel.builtInSortValue(linked, "blockedBy"), "000000000003")
                linked.blocks = [4]
                linked.dueDate = "2027-01-02"
                linked.updatedAt = "u"
                try expectEqual(AppModel.builtInSortValue(linked, "blocking"), "000000000004")
                try expectEqual(AppModel.builtInSortValue(linked, "due"), "2027-01-02")
                try expectEqual(AppModel.builtInSortValue(linked, "updated"), "u")
                try expectEqual(AppModel.builtInSortValue(linked, "created"), "000000000009")
                try expect(AppModel.builtInSortValue(linked, "priority") == nil && AppModel.builtInSortValue(linked, "name") != nil)
                linked.blocks = []
                try expect(AppModel.builtInSortValue(linked, "blocking") == nil)
                try expectEqual(Format.stamp("2027-01-06T10:00:00Z"), "06.01.2027")
                try expectEqual(Format.stamp(nil), "")
                linked.createdAt = "c"
                try expectEqual(ReadOnlyCell.refs(linked, "blockedBy"), [7, 3])
                try expect(ReadOnlyCell.refs(linked, "created") == nil && ReadOnlyCell.refs(linked, "blocking") == [])
                try expectEqual(ReadOnlyCell.stamp(linked, "created"), "c")
                try expect(ReadOnlyCell.stamp(linked, "completed") == nil && ReadOnlyCell.stamp(linked, "x") == nil)
                try expectEqual(LoadColumn.number(0), "")
                try expectEqual(LoadColumn.number(2.25), "2.3")
                try expect(LoadColumn.numberColor(.over) == Theme.danger && LoadColumn.numberColor(.light) == Theme.ink)
                model.toggleColumn("project")
                model.toggleColumn("field:Priority")
                try expect(!model.listColumns.contains { $0.id == "field:Priority" })
                model.resizeColumn("due", to: 10)
                model.resizeColumn("name", to: 9000)
                try expectEqual(model.listColumns.first?.width, 60)
                try expectEqual(model.nameWidth, 600)
                model.moveColumn("field:Status", before: "due")
                try expectEqual(model.listColumns.first?.id, "field:Status")
                try expectEqual(model.tableWidth, 600 + 140 + 60 + 140 + AppModel.addColumnWidth)
                try expectEqual(model.customField("field:Status")?.name, "Status")
                try expect(model.customField("due") == nil)
                try expect(!model.dropColumn(before: "due"))
                _ = model.beginDrag(.column("due"))
                try expect(model.dropColumn(before: "field:Status"))
                try expectEqual(model.listColumns.first?.id, "due")
                model.moveColumn("name", before: "due")
                try expectEqual(model.listColumns.first?.id, "due")
                model.moveColumn("field:Estimate", before: "name")
                try expectEqual(model.listColumns.first?.id, "field:Estimate")
                model.setSort("field:Estimate")
                try expectEqual(model.sortArrow(forColumn: "field:Estimate"), "↑")
                model.setSort("field:Estimate")
                try expectEqual(model.sortArrow(forColumn: "field:Estimate"), "↓")
                try expect(model.sortArrow(forColumn: "due") == nil)
                Theme.resizeCursor(true)
                Theme.resizeCursor(false)
            }
        }

        test("View layouts are saved per project and view") {
            try UITests.withModel { model, _ in
                model.setGrouping(.project)
                model.mode = .board
                try expectEqual(model.state.grouping, "field:Status")
                model.mode = .list
                try expectEqual(model.state.grouping, "project")
                model.projectFilter = "Work"
                try expectEqual(model.state, ViewState())
                try expectEqual(model.stateKey, "view:Work|List")
            }
        }

        test("Edits stay unsaved until Save; the dot follows the edits") {
            try UITests.withModel { model, _ in
                let list = model.currentView
                try expect(!model.hasUnsavedChanges && !model.isEdited(list))
                model.setGrouping(.project)
                try expect(model.hasUnsavedChanges && model.isEdited(list))
                try expect(try model.store.setting(model.stateKey) == nil, "nothing written before Save")
                model.mode = .board
                try expect(!model.hasUnsavedChanges && model.isEdited(list), "the dot stays while another tab shows")
                model.mode = .list
                try expectEqual(model.state.grouping, "project")
                model.setGrouping(.field("Status"))
                try expect(!model.isEdited(list))
                model.setGrouping(.project)
                model.setGrouping(.field("Status"))
                try expect(!model.hasUnsavedChanges, "an edit back to the saved layout is none")
                model.setGrouping(.project)
                model.saveView()
                try expect(!model.hasUnsavedChanges)
                let reopened = AppModel(store: model.store, today: model.today)
                try expectEqual(reopened.state.grouping, "project")
                reopened.projectFilter = "Work"
                try expectEqual(reopened.state.grouping, "project")

                model.projectFilter = "Work"
                model.setGrouping(.none)
                model.renameProject("Work", to: "Job")
                try expectEqual(model.stateKey, "view:Job|List")
                try expectEqual(model.state.grouping, "none")
                model.deleteProject("Job")
                try expect(!model.isEdited(model.currentView), "a deleted project's edits go")

                model.projectFilter = "Home"
                model.setGrouping(.none)
                model.projectFilter = nil
                model.setGrouping(.none)
                model.saveView()
                model.projectFilter = "Home"
                try expect(!model.hasUnsavedChanges && !model.isEdited(model.currentView), "an edit equal to the new saved layout is none")
            }
        }

        test("Views: create, save as new, rename, remove, never the last of a kind, remembered") {
            try UITests.withModel { model, _ in
                try expectEqual(model.views, SavedView.defaults)
                model.submit(.newView(.board), "Sprint")
                try expectEqual(model.views.map(\.name), ["List", "Board", "Workload", "Sprint"])
                try expectEqual(model.mode, .board)
                try expectEqual(model.currentView.name, "Sprint")
                try expectEqual(model.state, ViewState())
                model.submit(.newView(.list), "  ")
                try expectEqual(model.views.count, 4)

                model.mode = .list
                model.projectFilter = "Work"
                model.setSort("due")
                try expectEqual(NamePrompt.saveViewAs(model.currentView).initial, "List copy")
                model.submit(.saveViewAs(model.currentView), "By due")
                try expectEqual(model.views.map(\.name), ["List", "By due", "Board", "Workload", "Sprint"])
                try expectEqual(model.currentView.name, "By due")
                try expectEqual(model.state.sortKey, "due")
                try expect(!model.hasUnsavedChanges)
                try expect(!model.isEdited(model.views[0]), "the view it came from keeps its saved layout")
                model.projectFilter = nil
                try expectEqual(model.state.sortKey, "due")

                let byDue = model.currentView
                try expectEqual(NamePrompt.renameView(byDue).initial, "By due")
                model.submit(.renameView(byDue), "Due soon")
                try expectEqual(model.currentView.name, "Due soon")

                model.moveView(byDue.id, by: -1)
                try expectEqual(model.views.map(\.name), ["Due soon", "List", "Board", "Workload", "Sprint"])
                model.moveView(byDue.id, by: -1)
                try expectEqual(model.views.first?.name, "Due soon")
                model.moveView(byDue.id, by: 1)
                model.moveView("nope", by: 1)
                _ = model.beginDrag(.view("Workload"))
                try expect(model.dropView(on: "List"))
                try expectEqual(model.views.map(\.name), ["Workload", "List", "Due soon", "Board", "Sprint"])
                _ = model.beginDrag(.view("Workload"))
                try expect(model.dropView(on: "Board"))
                try expectEqual(model.views.map(\.name), ["List", "Due soon", "Board", "Workload", "Sprint"])
                _ = model.beginDrag(.column("due"))
                try expect(!model.dropView(on: "List") && model.dragging == nil)
                let reopened = AppModel(store: model.store, today: model.today)
                try expectEqual(reopened.views.map(\.name), ["List", "Due soon", "Board", "Workload", "Sprint"])
                reopened.selectView(at: 1)
                try expectEqual(reopened.state.sortKey, "due")
                reopened.selectView(at: 99)
                try expectEqual(reopened.currentView.name, "Due soon")

                model.removeView(byDue.id)
                try expectEqual(model.views.map(\.name), ["List", "Board", "Workload", "Sprint"])
                try expectEqual(model.currentView.name, "List")
                try expect(try model.store.setting("view:*|" + byDue.id) == nil && model.store.setting("view:Work|" + byDue.id) == nil)
                try expect(!model.canRemove(model.views[0]) && !model.canRemove(model.views[2]) && model.canRemove(model.views[1]))
                model.removeView(model.views[0].id)
                try expectEqual(model.views.count, 4)
                model.removeView("Board")
                try expectEqual(model.views.map(\.name), ["List", "Workload", "Sprint"])
                try expect(!model.canRemove(model.views[2]))

                let restarted = AppModel(store: model.store, today: model.today)
                try expectEqual(restarted.views.map(\.name), ["List", "Workload", "Sprint"])
                restarted.mode = .board
                try expectEqual(restarted.currentView.name, "Sprint")
                try expectEqual(AppModel.complete([]).map(\.kind), ViewMode.allCases)
                try expectEqual(NamePrompt.newView(.workload).title, "New workload view")
                try expectEqual(NamePrompt.renameView(byDue).title, "Rename view")
                try expectEqual(NamePrompt.saveViewAs(byDue).title, "Save as new view")
                try expect(SavedView.clip("to do tomorrow next day") == "to do tomorrow next day")
                try expectEqual(SavedView.clip("gaflkjasfklhfadskljadsfkljahsdf adfsksf"), "gaflkjasfklhfadskljadsfk")
                try expectEqual(NamePrompt.renameView(byDue).maxLength, 24)
                try expectEqual(NamePrompt.newView(.list).limit("0123456789012345678901234567"), "012345678901234567890123")
                try expectEqual(NamePrompt.newProject.limit("0123456789012345678901234567"), "0123456789012345678901234567")
                try expect(NamePrompt.newProject.maxLength == nil && NamePrompt.renameProject("Work").maxLength == nil)
                model.submit(.newView(.list), "gaflkjasfklhfadskljadsfkljahsdf adfsksf")
                try expectEqual(model.currentView.name, "gaflkjasfklhfadskljadsfk")
                model.submit(.renameView(model.currentView), "an even longer name than twenty-four")
                try expectEqual(model.currentView.name, "an even longer name than")
                try model.store.setSetting("views", #"[{"id":"L","name":"a name saved before the limit existed","kind":"List"}]"#)
                try expectEqual(AppModel(store: model.store, today: model.today).views[0].name, "a name saved before the")
                try expectEqual(ViewMode.allCases.map(\.icon), ["list.bullet", "rectangle.split.3x1", "chart.bar.xaxis"])
                // All fit: every tab. Too many: the current one always, then others from the left while they fit.
                try expectEqual(ViewTabs.shown([80, 80, 80], current: 2), [0, 1, 2])
                try expectEqual(ViewTabs.shown([200, 100, 100, 100, 100], current: 4), [0, 1, 4])
                try expectEqual(ViewTabs.shown([300, 100, 100, 100], current: 0), [0, 1])
            }
        }
    }

    // MARK: - Dragging

    static func runDragging(_ test: TestRunner) {
        test("Anchors place a dropped task before its target or at the column end") {
            let order: [Int64] = [1, 2, 3, 4]
            try expect(AppModel.anchor(placing: 2, before: 2, column: [2], order: order) == nil)
            try expect(AppModel.anchor(placing: 4, before: 1, column: [1], order: order) == .some(nil))
            try expect(AppModel.anchor(placing: 4, before: 3, column: [3], order: order) == .some(2))
            try expect(AppModel.anchor(placing: 1, before: nil, column: [2, 3], order: order) == .some(3))
            try expect(AppModel.anchor(placing: 1, before: nil, column: [], order: order) == nil)
            try expect(AppModel.anchor(placing: 1, before: 9, column: [], order: order) == nil)
        }

        test("Dropping a task changes its section and order; dropping a section moves it") {
            try UITests.withModel { model, ids in
                try expect(!model.drop(on: model.columns()[0], before: nil), "nothing dragged")
                let provider = model.beginDrag(ids[3])
                try expect(provider.canLoadObject(ofClass: NSString.self))
                try expect(model.drop(on: column(model, "In progress"), before: ids[0]))
                try expectEqual(column(model, "In progress").tasks.map(\.id), [ids[3], ids[0]])
                _ = model.beginDrag(ids[3])
                try expect(model.drop(on: column(model, "In progress"), before: nil))
                try expectEqual(column(model, "In progress").tasks.map(\.id), [ids[0], ids[3]])
                try expect(!model.showsDropLine(in: column(model, "In progress"), before: nil), "nothing dragged: no line")
                _ = model.beginDrag(ids[3])
                try expect(!model.showsDropLine(in: column(model, "In progress"), before: nil), "where it already is: no line")
                try expect(model.showsDropLine(in: column(model, "In progress"), before: ids[0]), "a real move: line")
                try expect(model.showsDropLine(in: column(model, "To do"), before: nil), "another section: line")
                model.setSort("due")
                try expect(!model.showsDropLine(in: column(model, "To do"), before: nil), "under a sort it would not land at the line")
                model.clearSort()
                try expect(!model.drop(on: column(model, "In progress"), before: nil), "dropped where it already is: refused, so it slides back")
                _ = model.beginDrag(ids[3])
                try expect(!model.drop(on: column(model, "In progress"), before: ids[3]), "dropped on itself")
                _ = model.beginDrag(.section("To do"))
                try expect(!model.showsDropLine(in: column(model, "To do"), before: nil), "sections get no row line")
                try expect(!model.drop(on: column(model, "To do"), before: nil), "a section dropped on itself")
                _ = model.beginDrag(.section("Done"))
                try expect(model.drop(on: column(model, "To do"), before: nil))
                try expectEqual(model.field("Status")?.options.first, "Done")
                _ = model.beginDrag(.column("due"))
                try expect(!model.drop(on: column(model, "To do"), before: nil))
                model.setGrouping(.none)
                _ = model.beginDrag(ids[3])
                try expect(model.drop(on: model.columns()[0], before: ids[0]))
                model.setGrouping(.project)
                _ = model.beginDrag(ids[3])
                try expect(model.drop(on: column(model, "Work"), before: nil))
                try expectEqual(model.task(ids[3])?.project, "Work")
            }
        }

        test("⌥-arrows nudge a task within its section") {
            try UITests.withModel { model, ids in
                model.setGrouping(.none)
                let order = { model.columns()[0].tasks.map(\.id) }
                try expectEqual(order(), [ids[0], ids[1], ids[3]])
                model.nudge(ids[3], by: -1)
                try expectEqual(order(), [ids[0], ids[3], ids[1]])
                model.nudge(ids[3], by: -1)
                try expectEqual(order(), [ids[3], ids[0], ids[1]])
                model.nudge(ids[3], by: -1)
                model.nudge(ids[3], by: 1)
                try expectEqual(order(), [ids[0], ids[3], ids[1]])
                try expectEqual(AppModel.before(ids[0], model.tasks), nil)
                try expectEqual(AppModel.before(ids[1], model.tasks), ids[3])
            }
        }
    }

    // MARK: - Workload

    static func runWorkload(_ test: TestRunner) {
        test("Workload shows four weeks from last Monday, zooms and moves") {
            try UITests.withModel { model, ids in
                // 28 days in view from last Monday, and a screenful drawn either side for scrolling.
                try expectEqual(model.workloadDates.first, Day.adding(-28, to: "2026-12-28"))
                try expectEqual(model.workloadDates.count, 28 * 3)
                try expectEqual(model.workloadDays().first { $0.date == UITests.today }?.hours, 2)
                try expectEqual(model.unscheduledTasks.map(\.id), [ids[3]])
                model.shiftWorkload(1)
                try expectEqual(model.workloadStart, "2027-01-04")
                model.showToday()
                try expectEqual(model.workloadStart, "2026-12-28")
                model.state.zoom = WorkloadZoom.months.rawValue
                model.fitTimeline(width: 700, left: 210)
                try expectEqual(model.workloadDates.count, 101 * 3)
                try expectEqual(model.timelineEdges, 210...910)
                model.state.zoom = WorkloadZoom.daysLarge.rawValue
                model.fitTimeline(width: 640, left: 210)
                try expectEqual(model.workloadVisibleDays, 11)
                for zoom in WorkloadZoom.allCases {
                    try expect(zoom.dayWidth > 0 && zoom.step > 0 && zoom.id == zoom.rawValue)
                }
                try expectEqual(model.monthSpans().map(\.title).contains("December 2026"), true)
                try expectEqual(model.day(at: model.workloadPad), "2026-12-28")
                try expectEqual(MonthRow.inset(start: 0, width: 1000, left: 0), 8)
                try expectEqual(MonthRow.inset(start: 0, width: 1000, left: 300), 308)
                try expectEqual(MonthRow.inset(start: 0, width: 1000, left: 950), 880)
                try expectEqual(MonthRow.inset(start: 500, width: 100, left: 0), 8)
                try expect(model.day(at: -1) == nil)
            }
        }

        test("The workload scrolls without end, at the edges while dragging, and keeps the dragged bar") {
            try UITests.withModel { model, ids in
                try expect(AppModel.split(100, dayWidth: 64) == (1, 36))
                try expect(AppModel.split(-10, dayWidth: 64) == (-1, 54))
                // A short scroll only moves the picture; the start date stays and nothing is worked out again.
                let before = model.workloadStart
                model.scrollWorkload(by: 100)
                try expect(model.workloadStart == before && model.workloadOffset == 100)
                model.scrollWorkload(by: -200)
                try expect(model.workloadStart == before && model.workloadOffset == -100)
                // The native scroll view: scrolling it only moves the picture; once the scroll has stopped, far
                // scrolls move the start date and put the view back by the days moved.
                model.showToday()
                let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
                scrollView.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 64 * 28 * 3, height: 100))
                model.workloadScroll.margin = 64 * 28
                model.workloadScroll.attach(scrollView)
                model.workloadScroll.attach(scrollView)
                try expectEqual(Double(scrollView.contentView.bounds.origin.x), 64 * 28)
                scrollView.contentView.scroll(to: NSPoint(x: 64 * 28 + 30, y: 0))
                try expect(model.workloadOffset == 30 && model.workloadStart == "2026-12-28")
                scrollView.contentView.scroll(to: NSPoint(x: 64 * 28 + 64 * 25 + 5, y: 0))
                try expect(model.workloadStart == "2026-12-28" && model.workloadScroll.settleTimer != nil, "nothing loads while scrolling")
                NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
                model.workloadScroll.settle()
                try expect(model.workloadStart == "2026-12-28" && model.workloadScroll.live, "nor during a trackpad's momentum")
                NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
                model.workloadScroll.settle()
                try expectEqual(model.workloadStart, Day.adding(25, to: "2026-12-28"))
                try expectEqual(model.workloadOffset, 5)
                try expectEqual(Double(scrollView.contentView.bounds.origin.x), 64 * 28 + 5)
                let hook = ScrollHook(scroll: model.workloadScroll, margin: 64 * 28)
                UITests.render(hook)
                ScrollHook.HookView().viewDidMoveToWindow()
                model.showToday()
                model.scrollWorkload(by: 64 * 400 + 10)
                try expectEqual(model.workloadStart, Day.adding(400, to: "2026-12-28"))
                try expectEqual(model.workloadOffset, 10)
                model.scrollWorkload(by: -(64 * 800 + 20))
                try expectEqual(model.workloadStart, Day.adding(-401, to: "2026-12-28"))
                try expectEqual(model.workloadOffset, 54)
                model.showToday()
                try expectEqual(model.workloadOffset, 0)
                try expectEqual(AppModel.edgeSpeed(at: 500, edges: 200...900), 0)
                try expectEqual(AppModel.edgeSpeed(at: 200, edges: 200...900), -16)
                try expectEqual(AppModel.edgeSpeed(at: 870, edges: 200...900), 8)
                try expectEqual(AppModel.edgeSpeed(at: 2000, edges: 200...900), 16)
                model.beginBarDrag(ids[0])
                model.scrollAtEdge(4)
                try expect(model.edgeTimer != nil)
                model.scrollAtEdge(6)
                model.scrollWorkload(by: 64 * 10)
                model.shiftWorkload(10)
                try expect(model.workloadGroups().flatMap { $0.lanes.flatMap { $0 } }.contains { $0.id == ids[0] }, "the dragged bar stays")
                try expectEqual(model.endBarDrag(-640 + 70), 1)
                try expect(model.edgeTimer == nil && model.draggingBar == nil && model.dragScroll == 0)
                try expect(!model.workloadGroups().flatMap { $0.lanes.flatMap { $0 } }.contains { $0.id == ids[0] })
                var task = TaskItem(id: 5, title: "Far")
                task.startDate = "2027-03-01"
                task.dueDate = "2027-03-03"
                let kept = AppModel.bars([task], ["2027-01-01", "2027-01-02"], keep: 5).first
                try expect(kept?.first == 59 && kept?.last == 61)
                try expect(AppModel.bars([task], ["2027-01-01", "2027-01-02"]).isEmpty)
                let group = WorkloadGroup(id: "g", title: "", colorIndex: 0, lanes: [[kept!], [kept!]], days: [])
                try expectEqual(WorkloadLanes.placed(group).map(\.lane), [0, 1])
            }
        }

        test("Workload groups pack bars into lanes and follow the filters") {
            try UITests.withModel { model, ids in
                let groups = model.workloadGroups()
                try expectEqual(groups.map(\.title), ["To do", "In progress"])
                try expectEqual(groups[1].lanes.first?.first, WorkloadBar(task: model.task(ids[0]) ?? TaskItem(id: 0, title: ""), first: 9 + model.workloadPad, last: 10 + model.workloadPad))
                model.setGrouping(.none)
                try expectEqual(model.workloadGroups().map(\.id), ["all"])
                model.state.countCompleted = false
                model.setDates(ids[2], start: nil, due: UITests.today)
                try expect(!model.workloadTasks.contains { $0.id == ids[2] })
                let bars = [WorkloadBar(task: TaskItem(id: 1, title: "A"), first: 0, last: 3),
                            WorkloadBar(task: TaskItem(id: 2, title: "B"), first: 2, last: 4),
                            WorkloadBar(task: TaskItem(id: 3, title: "C"), first: 4, last: 5)]
                try expectEqual(AppModel.pack(bars).map { $0.map(\.id) }, [[1, 3], [2]])
                var pill = TaskItem(id: 5, title: "Pill")
                pill.dueDate = UITests.today
                let pills = [WorkloadBar(task: pill, first: 0, last: 0), WorkloadBar(task: TaskItem(id: 6, title: "N"), first: 1, last: 1)]
                try expectEqual(AppModel.pack(pills, pillDays: 3).count, 2)
                try expectEqual(AppModel.pack(pills).count, 1)
                try expectEqual(model.pillDays, 3)
                var early = TaskItem(id: 4, title: "Early")
                early.dueDate = "2020-01-01"
                try expect(AppModel.bars([early], model.workloadDates).isEmpty)
                try expect(AppModel.bars([early], []).isEmpty)
            }
        }

        test("Bars move by working days, resize at either end, and drop from the tray") {
            try UITests.withModel { model, ids in
                let before = model.task(ids[0])?.dueDate
                model.finishMove(ids[0], by: 1, toTray: false, snap: false)
                try expectEqual(model.task(ids[0])?.dueDate, before.flatMap { Day.adding(1, to: $0) })
                model.finishMove(ids[0], by: 0, toTray: true, snap: false)
                try expect(model.task(ids[0])?.dueDate == nil)
                model.setDates(ids[0], start: "2027-01-06", due: "2027-01-07")
                let settings = WorkSettings()
                var task = TaskItem(id: 1, title: "T")
                try expect(AppModel.shift(task, by: 1, snap: true, settings: settings).due == nil)
                task.startDate = "2027-01-07"
                task.dueDate = "2027-01-08"
                let snapped = AppModel.shift(task, by: 2, snap: true, settings: settings)
                try expect(snapped.start == "2027-01-11" && snapped.due == "2027-01-12")
                let free = AppModel.shift(task, by: 2, snap: false, settings: settings)
                try expect(free.start == "2027-01-09" && free.due == "2027-01-10")
                try expectEqual(AppModel.daysToWork(from: "2027-01-09", WorkSettings(workingDays: [])), 0)
                let wider = AppModel.resized(task, startEdge: false, by: 3)
                try expect(wider?.start == "2027-01-07" && wider?.due == "2027-01-11")
                let crossed = AppModel.resized(task, startEdge: true, by: 5)
                try expect(crossed?.start == "2027-01-08" && crossed?.due == "2027-01-08")
                try expect(AppModel.resized(TaskItem(id: 2, title: "U"), startEdge: true, by: 1) == nil)
                model.moveBar(ids[0], by: 1, snap: true)
                try expect(model.task(ids[0])?.startDate == "2027-01-07" && model.task(ids[0])?.dueDate == "2027-01-08")
                model.moveBar(ids[0], by: 0, snap: true)
                model.resizeBar(ids[0], startEdge: false, by: 1)
                try expectEqual(model.task(ids[0])?.dueDate, "2027-01-09")
                model.resizeBar(ids[0], startEdge: false, by: 0)
                try expect(!model.dropOnTimeline("2027-01-12"))
                _ = model.beginDrag(ids[3])
                try expect(model.dropOnTimeline("2027-01-12"))
                try expectEqual(model.task(ids[3])?.dueDate, "2027-01-12")
                _ = model.beginDrag(ids[3], fromDay: "2027-01-12")
                try expect(model.dropOnTimeline("2027-01-13"))
                try expectEqual(model.task(ids[3])?.dueDate, "2027-01-13")
                try expect(!model.dropOnUnscheduled())
                _ = model.beginDrag(ids[3])
                try expect(model.dropOnUnscheduled())
                try expect(model.task(ids[3])?.dueDate == nil)
            }
        }

        test("Settings edits keep capacity, working days and days off") {
            let settings = WorkSettings()
            try expectEqual(settings.with(capacity: "6,5").capacityHours, 6.5)
            try expectEqual(settings.with(capacity: "lots").capacityHours, 8)
            try expect(settings.toggling(7).workingDays.contains(7))
            try expect(!settings.toggling(2).workingDays.contains(2))
            let off = settings.adding(dayOff: " 2027-01-08 ")
            try expect(off.daysOff == ["2027-01-08"] && off.removing(dayOff: "2027-01-08").daysOff.isEmpty)
            try UITests.withModel { model, _ in
                model.saveSettings(settings.with(capacity: "6"))
                try expectEqual(model.settings.capacityHours, 6)
            }
        }
    }

    // MARK: - Keys

    static func runKeys(_ test: TestRunner) {
        test("Pasting lines into the new-task row adds a task per line, trimmed, in order") {
            try expectEqual(AppModel.titles(in: "  One \n\n\tTwo\r\nThree  "), ["One", "Two", "Three"])
            try UITests.withModel { model, _ in
                let waiting = model.columns().first { $0.title == "Waiting" }!
                model.startDraft(in: waiting, atTop: true)
                model.typeDraft("  First")
                try expectEqual(model.draft?.title, "  First")
                model.typeDraft("  First\n Second \n\nThird ")
                try expectEqual(model.draft?.title, "")
                try expect(model.draft?.atTop == true)
                let titles = model.columns().first { $0.title == "Waiting" }!.tasks.map(\.title)
                try expectEqual(Array(titles.prefix(3)), ["First", "Second", "Third"])
                model.typeDraft("   ")
                model.commitDraft(keepOpen: false)
                try expectEqual(model.columns().first { $0.title == "Waiting" }!.tasks.count, titles.count)
            }
        }

        test("Titles are one line") {
            try expectEqual(Store.oneLine("  Fix\nthe \r\n\n roof  "), "Fix the roof")
            var task = TaskItem(id: 1, title: "x")
            var changes = TaskChanges()
            changes.title = "Two\nlines"
            try Store.applyText(changes, to: &task)
            try expectEqual(task.title, "Two lines")
        }

        test("Task IDs in activity and comments link to their task") {
            let text = TaskLinks.linked("removed dependency: blocked by DD-2 and DD-15, not ADD-3")
            let links = text.runs.compactMap { run in run.link.map { (String(text[run.range].characters), $0) } }
            try expectEqual(links.map(\.0), ["DD-2", "DD-15"])
            try expectEqual(links.compactMap { TaskLinks.task(in: $0.1) }, [2, 15])
            try expect(TaskLinks.task(in: URL(string: "https://example.com/2")!) == nil)
            try expect(TaskLinks.linked("no ids").runs.allSatisfy { $0.link == nil })
            try expect(TextInput.popover(key: nil, main: nil) == nil)
        }

        test("Escape and the backdrop close Settings and the name prompt; keys don't reach tasks behind them") {
            try UITests.withModel { model, ids in
                try expect(!model.handle(.escapeInField), "with nothing open, Escape goes to the input")
                model.selectedID = ids[0]
                model.settingsOpen = true
                try expect(model.modalOpen)
                try expect(!model.handle(.shortcut(.delete)) && model.pendingDeleteID == nil, "Delete does nothing behind Settings")
                try expect(model.handle(.escapeInField) && !model.settingsOpen)
                try expectEqual(model.selectedID, ids[0])
                model.settingsOpen = true
                model.fieldSheet = FieldSheetRequest(field: nil)
                try expect(model.handle(.escape) && model.fieldSheet == nil && model.settingsOpen, "the field editor goes back first")
                try expect(model.handle(.escape) && !model.settingsOpen)
                model.namePrompt = .newSection
                model.closeAllModals()
                try expect(!model.modalOpen && model.namePrompt == nil)
                model.setSort("due")
                model.setSort("due")
                model.clearSort()
                try expect(model.isManualSort && model.state.ascending)
            }
        }

        test("Keys map to actions, and text fields keep everything but Escape") {
            try expectEqual(AppModel.keyAction(keyCode: 53, command: false, option: false, editing: true), .escapeInField)
            try expectEqual(AppModel.keyAction(keyCode: 53, command: false, option: false, editing: false), .escape)
            try expect(AppModel.keyAction(keyCode: 126, command: false, option: false, editing: true) == nil)
            try expectEqual(AppModel.keyAction(keyCode: 126, command: false, option: false, editing: false), .up)
            try expectEqual(AppModel.keyAction(keyCode: 125, command: false, option: true, editing: false), .moveDown)
            try expectEqual(AppModel.keyAction(keyCode: 36, command: true, option: false, editing: false), .complete)
            try expect(AppModel.keyAction(keyCode: 36, command: false, option: false, editing: false) == nil)
            try expect(AppModel.keyAction(keyCode: 51, command: false, option: false, editing: false) == nil, "Delete is a shortcut now")
            try expect(AppModel.keyAction(keyCode: 0, command: false, option: false, editing: false) == nil)
        }

        test("Search narrows every view to titles containing the text, ignoring case and accents; \"/\" focuses it") {
            try UITests.withModel { model, ids in
                model.state.completed = "all"
                _ = try model.store.updateTask(ids[1], { var c = TaskChanges(); c.description = "alpha in the description"; return c }())
                _ = try model.store.createTask(title: "Zażółć ALPHA", TaskChanges())
                model.reload()
                let all = model.visibleTasks.count
                model.search = "  alpha "
                try expectEqual(model.visibleTasks.map(\.title).sorted(), ["Alpha", "Zażółć ALPHA"]) // titles only, any case
                model.search = "zazolc"
                try expectEqual(model.visibleTasks.map(\.title), ["Zażółć ALPHA"]) // accents ignored
                model.search = "Alpha"
                model.state.countCompleted = true
                try expectEqual(model.workloadTasks.map(\.title).sorted(), ["Alpha", "Zażółć ALPHA"]) // the workload too
                model.setGrouping(.project)
                model.search = "alpha"
                try expectEqual(model.shownColumns().map(\.title), ["No project", "Work"]) // only sections with a match
                model.search = "bravo"
                try expectEqual(model.shownColumns().map(\.title), ["No project"])
                try expect(model.columns().count > 1, "adding still sees every section")
                model.search = ""
                try expectEqual(model.visibleTasks.count, all)
                try expectEqual(model.shownColumns().count, model.columns().count)
                let before = model.searchFocus
                try expect(model.handle(.shortcut(.search)) && model.searchFocus == before + 1, "\"/\" asks for the field")
                model.settingsOpen = true
                try expect(!model.handle(.shortcut(.search)), "not while Settings is open")
                model.settingsOpen = false
            }
        }

        test("Key actions select, move, complete, delete and escape") {
            try UITests.withModel { model, ids in
                model.setGrouping(.none)
                try expect(!model.perform(.complete))
                try expect(model.perform(.down))
                try expectEqual(model.selectedID, ids[0])
                try expect(model.perform(.down))
                try expectEqual(model.selectedID, ids[1])
                model.perform(.moveUp)
                try expectEqual(model.columns()[0].tasks.first?.id, ids[1])
                model.perform(.moveDown)
                model.perform(.up)
                model.perform(.complete)
                try expect(model.task(model.selectedID ?? 0)?.completed == true)
                model.perform(.shortcut(.delete))
                try expectEqual(model.pendingDeleteID, model.selectedID)
                try expect(model.perform(.escape) && model.pendingDeleteID == nil, "Esc closes the question first")
                model.startDraft(in: nil)
                try expect(model.perform(.escape) && model.draft == nil)
                try expect(model.perform(.escape) && model.selectedID == nil)
                try expect(!model.perform(.escape))
                model.mode = .workload
                try expect(model.perform(.up))
                model.projectFilter = "No such project"
                try expect(!model.moveSelection(1))
            }
        }

        test("Sort, column header and field type menus: icons, ticks and actions") {
            try UITests.withModel { model, _ in
                func titles(_ items: [MenuItem]) -> [String] { items.compactMap { if case .action(let t, _, _, _, _, _) = $0 { return t } else { return nil } } }
                func checked(_ items: [MenuItem]) -> [String] {
                    items.compactMap { if case .action(let t, _, let on, _, _, _) = $0, on { return t } else { return nil } }
                }
                func run(_ items: [MenuItem], _ title: String) {
                    items.forEach { if case .action(title, _, _, _, _, let go) = $0 { go() } }
                }
                try expectEqual(checked(model.sortItems), ["Manual"])
                run(model.sortItems, "Due date")
                try expectEqual(checked(model.sortItems), ["Due date"])
                run(model.sortItems, "Estimate")
                try expectEqual(model.state.sortKey, "field:Estimate")
                run(model.sortItems, "Manual")
                try expect(model.isManualSort && titles(model.sortItems).contains("Status"))

                let status = ListColumn(id: "field:Status", title: "Status", width: 100)
                try expectEqual(titles(model.columnItems(status)), ["Group by Status", "Sort by Status", "Hide column"])
                try expectEqual(titles(model.columnItems(ListColumn(id: "name", title: "Name", width: 100))), ["Sort by Name"])
                try expectEqual(titles(model.columnItems(ListColumn(id: "due", title: "Due date", width: 100))), ["Sort by Due date", "Hide column"])
                run(model.columnItems(status), "Group by Status")
                run(model.columnItems(status), "Sort by Status")
                run(model.columnItems(status), "Hide column")
                try expect(model.state.sortKey == "field:Status" && model.state.hiddenColumns.contains("field:Status"))

                var picked = FieldType.text
                let types = FieldSheet.typeItems(.date) { picked = $0 }
                try expectEqual(checked(types), ["Date"])
                run(types, "Number")
                try expectEqual(picked, .number)

                let menu = MenuState([.divider, .action("A", icon: .symbol("a.circle")) {}])
                menu.hover(0, true)
                menu.hover(1, false)
                try expect(menu.highlighted == nil)
                menu.hover(1, true)
                try expectEqual(menu.highlighted, 1)
            }
        }

        test("The board's Groups menu has no None") {
            try UITests.withModel { model, _ in
                func titles() -> [String] { model.groupingItems.compactMap { if case .action(let t, _, _, _, _, _) = $0 { return t } else { return nil } } }
                model.mode = .list
                try expect(titles().first == "None")
                model.mode = .board
                try expect(!titles().contains("None") && titles().first == "Project")
            }
        }

        test("Fields used in chosen projects: columns, cells, chips and the shown value") {
            try UITests.withModel { model, ids in
                model.saveField(original: nil, name: "Price", type: .number, options: [], colors: [], prefix: "£",
                                projects: ["Work"])
                model.setField(ids[0], "Price", "12")
                try expect(model.allListColumns.contains { $0.id == "field:Price" }, "every project: all columns")
                model.projectFilter = "Work"
                try expect(model.allListColumns.contains { $0.id == "field:Price" })
                model.createProject("Home")
                model.projectFilter = "Home"
                try expect(!model.allListColumns.contains { $0.id == "field:Price" }, "hidden where the project does not use it")
                model.projectFilter = nil
                let price = model.field("Price")
                let alpha = model.task(ids[0])!
                let bravo = model.task(ids[1])!
                try expectEqual(CellKind.of("field:Price", alpha, field: price), .edit(.text("Price")))
                try expectEqual(CellKind.of("field:Price", bravo, field: price), .stamp(""))
                try expectEqual(model.chip("field:Price", alpha)?.text, "£12")
                try expect(model.chip("field:Price", bravo) == nil)
                try expectEqual(AppModel.sectionTitle("12", price!), "£12")
                let row = TaskRowView(frame: .zero)
                row.show(task: alpha, model: model, columns: [], nameWidth: 340, editing: nil)
                try expectEqual(row.shownValue(.text("Price")), "£12")
                try expectEqual(row.shownValue(.title), "Alpha")
                row.show(task: bravo, model: model, columns: [], nameWidth: 340, editing: nil)
                try expectEqual(row.shownValue(.text("Price")), "")
                try expectEqual(FieldSheet.toggled(["A"], "B", true), ["A", "B"])
                try expectEqual(FieldSheet.toggled(["A", "B"], "B", false), ["A"])
            }
        }

        test("Single-key shortcuts: defaults, lookup, rebinding, saving, and what each does") {
            try UITests.withModel { model, ids in
                try expectEqual(model.shortcutAction(for: "j"), .next)
                try expectEqual(model.shortcutAction(for: "⌫"), .delete)
                try expect(model.shortcutAction(for: "") == nil && model.shortcutAction(for: "q") == nil)
                try expectEqual(Set(ShortcutAction.defaults.values).count, ShortcutAction.allCases.count) // no key twice
                try expect(ShortcutAction.allCases.allSatisfy { !$0.title.isEmpty && ShortcutAction.titles[$0] != nil })
                try expectEqual(ShortcutAction.display(" "), "Space")
                try expectEqual(ShortcutAction.display("c"), "c")
                // Keys by name: Delete and Forward Delete are one, Shift makes its own key, ⌘ ⌃ ⌥ are the menus'.
                try expectEqual(AppModel.keyName(keyCode: 117, characters: "", modifiers: []), "⌫")
                try expectEqual(AppModel.keyName(keyCode: 44, characters: "?", modifiers: .shift), "?")
                try expect(AppModel.keyName(keyCode: 8, characters: "c", modifiers: .command) == nil)
                try expect(AppModel.recordableKey(keyCode: 126, characters: "", modifiers: []) == nil, "arrows stay fixed")
                try expect(AppModel.recordableKey(keyCode: 36, characters: "\r", modifiers: []) == nil, "so does Return")
                try expectEqual(AppModel.recordableKey(keyCode: 49, characters: " ", modifiers: []), " ")
                // Rebinding takes the key from its old action, and is saved.
                model.setShortcut(.newTask, "j")
                try expectEqual(model.shortcutAction(for: "j"), .newTask)
                try expectEqual(model.shortcuts[.next], "")
                model.setShortcut(.next, "")
                let reloaded = AppModel(store: model.store, today: model.today)
                try expectEqual(reloaded.shortcuts[.newTask], "j")
                try expectEqual(reloaded.shortcuts[.next], "")
                try expect(model.record(.help, keyCode: 53, characters: "\u{1b}", modifiers: []), "Escape ends recording")
                try expect(!model.record(.help, keyCode: 126, characters: "", modifiers: []), "an arrow does not")
                try expect(model.record(.help, keyCode: 12, characters: "q", modifiers: []) && model.shortcuts[.help] == "q")
                model.resetShortcuts()
                try expectEqual(model.shortcuts, ShortcutAction.defaults)
                try expectEqual(AppModel.decodeShortcuts("not json"), ShortcutAction.defaults)
                try expectEqual(AppModel.decodeShortcuts("{\"search\":\"f\",\"gone\":\"z\"}")[.search], "f")
                // What they do.
                try expect(model.run(.newTask) && model.draft?.atTop == true)
                model.cancelDraft()
                try expect(!model.run(.complete) && !model.run(.dueDate), "needs a selected task")
                try expect(model.run(.next) && model.selectedID != nil)
                try expect(model.run(.previous))
                model.selectedID = ids[1]
                try expect(model.run(.complete) && model.task(ids[1])?.completed == true)
                try expect(model.run(.complete) && model.task(ids[1])?.completed == false)
                try expect(model.run(.delete) && model.pendingDeleteID == ids[1])
                model.pendingDeleteID = nil
                try expect(model.run(.rename) && model.editRequest(.title) > 0)
                let first = model.editRequest(.title)
                try expect(model.run(.rename) && model.editRequest(.title) == first + 1, "each press asks again")
                try expect(model.run(.dueDate) && model.editRequest(.due) > 0 && model.editRequest(.title) == 0)
                try expect(model.run(.project) && model.editRequest(.project) > 0)
                try expect(model.run(.comment) && model.editRequest(.comment) > 0)
                let board = NSPasteboard(name: NSPasteboard.Name("daydo-test-\(UUID().uuidString)"))
                model.copyID(ids[1], to: board)
                try expectEqual(board.string(forType: .string), TaskID.format(ids[1]))
                board.releaseGlobally()
                try expect(!model.run(.today), "today is for the workload")
                model.mode = .workload
                try expect(model.run(.today))
                try expect(model.run(.search))
                try expect(model.run(.help) && model.settingsOpen && model.settingsTab == "Shortcuts")
                try expect(!model.handle(.shortcut(.next)), "not behind Settings")
                model.settingsOpen = false
            }
        }
    }
}

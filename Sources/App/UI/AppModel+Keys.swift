import AppKit

/// Keys that work on the selected task while no text is being edited.
enum KeyAction: Equatable {
    case up, down, moveUp, moveDown, complete, escape
    /// A single key the user can choose in Settings › Shortcuts.
    case shortcut(ShortcutAction)
    /// Escape while typing: it closes an open Settings or name prompt; otherwise the input gets it (and puts its
    /// text back).
    case escapeInField
}

extension AppModel {
    /// The action of a key press, or nil to let the key through. `editing` is true while a text field has focus,
    /// where only Escape is ours.
    static func keyAction(keyCode: UInt16, command: Bool, option: Bool, editing: Bool) -> KeyAction? {
        if keyCode == 53 {
            return editing ? .escapeInField : .escape
        }
        guard !editing else { return nil }
        return arrowAction(keyCode, option: option) ?? otherAction(keyCode, command: command)
    }

    static func arrowAction(_ keyCode: UInt16, option: Bool) -> KeyAction? {
        [126: option ? KeyAction.moveUp : .up, 125: option ? .moveDown : .down][keyCode]
    }

    /// ⌘Return completes. Every other single key is a shortcut the user chooses (`shortcutAction(for:)`).
    static func otherAction(_ keyCode: UInt16, command: Bool) -> KeyAction? {
        keyCode == 36 && command ? .complete : nil
    }

    /// Runs a key's action, if it has one.
    /// While Settings or a name prompt is open, only Escape reaches the app (to close it); the task list behind
    /// must not move, complete or delete anything.
    func handle(_ action: KeyAction?) -> Bool {
        action.map { modalOpen && $0 != .escape && $0 != .escapeInField ? false : perform($0) } ?? false
    }

    /// Runs the action; false when there was nothing to do, so the key goes on to the window.
    @discardableResult
    func perform(_ action: KeyAction) -> Bool {
        switch action {
        case .up, .down: return moveSelection(action == .up ? -1 : 1)
        case .escape: return escape()
        case .escapeInField: return closeModal()
        case .shortcut(let shortcut): return run(shortcut)
        default: return withSelection { edit($0, action) }
        }
    }

    func focusSearch() -> Bool {
        searchFocus += 1
        return true
    }

    /// The actions on the selected task: move it, complete it, or ask to delete it.
    private func edit(_ id: Int64, _ action: KeyAction) {
        switch action {
        case .moveUp, .moveDown: nudge(id, by: action == .moveUp ? -1 : 1)
        default: toggleCompleted(id)
        }
    }

    func withSelection(_ body: (Int64) -> Void) -> Bool {
        guard let id = selectedID else { return false }
        body(id)
        return true
    }

    /// The task shown above or below the selected one, across sections; the first one when none is selected.
    func moveSelection(_ step: Int) -> Bool {
        let order = mode == .workload ? workloadGroups().flatMap { $0.lanes.flatMap { $0.map(\.id) } } : columns().flatMap { $0.tasks.map(\.id) }
        guard !order.isEmpty else { return false }
        let index = selectedID.flatMap(order.firstIndex) ?? (step > 0 ? -1 : order.count)
        selectedID = order[min(max(index + step, 0), order.count - 1)]
        return true
    }

    /// Escape closes the newest thing first: a draft, then the detail panel.
    func escape() -> Bool {
        if closeModal() {
            return true
        }
        if draft != nil {
            cancelDraft()
        } else {
            guard selectedID != nil else { return false }
            selectedID = nil
        }
        return true
    }

    /// Closes the top window inside the app: the field editor goes back to Settings; Settings or the name
    /// prompt closes. False when none is open.
    @discardableResult
    func closeModal() -> Bool {
        if fieldSheet != nil {
            fieldSheet = nil
            return true
        }
        guard settingsOpen || namePrompt != nil else { return false }
        closeAllModals()
        return true
    }

    /// A click on the dimmed backdrop closes everything.
    func closeAllModals() {
        fieldSheet = nil
        settingsOpen = false
        namePrompt = nil
    }

    var modalOpen: Bool {
        settingsOpen || namePrompt != nil
    }
}

/// The single-key shortcuts: each works while no text is being edited, and each key can be changed in
/// Settings › Shortcuts. The defaults follow Jira and Gmail (j/k to walk, c to create, / to search, ? for help).
enum ShortcutAction: String, CaseIterable, Codable {
    case newTask, search, next, previous, complete, delete, rename, dueDate, estimate, priority, status, project, comment, copyID,
         today, help

    static let defaults: [ShortcutAction: String] = [
        .newTask: "c", .search: "/", .next: "j", .previous: "k", .complete: "x", .delete: "⌫", .rename: "e", .dueDate: "d",
        .estimate: "h", .priority: "p", .status: "s", .project: "g", .comment: "m", .copyID: "y", .today: "t", .help: "?"
    ]

    static let titles: [ShortcutAction: String] = [
        .newTask: "New task", .search: "Search", .next: "Next task", .previous: "Previous task", .complete: "Complete or reopen",
        .delete: "Delete (asks first)", .rename: "Rename", .dueDate: "Due date", .estimate: "Estimate", .priority: "Priority",
        .status: "Status", .project: "Project", .comment: "Comment", .copyID: "Copy task ID", .today: "Workload: go to today",
        .help: "Show these shortcuts"
    ]

    var title: String {
        Self.titles[self] ?? rawValue
    }

    /// A key as it is shown: the space bar by name, everything else as typed.
    static func display(_ key: String) -> String {
        key == " " ? "Space" : key
    }
}

/// An editor in the task panel that a shortcut opens. `serial` changes on every request, so pressing the same key
/// twice opens it twice.
struct PanelEdit: Equatable {
    enum Kind: Equatable {
        case title, due, estimate, priority, field(String), project, comment
    }

    let kind: Kind
    let serial: Int
}

extension AppModel {
    static let shortcutsKey = "shortcuts"

    /// What each shortcut does; false when there was nothing to do, so the key goes on.
    static let shortcutRuns: [ShortcutAction: (AppModel) -> Bool] = [
        .newTask: { $0.startDraft(in: nil, atTop: true); return true },
        .search: { $0.focusSearch() },
        .next: { $0.moveSelection(1) },
        .previous: { $0.moveSelection(-1) },
        .complete: { model in model.withSelection { model.toggleCompleted($0) } },
        .delete: { model in model.withSelection { model.pendingDeleteID = $0 } },
        .rename: { $0.requestPanelEdit(.title) },
        .dueDate: { $0.requestPanelEdit(.due) },
        .estimate: { $0.requestPanelEdit(.estimate) },
        .priority: { $0.requestPanelEdit(.priority) },
        .status: { model in model.statusField.map { model.requestPanelEdit(.field($0)) } ?? false },
        .project: { $0.requestPanelEdit(.project) },
        .comment: { $0.requestPanelEdit(.comment) },
        .copyID: { model in model.withSelection { model.copyID($0) } },
        .today: { $0.goToToday() },
        .help: { $0.showShortcuts() }
    ]

    func run(_ shortcut: ShortcutAction) -> Bool {
        Self.shortcutRuns[shortcut]?(self) ?? false
    }

    /// The action bound to a key, if any.
    func shortcutAction(for key: String) -> ShortcutAction? {
        key.isEmpty ? nil : shortcuts.first { $0.value == key }?.key
    }

    /// Binds a key to an action; another action that had the key loses it. An empty key unbinds.
    func setShortcut(_ action: ShortcutAction, _ key: String) {
        var map = shortcuts
        for (other, bound) in map where !key.isEmpty && bound == key {
            map[other] = ""
        }
        map[action] = key
        shortcuts = map
        saveShortcuts()
    }

    func resetShortcuts() {
        shortcuts = ShortcutAction.defaults
        saveShortcuts()
    }

    func loadShortcuts() {
        shortcuts = Self.decodeShortcuts((try? store.setting(Self.shortcutsKey)) ?? nil)
    }

    func saveShortcuts() {
        let raw = Dictionary(uniqueKeysWithValues: shortcuts.map { ($0.key.rawValue, $0.value) })
        guard let data = try? JSONEncoder().encode(raw) else { return }
        attempt { try store.setSetting(Self.shortcutsKey, String(decoding: data, as: UTF8.self)) }
    }

    /// The saved keys over the defaults, so an action added later starts with its default key.
    static func decodeShortcuts(_ json: String?) -> [ShortcutAction: String] {
        guard let data = json?.data(using: .utf8), let raw = try? JSONDecoder().decode([String: String].self, from: data) else {
            return ShortcutAction.defaults
        }
        let saved = raw.compactMap { name, key in ShortcutAction(rawValue: name).map { ($0, key) } }
        return ShortcutAction.defaults.merging(saved) { $1 }
    }

    /// The name a key press is looked up by: Delete and Forward Delete are "⌫", everything else is the character
    /// typed (Shift included, so "?" and "C" are keys of their own). Nil with ⌘, ⌃ or ⌥ held: those are the menus'.
    static func keyName(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> String? {
        guard modifiers.intersection([.command, .control, .option]).isEmpty else { return nil }
        return [51, 117].contains(keyCode) ? "⌫" : characters
    }

    /// A key that can be recorded as a shortcut, or nil for keys the app keeps for itself: the arrows, Return,
    /// Tab, Escape and anything with ⌘, ⌃ or ⌥.
    static func recordableKey(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> String? {
        guard ![36, 48, 53, 76, 123, 124, 125, 126].contains(keyCode) else { return nil }
        return keyName(keyCode: keyCode, characters: characters, modifiers: modifiers).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A key pressed while recording `action`'s shortcut: Escape cancels, a usable key is saved; true when
    /// recording is over, false for keys the app keeps (arrows, Return, ⌘…).
    func record(_ action: ShortcutAction, keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard keyCode != 53 else { return true }
        let key = Self.recordableKey(keyCode: keyCode, characters: characters, modifiers: modifiers)
        key.map { setShortcut(action, $0) }
        return key != nil
    }

    /// Opens an editor in the task panel for the selected task.
    func requestPanelEdit(_ kind: PanelEdit.Kind) -> Bool {
        guard selectedID != nil else { return false }
        panelEdit = PanelEdit(kind: kind, serial: (panelEdit?.serial ?? 0) + 1)
        return true
    }

    /// The request an editor listens to: changes each time its shortcut is pressed, 0 otherwise.
    func editRequest(_ kind: PanelEdit.Kind) -> Int {
        panelEdit.map { $0.kind == kind ? $0.serial : 0 } ?? 0
    }

    /// "Status" when it is a select field, otherwise the first select field.
    var statusField: String? {
        (fields.first { $0.name == "Status" && $0.type == .select } ?? fields.first { $0.type == .select })?.name
    }

    func goToToday() -> Bool {
        guard mode == .workload else { return false }
        showToday()
        return true
    }

    func showShortcuts() -> Bool {
        settingsTab = "Shortcuts"
        settingsOpen = true
        return true
    }
}

import AppKit

/// Keys that work on the selected task while no text is being edited.
enum KeyAction: Equatable {
    case up, down, moveUp, moveDown, complete, delete, escape
    /// "/": puts the focus in the toolbar's search.
    case search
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

    /// ⌘Return completes; Delete and Forward Delete ask to delete; "/" searches.
    static func otherAction(_ keyCode: UInt16, command: Bool) -> KeyAction? {
        [36: command ? KeyAction.complete : nil, 51: .delete, 117: .delete, 44: command ? nil : .search][keyCode] ?? nil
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
        case .search: return focusSearch()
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
        case .complete: toggleCompleted(id)
        default: pendingDeleteID = id
        }
    }

    private func withSelection(_ body: (Int64) -> Void) -> Bool {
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

import Foundation

/// The top row's tabs: any number of named List, Board and Workload views, each with layouts saved per project.
/// A changed layout shows Save until it is saved into this view or into a new one (Save as new view…).
extension AppModel {
    /// The view on screen; the first one when its id is unknown.
    var currentView: SavedView {
        views.first { $0.id == viewID } ?? views[0]
    }

    /// The kind of the view on screen. Setting it shows the first view of that kind (the View menu, tests).
    var mode: ViewMode {
        get { currentView.kind }
        set {
            guard newValue != mode, let view = views.first(where: { $0.kind == newValue }) else { return }
            viewID = view.id
        }
    }

    /// True while the layout on screen has edits that are not saved.
    var hasUnsavedChanges: Bool {
        state != savedState
    }

    /// True when the view has edits in any project, for the dot on its tab.
    func isEdited(_ view: SavedView) -> Bool {
        (view.id == viewID && hasUnsavedChanges) || drafts.keys.contains { $0.hasSuffix("|" + view.id) }
    }

    /// The last view of its kind can never be removed.
    func canRemove(_ view: SavedView) -> Bool {
        views.filter { $0.kind == view.kind }.count > 1
    }

    func selectView(at index: Int) {
        guard views.indices.contains(index) else { return }
        viewID = views[index].id
    }

    func loadViews() {
        let saved = (try? store.setting("views")).flatMap { $0 }.flatMap { try? JSONDecoder().decode([SavedView].self, from: Data($0.utf8)) }
        // Names saved before the length limit are cut to it.
        views = Self.complete(saved ?? SavedView.defaults).map { SavedView(id: $0.id, name: SavedView.clip($0.name), kind: $0.kind) }
        if !views.contains(where: { $0.id == viewID }) {
            viewID = views[0].id
        }
    }

    /// Adds back a default view for a kind that has none, so every kind always has one.
    static func complete(_ views: [SavedView]) -> [SavedView] {
        views + SavedView.defaults.filter { kind in !views.contains { $0.kind == kind.kind } }
    }

    func saveViews() {
        guard let data = try? JSONEncoder().encode(views) else { return }
        attempt { try store.setSetting("views", String(decoding: data, as: UTF8.self)) }
    }

    // MARK: - Saving layouts

    /// Writes the edits into this view, for the project on screen.
    func saveView() {
        writeLayout(state, stateKey)
        drafts[stateKey] = nil
        loadState()
    }

    /// A new view with the layout on screen, right after this one; this view goes back to how it was saved.
    /// Its layout is saved for this project and for all projects, so other projects start from it too.
    func saveViewAsNew(_ name: String) {
        guard let name = nonEmpty(SavedView.clip(name)) else { return }
        let layout = state
        let view = SavedView(id: UUID().uuidString, name: name, kind: mode)
        drafts[stateKey] = nil
        writeLayout(layout, stateKey(for: view))
        if projectFilter != nil {
            writeLayout(layout, Self.stateKey(project: nil, view: view.id))
        }
        insert(view, after: viewID)
    }

    /// Unsaved edits made in a project follow it when it is renamed (`to`) and go when it is deleted (nil).
    func moveDrafts(of project: String, to newName: String?) {
        let prefix = "view:\(project)|"
        for (key, layout) in drafts where key.hasPrefix(prefix) && !key.dropFirst(prefix.count).contains("|") {
            drafts[key] = nil
            let view = String(key.dropFirst(prefix.count))
            newName.map { drafts[Self.stateKey(project: $0, view: view)] = layout }
        }
    }

    func stateKey(for view: SavedView) -> String {
        Self.stateKey(project: projectFilter, view: view.id)
    }

    // MARK: - Adding, renaming and removing views

    /// A new view of that kind with the default layout, at the end.
    func createView(_ kind: ViewMode, name: String) {
        guard let name = nonEmpty(SavedView.clip(name)) else { return }
        insert(SavedView(id: UUID().uuidString, name: name, kind: kind), after: views[views.count - 1].id)
    }

    func insert(_ view: SavedView, after id: String) {
        let index = views.firstIndex { $0.id == id }.map { $0 + 1 } ?? views.count
        views.insert(view, at: index)
        saveViews()
        viewID = view.id
    }

    func renameView(_ id: String, to name: String) {
        guard let name = nonEmpty(SavedView.clip(name)), let index = views.firstIndex(where: { $0.id == id }) else { return }
        views[index].name = name
        saveViews()
    }

    /// Moves a view one place left (-1) or right (+1); nothing past either end.
    func moveView(_ id: String, by step: Int) {
        guard let index = views.firstIndex(where: { $0.id == id }), views.indices.contains(index + step) else { return }
        views.swapAt(index, index + step)
        saveViews()
    }

    /// Drops a dragged tab on another: it takes that tab's place, which moves one step towards where the
    /// dragged one was (dropped on a tab to its right it goes after it, to its left before it).
    func dropView(on target: String) -> Bool {
        guard case .view(let id)? = takeDragged(), let from = views.firstIndex(where: { $0.id == id }),
              let to = views.firstIndex(where: { $0.id == target }) else { return false }
        views.insert(views.remove(at: from), at: to)
        saveViews()
        return true
    }

    /// Removes a view and every layout saved for it; never the last of its kind. When it is on screen, the
    /// first view of the same kind takes its place.
    func removeView(_ id: String) {
        guard let index = views.firstIndex(where: { $0.id == id }), canRemove(views[index]) else { return }
        let removed = views.remove(at: index)
        drafts = drafts.filter { !$0.key.hasSuffix("|" + id) }
        attempt { try store.deleteSettings(endingWith: "|" + id, prefix: "view:") }
        saveViews()
        if viewID == id {
            viewID = views.first { $0.kind == removed.kind }?.id ?? views[0].id
        }
    }
}

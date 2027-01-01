import SwiftUI

/// Creates a field or edits one: name, type, and for select fields the options with their colours and order.
struct FieldSheet: View {
    @EnvironmentObject var model: AppModel
    let original: CustomField?
    @State var name: String
    @State var type: FieldType
    @State var options: [OptionDraft]
    @State var prefix: String
    @State var suffix: String
    /// nil: every project.
    @State var projects: Set<String>?

    struct OptionDraft: Identifiable, Equatable {
        let id = UUID()
        var name: String
        var color: Int
    }

    init(field: CustomField?) {
        original = field
        _name = State(initialValue: field?.name ?? "")
        _type = State(initialValue: field?.type ?? .select)
        _options = State(initialValue: field.map { field in field.options.map { OptionDraft(name: $0, color: field.color(of: $0)) } }
                         ?? [OptionDraft(name: "", color: 0)])
        _prefix = State(initialValue: field?.prefix ?? "")
        _suffix = State(initialValue: field?.suffix ?? "")
        _projects = State(initialValue: field?.projects.map(Set.init))
    }

    static let types: [FieldType] = [.select, .date, .text, .number]
    static let typeNames: [FieldType: String] = [.select: "Single-select", .date: "Date", .text: "Text", .number: "Number"]
    static let typeIcons: [FieldType: String] = [.select: "chevron.down.circle", .date: "calendar", .text: "textformat", .number: "number"]

    /// The Type menu: every field type with its icon; the chosen one ticked.
    static func typeItems(_ chosen: FieldType, _ choose: @escaping (FieldType) -> Void) -> [MenuItem] {
        types.map { kind in .action(typeNames[kind] ?? "", icon: .symbol(kind.icon), checked: kind == chosen) { choose(kind) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "Add field" : "Edit field").font(.system(size: 16, weight: .semibold))
            TextInput(placeholder: "Field name", text: $name, autofocus: true)
            if original == nil {
                HStack {
                    Text("Type").foregroundColor(Theme.inkSoft)
                    DropMenu(items: { Self.typeItems(type) { type = $0 } }) {
                        HStack(spacing: 6) {
                            Label(Self.typeNames[type] ?? "", systemImage: Self.typeIcons[type] ?? "circle")
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundColor(Theme.inkSoft)
                        }
                    }
                    .buttonStyle(OutlineButtonStyle())
                    .fixedSize()
                }
            }
            if type == .select {
                optionEditor
            }
            if type == .number {
                HStack {
                    TextInput(placeholder: "Prefix, such as £ or $", text: $prefix)
                    TextInput(placeholder: "Suffix, such as zł or h", text: $suffix)
                }
                Text("Shown as \(prefix)12\(suffix). Add a space to keep it apart: “ zł” shows 12 zł.")
                    .font(.system(size: 11)).foregroundColor(Theme.inkSoft)
            }
            projectPicker
            HStack {
                if let field = original {
                    Button("Delete field…") {
                        model.confirmation = Confirmation(title: "Delete \(field.name)?", message: "Every task loses its \(field.name) value.",
                                                          action: "Delete") { model.deleteField(field.name); model.fieldSheet = nil }
                    }
                    .buttonStyle(ToolbarButtonStyle())
                    .foregroundColor(Theme.danger)
                }
                Spacer()
                Button("Cancel") { model.fieldSheet = nil }
                    .buttonStyle(OutlineButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13))
        .foregroundColor(Theme.ink)
        .padding(20)
        .frame(width: 400)
        .background(Theme.surface)
    }

    private var optionEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Options").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.inkSoft)
            ForEach($options) { $option in
                HStack(spacing: 6) {
                    DropMenu(items: { MenuItem.colorItems { option.color = $0 } }) {
                        Circle().fill(Theme.pastelInk(option.color)).frame(width: 12, height: 12)
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Colour")
                    TextInput(placeholder: "Option", text: $option.name)
                    IconButton(symbol: "arrow.up", help: "Move up") { options = Self.moved(options, option.id, by: -1) }
                    IconButton(symbol: "arrow.down", help: "Move down") { options = Self.moved(options, option.id, by: 1) }
                    IconButton(symbol: "minus.circle", help: "Remove option") { options.removeAll { $0.id == option.id } }
                }
            }
            Button {
                options.append(OptionDraft(name: "", color: Store.freshColor(after: options.map(\.color))))
            } label: {
                Label("Add option", systemImage: "plus")
            }
            .buttonStyle(ToolbarButtonStyle())
        }
    }

    /// "Use in": every project, or the ticked ones. A field is hidden, and cannot be set, in the others.
    private var projectPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Use in").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.inkSoft)
            Toggle("Every project", isOn: Binding(get: { projects == nil }, set: { projects = $0 ? nil : [] }))
            if let chosen = projects {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.projects.map(\.name), id: \.self) { name in
                            Toggle(name, isOn: Binding(get: { chosen.contains(name) }, set: { projects = Self.toggled(chosen, name, $0) }))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 18)
                }
                .frame(maxHeight: 140)
            }
        }
        .toggleStyle(CheckToggleStyle())
    }

    static func toggled(_ set: Set<String>, _ name: String, _ on: Bool) -> Set<String> {
        on ? set.union([name]) : set.subtracting([name])
    }

    static func moved(_ options: [OptionDraft], _ id: UUID, by step: Int) -> [OptionDraft] {
        guard let index = options.firstIndex(where: { $0.id == id }), options.indices.contains(index + step) else { return options }
        var result = options
        result.swapAt(index, index + step)
        return result
    }

    func save() {
        let kept = options.filter { nonEmpty($0.name) != nil }
        model.fieldSheet = nil
        model.saveField(original: original?.name, name: name, type: type, options: kept.map(\.name), colors: kept.map(\.color),
                        prefix: prefix, suffix: suffix, projects: projects.map { $0.sorted() })
    }
}

/// A prompt's white card with rounded corners and a soft shadow.
struct ModalCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: Color.black.opacity(0.18), radius: 24, y: 8)
    }
}

/// The app's own "are you sure": a trash mark, the question, what will happen, then Cancel (Esc) and the
/// action in red (Return).
struct ConfirmSheet: View {
    @EnvironmentObject var model: AppModel
    let asked: Confirmation

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Theme.danger)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Theme.dangerSoft))
                Text(asked.title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
            }
            Text(asked.message).foregroundColor(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: model.cancelConfirmation)
                    .buttonStyle(OutlineButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(asked.action, action: model.confirm)
                    .buttonStyle(PrimaryButtonStyle(fill: Theme.danger))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13))
        .foregroundColor(Theme.ink)
        .padding(20)
        .frame(width: 340)
        .background(Theme.surface)
    }
}

/// Asks for one name: a new project or section, or a new name for one.
struct NameSheet: View {
    @EnvironmentObject var model: AppModel
    let prompt: NamePrompt
    @State var text: String

    init(prompt: NamePrompt) {
        self.prompt = prompt
        _text = State(initialValue: prompt.limit(prompt.initial))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(prompt.title).font(.system(size: 16, weight: .semibold))
            TextInput(placeholder: "Name", text: $text, autofocus: true) { model.submit(prompt, text) }
                .onChange(of: text) { text = prompt.limit($0) }
            HStack {
                Spacer()
                Button("Cancel") { model.namePrompt = nil }
                    .buttonStyle(OutlineButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Save") { model.submit(prompt, text) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13))
        .foregroundColor(Theme.ink)
        .padding(20)
        .frame(width: 320)
        .background(Theme.surface)
    }
}

/// Every setting in one place, behind the cog or ⌘,: projects, fields and work capacity.
/// Editing a field opens its editor in place of the tabs.
/// Settings and the name prompt, drawn in the window over a dimmed backdrop rather than as system sheets: a
/// click on the backdrop closes them (a system sheet is a separate window, so such clicks never arrive), and
/// Escape closes them through AppModel.closeModal.
struct ModalLayer: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.modalOpen {
            ZStack {
                Color.black.opacity(0.22)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: model.backdropClicked)
                Group {
                    if let prompt = model.namePrompt {
                        ModalCard { NameSheet(prompt: prompt) }
                    } else if model.settingsOpen {
                        ModalCard { SettingsSheet() }
                    }
                }
                // Under a question, so Return and Esc reach only the question's buttons.
                .disabled(model.shownConfirmation != nil)
                if let asked = model.shownConfirmation {
                    if model.settingsOpen || model.namePrompt != nil {
                        // Over Settings: its own dimming, and a click on it cancels only the question.
                        Color.black.opacity(0.12).contentShape(Rectangle()).onTapGesture(perform: model.cancelConfirmation)
                    }
                    ModalCard { ConfirmSheet(asked: asked) }
                }
            }
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let request = model.fieldSheet {
                FieldSheet(field: request.field).id(request.id)
            } else {
                HStack {
                    Text("Settings").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button("Done") { model.settingsOpen = false }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
                SegmentedChoice(options: ["Projects", "Fields", "Capacity", "Shortcuts"].map { ($0, $0) }, selection: $model.settingsTab)
                Hairline()
                ScrollView {
                    Group {
                        switch model.settingsTab {
                        case "Fields": FieldSettings()
                        case "Capacity": CapacitySettings()
                        case "Shortcuts": ShortcutSettings()
                        default: ProjectSettings()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .font(.system(size: 13))
        .foregroundColor(Theme.ink)
        .toggleStyle(CheckToggleStyle())
        .padding(20)
        .frame(width: 520, height: 520, alignment: .top)
        .background(Theme.surface)
    }
}

/// Projects: colour, name (click to rename), open tasks and delete; then a new one.
struct ProjectSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.projects, id: \.name) { project in
                HStack(spacing: 8) {
                    DropMenu(items: { MenuItem.projectColorItems { model.setProjectColor(project.name, $0) } }) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.pastelInk(Theme.project(project.color))).frame(width: 12, height: 12)
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Colour")
                    InlineText(value: project.name) { model.renameProject(project.name, to: $0) }
                    Text("\(project.openTasks) open").foregroundColor(Theme.inkSoft)
                    IconButton(symbol: "trash", help: "Delete project") {
                        model.confirmation = Confirmation(title: "Delete \(project.name)?", message: "Its tasks stay, without a project.",
                                                          action: "Delete") { model.deleteProject(project.name) }
                    }
                }
                .frame(height: 30)
                Hairline()
            }
            if model.projects.isEmpty {
                Text("No projects yet.").foregroundColor(Theme.inkSoft)
            }
            HStack {
                TextInput(placeholder: "New project", text: $name, submit: add)
                Button("Add project", action: add).buttonStyle(OutlineButtonStyle()).disabled(nonEmpty(name) == nil)
            }
            .padding(.top, 8)
        }
    }

    func add() {
        guard nonEmpty(name) != nil else { return }
        model.createProject(name)
        name = ""
    }
}

/// Fields: each one's type and an Edit button, then a new one.
struct FieldSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.fields, id: \.name) { field in
                HStack(spacing: 8) {
                    Image(systemName: field.type.icon).foregroundColor(Theme.inkSoft).frame(width: 18)
                    Text(field.name)
                    Text(FieldSheet.typeNames[field.type] ?? "").foregroundColor(Theme.inkSoft)
                    Spacer()
                    Button("Edit…") { model.fieldSheet = FieldSheetRequest(field: field) }.buttonStyle(ToolbarButtonStyle())
                }
                .frame(height: 30)
                Hairline()
            }
            Button { model.fieldSheet = FieldSheetRequest(field: nil) } label: { Label("Add field", systemImage: "plus") }
                .buttonStyle(OutlineButtonStyle())
                .padding(.top, 8)
        }
    }
}

/// Work capacity: hours per working day, the working days, and days off. The workload measures against these.
struct CapacitySettings: View {
    @EnvironmentObject var model: AppModel
    @State private var dayOff = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hours per working day")
                InlineText(value: Format.number(model.settings.capacityHours), alignment: .trailing) { text in
                    model.saveSettings(model.settings.with(capacity: text))
                }
                .frame(width: 44)
                .modifier(InputFrame(boxed: true, focused: false))
            }
            HStack {
                Text("Hours come from")
                DropMenu(items: hoursChoices) {
                    HStack(spacing: 6) {
                        Text(model.settings.hoursField ?? "None")
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundColor(Theme.inkSoft)
                    }
                }
                .buttonStyle(OutlineButtonStyle())
                .fixedSize()
            }
            Text("The workload adds up this number field for each task. Add a number field in Fields to pick it here.")
                .font(.system(size: 11)).foregroundColor(Theme.inkSoft)
            Text("Working days").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 2) {
                ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { weekday in
                    Toggle(WorkSettings.weekdayNames[weekday - 1].capitalized,
                           isOn: Binding(get: { model.settings.workingDays.contains(weekday) },
                                         set: { _ in model.saveSettings(model.settings.toggling(weekday)) }))
                        .toggleStyle(TabToggleStyle())
                }
            }
            Text("Days off").font(.system(size: 12, weight: .semibold))
            ForEach(model.settings.daysOff.sorted(), id: \.self) { day in
                HStack {
                    Text(Format.longDate(day))
                    Spacer()
                    IconButton(symbol: "minus.circle", help: "Remove") { model.saveSettings(model.settings.removing(dayOff: day)) }
                }
            }
            HStack {
                // Return adds it and the cursor stays, ready for the next date.
                TextInput(placeholder: "DD.MM.YYYY", text: $dayOff, submit: addDayOff)
                Button("Add day off", action: addDayOff)
                    .buttonStyle(OutlineButtonStyle())
            }
        }
    }

    /// "None", then every number field.
    func hoursChoices() -> [MenuItem] {
        [.action("None", icon: .symbol("circle.slash"), checked: model.settings.hoursField == nil) { model.saveSettings(model.settings.with(hoursField: nil)) }]
            + model.fields.filter { $0.type == .number }.map { field in
                .action(field.name, icon: .symbol("number"), checked: model.settings.hoursField == field.name) {
                    model.saveSettings(model.settings.with(hoursField: field.name))
                }
            }
    }

    func addDayOff() {
        guard let day = Format.parseDay(dayOff) else { return }
        model.saveSettings(model.settings.adding(dayOff: day))
        dayOff = ""
    }
}

/// Settings › Shortcuts: every single-key shortcut with its key. Click a key, then press the new one (Escape
/// cancels); a key another action had moves here. The fixed keys are listed below.
struct ShortcutSettings: View {
    @EnvironmentObject var model: AppModel
    @State private var recording: ShortcutAction?

    static let fixed = "Always: ↑ ↓ select · ⌥↑ ⌥↓ move (manual order) · ⌘Return complete · Esc close · ⌘N new task · "
        + "⌘1 ⌘2 ⌘3 views · ⇧⌘H completed · ⌘, settings"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Single keys that work while you are not typing. Click a key to change it.")
                .foregroundColor(Theme.inkSoft)
                .padding(.bottom, 8)
            ForEach(ShortcutAction.allCases, id: \.self, content: row)
            HStack {
                Spacer()
                Button("Reset to defaults") { model.resetShortcuts() }.buttonStyle(OutlineButtonStyle())
            }
            .padding(.top, 12)
            Text(Self.fixed).font(.system(size: 11)).foregroundColor(Theme.inkSoft).padding(.top, 12)
        }
    }

    func row(_ action: ShortcutAction) -> some View {
        let key = model.shortcuts[action] ?? ""
        return HStack {
            Text(action.title)
            Spacer()
            ShortcutKeyButton(key: key, recording: recording == action,
                              start: { recording = action }, caught: { caught($0, for: action) })
            IconButton(symbol: "xmark", help: "Remove this shortcut") { model.setShortcut(action, "") }
                .opacity(key.isEmpty ? 0 : 1)
        }
        .frame(height: 32)
        .overlay(Hairline(), alignment: .bottom)
    }

    /// Escape stops recording; a usable key is saved; any other key (arrows, Return, ⌘…) beeps and waits.
    func caught(_ event: NSEvent, for action: ShortcutAction) {
        if model.record(action, keyCode: event.keyCode, characters: event.characters, modifiers: event.modifierFlags) {
            recording = nil
        } else {
            NSSound.beep()
        }
    }
}

/// A shortcut's key as a key cap; while recording it asks for a key and takes the keyboard.
struct ShortcutKeyButton: View {
    let key: String
    let recording: Bool
    let start: () -> Void
    let caught: (NSEvent) -> Void

    var body: some View {
        Button(action: start) {
            if recording {
                cap("Press a key…", design: .default, ink: Theme.accentInk, fill: Theme.accentSoft, edge: Theme.accent)
            } else {
                cap(key.isEmpty ? "–" : ShortcutAction.display(key), design: .monospaced, ink: Theme.badgeInk, fill: Theme.badge,
                    edge: .clear)
            }
        }
        .buttonStyle(ClickableButtonStyle())
        .background(recording ? KeyCatcher(caught: caught) : nil)
        .help(recording ? "Press the new key · Esc cancels" : "Click to change")
    }

    func cap(_ text: String, design: Font.Design, ink: Color, fill: Color, edge: Color) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: design))
            .foregroundColor(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(minWidth: 28)
            .background(RoundedRectangle(cornerRadius: 5).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(edge))
    }
}

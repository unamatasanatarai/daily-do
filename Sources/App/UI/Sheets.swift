import SwiftUI

/// Creates a field or edits one: name, type, and for select fields the options with their colours and order.
struct FieldSheet: View {
    @EnvironmentObject var model: AppModel
    let original: CustomField?
    @State var name: String
    @State var type: FieldType
    @State var options: [OptionDraft]
    @State private var confirmDelete = false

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
    }

    static let types: [FieldType] = [.select, .date, .text, .number]
    static let typeNames: [FieldType: String] = [.select: "Single-select", .date: "Date", .text: "Text", .number: "Number"]
    static let typeIcons: [FieldType: String] = [.select: "chevron.down.circle", .date: "calendar", .text: "textformat", .number: "number"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "Add field" : "Edit field").font(.system(size: 16, weight: .semibold))
            TextInput(placeholder: "Field name", text: $name, autofocus: true)
            if original == nil {
                HStack {
                    Text("Type").foregroundColor(Theme.inkSoft)
                    DropMenu(items: { Self.types.map { kind in .action(Self.typeNames[kind] ?? "", checked: kind == type) { type = kind } } }) {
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
            HStack {
                if let field = original {
                    Button("Delete field…") { confirmDelete = true }
                        .buttonStyle(ToolbarButtonStyle())
                        .foregroundColor(Theme.danger)
                        .alert("Delete \(field.name)?", isPresented: $confirmDelete) {
                            Button("Delete", role: .destructive) { model.deleteField(field.name); model.fieldSheet = nil }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Every task loses its \(field.name) value.")
                        }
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

    static func moved(_ options: [OptionDraft], _ id: UUID, by step: Int) -> [OptionDraft] {
        guard let index = options.firstIndex(where: { $0.id == id }), options.indices.contains(index + step) else { return options }
        var result = options
        result.swapAt(index, index + step)
        return result
    }

    func save() {
        let kept = options.filter { nonEmpty($0.name) != nil }
        model.fieldSheet = nil
        model.saveField(original: original?.name, name: name, type: type, options: kept.map(\.name), colors: kept.map(\.color))
    }
}

/// Asks for one name: a new project or section, or a new name for one.
struct NameSheet: View {
    @EnvironmentObject var model: AppModel
    let prompt: NamePrompt
    @State var text: String

    init(prompt: NamePrompt) {
        self.prompt = prompt
        _text = State(initialValue: prompt.initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(prompt.title).font(.system(size: 16, weight: .semibold))
            TextInput(placeholder: "Name", text: $text, autofocus: true) { model.submit(prompt, text) }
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
                    .onTapGesture(perform: model.closeAllModals)
                Group {
                    if let prompt = model.namePrompt {
                        NameSheet(prompt: prompt)
                    } else {
                        SettingsSheet()
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: Color.black.opacity(0.18), radius: 24, y: 8)
            }
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var tab = "Projects"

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
                SegmentedChoice(options: ["Projects", "Fields", "Capacity"].map { ($0, $0) }, selection: $tab)
                Hairline()
                ScrollView {
                    Group {
                        switch tab {
                        case "Fields": FieldSettings()
                        case "Capacity": CapacitySettings()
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
    @State private var deleting: String?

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
                    IconButton(symbol: "trash", help: "Delete project") { deleting = project.name }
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
        .alert("Delete \(deleting ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { deleting.map(model.deleteProject) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its tasks stay, without a project.")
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
                    Image(systemName: FieldSheet.typeIcons[field.type] ?? "circle").foregroundColor(Theme.inkSoft).frame(width: 18)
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

    func addDayOff() {
        guard let day = Format.parseDay(dayOff) else { return }
        model.saveSettings(model.settings.adding(dayOff: day))
        dayOff = ""
    }
}

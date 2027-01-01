import AppKit
import SwiftUI

// Every control the user types into, clicks or picks from lives here, so it looks the same wherever it appears.
// Views never use a bare TextField, TextEditor, Menu, Picker or system toggle style: those draw with the system
// accent colour and AppKit bezels, which ignore the wireframe palette.

// MARK: - Buttons

/// A quiet button: icon and text, with a soft background on hover, lavender when active.
/// Tabs, toolbar buttons and menu rows all use it.
/// `bare` leaves the lavender fill to a pill around it, as in "Groups: Status ×".
/// A plain button that shows the pointing hand while hovered. Every clickable thing in the app uses it or one of
/// the styles below, which all do the same.
struct ClickableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .pointingHand()
    }
}

extension View {
    /// The pointing-hand cursor while the pointer is over this view.
    func pointingHand() -> some View {
        onHover(perform: Theme.handCursor)
    }
}

struct ToolbarButtonStyle: ButtonStyle {
    var active = false
    var bare = false

    func makeBody(configuration: Configuration) -> some View {
        ToolbarLabel(label: configuration.label, active: active, bare: bare, pressed: configuration.isPressed)
            .pointingHand()
    }
}

/// A toolbar control that, while it is in effect, turns into one tinted pill with its own "×" to switch it off:
/// "Filter: 2 ×", "Sort: Due date ↑ ×", "Groups: Priority ×".
struct ClearablePill<Content: View>: View {
    let active: Bool
    let clearHelp: String
    let clear: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            content.buttonStyle(ToolbarButtonStyle(active: active, bare: true))
            if active, let clear = clear {
                Button(action: clear) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(ToolbarButtonStyle(active: true, bare: true))
                    .help(clearHelp)
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(active ? Theme.accentSoft : Color.clear))
        .fixedSize()
    }
}

struct ToolbarLabel<Label: View>: View {
    let label: Label
    let active: Bool
    var bare = false
    let pressed: Bool
    @State private var hovering = false

    var body: some View {
        label
            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
            .foregroundColor(active ? Theme.accentInk : Theme.ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Self.fill(active: active && !bare, hovering: hovering)))
            .opacity(pressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }

    static func fill(active: Bool, hovering: Bool) -> Color {
        active ? Theme.accentSoft : (hovering ? Theme.hover : Color.clear)
    }
}

/// The outlined button: "+ Add task", Cancel, Mark complete. `filled` tints it mint, as a completed task's button.
struct OutlineButtonStyle: ButtonStyle {
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(filled ? Theme.pastelInk(1) : Theme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(filled ? Theme.pastel(1) : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(filled ? Theme.pastelInk(1) : Theme.border))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .pointingHand()
    }
}

/// A filled accent button, such as Save.
struct PrimaryButtonStyle: ButtonStyle {
    /// Accent by default; `Theme.danger` for a button that deletes.
    var fill = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .pointingHand()
    }
}

/// A grey 24-point icon: close, clear, ⋯ menus, arrows.
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundColor(Theme.inkSoft)
            .frame(width: 24, height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? Theme.hover : Color.clear))
            .contentShape(Rectangle())
            .pointingHand()
    }
}

/// A grey icon-only button. With `confirms`, a click morphs the icon into a green tick for a second
/// (a copy has nothing else to show that it worked), then back.
struct IconButton: View {
    let symbol: String
    let help: String
    var confirms = false
    let action: () -> Void
    @State private var done = false

    var body: some View {
        Button(action: click) {
            ZStack {
                Image(systemName: symbol).opacity(done ? 0 : 1).scaleEffect(done ? 0.5 : 1)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.success)
                    .opacity(done ? 1 : 0).scaleEffect(done ? 1 : 0.5)
            }
        }
        .buttonStyle(IconButtonStyle())
        .help(help)
    }

    func click() {
        action()
        guard confirms else { return }
        withAnimation(.easeOut(duration: 0.18)) { done = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            withAnimation(.easeIn(duration: 0.18)) { done = false }
        }
    }
}

/// Says that the toolbar is short of room, so its buttons show icons only.
struct CompactToolbarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var compactToolbar: Bool {
        get { self[CompactToolbarKey.self] }
        set { self[CompactToolbarKey.self] = newValue }
    }
}

/// A toolbar button's icon and words; just the icon when the toolbar is compact.
struct ToolLabel: View {
    let title: String
    let icon: String
    @Environment(\.compactToolbar) private var compact

    var body: some View {
        if compact {
            Image(systemName: icon)
        } else {
            Label(title, systemImage: icon).lineLimit(1)
        }
    }
}

// MARK: - Choices

/// A row of tabs, one of which is chosen: the view tabs, Comments / All activity, Hide / Last 7 days / All.
struct SegmentedChoice<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                Button(options[index].title) { selection = options[index].value }
                    .buttonStyle(ToolbarButtonStyle(active: selection == options[index].value))
            }
        }
    }
}

/// A square check box in the palette: lavender when on.
struct CheckToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                CheckBox(on: configuration.isOn)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ClickableButtonStyle())
    }
}

struct CheckBox: View {
    let on: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(on ? Theme.accent : Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? Theme.accent : Theme.circle))
            .overlay(Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundColor(.white).opacity(on ? 1 : 0))
            .frame(width: 14, height: 14)
    }
}

/// A toggle drawn as a tab: lavender when on. Used for the working days.
struct TabToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(ToolbarButtonStyle(active: configuration.isOn))
    }
}

/// A row of the seven palette colours to choose from.
struct ColorSwatches: View {
    let selected: Int
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<7, id: \.self) { index in
                Button { choose(index) } label: {
                    Circle().fill(Theme.pastel(index))
                        .overlay(Circle().stroke(Theme.pastelInk(index), lineWidth: index == selected ? 2 : 0.5))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(ClickableButtonStyle())
            }
        }
    }
}

// MARK: - Text

/// The frame every text input shares: white, a grey hairline, lavender while focused. `boxed: false` leaves the
/// text bare, for titles and table cells that already sit inside a frame.
struct InputFrame: ViewModifier {
    let boxed: Bool
    let focused: Bool

    func body(content: Content) -> some View {
        if boxed {
            content
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(focused ? Theme.accent : Theme.border))
        } else {
            content
        }
    }
}

/// A one-line text input. Return submits, Escape cancels, and `focusChanged` hears when it gains or loses focus.
/// Every text input behaves the same: Return submits, leaving it (a click anywhere else, see `FocusOut`) is the
/// same as Return wherever the owner saves on `focusChanged(false)`, and Escape cancels: it runs `cancel` when
/// given, otherwise it puts back the text from when editing began and leaves the input, so nothing is saved.
struct TextInput: View {
    let placeholder: String
    @Binding var text: String
    var boxed = true
    var autofocus = false
    var submit: () -> Void = {}
    var cancel: (() -> Void)?
    var focusChanged: (Bool) -> Void = { _ in }
    /// An SF Symbol shown before the text, such as the search's magnifier.
    var icon: String?
    /// Each change takes the focus (the "/" shortcut for search).
    var focusRequest = 0
    @FocusState private var focused: Bool
    @State private var original = ""

    var body: some View {
        HStack(spacing: 6) {
            if let icon = icon {
                Image(systemName: icon).font(.system(size: 11)).foregroundColor(Theme.inkSoft)
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand(perform: escape)
        }
        .onChange(of: focused) { now in
            if now { original = text }
            focusChanged(now)
        }
        .onChange(of: focusRequest) { _ in focused = true }
        .onAppear(perform: focusIfAsked)
        .modifier(InputFrame(boxed: boxed, focused: focused))
    }

    func focusIfAsked() {
        guard autofocus else { return }
        DispatchQueue.main.async { focused = true }
    }

    func escape() {
        cancel.map { $0() } ?? revert()
    }

    func revert() {
        let unchanged = text == original
        text = original
        focused = false
        if unchanged {
            Self.closePopover()
        }
    }

    /// Escape with nothing to put back closes the popover the input is in, as Escape does in any popover. The main
    /// window's own windows (Settings, the name prompt) are closed by the app's key handling instead.
    static func closePopover() {
        popover(key: NSApp.keyWindow, main: NSApp.mainWindow).map { window in
            DispatchQueue.main.async { window.firstResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: nil) }
        }
    }

    /// The key window when it is a popover (any window but the main one).
    static func popover(key: NSWindow?, main: NSWindow?) -> NSWindow? {
        key.flatMap { $0 === main ? nil : $0 }
    }
}

/// A multi-line formatted text input (Markdown, see `RichTextView`) in the same frame as `TextInput`, with a grey
/// placeholder.
struct TextArea: View {
    let placeholder: String
    @Binding var text: String
    var height: CGFloat = 60
    var autofocus = false
    /// Each change above 0 takes the focus (a keyboard shortcut).
    var focusRequest = 0
    var focusChanged: (Bool) -> Void = { _ in }
    @State private var focused = false
    @Environment(\.openURL) private var openURL
    @StateObject private var toolbar = FormatToolbarState()

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextAreaField(text: $text, autofocus: autofocus, focusRequest: focusRequest, rich: true, openURL: { openURL($0) },
                          toolbar: toolbar) {
                focused = $0
                focusChanged($0)
            }
            if text.isEmpty {
                Text(placeholder).foregroundColor(Theme.inkFaint).allowsHitTesting(false)
            }
        }
        .font(.system(size: 13))
        .frame(height: height)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
        // While editing, the toolbar sits above the text, over what is there, so the text never moves; one outline
        // takes in both.
        .overlay(toolbar.editing ? toolbarRow : nil, alignment: .top)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(focused ? Theme.accent : Theme.border)
            .padding(.top, toolbar.editing ? -Self.toolbarHeight : 0))
    }

    private var toolbarRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            FormatToolbar(state: toolbar).fixedSize()
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            Hairline()
        }
        .frame(height: Self.toolbarHeight)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
        .offset(y: -Self.toolbarHeight)
    }

    static let toolbarHeight: CGFloat = 30
}

/// A one-line value (a task title) that wraps as it is typed and grows to fit, in the given font. Return saves and
/// leaves it, line breaks never go in (pasted ones become spaces), Escape puts the old text back.
struct WrappingInput: View {
    let placeholder: String
    @Binding var text: String
    var size: CGFloat = 13
    var weight = NSFont.Weight.regular
    var autofocus = false
    /// Each change above 0 takes the focus (a keyboard shortcut).
    var focusRequest = 0
    var submit: () -> Void = {}
    var focusChanged: (Bool) -> Void = { _ in }

    var body: some View {
        // The hidden copy of the text gives the height; the text view on top wraps at the same width.
        Text(text.isEmpty ? placeholder : text + " ")
            .font(.system(size: size, weight: Font.Weight(weight)))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(0)
            .overlay(
                ZStack(alignment: .topLeading) {
                    TextAreaField(text: $text, autofocus: autofocus, focusRequest: focusRequest, font: .systemFont(ofSize: size, weight: weight), singleLine: true,
                                  submit: submit, focusChanged: focusChanged)
                    if text.isEmpty {
                        Text(placeholder).font(.system(size: size, weight: Font.Weight(weight))).foregroundColor(Theme.inkFaint)
                            .allowsHitTesting(false)
                    }
                }
            )
    }
}

extension Font.Weight {
    init(_ weight: NSFont.Weight) {
        self = [NSFont.Weight.semibold: Font.Weight.semibold, .bold: .bold, .medium: .medium][weight] ?? .regular
    }
}

/// The AppKit text view behind `TextArea`: no background of its own and palette text colours, so it never turns
/// dark with the system appearance the way SwiftUI's TextEditor does.
struct TextAreaField: NSViewRepresentable {
    @Binding var text: String
    var autofocus = false
    /// Each change above 0 takes the focus; the value it was made with does not.
    var focusRequest = 0
    var font = NSFont.systemFont(ofSize: 13)
    /// Return submits instead of starting a new line, and pasted line breaks become spaces.
    var singleLine = false
    var submit: () -> Void = {}
    /// Formatted text (`RichTextView`), held as Markdown.
    var rich = false
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var toolbar: FormatToolbarState?
    let focusChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(text: $text, focusChanged: focusChanged)
        coordinator.openURL = openURL
        coordinator.singleLine = singleLine
        coordinator.submit = submit
        coordinator.focusRequest = focusRequest
        return coordinator
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = rich ? RichTextView.scrollable() : NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = !singleLine
        let view = Self.textView(of: scroll, font: font)
        view.delegate = context.coordinator
        Self.sync(view, to: text)
        (view as? RichTextView)?.toggled = { [coordinator = context.coordinator] markdown in coordinator.save(markdown) }
        (view as? RichTextView)?.toolbar = toolbar
        toolbar?.view = view as? RichTextView
        (view as? RichTextView)?.openLink = { [coordinator = context.coordinator, weak view] url in view.map { coordinator.open(url, from: $0) } }
        if autofocus {
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.focusChanged = focusChanged
        context.coordinator.submit = submit
        context.coordinator.openURL = openURL
        let view = Self.textView(of: scroll, font: font)
        Self.sync(view, to: text)
        if focusRequest > 0, focusRequest != context.coordinator.focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    /// The scroll view's text view, styled for the palette.
    static func textView(of scroll: NSScrollView, font: NSFont = .systemFont(ofSize: 13)) -> NSTextView {
        let view = scroll.documentView as! NSTextView
        view.drawsBackground = false
        view.isRichText = view is RichTextView
        view.allowsUndo = true
        if !view.isRichText {
            // The formatted view sets its own fonts and colours.
            view.font = font
            view.textColor = NSColor(Theme.ink)
        }
        view.insertionPointColor = NSColor(Theme.ink)
        view.selectedTextAttributes = [.backgroundColor: NSColor(Theme.accentSoft)]
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        return view
    }

    /// Puts outside changes into the view without disturbing the text being typed.
    static func sync(_ view: NSTextView, to text: String) {
        if let rich = view as? RichTextView {
            rich.load(text)
        } else if view.string != text {
            view.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var focusChanged: (Bool) -> Void
        var singleLine = false
        var submit: () -> Void = {}
        var openURL: (URL) -> Void = { _ in }
        /// The last focus request acted on.
        var focusRequest = 0

        init(text: Binding<String>, focusChanged: @escaping (Bool) -> Void) {
            self.text = text
            self.focusChanged = focusChanged
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            if singleLine, view.string.rangeOfCharacter(from: .newlines) != nil {
                view.string = Self.oneLine(view.string)
            }
            text.wrappedValue = (view as? RichTextView)?.currentMarkdown ?? view.string
        }

        /// A checkbox ticked outside editing: the text changes and is saved as if the input was left.
        func save(_ markdown: String) {
            text.wrappedValue = markdown
            focusChanged(false)
        }

        func textView(_ view: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool {
            guard let url = link as? URL else { return false }
            open(url, from: view)
            return true
        }

        /// Saves first: a task link changes the task on screen, and the text belongs to this one.
        func open(_ url: URL, from view: NSTextView) {
            view.window?.makeFirstResponder(nil)
            openURL(url)
        }

        /// Line breaks as single spaces (a pasted list in a one-line input).
        static func oneLine(_ text: String) -> String {
            text.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ")
        }

        /// The text when editing began, put back by Escape.
        var original = ""

        func textDidBeginEditing(_ notification: Notification) {
            original = text.wrappedValue
            focusChanged(true)
        }

        /// Escape puts back the text from when editing began and leaves the input, so nothing is saved.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            if singleLine, selector == #selector(NSResponder.insertNewline(_:)) {
                submit()
                view.window?.makeFirstResponder(nil)
                return true
            }
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            TextAreaField.sync(view, to: original)
            text.wrappedValue = original
            view.window?.makeFirstResponder(nil)
            return true
        }

        func textDidEndEditing(_ notification: Notification) {
            focusChanged(false)
        }
    }
}

extension NSView {
    /// True when this view (or one inside it) is what a click at the event's point would reach. Tracking areas
    /// follow the visible rect, which views drawn on top (the task panel over the list) do not clip.
    func isTopmost(at event: NSEvent) -> Bool {
        isTopmost(inWindow: event.locationInWindow)
    }

    func isTopmost(inWindow point: NSPoint) -> Bool {
        guard let content = window?.contentView else { return true }
        return content.hitTest(point)?.isDescendant(of: self) ?? false
    }
}

/// A view a click on which leaves the text being edited in editing (a formatting toolbar).
protocol KeepsTextFocus: NSView {}

/// Ends text editing when the user clicks outside the input being edited, so a click on empty space counts as
/// leaving it (macOS keeps the focus there otherwise). Installed once for the whole app.
enum FocusOut {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            if let window = event.window { endEditing(in: window, at: event.locationInWindow) }
            return event
        }
    }

    /// Takes the focus from the input being edited when `point` (in window coordinates) is outside it.
    @discardableResult
    static func endEditing(in window: NSWindow, at point: NSPoint) -> Bool {
        guard let input = editingInput(window), !input.bounds.contains(input.convert(point, from: nil)), !keepsFocus(window, point) else { return false }
        return window.makeFirstResponder(nil)
    }

    /// A click on a text's own toolbar keeps the text in editing.
    static func keepsFocus(_ window: NSWindow, _ point: NSPoint) -> Bool {
        var view = window.contentView?.hitTest(point)
        while let current = view, !(current is KeepsTextFocus) {
            view = current.superview
        }
        return view != nil
    }

    /// The input being edited: a text field (its field editor's owner) or a text area's scroll view.
    static func editingInput(_ window: NSWindow) -> NSView? {
        guard let text = window.firstResponder as? NSTextView else { return nil }
        return text.isFieldEditor ? text.delegate as? NSView : (text.enclosingScrollView ?? text)
    }
}

/// Text that becomes an input when clicked; Return or leaving the input saves, Escape cancels.
struct InlineText: View {
    let value: String
    /// What shows while not editing, when it differs from the value (a number with its prefix and suffix).
    var shown: String?
    var placeholder = ""
    var font = Font.system(size: 13)
    var alignment = Alignment.leading
    var struck = false
    /// When given, a click runs it (opens the task) and only a double click edits.
    var open: (() -> Void)?
    let commit: (String) -> Void
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        Group {
            if editing {
                TextInput(placeholder: placeholder, text: $text, boxed: false, autofocus: true, submit: finish,
                          cancel: { editing = false }, focusChanged: { if !$0 { finish() } })
            } else {
                Text(value.isEmpty ? placeholder : shown ?? value)
                    .strikethrough(struck)
                    .foregroundColor(value.isEmpty ? Theme.inkSoft : nil)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: alignment)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, perform: start)
                    .onTapGesture { (open ?? start)() }
            }
        }
        .font(font)
    }

    func start() {
        text = value
        editing = true
    }

    func finish() {
        let result = Self.committed(text, over: value, editing: editing)
        editing = false
        result.map(commit)
    }

    /// The text to save when editing ends: nil when it was not being edited or did not change.
    static func committed(_ text: String, over value: String, editing: Bool) -> String? {
        editing && text != value ? text : nil
    }
}


/// Takes the keyboard while a shortcut is being recorded and hands over the next key press. The app's own key
/// handling lets every key through to it (see `AppDelegate.handleKey`).
struct KeyCatcher: NSViewRepresentable {
    let caught: (NSEvent) -> Void

    func makeNSView(context: Context) -> KeyCatcherView {
        let view = KeyCatcherView()
        view.caught = caught
        return view
    }

    func updateNSView(_ view: KeyCatcherView, context: Context) {
        view.caught = caught
    }
}

final class KeyCatcherView: NSView {
    var caught: (NSEvent) -> Void = { _ in }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        caught(event)
    }
}

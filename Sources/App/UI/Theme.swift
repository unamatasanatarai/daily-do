import AppKit
import SwiftUI

/// DayDo's pastel palette. Soft tints fill surfaces; deeper "ink" versions of the same hues carry text and dots,
/// so everything keeps readable contrast on the light background.
enum Theme {
    static func rgb(_ value: UInt32) -> Color {
        Color(.sRGB, red: channel(value, 16), green: channel(value, 8), blue: channel(value, 0), opacity: 1)
    }

    static func channel(_ value: UInt32, _ shift: UInt32) -> Double {
        Double((value >> shift) & 0xFF) / 255
    }

    // Every value below was measured from the design wireframes (docs/wireframes/*.jpg, now only in git history): dominant colours of each element.

    /// Warm off-white: the title bar, board columns and the workload's group rows.
    static let background = rgb(0xF9F6F1)
    static let surface = rgb(0xFFFFFF)
    /// The window's title-bar colour, the same warm off-white as `background`.
    static let toolbarNS = NSColor(srgbRed: 0xF9 / 255, green: 0xF6 / 255, blue: 0xF1 / 255, alpha: 1)
    /// Titles and body text: near black.
    static let ink = rgb(0x1F1E26)
    /// Labels, counts, inactive tabs, secondary dates.
    static let inkSoft = rgb(0x6C6B73)
    /// Completed task titles.
    static let inkFaint = rgb(0x97969A)
    /// The empty completion circle.
    static let circle = rgb(0xA6A2B1)
    /// Card edges and table lines: a neutral grey.
    static let border = rgb(0xE5E3E8)
    /// Lavender lines: selected outlines, the today dot and line, the active tab underline.
    static let accent = rgb(0x8E84BF)
    /// Text on lavender: the active tab and the Groups pill.
    static let accentInk = rgb(0x3D3365)
    /// Lavender fill: the active tab, the Groups pill, the selected list row.
    static let accentSoft = rgb(0xEBE5FA)
    /// Overdue and due-today dates, over-capacity numbers.
    static let danger = rgb(0xBE4B48)
    static let dangerSoft = rgb(0xFBE4E2)
    /// The ticked completion circle.
    static let success = rgb(0x7DC59E)
    /// Weekend shading and neutral chips.
    static let sunken = rgb(0xF3F0E9)
    /// Board columns.
    static let column = rgb(0xF9F6F1)
    /// The workload's group rows and Unscheduled tray.
    static let muted = rgb(0xF9F8F5)
    /// Estimate badges and the task ID chip, with their text colour.
    static let badge = rgb(0xEBE9F2)
    static let badgeInk = rgb(0x30303D)
    /// The list table's header band.
    static let tableHead = rgb(0xF9F9FA)
    /// Day separators on the workload timeline.
    static let grid = rgb(0xEBEAEC)
    /// Hovered rows and the selected card's fill.
    static let hover = rgb(0xF6F4FA)
    /// The blocked hourglass.
    static let amber = rgb(0xB47B34)

    /// Lavender, mint, peach, sky, butter, rose, sage: the wireframes' chip and bar tints.
    static let pastels: [Color] = [0xEAE5FB, 0xD3F2E3, 0xFDD9CC, 0xD3EBF9, 0xFDF0C4, 0xFAD3E3, 0xE5EDD6].map(rgb)
    /// Mid tones of the same hues: chart lines and bar edges.
    static let inks: [Color] = [0x8E84BF, 0x528E72, 0xC27A5A, 0x5A87AD, 0xAD9034, 0xA65970, 0x7A9160].map(rgb)
    /// Chip text: very dark versions of the same hues ("High" brown on peach, "Low" navy on sky).
    static let chipInks: [Color] = [0x3F3A63, 0x2C5148, 0x5E3325, 0x23405A, 0x5B451D, 0x522739, 0x3E4A2A].map(rgb)

    /// Projects have their own 15 warm pastels (apricot to seafoam), kept apart from the 7 measured from the
    /// wireframes. A project's colour travels as slot `projectBase + n`, so every view that tints by a palette
    /// slot (sections, workload bars, swatches) draws it without knowing which palette it came from.
    static let projectBase = 100
    static let projectPastels: [Color] = [
        0xFDE2CF, 0xFFDCC8, 0xFCD5CC, 0xFAD6DC, 0xF7D8E5, 0xEFDAEC, 0xE7DFF5, 0xFCF0C6,
        0xFCE6BD, 0xFDDEB8, 0xF5D7C7, 0xF1E5D4, 0xE9ECCD, 0xDDEBD4, 0xD5EDE5
    ].map(rgb)
    static let projectInks: [Color] = [
        0xE08A5A, 0xE47D5E, 0xDD6E62, 0xD46F84, 0xC76A93, 0xAC6FA4, 0x9579C4, 0xC9A233,
        0xD79A3A, 0xDD8C3C, 0xC0704E, 0xA88864, 0x939845, 0x6E9A5C, 0x4F9884
    ].map(rgb)
    static let projectChipInks: [Color] = [
        0x6B3418, 0x6E2E1D, 0x6A2722, 0x64283A, 0x5C2643, 0x4F2A4B, 0x3F3363, 0x5B481A,
        0x63441A, 0x663B17, 0x5A2F1F, 0x4E3D2A, 0x46481F, 0x304A27, 0x23463D
    ].map(rgb)

    /// The palette slot for a project's stored colour, 0–14.
    static func project(_ color: Int) -> Int {
        projectBase + ((color % projectPastels.count) + projectPastels.count) % projectPastels.count
    }

    static func pastel(_ index: Int) -> Color {
        index >= projectBase ? projectPastels[(index - projectBase) % projectPastels.count] : pastels[abs(index) % pastels.count]
    }

    static func pastelInk(_ index: Int) -> Color {
        index >= projectBase ? projectInks[(index - projectBase) % projectInks.count] : inks[abs(index) % inks.count]
    }

    /// Palette slot for a priority chip, or nil for no chip.
    static func priorityIndex(_ priority: Priority) -> Int? {
        [Priority.urgent: 5, .high: 2, .medium: 4, .low: 3][priority]
    }

    enum Load: Equatable {
        case free, light, full, over
    }

    /// Mint under 80 % of capacity, butter up to 100 %, rose above.
    static func load(hours: Double, capacity: Double) -> Load {
        guard hours > 0 else { return .free }
        guard hours > capacity * 0.8 else { return .light }
        return hours > capacity ? .over : .full
    }

    static func loadColor(_ load: Load) -> Color {
        [Load.free: border, .light: pastelInk(1), .full: pastelInk(4), .over: danger][load] ?? border
    }

    static func loadFill(_ load: Load) -> Color {
        [Load.free: Color.clear, .light: pastel(1), .full: pastel(4), .over: pastel(5)][load] ?? .clear
    }

    /// Chip colours for a palette slot; slot 7 and above is the neutral grey of "No <field>".
    static func chipFill(_ index: Int) -> Color {
        (pastels.count..<projectBase).contains(index) ? sunken : pastel(index)
    }

    static func chipInk(_ index: Int) -> Color {
        if index >= projectBase {
            return projectChipInks[(index - projectBase) % projectChipInks.count]
        }
        return index >= chipInks.count ? inkSoft : chipInks[abs(index) % chipInks.count]
    }

    /// Workload bars: the colour's tint, warm grey without a colour. A completed bar keeps its colour and the
    /// whole bar is dimmed instead.
    static func barFill(_ color: Int?, completed: Bool) -> Color {
        color.map(pastel) ?? sunken
    }

    /// A deeper edge of the same hue, as on the workload wireframe.
    static func barBorder(_ color: Int?, completed: Bool) -> Color {
        color.map { pastelInk($0).opacity(0.35) } ?? border
    }

    static func titleColor(completed: Bool) -> Color {
        completed ? inkFaint : ink
    }

    static func dayFill(working: Bool, today: Bool) -> Color {
        if today {
            return accentSoft.opacity(0.45)
        }
        return working ? surface : sunken
    }

    /// The left–right arrows over a resize grip. Set, not pushed, so a grip that vanishes mid-hover (a bar that
    /// moves, a column that resizes) never leaves the cursor stack unbalanced.
    static func handCursor(_ inside: Bool) {
        (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
    }

    static func resizeCursor(_ inside: Bool) {
        (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
    }
}

/// Short, human labels for dates, hours and authors.
enum Format {
    static func utcFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }

    /// The one date format the app shows and reads: DD.MM.YYYY (days are stored as YYYY-MM-DD).
    static let display: DateFormatter = utcFormatter("dd.MM.yyyy")
    private static let monthYear: DateFormatter = utcFormatter("MMMM yyyy")

    /// A day as "11.01.2027"; text that is not a day comes back unchanged.
    static func dueLabel(_ day: String, today: String = "") -> String {
        Day.date(day).map(display.string(from:)) ?? day
    }

    /// Every stored day ("2027-01-11") inside a text, such as an activity entry, written as "11.01.2027".
    static func displayDates(_ text: String) -> String {
        let regex = try? NSRegularExpression(pattern: "\\b(\\d{4})-(\\d{2})-(\\d{2})\\b")
        return regex?.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$3.$2.$1") ?? text
    }

    /// A typed day, "31.01.2027" (or the stored "2027-01-31"), as the stored form; nil when it is not a day.
    static func parseDay(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if Day.isValid(trimmed) {
            return trimmed
        }
        let parts = trimmed.split(separator: ".").map(String.init)
        guard parts.count == 3, parts[2].count == 4 else { return nil }
        let day = "\(parts[2])-\(parts[1].leftPadded)-\(parts[0].leftPadded)"
        return Day.isValid(day) ? day : nil
    }

    /// The task's due date, or its range as "11.01.2027 – 15.01.2027".
    static func dueText(_ task: TaskItem, today: String) -> String? {
        guard let due = task.dueDate else { return nil }
        return task.startDate.map { "\(dueLabel($0, today: today)) – \(dueLabel(due, today: today))" } ?? dueLabel(due, today: today)
    }

    /// "Due 11.01.2027".
    static func dueSubtitle(_ due: String, today: String) -> String {
        "Due " + dueLabel(due)
    }

    static func month(_ day: String) -> String {
        Day.date(day).map(monthYear.string(from:)) ?? day
    }

    static func longDate(_ day: String) -> String {
        dueLabel(day)
    }

    /// "Just now", "6m ago", "2h ago", "3d ago", then the date.
    static func relative(_ iso: String, now: Date = Date()) -> String {
        guard let date = iso8601.date(from: iso) else { return iso }
        let minutes = Int(now.timeIntervalSince(date) / 60)
        switch minutes {
        case ..<1: return "Just now"
        case ..<60: return "\(minutes)m ago"
        case ..<1440: return "\(minutes / 60)h ago"
        case ..<10_080: return "\(minutes / 1440)d ago"
        default: return display.string(from: date)
        }
    }

    /// A stored timestamp as the local day it fell on, "06.01.2027"; empty when there is none.
    static func stamp(_ iso: String?) -> String {
        guard let iso = iso, let date = iso8601.date(from: iso) else { return "" }
        return localDay.string(from: date)
    }

    /// Made once: a formatter costs far more to make than to use, and list cells format dates all the time.
    private static let iso8601 = ISO8601DateFormatter()
    private static let localDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    /// "06.01.2027", for the date picker's fields.
    static func shortDate(_ day: String) -> String {
        dueLabel(day)
    }

    static func dayNumber(_ day: String) -> String {
        String(day.suffix(2).drop { $0 == "0" })
    }

    /// One decimal place at most: 2 → "2", 2.5 → "2.5", 8/3 → "2.7".
    static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    static func hours(_ value: Double) -> String {
        number(value) + "h"
    }

    static func author(_ author: String) -> String {
        ["me": "You", "ai": "AI", "cli": "CLI"][author] ?? author
    }
}


extension String {
    /// "1" → "01": a day or month as two digits.
    var leftPadded: String {
        count == 1 ? "0" + self : self
    }
}

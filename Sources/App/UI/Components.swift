import SwiftUI

/// A coloured label for a select value or priority.
struct Chip: View {
    let text: String
    let color: Int
    var faded = false

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.chipFill(color)))
            .foregroundColor(Theme.chipInk(color))
            .opacity(faded ? 0.55 : 1)
    }
}

/// The dashed circle that stands in for an empty date.
struct DashedIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11))
            .foregroundColor(Theme.inkSoft)
            .frame(width: 24, height: 24)
            .overlay(Circle().stroke(Theme.inkSoft.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])))
    }
}

/// A thin horizontal rule.
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Theme.border).frame(height: 1)
    }
}

/// Soft rounded panel used for board columns and trays.
struct Panel: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
    }
}

extension View {
    func panel(_ fill: Color) -> some View {
        modifier(Panel(fill: fill))
    }

    /// A white popover card with a soft shadow and hairline.
    func card(padding: CGFloat = 12) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border))
            .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 3)
    }
}

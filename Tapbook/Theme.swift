import SwiftUI

enum Theme {
    static let background = Color(red: 0.035, green: 0.035, blue: 0.043)
    static let card = Color(red: 0.11, green: 0.11, blue: 0.122)
    static let raised = Color(red: 0.16, green: 0.16, blue: 0.176)
    static let line = Color.white.opacity(0.08)
    static let text = Color(red: 0.97, green: 0.96, blue: 0.93)
    static let secondary = Color.white.opacity(0.58)
    static let tertiary = Color.white.opacity(0.36)
    static let credit = Color(red: 0.36, green: 0.86, blue: 0.52)
    static let accent = Color(red: 1.0, green: 0.38, blue: 0.28)
    static let destructive = Color(red: 1.0, green: 0.34, blue: 0.31)
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 6 {
            self.init(
                red: Double((value >> 16) & 0xFF) / 255,
                green: Double((value >> 8) & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255
            )
        } else {
            self.init(red: 0.5, green: 0.5, blue: 0.5)
        }
    }
}

struct ReadableColumn: ViewModifier {
    var maxWidth: CGFloat = 520

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    func readable(maxWidth: CGFloat = 520) -> some View {
        modifier(ReadableColumn(maxWidth: maxWidth))
    }

    func tapbookCard() -> some View {
        padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

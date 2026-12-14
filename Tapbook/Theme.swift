import SwiftUI
import UIKit

enum Theme {
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let raised = Color(uiColor: .tertiarySystemGroupedBackground)
    static let line = Color(uiColor: .separator)
    static let text = Color.primary
    static let secondary = Color.secondary
    static let tertiary = Color(uiColor: .secondaryLabel)
    static let credit = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.41, green: 0.89, blue: 0.56, alpha: 1)
            : UIColor(red: 0.02, green: 0.43, blue: 0.20, alpha: 1)
    })
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.29, green: 0.89, blue: 0.74, alpha: 1)
            : UIColor(red: 0.01, green: 0.40, blue: 0.32, alpha: 1)
    })
    static let onAccent = Color(uiColor: .systemBackground)
    static let pace = accent
    static let destructive = Color.red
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

import SwiftUI
import UIKit

enum Theme {
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.085, alpha: 1) : .secondarySystemGroupedBackground
    })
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
    static var accent: Color { swatch(UserDefaults.standard.string(forKey: "accent") ?? "Mint") }
    static func swatch(_ name: String) -> Color {
        Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let values: (CGFloat, CGFloat, CGFloat)
            switch name {
            case "Ocean": values = dark ? (0.42,0.76,1) : (0.02,0.34,0.72)
            case "Iris": values = dark ? (0.75,0.64,1) : (0.38,0.20,0.76)
            case "Coral": values = dark ? (1,0.57,0.46) : (0.72,0.20,0.09)
            case "Rose": values = dark ? (1,0.60,0.78) : (0.68,0.08,0.36)
            case "Mono": return dark ? .white : .black
            default: values = dark ? (0.29,0.89,0.74) : (0.01,0.40,0.32)
            }
            return UIColor(red: values.0, green: values.1, blue: values.2, alpha: 1)
        })
    }
    static let onAccent = Color(uiColor: .systemBackground)
    static var pace: Color { accent }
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
        padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

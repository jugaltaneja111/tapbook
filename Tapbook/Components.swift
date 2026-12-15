import SwiftUI

struct SettingsGear: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.showingSettings = true
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
    }
}

struct ScreenHeader: View {
    @AppStorage("mask") private var mask = false
    var title: String
    var subtitle: String?

    var body: some View {
        ZStack {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .foregroundStyle(Theme.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
            }
            HStack {
                Button { mask.toggle() } label: {
                    Image(systemName: mask ? "eye.slash" : "eye").frame(width: 44, height: 44)
                }.accessibilityLabel(mask ? "Show amounts" : "Hide amounts")
                Spacer()
                SettingsGear()
            }
        }
    }
}

struct FilterPills<Option: Identifiable & Hashable>: View {
    var options: [Option]
    var selection: Option
    var title: (Option) -> String
    var select: (Option) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options) { option in
                let selected = option.id == selection.id
                Button { select(option) } label: {
                    Text(title(option))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selected ? Theme.onAccent : Theme.secondary)
                        .background(selected ? Theme.accent : Theme.card, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { gesture in
            let delta = gesture.translation
            guard abs(delta.width) > abs(delta.height),
                  let i = options.firstIndex(of: selection) else { return }
            let next = i + (delta.width < 0 ? 1 : -1)
            if options.indices.contains(next) { select(options[next]) }
        })
    }
}

struct Keypad: View {
    var fractionDigits: Int
    var keyHeight: CGFloat
    var clear: () -> Void
    var onKey: (AmountKey) -> Void

    private let keys: [AmountKey] = [
        .digit(1), .digit(2), .digit(3),
        .digit(4), .digit(5), .digit(6),
        .digit(7), .digit(8), .digit(9),
        .decimal, .digit(0), .backspace
    ]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(keys, id: \.id) { key in
                Button {
                    onKey(key)
                } label: {
                    keyLabel(key)
                        .frame(maxWidth: .infinity)
                        .frame(height: keyHeight)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(PressStyle())
                .disabled(key == .decimal && fractionDigits == 0)
                .opacity(key == .decimal && fractionDigits == 0 ? 0.35 : 1)
                .accessibilityLabel(accessibility(key))
                .accessibilityHint(key == .backspace ? "Touch and hold to clear the amount" : "")
                .accessibilityAction(named: Text("Clear amount")) { clear() }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.55).onEnded { _ in
                    if key == .backspace { clear() }
                })
            }
        }
    }

    @ViewBuilder
    private func keyLabel(_ key: AmountKey) -> some View {
        switch key {
        case let .digit(value):
            Text("\(value)")
                .font(.system(.title, design: .rounded, weight: .medium))
                .foregroundStyle(Theme.text)
        case .decimal:
            Text(".")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.text)
                .offset(y: -4)
        case .backspace:
            Image(systemName: "delete.left")
                .font(.system(.title2, weight: .semibold))
                .foregroundStyle(Theme.text)
        }
    }

    private func accessibility(_ key: AmountKey) -> String {
        switch key {
        case let .digit(value): return "\(value)"
        case .decimal: return "Decimal point"
        case .backspace: return "Delete"
        }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ToastBanner: View {
    var banner: BannerState
    var undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(banner.message)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            Spacer(minLength: 0)
            if banner.canUndo {
                Button("Undo", action: undo)
                    .font(.system(.subheadline, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.accent, in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.line, lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }
}

struct EmojiBadge: View {
    var emoji: String
    var color: Color
    var size: CGFloat = 42

    var body: some View {
        Text(emoji)
            .font(.system(size: size * 0.52))
            .frame(width: size, height: size)
            .background(color.opacity(0.18), in: Circle())

    }
}

struct ShareFile: Identifiable, Equatable {
    var id: String { url.path }
    var url: URL
}

struct MoneyText: View {
    @AppStorage("mask") private var mask = false
    var amount: Decimal
    var code: String
    var credit: Bool = false
    var weight: Font.Weight = .semibold

    var body: some View {
        Text(mask ? "••••" : display)
            .font(.system(size: 17, weight: weight, design: .rounded))
            .foregroundStyle(credit ? Theme.credit : Theme.text)
            .monospacedDigit()
    }

    private var display: String {
        let formatted = MoneyFormat.currency(amount, code: code)
        return credit ? "−\(formatted)" : formatted
    }
}

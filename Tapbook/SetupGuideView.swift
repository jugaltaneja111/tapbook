import SwiftUI

struct SetupGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Log an expense without opening Tapbook first. If a signer hides Shortcuts actions, the link at the bottom still opens the keypad.")
                    .foregroundStyle(Theme.secondary)
                guideCard(title: "Back Tap", systemImage: "circle.circle", steps: [
                    "Open Tapbook once after installing so Shortcuts can see Log Expense.",
                    "Open the Shortcuts app and find Tapbook → Log Expense.",
                    "On the iPhone, open Settings → Accessibility → Touch → Back Tap.",
                    "Choose Double Tap or Triple Tap, then choose Log Expense.",
                    "Leave Amount, Category and Note empty. Tapbook asks in that order, then saves silently. Other requires a note. Cancel stops the save."
                ])
                guideCard(title: "Log Calculated Expense", systemImage: "plus.forwardslash.minus", steps: [
                    "In Shortcuts, choose Tapbook → Log Calculated Expense. Leave Expression, Category and Note empty.",
                    "Type 250 + 180 - 30 or a single amount. Use a decimal point without commas. Pick a category and enter your note as usual."
                ])
                guideCard(title: "Siri", systemImage: "waveform", steps: [
                    "Say “Log expense in Tapbook” or “Add expense in Tapbook”.",
                    "Siri asks for the amount, category and note. Leave the wallet empty to use your default.",
                    "Tapbook writes the expense in the background and updates the widgets. It does not have to come to the front."
                ])
                guideCard(title: "Lock Screen & Home Screen", systemImage: "rectangle.on.rectangle", steps: [
                    "Touch and hold the Lock Screen, tap Customize, then tap the widget area.",
                    "Add Tapbook. The circle and rectangle show today’s spend or what’s left of the budget.",
                    "On the Home Screen, add the small or medium Tapbook widget.",
                    "Tap any of them to open the log screen."
                ])
                guideCard(title: "If Shortcuts doesn’t list Tapbook", systemImage: "link", steps: [
                    "Some free Apple IDs and some sideloaders never register App Shortcuts. That is a signing limit, not a missing file.",
                    "In Shortcuts, add Open URL.",
                    "Use tapbook://log to open the keypad.",
                    "To prefill it: tapbook://log?amount=120&note=Coffee",
                    "Add &credit=1 for a refund, or &category=Food and &wallet=Cash when the names match.",
                    "Attach that shortcut to Back Tap the same way."
                ])
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Quick log")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func guideCard(title: String, systemImage: String, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .frame(width: 22, height: 22)
                        .background(Theme.raised, in: Circle())
                    Text(step)
                        .font(.subheadline)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tapbookCard()
    }
}

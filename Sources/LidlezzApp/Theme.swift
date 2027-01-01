import SwiftUI

enum Theme {
    static let green = Color(red: 0x30 / 255, green: 0xd1 / 255, blue: 0x58 / 255)
    static let orange = Color(red: 1, green: 0x9f / 255, blue: 0x0a / 255)
    static let red = Color(red: 1, green: 0x45 / 255, blue: 0x3a / 255)
    static let card = Color.primary.opacity(0.06)
    static let mono = Font.system(size: 12, design: .monospaced)

    static func temperature(_ c: Double) -> Color {
        c >= 95 ? red : c >= 85 ? orange : green
    }
}

struct IconTile: View {
    var size: CGFloat = 30
    var body: some View {
        Image(nsImage: Brand.icon).resizable().frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.27))
            .overlay(RoundedRectangle(cornerRadius: size * 0.27).strokeBorder(Color.primary.opacity(0.1)))
    }
}

/// The one container of the panel. Groups get a card; nothing else gets a box.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(.accentColor)
        }
    }
}

struct PulseDot: View {
    let color: Color
    let pulsing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .phaseAnimator(pulsing && !reduceMotion ? [1, 0.35] : [1]) { dot, opacity in
                dot.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.8) }
    }
}

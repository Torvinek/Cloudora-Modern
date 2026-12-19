import SwiftUI

struct PinPad: View {
    @Environment(\.cloudoraTheme) private var theme
    let append: (Int) -> Void
    let erase: () -> Void
    var canErase: Bool = true

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<3) { row in
                HStack(spacing: 8) {
                    ForEach(1...3, id: \.self) { column in number(row * 3 + column) }
                }
            }
            HStack(spacing: 8) {
                Color.clear.frame(maxWidth: .infinity).frame(height: 1).accessibilityHidden(true)
                number(0)
                Button(action: erase) {
                    Image(systemName: "delete.left").font(.system(size: 18, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundColor(theme.accent)
                .accessibilityLabel("pinErase")
                .accessibilityIdentifier("pin-key-delete")
                .disabled(!canErase)
            }
        }
        .frame(maxWidth: 330)
        .frame(maxWidth: .infinity)
    }

    private func number(_ number: Int) -> some View {
        Button { append(number) } label: {
            Text(String(number)).font(.system(.title2, design: .rounded).weight(.medium))
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(PinKeyStyle())
        .accessibilityIdentifier("pin-key-\(number)")
    }
}

private struct PinKeyStyle: ButtonStyle {
    @Environment(\.cloudoraTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(configuration.isPressed ? .white : .primary)
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(configuration.isPressed ? theme.strong : theme.accent.opacity(0.10))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(theme.accent.opacity(0.16), lineWidth: 1)
            }
    }
}

struct PinDots: View {
    @Environment(\.cloudoraTheme) private var theme
    let count: Int
    var selected = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<PinCode.length, id: \.self) { index in
                Circle()
                    .fill(index < count ? theme.accent : .clear)
                    .overlay { Circle().strokeBorder(selected ? theme.accent : Color.secondary.opacity(0.5), lineWidth: 1.5) }
                    .frame(width: 11, height: 11)
            }
        }
        .accessibilityHidden(true)
    }
}

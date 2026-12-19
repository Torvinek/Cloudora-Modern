import SwiftUI

enum CloudoraTheme: String, CaseIterable {
    case iris, sky, mint, amethyst, coral, amber

    var title: LocalizedStringKey { LocalizedStringKey("theme-" + rawValue) }

    var accent: Color {
        switch self {
        case .iris: return color(0x6366F1)
        case .sky: return adaptive(light: 0x0369A1, dark: 0x38BDF8)
        case .mint: return adaptive(light: 0x087A5B, dark: 0x5EE2AF)
        case .amethyst: return adaptive(light: 0x7C3AED, dark: 0xC4A0FF)
        case .coral: return adaptive(light: 0xBA3655, dark: 0xFF8DA1)
        case .amber: return adaptive(light: 0x97500A, dark: 0xF9BD61)
        }
    }

    var secondary: Color {
        switch self {
        case .iris: return color(0x38BDF8)
        case .sky: return color(0x61E5D4)
        case .mint: return color(0x8EDB73)
        case .amethyst: return color(0xF19EE7)
        case .coral: return color(0xFFA875)
        case .amber: return color(0xF4DA66)
        }
    }

    var canvas: Color {
        switch self {
        case .iris:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark ? uiColor(0x0F172A) : .systemGroupedBackground
            })
        case .sky: return adaptive(light: 0xEDF7FF, dark: 0x0B2033)
        case .mint: return adaptive(light: 0xEDF9F3, dark: 0x0B2420)
        case .amethyst: return adaptive(light: 0xF6F0FF, dark: 0x211634)
        case .coral: return adaptive(light: 0xFFF1F2, dark: 0x301920)
        case .amber: return adaptive(light: 0xFFF6E8, dark: 0x2A1D12)
        }
    }

    var strong: Color {
        switch self {
        case .iris: return color(0x514ED1)
        case .sky: return color(0x0369A1)
        case .mint: return color(0x087A5B)
        case .amethyst: return color(0x7C3AED)
        case .coral: return color(0xBA3655)
        case .amber: return color(0x97500A)
        }
    }

    static func colorScheme(_ appearance: String) -> ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { uiColor($0.userInterfaceStyle == .dark ? dark : light) })
    }

    private func color(_ rgb: UInt32) -> Color { Color(uiColor(rgb)) }
}

private func uiColor(_ rgb: UInt32) -> UIColor {
    UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

private struct CloudoraThemeKey: EnvironmentKey {
    static let defaultValue = CloudoraTheme.iris
}

extension EnvironmentValues {
    var cloudoraTheme: CloudoraTheme {
        get { self[CloudoraThemeKey.self] }
        set { self[CloudoraThemeKey.self] = newValue }
    }
}

struct ThemePicker: View {
    @Binding var selection: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("colorTheme").font(.subheadline.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(CloudoraTheme.allCases, id: \.self) { theme in
                        let selected = selection == theme.rawValue
                        Button { selection = theme.rawValue } label: {
                            VStack(spacing: 5) {
                                LinearGradient(colors: [theme.strong, theme.secondary],
                                               startPoint: .bottomLeading, endPoint: .topTrailing)
                                    .frame(width: 72, height: 46)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                    .overlay(alignment: .topTrailing) {
                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.subheadline.bold()).foregroundColor(.white)
                                                .padding(5)
                                        }
                                    }
                                Text(theme.title).font(.caption).foregroundColor(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(width: 82)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("theme-choice-" + theme.rawValue)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .onAppear {
            if CloudoraTheme(rawValue: selection) == nil { selection = CloudoraTheme.iris.rawValue }
        }
    }
}

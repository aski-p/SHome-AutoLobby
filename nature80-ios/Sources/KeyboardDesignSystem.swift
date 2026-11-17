import SwiftUI
import UIKit

enum KeyboardPalette {
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let inset = Color(uiColor: .tertiarySystemGroupedBackground)
    static let secondaryInk = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 170.0 / 255, green: 181.0 / 255, blue: 195.0 / 255, alpha: 1)
            : UIColor(red: 89.0 / 255, green: 97.0 / 255, blue: 106.0 / 255, alpha: 1)
    })
    static let danger = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 135.0 / 255, blue: 144.0 / 255, alpha: 1)
            : UIColor(red: 180.0 / 255, green: 35.0 / 255, blue: 49.0 / 255, alpha: 1)
    })
    static let accent = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.57, green: 0.73, blue: 1, alpha: 1)
            : UIColor(red: 0.13, green: 0.32, blue: 0.67, alpha: 1)
    })
}

struct KeyboardActionStyle: ButtonStyle {
    var primary = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(primary ? 0 : 0.10)))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
    private var foreground: Color {
        if !enabled { return .secondary }
        if destructive { return KeyboardPalette.danger }
        if primary { return scheme == .dark ? Color(red: 0.06, green: 0.10, blue: 0.17) : .white }
        return KeyboardPalette.accent
    }
    private var background: Color {
        if !enabled { return Color(uiColor: .tertiarySystemFill) }
        if destructive { return KeyboardPalette.danger.opacity(scheme == .dark ? 0.13 : 0.06) }
        return primary ? KeyboardPalette.accent : KeyboardPalette.inset
    }
}

struct KeyboardSection<Content: View>: View {
    let number: Int
    let title: String
    let subtitle: String
    let content: Content
    init(number: Int, title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.number = number; self.title = title; self.subtitle = subtitle; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Text("\(number)").font(.callout.weight(.semibold)).monospacedDigit()
                    .frame(width: 32, height: 32)
                    .background(KeyboardPalette.inset, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        .accessibilityLabel("\(number). \(title)")
                    if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(KeyboardPalette.secondaryInk) }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(KeyboardPalette.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct KeyboardNotice: View {
    let text: String
    var symbol = "info.circle"
    var error = false
    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).frame(width: 20)
        }
        .font(.footnote)
        .foregroundStyle(error ? KeyboardPalette.danger : KeyboardPalette.secondaryInk)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

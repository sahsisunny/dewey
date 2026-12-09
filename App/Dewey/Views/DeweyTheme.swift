import SwiftUI

enum DeweyTheme {
    // Calm Botanical Sage palette (adaptive light/dark)
    static let canvasBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.10, alpha: 1)
            : NSColor(calibratedRed: 0.953, green: 0.961, blue: 0.945, alpha: 1) // #F3F5F1
    })

    static let sidebarBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.13, alpha: 1)
            : NSColor(calibratedRed: 0.910, green: 0.929, blue: 0.902, alpha: 1) // #E8EDE6
    })

    static let cardBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedRed: 0.15, green: 0.18, blue: 0.16, alpha: 1)
            : NSColor.white
    })

    static let cardBorder = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 1.0, alpha: 0.10)
            : NSColor(calibratedRed: 0.84, green: 0.87, blue: 0.83, alpha: 1) // #D6DED4
    })

    static let forestSage = Color(red: 0.231, green: 0.431, blue: 0.361) // #3B6E5C
    static let softSage = Color(red: 0.47, green: 0.64, blue: 0.56)
    static let terracotta = Color(red: 0.851, green: 0.467, blue: 0.341) // #D97757
    static let warmSand = Color(red: 0.92, green: 0.89, blue: 0.83)

    static let primaryText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.94, alpha: 1)
            : NSColor(calibratedRed: 0.12, green: 0.16, blue: 0.14, alpha: 1)
    })

    static let secondaryText = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.68, alpha: 1)
            : NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.39, alpha: 1)
    })
}

struct BotanicalCardStyle: ViewModifier {
    var isSelected: Bool = false
    var accent: Color = DeweyTheme.forestSage
    var cornerRadius: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(DeweyTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected ? accent.opacity(0.75) : DeweyTheme.cardBorder,
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .shadow(
                color: Color.black.opacity(isSelected ? 0.08 : 0.035),
                radius: isSelected ? 10 : 5,
                y: isSelected ? 4 : 2
            )
    }
}

extension View {
    func botanicalCard(
        isSelected: Bool = false,
        accent: Color = DeweyTheme.forestSage,
        cornerRadius: CGFloat = 14
    ) -> some View {
        modifier(BotanicalCardStyle(isSelected: isSelected, accent: accent, cornerRadius: cornerRadius))
    }
}


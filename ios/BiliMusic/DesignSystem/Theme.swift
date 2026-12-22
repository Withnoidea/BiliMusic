import SwiftUI

enum Theme {
    static let accent = Color("AccentColor")
    static let accentPink = Color(red: 0.984, green: 0.447, blue: 0.600)
    static let background = Color(uiColor: .systemBackground)
    static let secondaryBackground = Color(uiColor: .secondarySystemBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let groupedBackground = Color(uiColor: .systemGroupedBackground)
    static let textPrimary = Color(uiColor: .label)
    static let textSecondary = Color(uiColor: .secondaryLabel)
    static let separator = Color(uiColor: .separator)
    static let coverRadius: CGFloat = 10

    static var heroGradient: LinearGradient {
        LinearGradient(
            colors: [accentPink.opacity(0.95), Color(red: 0.55, green: 0.35, blue: 0.95)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

extension AppTheme {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

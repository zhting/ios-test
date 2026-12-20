import SwiftUI

enum Theme {
    static let background = Color(red: 0.043, green: 0.051, blue: 0.071)
    static let backgroundElevated = Color(red: 0.086, green: 0.102, blue: 0.133)
    static let card = Color(red: 0.102, green: 0.122, blue: 0.161)
    static let cardStroke = Color.white.opacity(0.08)
    static let accent = Color(red: 0.961, green: 0.620, blue: 0.043)
    static let accentSoft = Color(red: 0.961, green: 0.620, blue: 0.043).opacity(0.18)
    static let textPrimary = Color(red: 0.957, green: 0.945, blue: 0.918)
    static let textSecondary = Color(red: 0.604, green: 0.639, blue: 0.698)
    static let danger = Color(red: 0.937, green: 0.325, blue: 0.314)
    static let success = Color(red: 0.345, green: 0.800, blue: 0.549)

    static let backgroundGradient = LinearGradient(
        colors: [
            Color(red: 0.067, green: 0.078, blue: 0.110),
            Color(red: 0.035, green: 0.039, blue: 0.055),
            Color(red: 0.055, green: 0.047, blue: 0.039)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

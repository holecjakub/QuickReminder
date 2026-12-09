import SwiftUI

/// Colours sampled from the iOS 26 quick-reminder overlay (see SPEC.md §4).
enum Theme {
    /// iOS systemBlue in dark mode — the fallback accent when the list has no colour.
    static let accent = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    /// Placeholder text ("New Reminder").
    static let placeholder = Color(red: 0x59 / 255, green: 0x59 / 255, blue: 0x5D / 255)
    /// Secondary placeholder ("Notes").
    static let placeholderSecondary = Color(red: 0x59 / 255, green: 0x59 / 255, blue: 0x5D / 255)
    /// Dashed empty-checkbox ring.
    static let dashedRing = Color(red: 0x59 / 255, green: 0x59 / 255, blue: 0x5D / 255)
    /// Filled gray circles (close button, disabled save button).
    static let grayCircle = Color(red: 0x59 / 255, green: 0x59 / 255, blue: 0x5D / 255)
    /// Disabled save button is a touch darker than the close button in the reference.
    static let grayCircleDisabled = Color(red: 0x47 / 255, green: 0x47 / 255, blue: 0x49 / 255)
    /// Pill background / stroke.
    static let pillFill = Color.white.opacity(0.03)
    static let pillStroke = Color(red: 0x3D / 255, green: 0x3D / 255, blue: 0x3F / 255)
    static let flagOrange = Color(red: 1.0, green: 0.62, blue: 0.04)
    /// Urgent's alarm icon (Reminders' system red).
    static let urgentRed = Color(red: 1.0, green: 0.27, blue: 0.23)

    static let horizontalPadding: CGFloat = 20

    /// Scales a design metric by the user's text size (see `NotchLayout.textScale`).
    @MainActor static func s(_ value: CGFloat) -> CGFloat { (value * NotchLayout.cachedTextScale).rounded(.toNearestOrEven) }
}

/// The selected reminder list's colour, used for the header, chevron, save button, chips, caret
/// and the saved badge — exactly like the iOS overlay takes the list's colour.
private struct ListAccentKey: EnvironmentKey {
    static let defaultValue: Color = Theme.accent
}

extension EnvironmentValues {
    var listAccent: Color {
        get { self[ListAccentKey.self] }
        set { self[ListAccentKey.self] = newValue }
    }
}

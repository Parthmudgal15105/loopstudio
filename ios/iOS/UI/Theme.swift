import SwiftUI

enum StudioTheme {
    static let red = Color(red: 196/255, green: 34/255, blue: 48/255)
    static let primary = Color(red: 1, green: 179/255, blue: 175/255)
    static let cyan = Color(red: 93/255, green: 230/255, blue: 1)
    static let amber = Color(red: 1, green: 185/255, blue: 95/255)
    static let backgroundDark = Color(red: 19/255, green: 19/255, blue: 26/255)
    static let lowest = Color(red: 14/255, green: 14/255, blue: 21/255)
    static let low = Color(red: 27/255, green: 27/255, blue: 34/255)
    static let container = Color(red: 31/255, green: 31/255, blue: 38/255)
    static let high = Color(red: 42/255, green: 41/255, blue: 49/255)
    static let highest = Color(red: 52/255, green: 52/255, blue: 60/255)
    static func secondary(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(red: 0.74, green: 0.73, blue: 0.77) : Color(red: 0.35, green: 0.34, blue: 0.38) }
    static func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? primary : red }
    static func control(_ scheme: ColorScheme) -> Color { scheme == .dark ? high : Color(white: 0.93) }
    static func surface(_ scheme: ColorScheme, highContrast: Bool, reduceTransparency: Bool) -> Color {
        scheme == .dark ? (highContrast ? high : container) : .white
    }
    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 91/255, green: 64/255, blue: 62/255).opacity(0.48) : .black.opacity(0.11)
    }
    static func background(_ scheme: ColorScheme, highContrast: Bool, reduceTransparency: Bool) -> LinearGradient {
        scheme == .light
            ? LinearGradient(colors: [.white, Color(red: 248/255, green: 247/255, blue: 249/255)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [highContrast || reduceTransparency ? backgroundDark : Color(red: 30/255, green: 25/255, blue: 33/255), backgroundDark, lowest], startPoint: .top, endPoint: .bottom)
    }
    static func decibels(_ volume: Float) -> String {
        volume <= 0 ? "-inf" : String(format: "%.1f", 20 * log10(Double(volume)))
    }
    static func micro(_ title: String) -> some View {
        StudioMicro(title: title)
    }
}

struct StudioLabeledContentStyle: LabeledContentStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    func makeBody(configuration: Configuration) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            configuration.label.fixedSize(horizontal: false, vertical: true)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            configuration.content.foregroundStyle(StudioTheme.secondary(scheme)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct StudioMicro: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    var body: some View { Text(title.uppercased()).font(.caption2.weight(.bold)).tracking(1.1).foregroundStyle(StudioTheme.secondary(scheme)) }
}

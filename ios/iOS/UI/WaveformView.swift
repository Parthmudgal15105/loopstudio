import SwiftUI

struct WaveformView: View {
    let peaks: [Float]
    let color: Color
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                guard !peaks.isEmpty, size.width > 0 else { return }
                let count = max(1, min(64, Int((size.width + 3) / 6)))
                let spacing = size.width / CGFloat(count)
                let barWidth = min(3, spacing * 0.55)
                let maximum = peaks.max() ?? 0
                for index in 0..<count {
                    let start = index * peaks.count / count
                    let end = max(start + 1, (index + 1) * peaks.count / count)
                    let amplitude = peaks[start..<min(end, peaks.count)].max() ?? 0
                    let normalized = maximum > 0.0001 ? min(1, amplitude / maximum) : 0
                    let height = max(3, CGFloat(normalized) * size.height * 0.88)
                    let rect = CGRect(x: CGFloat(index) * spacing + (spacing - barWidth) / 2,
                                      y: (size.height - height) / 2, width: barWidth, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                                 with: .color(color.opacity(index.isMultiple(of: 5) ? 0.78 : 0.94)))
                }
            }
            .shadow(color: scheme == .dark ? color.opacity(0.22) : .clear, radius: scheme == .dark ? 4 : 0)
        }.accessibilityHidden(true)
    }
}

struct CachedWaveform: View {
    let file: String
    let root: URL
    let color: Color
    @State private var peaks: [Float] = []
    var body: some View {
        WaveformView(peaks: peaks, color: color)
            .task(id: file) { peaks = await WaveformCache.shared.peaks(file: file, root: root) }
    }
}

enum LanePalette {
    static let colors: [Color] = [StudioTheme.primary, StudioTheme.cyan, StudioTheme.amber, .purple, .green, .pink]
    static let lightColors: [Color] = [StudioTheme.red, Color(red: 0, green: 0.39, blue: 0.48), Color(red: 0.52, green: 0.32, blue: 0), Color(red: 0.48, green: 0.22, blue: 0.64), Color(red: 0.08, green: 0.40, blue: 0.22), Color(red: 0.66, green: 0.12, blue: 0.36)]
    static func color(_ index: Int, scheme: ColorScheme) -> Color {
        let palette = scheme == .dark ? colors : lightColors
        return palette[index % palette.count]
    }
}

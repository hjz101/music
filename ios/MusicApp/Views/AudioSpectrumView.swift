import MusicCore
import SwiftUI

struct AudioSpectrumView: View {
    let player: AudioPlayerService
    let isActive: Bool
    var barCount: Int = 24
    var height: CGFloat = 26
    var luminous: Bool = false
    var accentColors: [Color]? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { _ in
            let safeBarCount = max(4, barCount)
            let bands = isActive ? player.currentSpectrumBands(count: safeBarCount) : Array(repeating: Float(0), count: safeBarCount)
            Canvas { context, size in
                guard !bands.isEmpty else { return }
                let count = bands.count
                let spacing: CGFloat = luminous ? 4 : 3
                let totalSpacing = spacing * CGFloat(count - 1)
                let barWidth = max(2, (size.width - totalSpacing) / CGFloat(count))
                let minBarHeight: CGFloat = 3

                let defaultColors = luminous
                    ? [
                        Color(red: 0.45, green: 0.56, blue: 1.0),
                        Color(red: 0.36, green: 0.88, blue: 0.84)
                    ]
                    : [
                        AppTheme.accentPrimary.opacity(0.88),
                        Color(red: 0.30, green: 0.68, blue: 0.96).opacity(0.82),
                        AppTheme.accentMint.opacity(0.85)
                    ]
                let gradient = Gradient(colors: (accentColors?.isEmpty == false) ? accentColors! : defaultColors)
                let shading = GraphicsContext.Shading.linearGradient(
                    gradient,
                    startPoint: CGPoint(x: 0, y: size.height),
                    endPoint: CGPoint(x: size.width, y: 0)
                )

                for i in 0..<count {
                    let level = CGFloat(min(1.0, max(0.0, bands[i])))
                    let barHeight = max(minBarHeight, level * size.height)
                    let x = CGFloat(i) * (barWidth + spacing)
                    let y = size.height - barHeight
                    let rect = CGRect(x: x, y: y, width: barWidth, height: barHeight)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth * 0.5)
                    context.fill(path, with: shading)
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

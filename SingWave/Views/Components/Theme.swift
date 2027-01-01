import SwiftUI

enum Theme {
    static let bg = Color(red: 0.045, green: 0.042, blue: 0.095)
    static let bgElevated = Color(red: 0.10, green: 0.095, blue: 0.19)
    static let card = Color.white.opacity(0.06)
    static let stroke = Color.white.opacity(0.12)
    static let accent = Color(red: 0.62, green: 0.44, blue: 1.0)
    static let cyan = Color(red: 0.28, green: 0.88, blue: 1.0)
    static let pink = Color(red: 1.0, green: 0.42, blue: 0.68)
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.38)

    static let accentGradient = LinearGradient(
        colors: [cyan, accent, pink],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let neonGradient = LinearGradient(
        colors: [accent, pink],
        startPoint: .leading,
        endPoint: .trailing
    )
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    func body(content: Content) -> some View {
        content
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.20), Color.white.opacity(0.04), Color.white.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 22) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }
}

struct AuroraBackground: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.bg
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    ZStack {
                        Circle()
                            .fill(Theme.accent.opacity(0.26))
                            .frame(width: geo.size.width * 1.1)
                            .blur(radius: 90)
                            .position(
                                x: geo.size.width * (0.3 + 0.2 * CGFloat(sin(t * 0.14))),
                                y: geo.size.height * (0.18 + 0.06 * CGFloat(cos(t * 0.11)))
                            )
                        Circle()
                            .fill(Theme.cyan.opacity(0.16))
                            .frame(width: geo.size.width * 0.9)
                            .blur(radius: 90)
                            .position(
                                x: geo.size.width * (0.75 + 0.15 * CGFloat(cos(t * 0.12))),
                                y: geo.size.height * (0.55 + 0.08 * CGFloat(sin(t * 0.1)))
                            )
                        Circle()
                            .fill(Theme.pink.opacity(0.14))
                            .frame(width: geo.size.width * 0.8)
                            .blur(radius: 90)
                            .position(
                                x: geo.size.width * (0.25 + 0.15 * CGFloat(cos(t * 0.09))),
                                y: geo.size.height * (0.86 + 0.04 * CGFloat(sin(t * 0.13)))
                            )
                    }
                }
            }
        }
        .ignoresSafeArea()
    }
}

struct CoverImage: View {
    let url: URL?
    var cornerRadius: CGFloat = 14
    var iconName: String = "music.note"

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.3))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .failure:
                placeholder
            default:
                placeholder.overlay(ProgressView().tint(.white.opacity(0.5)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.accent.opacity(0.45), Theme.bgElevated, Theme.cyan.opacity(0.25)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: iconName)
                .font(.title3)
                .foregroundStyle(.white.opacity(0.45))
        }
    }
}

func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "--:--" }
    let total = Int(seconds.rounded(.down))
    return String(format: "%d:%02d", total / 60, total % 60)
}

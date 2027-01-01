import SwiftUI
import AVKit

struct SongRowView: View {
    @EnvironmentObject var player: PlayerController
    let song: Song
    let index: Int?
    let onPlay: () -> Void

    var isCurrent: Bool { player.currentSong?.id == song.id }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                CoverImage(url: song.coverURL(size: 160), cornerRadius: 11)
                    .frame(width: 50, height: 50)
                if isCurrent {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                        .frame(width: 50, height: 50)
                    Image(systemName: player.isPlaying ? "waveform" : "play.fill")
                        .foregroundStyle(Theme.cyan)
                        .font(.system(size: 16, weight: .bold))
                        .symbolEffect(.pulse, isActive: player.isPlaying)
                }
            }
            .onTapGesture { onPlay() }

            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.system(size: 15.5, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? Theme.cyan : .white)
                    .lineLimit(1)
                Text(song.artistText + (song.albumName.isEmpty ? "" : " · \(song.albumName)"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(formatDuration(song.duration))
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.white.opacity(0.35))

            Button {
                onPlay()
                player.showStage = true
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
                    .background(Theme.accent.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .onTapGesture { onPlay() }
    }
}

struct KaraokeLineView: View {
    let line: LyricLine
    let currentTime: TimeInterval
    let isActive: Bool
    let onTap: () -> Void

    // 已唱部分统一亮青色（包含当前行已唱的字和所有唱过的历史行）
    private let sungColor = Color(red: 0.42, green: 0.95, blue: 1.0)
    private let upcomingColor = Color.white.opacity(0.38)
    private let currentWordTint = Color.white

    var body: some View {
        FlowLayout(spacing: 0, rowSpacing: 6) {
            ForEach(line.words) { word in
                let state = word.state(at: currentTime)
                Text(word.text)
                    .font(.system(size: isActive ? 26 : 23, weight: isActive ? .heavy : .bold, design: .rounded))
                    .foregroundStyle(color(for: state))
                    .shadow(color: shadowColor(for: state), radius: isActive ? 10 : 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(lineIsUnstarted ? 0.72 : 1.0)
        .scaleEffect(isActive ? 1.03 : 0.97, anchor: .leading)
        .animation(.easeOut(duration: 0.25), value: isActive)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }

    private var lineIsUnstarted: Bool {
        guard let first = line.words.first else { return currentTime < line.start }
        return currentTime < first.start
    }

    private func color(for state: LyricHighlightState) -> Color {
        switch state {
        case .sung: return sungColor
        case .active: return currentWordTint
        case .upcoming: return isActive ? upcomingColor : Color.white.opacity(0.30)
        }
    }

    private func shadowColor(for state: LyricHighlightState) -> Color {
        switch state {
        case .sung: return Theme.cyan.opacity(isActive ? 0.35 : 0.12)
        case .active: return Theme.cyan.opacity(0.75)
        case .upcoming: return .clear
        }
    }
}

struct VerticalSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = -12...12
    var accent: Color = Theme.cyan

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let ratio = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let clampedRatio = min(1, max(0, ratio))
            let knobY = h * CGFloat(1.0 - clampedRatio)

            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.09))
                    .frame(width: 6, height: h)
                    .position(x: w / 2, y: h / 2)

                Rectangle()
                    .fill(accent.opacity(0.85))
                    .frame(width: 4, height: max(0, h - knobY))
                    .position(x: w / 2, y: knobY + max(0, h - knobY) / 2)

                Circle()
                    .fill(Color.white)
                    .frame(width: 16, height: 16)
                    .shadow(color: accent.opacity(0.6), radius: 6)
                    .position(x: w / 2, y: min(h - 8, max(8, knobY)))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let y = min(h, max(0, gesture.location.y))
                        let r = 1.0 - Double(y / h)
                        value = range.lowerBound + r * (range.upperBound - range.lowerBound)
                    }
            )
        }
    }
}

struct SystemRoutePicker: UIViewRepresentable {
    var tint: UIColor = .white

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = tint
        view.activeTintColor = UIColor(Theme.cyan)
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
    }
}

struct EqualizerBarsIcon: View {
    var active: Bool
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.accentGradient)
                    .frame(width: 3, height: active ? 14 : 8)
                    .offset(y: active ? 0 : 0)
            }
        }
    }
}

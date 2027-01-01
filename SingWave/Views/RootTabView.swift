import SwiftUI

enum AppTab: Int, CaseIterable {
    case discover
    case stage
    case mixer
    case profile

    var title: String {
        switch self {
        case .discover: return "曲库"
        case .stage: return "K 歌舞台"
        case .mixer: return "调音台"
        case .profile: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .discover: return "waveform.circle"
        case .stage: return "mic.circle.fill"
        case .mixer: return "slider.horizontal.3"
        case .profile: return "person.crop.circle"
        }
    }
}

struct RootTabView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @State private var selectedTab: AppTab = .discover

    var body: some View {
        ZStack {
            AuroraBackground()

            Group {
                switch selectedTab {
                case .discover:
                    DiscoverView(selectedTab: $selectedTab)
                case .stage:
                    StageView(selectedTab: $selectedTab)
                case .mixer:
                    MixerView()
                case .profile:
                    ProfileView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if player.currentSong != nil, selectedTab != .stage {
                    MiniPlayerBar {
                        selectedTab = .stage
                    }
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                HStack(spacing: 4) {
                    ForEach(AppTab.allCases, id: \.self) { tab in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { selectedTab = tab }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 20, weight: .semibold))
                                Text(tab.title)
                                    .font(.system(size: 11, weight: selectedTab == tab ? .bold : .medium))
                            }
                            .foregroundStyle(selectedTab == tab ? Color.white : Color.white.opacity(0.45))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                if selectedTab == tab {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(Theme.accentGradient.opacity(0.26))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .stroke(Theme.accent.opacity(0.35), lineWidth: 1)
                                        )
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.4), radius: 20, y: 8)
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
            }
            .padding(.top, 4)
            .background(
                LinearGradient(colors: [Color.clear, Theme.bg.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            )
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: player.currentSong?.id != nil)
        .onChange(of: player.showStage) { _, newValue in
            if newValue {
                selectedTab = .stage
                player.showStage = false
            }
        }
        .overlay(alignment: .top) {
            if let toast = player.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(Theme.gold)
                    Text(toast).font(.system(size: 13.5, weight: .medium)).foregroundStyle(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18)))
                .padding(.top, 8)
                .padding(.horizontal, 24)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onAppear {
                    let current = toast
                    Task {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        if player.toastMessage == current { player.clearToast() }
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: player.toastMessage)
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject var player: PlayerController
    let onOpenStage: () -> Void

    var body: some View {
        if let song = player.currentSong {
            HStack(spacing: 12) {
                CoverImage(url: song.coverURL(size: 160), cornerRadius: 10)
                    .frame(width: 44, height: 44)
                    .overlay(alignment: .bottomTrailing) {
                        if player.isLoading {
                            ProgressView().tint(.white).scaleEffect(0.6).padding(4)
                        }
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(player.isLoading ? "正在加载伴奏…" : "\(song.artistText) · \(player.routeName)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)

                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)

                Button(action: onOpenStage, label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.cyan)
                        .frame(width: 32, height: 32)
                        .background(Theme.cyan.opacity(0.12), in: Circle())
                })
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .glassCard(cornerRadius: 20)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpenStage)
        }
    }
}

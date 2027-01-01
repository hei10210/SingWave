import SwiftUI

struct StageView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @Binding var selectedTab: AppTab

    @State private var showQueue = false

    private var lyricTime: TimeInterval { player.position + player.lyricOffset }

    private var activeLineIndex: Int? {
        guard !player.lyrics.isEmpty else { return nil }
        if lyricTime < player.lyrics[0].start - 0.4 { return nil }
        var result: Int? = 0
        for (i, line) in player.lyrics.enumerated() where line.start <= lyricTime {
            result = i
        }
        return result
    }

    var body: some View {
        ZStack {
            stageBackground

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, 8)

                if let song = player.currentSong {
                    lyricsSection(song: song)
                    controlDeck
                } else {
                    emptyStage
                }
            }
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .environmentObject(player)
        }
    }

    private var stageBackground: some View {
        ZStack {
            AuroraBackground()
            if let song = player.currentSong {
                GeometryReader { geo in
                    CoverImage(url: song.coverURL(size: 500), cornerRadius: 0, iconName: "music.note")
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(1.4)
                        .blur(radius: 55)
                        .opacity(0.42)
                }
                LinearGradient(
                    colors: [Color.black.opacity(0.45), Color.black.opacity(0.65), Color(red: 0.06, green: 0.04, blue: 0.14).opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(player.currentSong?.title ?? "K 歌舞台")
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Image(systemName: player.isBluetoothOutput ? "hifispeaker.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                    Text(player.routeName)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.cyan.opacity(0.95))
            }
            Spacer()
            if !player.lyrics.isEmpty {
                Text("\(player.lyrics.count) 行")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            }
            SystemRoutePicker(tint: .white)
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.1), in: Circle())
            Button {
                showQueue = true
            } label: {
                Image(systemName: "music.note.list")
                    .font(.system(size: 20))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private func lyricsSection(song: Song) -> some View {
        GeometryReader { geo in
            Group {
                if player.lyrics.isEmpty {
                    VStack(spacing: 14) {
                        Spacer()
                        if player.isLoading {
                            ProgressView().tint(Theme.cyan).scaleEffect(1.3)
                            Text("正在准备伴奏与歌词…")
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.65))
                        } else if !song.previewText.isEmpty {
                            Text("歌词预览")
                                .font(.caption)
                                .foregroundStyle(Theme.cyan.opacity(0.8))
                            Text(song.previewText.replacingOccurrences(of: "  ", with: "\n"))
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 28)
                        } else {
                            Image(systemName: "mic.circle").font(.system(size: 52)).foregroundStyle(Theme.accent.opacity(0.7))
                            Text("暂无歌词 · 尽情开唱")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 26) {
                                ForEach(player.lyrics) { line in
                                    KaraokeLineView(
                                        line: line,
                                        currentTime: lyricTime,
                                        isActive: player.lyrics.indices.contains(activeLineIndex ?? -1) && player.lyrics[activeLineIndex ?? 0].id == line.id,
                                        onTap: {
                                            player.seek(to: max(0, line.start - 0.15))
                                        }
                                    )
                                    .id(line.id)
                                }
                            }
                            .padding(.horizontal, 26)
                            .padding(.vertical, max(80, geo.size.height * 0.36))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .onChange(of: activeLineIndex) { _, newIndex in
                            if let idx = newIndex, player.lyrics.indices.contains(idx) {
                                withAnimation(.easeInOut(duration: 0.36)) {
                                    proxy.scrollTo(player.lyrics[idx].id, anchor: .center)
                                }
                            }
                        }
                        .onAppear {
                            if let idx = activeLineIndex {
                                proxy.scrollTo(player.lyrics[idx].id, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var controlDeck: some View {
        VStack(spacing: 12) {
            // Progress bar
            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { min(player.position, max(player.duration, 1)) },
                        set: { player.seek(to: $0) }
                    ),
                    in: 0...max(player.duration, 1)
                )
                .tint(Theme.cyan)
                HStack {
                    Text(formatDuration(player.position))
                    Spacer()
                    Text(formatDuration(player.duration > 0 ? player.duration : (player.currentSong?.duration ?? 0)))
                }
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 20)

            // Transport row
            HStack(spacing: 42) {
                Button { player.previous() } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button { player.togglePlayPause() } label: {
                    ZStack {
                        Circle()
                            .fill(Theme.accentGradient)
                            .frame(width: 70, height: 70)
                            .shadow(color: Theme.accent.opacity(0.5), radius: 18, y: 6)
                        if player.isLoading {
                            ProgressView().tint(.white).scaleEffect(1.2)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(Color.black.opacity(0.88))
                        }
                    }
                }
                .buttonStyle(.plain)

                Button { player.next() } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            // Quick sound capsules
            HStack(spacing: 10) {
                Menu {
                    ForEach(reverbPresetItems, id: \.id) { item in
                        Button {
                            player.reverbPreset = item.id
                            if item.id == 0 {
                                player.reverbMix = 0
                            } else if player.reverbMix <= 0 {
                                player.reverbMix = Double(item.defaultMix)
                            }
                        } label: {
                            HStack {
                                Text(item.name)
                                if player.reverbPreset == item.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    quickPill(icon: "waveform", text: player.reverbPreset == 0 ? "混响关" : "混响", active: player.reverbPreset != 0)
                }

                HStack(spacing: 6) {
                    Button {
                        player.pitchSemitones = max(-6, player.pitchSemitones - 1)
                    } label: {
                        Image(systemName: "minus").font(.system(size: 11, weight: .bold))
                    }
                    Text(pitchLabel)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .frame(minWidth: 30)
                    Button {
                        player.pitchSemitones = min(6, player.pitchSemitones + 1)
                    } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.09), in: Capsule())

                Button {
                    player.clearVoiceMode.toggle()
                } label: {
                    quickPill(icon: "bolt.fill", text: "清唱", active: player.clearVoiceMode)
                }
                .buttonStyle(.plain)

                Button {
                    player.micMuted.toggle()
                } label: {
                    quickPill(icon: player.micMuted ? "mic.slash.fill" : "mic.fill", text: "人声", active: !player.micMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            Button {
                selectedTab = .mixer
            } label: {
                HStack(spacing: 4) {
                    Text("均衡器与详细调音")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.cyan.opacity(0.8))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .padding(.horizontal, 12)
    }

    private func quickPill(icon: String, text: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11))
            Text(text).font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(active ? .white : .white.opacity(0.55))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(active ? Theme.accent.opacity(0.25) : Color.white.opacity(0.08), in: Capsule())
    }

    private var pitchLabel: String {
        let p = Int(player.pitchSemitones)
        if p == 0 { return "原调" }
        return p > 0 ? "+\(p)" : "\(p)"
    }

    private var emptyStage: some View {
        VStack(spacing: 20) {
            Spacer()
            ZStack {
                Circle().fill(Theme.accentGradient.opacity(0.18)).frame(width: 150, height: 150).blur(radius: 20)
                Circle().stroke(Theme.cyan.opacity(0.4), lineWidth: 1.5).frame(width: 112, height: 112)
                Image(systemName: "mic.fill").font(.system(size: 44)).foregroundStyle(Theme.accentGradient)
            }
            Text("连上蓝牙音箱，开口就是 KTV")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
            Text("伴奏与你的麦克风人声实时混合输出，\n支持逐字歌词、混响与升降调。")
                .font(.system(size: 13.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.55))

            Button {
                selectedTab = .discover
            } label: {
                Text("去曲库选一首歌")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.88))
                    .padding(.horizontal, 28)
                    .padding(.vertical, 13)
                    .background(Theme.accentGradient, in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, 32)
    }
}

struct QueueSheet: View {
    @EnvironmentObject var player: PlayerController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text("播放队列 · \(player.queue.count) 首")
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                List {
                    ForEach(player.queue) { song in
                        let idx = player.queue.firstIndex(where: { $0.id == song.id }) ?? 0
                        Button {
                            player.playFromQueue(index: idx)
                            dismiss()
                        } label: {
                            HStack {
                                Text("\(idx + 1)")
                                    .font(.system(size: 13, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.4))
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(song.title).font(.system(size: 15, weight: .medium)).foregroundStyle(player.currentSong?.id == song.id ? Theme.cyan : .white)
                                    Text(song.artistText).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                                }
                                Spacer()
                                if player.currentSong?.id == song.id {
                                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.cyan)
                                }
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.04))
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

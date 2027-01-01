import SwiftUI

struct MixerView: View {
    @EnvironmentObject var player: PlayerController
    @State private var eqTarget: Int = 0 // 0 = mic, 1 = music

    private let bandLabels = ["31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                eqCard
                reverbCard
                gainsCard
                Text("连接蓝牙音箱时默认使用手机麦克风收音，音箱保持立体声高音质输出。")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.horizontal, 4)
                Color.clear.frame(height: 8)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("调音台")
                    .font(.system(size: 32, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                HStack(spacing: 5) {
                    Circle().fill(player.isBluetoothOutput ? Color.green : Theme.cyan).frame(width: 6, height: 6)
                    Text(player.routeName)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer()
            HStack(spacing: 4) {
                SystemRoutePicker(tint: .white)
                    .frame(width: 34, height: 34)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.white.opacity(0.1), in: Capsule())
        }
    }

    private var eqCard: some View {
        VStack(spacing: 16) {
            HStack {
                Picker("EQ", selection: $eqTarget) {
                    Text("人声均衡").tag(0)
                    Text("伴奏均衡").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)

                Spacer()

                Button("重置") {
                    if eqTarget == 0 { player.resetMicEQ() } else { player.applyMusicPreset(musicEQPresets[0]) }
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.cyan)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let presets = eqTarget == 0 ? micEQPresets : musicEQPresets
                    ForEach(presets) { preset in
                        let selected = eqTarget == 0 ? player.micPresetID == preset.id : player.musicPresetID == preset.id
                        Button {
                            if eqTarget == 0 { player.applyMicPreset(preset) } else { player.applyMusicPreset(preset) }
                        } label: {
                            Text(preset.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(selected ? .white : .white.opacity(0.65))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .background(selected ? Theme.accentGradient.opacity(0.85) : Color.white.opacity(0.07), in: Capsule())
                                .overlay(Capsule().stroke(selected ? Color.white.opacity(0.3) : Color.white.opacity(0.08), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(0..<10, id: \.self) { i in
                        VStack(spacing: 6) {
                            VerticalSlider(
                                value: Binding(
                                    get: { eqTarget == 0 ? player.micBands[i] : player.musicBands[i] },
                                    set: { newVal in
                                        if eqTarget == 0 {
                                            player.micBands[i] = newVal
                                        } else {
                                            player.musicBands[i] = newVal
                                        }
                                    }
                                ),
                                accent: eqTarget == 0 ? Theme.cyan : Theme.pink
                            )
                            .frame(height: 148)

                            Text(bandLabels[i])
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }

                // dB values row
                HStack(spacing: 8) {
                    ForEach(0..<10, id: \.self) { i in
                        let v = eqTarget == 0 ? player.micBands[i] : player.musicBands[i]
                        Text(String(format: "%+.1f", v))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(abs(v) < 0.1 ? Color.white.opacity(0.3) : Theme.cyan.opacity(0.85))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private var reverbCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("空间与混响", icon: "waveform", color: Theme.accent)

            FlowLayout(spacing: 8, rowSpacing: 8) {
                ForEach(reverbPresetItems, id: \.id) { item in
                    let selected = player.reverbPreset == item.id
                    Button {
                        player.reverbPreset = item.id
                        if item.id == 0 {
                            player.reverbMix = 0
                        } else if player.reverbMix <= 0 {
                            player.reverbMix = Double(item.defaultMix)
                        }
                    } label: {
                        Text(item.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(selected ? .white : .white.opacity(0.7))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(selected ? Theme.neonGradient.opacity(0.85) : Color.white.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            paramSlider(title: "混响强度", value: $player.reverbMix, range: 0...100, format: { "\(Int($0))%" })

            Divider().background(Color.white.opacity(0.08))

            Toggle(isOn: $player.delayEnabled) {
                Label("回声效果 (Delay)", systemImage: "arrow.uturn.right.circle").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }
            .tint(Theme.accent)

            if player.delayEnabled {
                paramSlider(title: "延迟时间", value: $player.delayTime, range: 0.05...0.4, format: { String(format: "%.2fs", $0) })
                paramSlider(title: "回声反馈", value: $player.delayFeedback, range: 0...70, format: { "\(Int($0))%" })
                paramSlider(title: "回声量", value: $player.delayMix, range: 0...60, format: { "\(Int($0))%" })
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private var gainsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("增益与同步", icon: "slider.horizontal.3", color: Theme.cyan)

            // Mic level bar
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("麦克风实时电平").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Button { player.micMuted.toggle() } label: {
                        Image(systemName: player.micMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(player.micMuted ? Theme.pink : Theme.cyan)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [Theme.cyan, Theme.accent, Theme.pink], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, geo.size.width * CGFloat(min(1, player.micLevel))))
                            .animation(.easeOut(duration: 0.08), value: player.micLevel)
                    }
                }
                .frame(height: 8)
            }

            paramSlider(title: "人声音量", value: $player.micVolume, range: 0...2.0, format: { "\(Int($0 * 100))%" })
            paramSlider(title: "伴奏音量", value: $player.musicVolume, range: 0...1.5, format: { "\(Int($0 * 100))%" })

            Toggle(isOn: $player.clearVoiceMode) {
                Text("清唱模式（一键静音伴奏）").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }
            .tint(Theme.cyan)

            Divider().background(Color.white.opacity(0.08))

            HStack {
                Text("升降调（伴奏）").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                Spacer()
                Text(pitchLabel).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Theme.cyan)
                if player.pitchSemitones != 0 {
                    Button("归零") { player.pitchSemitones = 0 }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.leading, 4)
                }
            }
            Slider(value: $player.pitchSemitones, in: -6...6, step: 1)
                .tint(Theme.cyan)

            Divider().background(Color.white.opacity(0.08))

            paramSlider(title: "歌词延迟补偿", value: $player.lyricOffset, range: -0.2...0.8, format: { String(format: "%+.2fs", $0) })
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private func sectionHeader(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 15, weight: .semibold))
            Text(title).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.white)
        }
    }

    private func paramSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>, format: (Double) -> String) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text(format(value.wrappedValue)).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Theme.cyan)
            }
            Slider(value: value, in: range)
                .tint(Theme.cyan)
        }
    }

    private var pitchLabel: String {
        let p = Int(player.pitchSemitones)
        return p == 0 ? "原调" : (p > 0 ? "+\(p) 半音" : "\(p) 半音")
    }
}

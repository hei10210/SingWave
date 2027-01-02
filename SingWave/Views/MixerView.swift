import SwiftUI

private struct MixerSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let valueText: String

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Text(valueText)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.cyan)
            }
            Slider(value: $value, in: range)
                .tint(Theme.cyan)
        }
    }
}

struct MixerView: View {
    @EnvironmentObject var player: PlayerController
    @State private var eqTarget: Int = 0

    private let bandLabels = ["31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                latencyCard
                eqCard
                reverbCard
                gainsCard
                footerHint
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
    }

    private var latencyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("人声链路延迟")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Text("系统计约 \(player.latencyInputMs + player.latencyOutputMs) ms")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.cyan)
            }
            HStack(spacing: 10) {
                latencyStat(title: "麦克风采集", value: "\(player.latencyInputMs) ms")
                latencyStat(title: "音频缓冲", value: "\(player.latencyBufferMs) ms")
                latencyStat(title: "系统输出", value: "\(player.latencyOutputMs) ms")
            }
            Toggle(isOn: $player.lowLatencyDirect) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("人声极速直通").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Text("跳过混响/均衡/延时效果器，人声直接进音箱，再省约 20–40ms 处理延迟")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .tint(Theme.cyan)
            if player.isHFPOutput {
                Text("注意：当前音箱正走蓝牙通话（HFP）窄带通道，延迟和音质都会变差。请在「我的 → 播放设置」关闭「优先使用蓝牙耳机麦克风」，或点上方路由按钮手动切回蓝牙媒体音箱。")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if player.isBluetoothOutput {
                Text("已压到最低缓冲（目标 5ms，手机内链路约 15ms）。但 iPhone 到蓝牙音箱的 A2DP 传输与编码本身还有约 150–250ms 延迟（系统不计入上方输出数值，也不开放修改）。无线蓝牙做不到 50ms 内出声，需要 50ms 内请接有线音箱/耳机或用 2.4G 接收器。")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("非蓝牙输出已避开 A2DP 编码延迟；用有线音箱或耳机可将端到端延迟压到 30–50ms。")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
        .onAppear { player.refreshRouteInfo() }
    }

    private func latencyStat(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.cyan)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    private var footerHint: some View {
        VStack(spacing: 8) {
            Text("连接蓝牙音箱时默认使用手机麦克风收音，音箱保持立体声高音质输出。")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.42))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            Color.clear.frame(height: 8)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("调音台")
                    .font(.system(size: 32, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                HStack(spacing: 5) {
                    Circle()
                        .fill(player.isBluetoothOutput ? Color.green : Theme.cyan)
                        .frame(width: 6, height: 6)
                    Text(player.routeName)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer()
            SystemRoutePicker(tint: .white)
                .frame(width: 34, height: 34)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.1), in: Capsule())
        }
    }

    private var eqCard: some View {
        VStack(spacing: 16) {
            eqToolbar
            eqPresetStrip
            eqBandsGrid
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private var eqToolbar: some View {
        HStack {
            Picker("EQ", selection: $eqTarget) {
                Text("人声均衡").tag(0)
                Text("伴奏均衡").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 240)

            Spacer()

            Button("重置", action: resetCurrentEQ)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.cyan)
        }
    }

    private func resetCurrentEQ() {
        if eqTarget == 0 {
            player.resetMicEQ()
        } else {
            player.applyMusicPreset(musicEQPresets[0])
        }
    }

    private var eqPresetStrip: some View {
        let presets = eqTarget == 0 ? micEQPresets : musicEQPresets
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(presets) { preset in
                    eqPresetButton(preset)
                }
            }
        }
    }

    private func eqPresetButton(_ preset: EQPreset) -> some View {
        let selected = eqTarget == 0 ? player.micPresetID == preset.id : player.musicPresetID == preset.id
        let fillColor: Color = selected ? Theme.accent : Color.white.opacity(0.07)
        let textColor: Color = selected ? Color.white : Color.white.opacity(0.65)
        return Button {
            if eqTarget == 0 { player.applyMicPreset(preset) } else { player.applyMusicPreset(preset) }
        } label: {
            Text(preset.name)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(textColor)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(fillColor, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(selected ? 0.3 : 0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var eqBandsGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(0..<10, id: \.self) { i in
                    eqBandColumn(i)
                }
            }
            HStack(spacing: 8) {
                ForEach(0..<10, id: \.self) { i in
                    eqDbLabel(i)
                }
            }
        }
    }

    private func eqBandValue(_ i: Int) -> Double {
        eqTarget == 0 ? player.micBands[i] : player.musicBands[i]
    }

    private func setEQBand(_ i: Int, _ val: Double) {
        if eqTarget == 0 {
            player.micBands[i] = val
        } else {
            player.musicBands[i] = val
        }
    }

    private func eqBandColumn(_ i: Int) -> some View {
        VStack(spacing: 6) {
            VerticalSlider(
                value: Binding(
                    get: { eqBandValue(i) },
                    set: { setEQBand(i, $0) }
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

    private func eqDbLabel(_ i: Int) -> some View {
        let v = eqBandValue(i)
        let labelColor: Color = abs(v) < 0.1 ? Color.white.opacity(0.3) : Theme.cyan.opacity(0.85)
        return Text(String(format: "%+.1f", v))
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(labelColor)
            .frame(maxWidth: .infinity)
    }

    private var reverbCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("空间与混响", icon: "waveform", color: Theme.accent)
            reverbChips
            MixerSliderRow(
                title: "混响强度",
                value: $player.reverbMix,
                range: 0...100,
                valueText: "\(Int(player.reverbMix))%"
            )
            dividerLine
            delaySection
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private var reverbChips: some View {
        FlowLayout(spacing: 8, rowSpacing: 8) {
            ForEach(reverbPresetItems) { item in
                reverbChip(item)
            }
        }
    }

    private func reverbChip(_ item: ReverbPresetOption) -> some View {
        let selected = player.reverbPreset == item.id
        let bgColor: Color = selected ? Theme.accent : Color.white.opacity(0.07)
        return Button {
            player.reverbPreset = item.id
            if item.id == 0 {
                player.reverbMix = 0
            } else if player.reverbMix <= 0 {
                player.reverbMix = Double(item.defaultMix)
            }
        } label: {
            Text(item.name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.7))
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(bgColor, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var dividerLine: some View {
        Divider().background(Color.white.opacity(0.08))
    }

    private var delaySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $player.delayEnabled) {
                Label("回声效果 (Delay)", systemImage: "arrow.uturn.right.circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
            }
            .tint(Theme.accent)

            if player.delayEnabled {
                MixerSliderRow(
                    title: "延迟时间",
                    value: $player.delayTime,
                    range: 0.05...0.4,
                    valueText: String(format: "%.2fs", player.delayTime)
                )
                MixerSliderRow(
                    title: "回声反馈",
                    value: $player.delayFeedback,
                    range: 0...70,
                    valueText: "\(Int(player.delayFeedback))%"
                )
                MixerSliderRow(
                    title: "回声量",
                    value: $player.delayMix,
                    range: 0...60,
                    valueText: "\(Int(player.delayMix))%"
                )
            }
        }
    }

    private var gainsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("增益与同步", icon: "slider.horizontal.3", color: Theme.cyan)
            micLevelSection
            MixerSliderRow(
                title: "人声音量",
                value: $player.micVolume,
                range: 0...2.0,
                valueText: "\(Int(player.micVolume * 100))%"
            )
            MixerSliderRow(
                title: "伴奏音量",
                value: $player.musicVolume,
                range: 0...1.5,
                valueText: "\(Int(player.musicVolume * 100))%"
            )
            Toggle(isOn: $player.clearVoiceMode) {
                Text("清唱模式（一键静音伴奏）")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
            }
            .tint(Theme.cyan)
            dividerLine
            pitchSection
            dividerLine
            MixerSliderRow(
                title: "歌词延迟补偿",
                value: $player.lyricOffset,
                range: -0.2...0.8,
                valueText: String(format: "%+.2fs", player.lyricOffset)
            )
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    private var micLevelSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("麦克风实时电平")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Button {
                    player.micMuted.toggle()
                } label: {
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
    }

    private var pitchSection: some View {
        VStack(spacing: 8) {
            HStack {
                Text("升降调（伴奏）")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                Spacer()
                Text(pitchLabel)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.cyan)
                if player.pitchSemitones != 0 {
                    Button("归零") { player.pitchSemitones = 0 }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.leading, 4)
                }
            }
            Slider(value: $player.pitchSemitones, in: -6...6, step: 1)
                .tint(Theme.cyan)
        }
    }

    private func sectionHeader(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.system(size: 15, weight: .semibold))
            Text(title)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private var pitchLabel: String {
        let p = Int(player.pitchSemitones)
        if p == 0 { return "原调" }
        return p > 0 ? "+\(p) 半音" : "\(p) 半音"
    }
}

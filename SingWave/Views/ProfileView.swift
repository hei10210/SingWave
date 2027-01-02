import SwiftUI
import AVFoundation

struct ProfileView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var player: PlayerController
    @State private var showQRLogin = false
    @State private var cacheSizeText = "0 MB"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("我的")
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("v\(appVersion) (\(appBuild))")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.cyan)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .padding(.top, 4)

                accountCard
                backendCard
                playbackCard
                outputCard
                aboutCard
                Color.clear.frame(height: 8)
            }
            .padding(.horizontal, 16)
        }
        .sheet(isPresented: $showQRLogin) {
            QRLoginSheet()
                .environmentObject(app)
        }
        .task { cacheSizeText = currentCacheSizeText() }
    }

    private var accountCard: some View {
        VStack(spacing: 16) {
            if app.isLoggedIn {
                HStack(spacing: 14) {
                    AsyncImage(url: URL(string: app.avatarURL)) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            ZStack {
                                Circle().fill(Theme.accentGradient)
                                Image(systemName: "person.fill").foregroundStyle(.white).font(.title2)
                            }
                        }
                    }
                    .frame(width: 62, height: 62)
                    .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 5) {
                        Text(app.nickname.isEmpty ? "QQ 音乐用户" : app.nickname)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
                            Text("QQ 音乐已登录").font(.system(size: 12)).foregroundStyle(.green.opacity(0.9))
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await app.refreshBackendStatus() }
                    } label: {
                        Label("同步账号数据", systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.cyan)

                    Button {
                        Task { await app.logout() }
                    } label: {
                        Text("退出登录")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(Theme.pink.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.pink)
                }
            } else {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Theme.accentGradient.opacity(0.25)).frame(width: 58, height: 58)
                        Image(systemName: "q.circle.fill").font(.system(size: 30)).foregroundStyle(Theme.accentGradient)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("登录 QQ 音乐").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        Text("解锁个人歌单与会员音质链接").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                }

                Button {
                    showQRLogin = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode")
                        Text("扫码登录 QQ 音乐")
                    }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.88))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                Text("手机 QQ 扫码无需电脑；QQ 音乐 / 微信扫码需电脑后端在线")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 24)
    }

    private var backendCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(systemName: "server.rack").foregroundStyle(Theme.cyan)
                Text("音源与后端服务").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                Spacer()
                if app.checkingBackend { ProgressView().scaleEffect(0.7).tint(Theme.cyan) }
            }

            Toggle(isOn: $app.backendEnabled) {
                Text("连接 Folia 后端服务").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            }
            .tint(Theme.accent)

            if app.backendEnabled {
                TextField("http://192.168.0.111:3200", text: $app.backendURLString)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(.white)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(12)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.1)))

                HStack(spacing: 6) {
                    Circle().fill(app.backendConnected ? Color.green : Theme.pink).frame(width: 8, height: 8)
                    Text(app.backendConnected ? "后端连接正常（扫码/VIP 可用）" : "后端未连接，播放自动走 QQ 直连")
                        .font(.system(size: 12))
                        .foregroundStyle(app.backendConnected ? Color.green.opacity(0.9) : .white.opacity(0.55))
                    Spacer()
                    Button("重测") { Task { await app.refreshBackendStatus() } }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.cyan)
                }

                Button {
                    app.backendURLString = "http://192.168.0.111:3200"
                    app.backendEnabled = true
                } label: {
                    Text("重置为本机后端 192.168.0.111:3200")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
            }

            Text("不连后端也能直接搜索、手机 QQ 扫码登录和播放；连电脑后端可同步歌单与喜欢歌曲。")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(18)
        .glassCard(cornerRadius: 24)
    }

    private var playbackCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "music.note").foregroundStyle(Theme.accent)
                Text("播放设置").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            }

            HStack {
                Text("音质偏好").font(.system(size: 14)).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Picker("音质", selection: $player.quality) {
                    Text("无损优先").tag("flac")
                    Text("320K 优先").tag("320")
                    Text("AAC 优先").tag("m4a")
                    Text("流畅").tag("128")
                }
                .pickerStyle(.menu)
                .tint(Theme.cyan)
            }

            Toggle(isOn: $player.preferBluetoothMic) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("优先使用蓝牙耳机麦克风").font(.system(size: 14)).foregroundStyle(.white.opacity(0.85))
                    Text("开启后蓝牙音箱可能切为通话窄带音质").font(.system(size: 11)).foregroundStyle(.white.opacity(0.42))
                }
            }
            .tint(Theme.accent)

            HStack {
                Text("缓存歌曲 \(cacheSizeText)").font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.75))
                Spacer()
                Button("清理缓存") {
                    AudioCache.clearCache()
                    cacheSizeText = currentCacheSizeText()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Theme.cyan)
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 24)
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "hifispeaker.fill").foregroundStyle(Theme.cyan)
                Text("音频输出").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                Spacer()
                SystemRoutePicker(tint: .white).frame(width: 36, height: 36)
                    .padding(4)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            Text("当前输出：\(player.routeName)").font(.system(size: 13)).foregroundStyle(Theme.cyan)
            Toggle(isOn: $player.forceSpeakerOutput) {
                Text("强制手机扬声器（调试用）").font(.system(size: 14)).foregroundStyle(.white.opacity(0.8))
            }
            .tint(Theme.accent)
        }
        .padding(18)
        .glassCard(cornerRadius: 24)
    }

    private var aboutCard: some View {
        VStack(spacing: 8) {
            HStack {
                Text("声浪 K 歌").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text("版本 \(appVersion) (\(appBuild))").font(.system(size: 13, design: .rounded)).foregroundStyle(.white.opacity(0.6))
            }
            Text("QQ 音乐数据链路参考 Folia 播放器实现（musicu 直连 + qq-music-api 后端）")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.35))
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.6"
    }

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "7"
    }

    private func currentCacheSizeText() -> String {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SingWaveAudio")
        guard let urls = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.fileSizeKey]) else { return "0.0 MB" }
        var total: Int64 = 0
        for u in urls {
            if let size = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize { total += Int64(size) }
        }
        return String(format: "%.1f MB", Double(total) / 1_048_576.0)
    }
}

// MARK: - QR Login Sheet

private enum QRPhase {
    case loading
    case waiting
    case scanned
    case expired
    case confirmed
    case failed(String)
}

struct QRLoginSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var channel: String = "qq_direct"
    @State private var availableChannels: [String] = ["qq_direct", "qqmusic", "wechat"]
    @State private var phase: QRPhase = .loading
    @State private var qrSession: QRLoginSession?
    @State private var qrImage: UIImage?
    @State private var pollTask: Task<Void, Never>?
    @State private var statusMessage: String = "正在生成二维码…"

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    Text("QQ 音乐扫码登录")
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text(channel == "qq_direct" ? "手机 QQ 直接扫 · 无需电脑后端" : "此渠道需要电脑后端在线")
                        .font(.system(size: 12.5))
                        .foregroundStyle(channel == "qq_direct" ? Theme.cyan.opacity(0.85) : .white.opacity(0.5))
                }
                .padding(.top, 28)

                if !availableChannels.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(availableChannels, id: \.self) { ch in
                            Button {
                                guard channel != ch else { return }
                                channel = ch
                                Task { await generate() }
                            } label: {
                                Text(channelLabel(ch))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(channel == ch ? .white : .white.opacity(0.6))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(channel == ch ? Theme.accentGradient : LinearGradient(colors: [Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 244, height: 244)
                        .shadow(color: Theme.accent.opacity(0.35), radius: 30)

                    if let qrImage {
                        Image(uiImage: qrImage)
                            .resizable()
                            .interpolation(.none)
                            .scaledToFit()
                            .frame(width: 214, height: 214)
                    } else {
                        ProgressView().tint(Theme.accent).scaleEffect(1.4)
                    }

                    if case .loading = phase {
                        RoundedRectangle(cornerRadius: 28).fill(Color.white).frame(width: 244, height: 244)
                        ProgressView().tint(Theme.accent).scaleEffect(1.4)
                    }

                    if case .expired = phase {
                        RoundedRectangle(cornerRadius: 28).fill(Color.black.opacity(0.78)).frame(width: 244, height: 244)
                        Button { Task { await generate() } } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "arrow.clockwise.circle.fill").font(.largeTitle).foregroundStyle(Theme.cyan)
                                Text("点击刷新二维码").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if case .confirmed = phase {
                        RoundedRectangle(cornerRadius: 28).fill(Color.black.opacity(0.8)).frame(width: 244, height: 244)
                        VStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(.green)
                            Text("登录成功").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                }

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 8, height: 8)
                        Text(statusMessage)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    Text("二维码 2 分钟内有效")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.4))
                }

                if isFailedPhase {
                    Button { Task { await generate() } } label: {
                        Text("重新获取")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button("取消") { dismiss() }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.bottom, 20)
            }
            .padding(.horizontal, 20)
        }
        .task {
            await generate()
        }
        .onDisappear { pollTask?.cancel() }
    }

    private func channelLabel(_ ch: String) -> String {
        switch ch {
        case "qq_direct": return "手机QQ"
        case "qqmusic": return "QQ音乐"
        case "wechat": return "微信"
        default: return ch
        }
    }

    private var isFailedPhase: Bool {
        if case .failed(_) = phase { return true }
        return false
    }

    private var statusColor: Color {
        switch phase {
        case .scanned: return Theme.cyan
        case .confirmed: return .green
        case .failed, .expired: return Theme.pink
        default: return Theme.gold
        }
    }

    @MainActor
    private func generate() async {
        pollTask?.cancel()
        phase = .loading
        statusMessage = "正在生成二维码…"
        qrImage = nil

        if channel == "qq_direct" {
            await generateDirectQR()
            return
        }

        guard let backend = app.backendURL else {
            let msg = "此渠道需电脑后端在线，建议切换到「手机QQ」"
            phase = .failed(msg)
            statusMessage = msg
            return
        }

        do {
            let session = try await app.network.startQRLogin(channel: channel, backend: backend)
            qrSession = session
            qrImage = UIImage(data: session.imageData)
            phase = .waiting
            statusMessage = channel == "qqmusic" ? "请打开「QQ音乐」App 扫码" : "请打开「微信」扫码"

            let currentSession = session
            pollTask = Task {
                var networkFailures = 0
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if Task.isCancelled { return }
                    let result = await app.network.checkQRLogin(session: currentSession, backend: backend)
                    if Task.isCancelled { return }
                    await MainActor.run {
                        if case .failed(let msg) = result, msg == "网络异常" {
                            networkFailures += 1
                            if networkFailures < 5 { return }
                        } else {
                            networkFailures = 0
                        }
                        switch result {
                        case .waiting:
                            if case .scanned = self.phase { return }
                            self.phase = .waiting
                        case .scanned:
                            self.phase = .scanned
                            self.statusMessage = "已扫码，请在手机上点击确认"
                        case .confirmed(let cookie):
                            self.phase = .confirmed
                            self.statusMessage = "登录成功，正在同步账号数据…"
                            self.pollTask?.cancel()
                            Task {
                                await self.app.applyConfirmedLogin(cookie: cookie)
                                try? await Task.sleep(nanoseconds: 600_000_000)
                                self.dismiss()
                            }
                        case .expired:
                            self.phase = .expired
                            self.statusMessage = "二维码已过期，请刷新"
                            self.pollTask?.cancel()
                        case .failed(let msg):
                            self.phase = .failed(msg)
                            self.statusMessage = msg
                            self.pollTask?.cancel()
                        }
                    }
                }
            }
        } catch {
            let msg = "电脑后端连接失败，可切换到「手机QQ」免电脑扫码"
            phase = .failed(msg)
            statusMessage = msg
        }
    }

    @MainActor
    private func generateDirectQR() async {
        do {
            let result = try await PtloginQRService.shared.createQR()
            qrImage = UIImage(data: result.imageData)
            phase = .waiting
            statusMessage = "请打开「手机 QQ」扫码并确认登录"

            let qrsig = result.qrsig
            pollTask = Task {
                var networkFailures = 0
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if Task.isCancelled { return }
                    do {
                        let state = try await PtloginQRService.shared.poll(qrsig: qrsig)
                        if Task.isCancelled { return }
                        networkFailures = 0
                        await MainActor.run {
                            switch state {
                            case .waiting:
                                if case .scanned = self.phase { return }
                                self.phase = .waiting
                            case .scanned:
                                self.phase = .scanned
                                self.statusMessage = "已扫码，请在手机 QQ 上点「同意登录」"
                            case .expired:
                                self.phase = .expired
                                self.statusMessage = "二维码已过期，点击刷新"
                                self.pollTask?.cancel()
                            case .authorized(let credential):
                                self.phase = .confirmed
                                self.statusMessage = "登录成功"
                                self.pollTask?.cancel()
                                Task {
                                    await self.app.applyDirectLogin(credential: credential)
                                    try? await Task.sleep(nanoseconds: 600_000_000)
                                    self.dismiss()
                                }
                            }
                        }
                    } catch {
                        if Task.isCancelled { return }
                        networkFailures += 1
                        if networkFailures >= 5 {
                            await MainActor.run {
                                self.phase = .failed("网络连接不稳定，请重试")
                                self.statusMessage = "网络连接不稳定，请点击重新获取"
                            }
                            return
                        }
                    }
                }
            }
        } catch {
            let msg = "二维码生成失败：\(error.localizedDescription)"
            phase = .failed(msg)
            statusMessage = msg
        }
    }
}

import Foundation
import AVFoundation

enum KaraokeAudioError: LocalizedError {
    case sessionFailed(String)
    case engineStartFailed(String)

    var errorDescription: String? {
        switch self {
        case .sessionFailed(let msg): return msg
        case .engineStartFailed(let msg): return msg
        }
    }
}

/// Real-time karaoke mixer:
///  - Music: AVAudioPlayerNode -> TimePitch -> 10-band EQ -> MusicMixer -> mainMixer
///  - Mic:   inputNode -> MicInputMixer (mono->stereo bridge) -> MicEQ -> Reverb -> Delay -> MicMixer -> mainMixer
/// Hard-won format rules (fixes -10868 kAudioUnitErr_InvalidFormat):
///  1. AVAudioUnitReverb only accepts 2-channel stereo input; raw mic is 1ch mono.
///     Route mic through `micInputMixer` (an AVAudioMixerNode) which converts mono & sample rate
///     to an explicit stereo float32 `outFmt` matching hardware output sample rate.
///  2. Never pre-connect downstream edges with `format: nil` at init and later change upstream rate.
///     Rebuild graph edges topologically while engine is stopped, using `file.processingFormat`
///     on the music unit chain and `musicGainMixer` for final sample-rate conversion to `outFmt`.
///  3. Never install tap on `mainMixerNode`; keep `setPreferredIOBufferDuration` non-fatal.
final class KaraokeAudioEngine: NSObject {
    let engine = AVAudioEngine()

    // Music chain
    private let musicPlayer = AVAudioPlayerNode()
    private let musicTimePitch = AVAudioUnitTimePitch()
    private let musicEQ = AVAudioUnitEQ(numberOfBands: 10)
    private let musicGainMixer = AVAudioMixerNode()

    // Mic chain (`micInputMixer` bridges mono hardware input to stereo effect chain)
    private let micInputMixer = AVAudioMixerNode()
    private let micEQ = AVAudioUnitEQ(numberOfBands: 10)
    private let micReverb = AVAudioUnitReverb()
    private let micDelay = AVAudioUnitDelay()
    private let micGainMixer = AVAudioMixerNode()

    private var audioFile: AVAudioFile?
    private var duration: TimeInterval = 0
    private var anchorPosition: TimeInterval = 0
    private var anchorHostTime: TimeInterval = 0
    private var playing = false
    private var loadGeneration: UInt64 = 0
    private var segmentID: UInt64 = 0
    private var generationLock = NSLock()

    private var micConnected = false
    private var tapsInstalled = false
    private var currentPreferBluetoothMic = false
    private var micGraphFailedOnce = false
    private var currentPitchCents: Float = 0
    private var currentReverbRaw = 0
    private var lastAppliedReverbPresetRaw: Int = -1
    private var isRecoveringGraph = false
    private var suppressRouteRecoveryUntil: TimeInterval = 0
    private var lastRecoveryAttemptAt: TimeInterval = 0

    var onTrackFinished: (() -> Void)?
    var onMicLevel: ((Float) -> Void)?
    var onSpectrum: (([Float]) -> Void)?
    var onRouteChanged: (() -> Void)?
    var onPlaybackError: ((String) -> Void)?
    var onWarning: ((String) -> Void)?
    var onPlaybackInterrupted: (() -> Void)?

    private let eqFrequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    override init() {
        super.init()
        attachAllNodes()
        configureEQNodes()
        micReverb.wetDryMix = 22
        micReverb.bypass = false
        micDelay.delayTime = 0.18
        micDelay.feedback = 25
        micDelay.lowPassCutoff = 7000
        micDelay.wetDryMix = 20
        micDelay.bypass = true
        musicTimePitch.pitch = 0
        musicTimePitch.rate = 1
        musicTimePitch.overlap = 8
        musicTimePitch.bypass = true
        musicGainMixer.outputVolume = 0.85
        micGainMixer.outputVolume = 1.0
        engine.mainMixerNode.outputVolume = 1.0

        NotificationCenter.default.addObserver(
            self, selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleMediaReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleConfigurationChange(_:)),
            name: NSNotification.Name.AVAudioEngineConfigurationChange, object: engine
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Graph topology

    private func attachAllNodes() {
        [musicPlayer, musicTimePitch, musicEQ, musicGainMixer,
         micInputMixer, micEQ, micReverb, micDelay, micGainMixer].forEach {
            engine.attach($0)
        }
    }

    private func configureEQNodes() {
        for (index, freq) in eqFrequencies.enumerated() {
            for eq in [micEQ, musicEQ] {
                let band = eq.bands[index]
                band.filterType = .parametric
                band.frequency = freq
                band.bandwidth = 1.0
                band.gain = 0
                band.bypass = false
            }
        }
        micEQ.globalGain = 0
        musicEQ.globalGain = 0
    }

    private func stereoOutputFormat() -> AVAudioFormat {
        var sr = engine.mainMixerNode.outputFormat(forBus: 0).sampleRate
        if sr < 8000 { sr = AVAudioSession.sharedInstance().sampleRate }
        if sr < 8000 { sr = 48000 }
        return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sr, channels: 2, interleaved: false)
            ?? AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    }

    /// Rebuild all graph edges from source to sink. MUST be called while `engine.isRunning == false`.
    func rebuildConnections(
        fileFormat: AVAudioFormat?,
        includeMic: Bool,
        micSourceOverride: AVAudioNode? = nil,
        micSourceFormat: AVAudioFormat? = nil
    ) {
        precondition(!engine.isRunning, "rebuildConnections must run while engine is stopped")

        // Disconnect every edge we own cleanly (engine is stopped).
        engine.disconnectNodeOutput(engine.inputNode)
        if let override = micSourceOverride { engine.disconnectNodeOutput(override) }
        engine.disconnectNodeOutput(micInputMixer)
        engine.disconnectNodeOutput(micEQ)
        engine.disconnectNodeOutput(micReverb)
        engine.disconnectNodeOutput(micDelay)
        engine.disconnectNodeOutput(micGainMixer)
        engine.disconnectNodeOutput(musicPlayer)
        engine.disconnectNodeOutput(musicTimePitch)
        engine.disconnectNodeOutput(musicEQ)
        engine.disconnectNodeOutput(musicGainMixer)
        micConnected = false
        invalidateScheduledSegments()

        let outFmt = stereoOutputFormat()
        engine.mainMixerNode.outputVolume = 1.0

        // Mic chain: mixer converts mono + hardware sample rate to stereo outFmt before Reverb.
        if includeMic {
            if let source = micSourceOverride {
                engine.connect(source, to: micInputMixer, format: micSourceFormat)
            } else {
                try? engine.inputNode.setVoiceProcessingEnabled(false)
                engine.connect(engine.inputNode, to: micInputMixer, format: nil)
            }
            if UserDefaults.standard.bool(forKey: "singwave_low_latency_direct") {
                // Ultra-low-latency direct monitor: skip EQ / Reverb / Delay audio units entirely.
                engine.disconnectNodeOutput(micInputMixer)
                engine.connect(micInputMixer, to: micGainMixer, format: outFmt)
                engine.connect(micGainMixer, to: engine.mainMixerNode, format: outFmt)
            } else {
                engine.connect(micInputMixer, to: micEQ, format: outFmt)
                engine.connect(micEQ, to: micReverb, format: outFmt)
                engine.connect(micReverb, to: micDelay, format: outFmt)
                engine.connect(micDelay, to: micGainMixer, format: outFmt)
                engine.connect(micGainMixer, to: engine.mainMixerNode, format: outFmt)
            }
            micConnected = true
        }

        // Music chain: player/timePitch/EQ run at file's processingFormat; musicGainMixer converts to outFmt.
        let mf: AVAudioFormat
        if let fileFormat, fileFormat.channelCount > 0, fileFormat.sampleRate > 0 {
            mf = fileFormat
        } else {
            mf = outFmt
        }
        engine.connect(musicPlayer, to: musicTimePitch, format: mf)
        engine.connect(musicTimePitch, to: musicEQ, format: mf)
        engine.connect(musicEQ, to: musicGainMixer, format: mf)
        engine.connect(musicGainMixer, to: engine.mainMixerNode, format: outFmt)
    }

    private func installTapsIfNeeded() {
        guard !tapsInstalled else { return }
        tapsInstalled = true

        micGainMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self = self, let data = buffer.floatChannelData else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            let channels = max(1, Int(buffer.format.channelCount))
            var sum: Float = 0
            for ch in 0..<channels {
                let ptr = data[ch]
                var i = 0
                while i < count {
                    sum += ptr[i] * ptr[i]
                    i += 2
                }
            }
            let samples = Float(count * channels) / 2.0
            let rms = sqrtf(sum / max(1, samples))
            DispatchQueue.main.async { self.onMicLevel?(min(1.0, rms * 6.0)) }
        }

        // Spectrum from musicGainMixer output bus (never mainMixerNode) via Goertzel filters.
        var spectrumCacheSR: Double = 0
        var coeffs: [Double] = []
        let spectrumFreqs: [Double] = [40, 70, 120, 180, 260, 380, 550, 800, 1100, 1600, 2300, 3200, 4500, 6500, 9500, 13000]
        musicGainMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self = self, let data = buffer.floatChannelData else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            let sampleRate = buffer.format.sampleRate
            if spectrumCacheSR != sampleRate || coeffs.isEmpty {
                spectrumCacheSR = sampleRate
                coeffs = spectrumFreqs.map { 2 * cos(2 * Double.pi * min(sampleRate * 0.45, $0) / sampleRate) }
            }
            let ptr = data[0]
            let stride = count > 1024 ? 2 : 1
            let n = count / stride
            var bars = [Float](repeating: 0, count: 16)
            for b in 0..<16 {
                let c = coeffs[b]
                var s1 = 0.0, s2 = 0.0
                var idx = 0
                for _ in 0..<n {
                    let s0 = Double(ptr[idx]) + c * s1 - s2
                    s2 = s1
                    s1 = s0
                    idx += stride
                }
                let power = s1 * s1 + s2 * s2 - c * s1 * s2
                let mag = sqrt(max(0, power)) / Double(max(1, n))
                bars[b] = min(1.0, Float(pow(mag, 0.75)) * 2.6)
            }
            DispatchQueue.main.async { self.onSpectrum?(bars) }
        }
    }

    // MARK: - Session & Engine lifecycle

    private func configureSession(preferBluetoothMic: Bool, useMic: Bool? = nil) throws {
        let session = AVAudioSession.sharedInstance()
        let micGranted = useMic ?? (session.recordPermission == .granted)
        let category: AVAudioSession.Category = micGranted ? .playAndRecord : .playback
        let options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP, .allowAirPlay, .defaultToSpeaker]

        do {
            try session.setCategory(category, mode: .default, options: options)
        } catch {
            throw KaraokeAudioError.sessionFailed("设置音频会话失败：\(error.localizedDescription)")
        }

        // Select built-in mic BEFORE activation to avoid a second route reconfiguration after start.
        if micGranted && !preferBluetoothMic, let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(builtIn)
        }

        // Request 5ms hardware I/O buffer (iOS clamps to minimum supported if 5ms is unavailable).
        try? session.setPreferredIOBufferDuration(0.005)
        do {
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            do {
                try session.setActive(true)
            } catch {
                throw KaraokeAudioError.sessionFailed("激活音频输出失败：\(error.localizedDescription)")
            }
        }
    }

    var latencyStats: (inputMs: Int, outputMs: Int, bufferMs: Int) {
        let s = AVAudioSession.sharedInstance()
        return (
            Int((s.inputLatency * 1000).rounded()),
            Int((s.outputLatency * 1000).rounded()),
            Int((s.ioBufferDuration * 1000).rounded())
        )
    }

    private func rawStartEngine() throws {
        installTapsIfNeeded()
        engine.prepare()
        try engine.start()
        guard engine.isRunning else {
            throw KaraokeAudioError.engineStartFailed("音频引擎未能进入运行状态")
        }
    }

    /// Stop engine, rebuild connections with current file format, and start.
    /// If mic chain causes a format error, fall back to music-only so playback still produces sound.
    private func startGraph(fileFormat: AVAudioFormat?, preferMic: Bool) throws {
        if engine.isRunning { engine.stop() }
        musicPlayer.stop()
        engine.reset()
        invalidateScheduledSegments()
        // Ignore session/engine notifications triggered by our own rebuild for a short window.
        suppressRouteRecoveryUntil = ProcessInfo.processInfo.systemUptime + 1.5

        let micAllowed = preferMic && !micGraphFailedOnce
            && AVAudioSession.sharedInstance().recordPermission == .granted
        if micAllowed {
            do {
                try configureSession(preferBluetoothMic: currentPreferBluetoothMic, useMic: true)
                rebuildConnections(fileFormat: fileFormat, includeMic: true)
                try rawStartEngine()
                return
            } catch {
                engine.stop()
                engine.reset()
                micGraphFailedOnce = true
                // Fallback: keep accompaniment working even if hardware mic route rejects format.
                try? configureSession(preferBluetoothMic: currentPreferBluetoothMic, useMic: false)
                rebuildConnections(fileFormat: fileFormat, includeMic: false)
                do {
                    try rawStartEngine()
                    onWarning?("麦克风链路暂时不可用，已先播放伴奏")
                    return
                } catch {
                    throw error
                }
            }
        } else {
            try configureSession(preferBluetoothMic: currentPreferBluetoothMic, useMic: false)
            rebuildConnections(fileFormat: fileFormat, includeMic: false)
            try rawStartEngine()
        }
    }

    private static func friendlyErrorBrief(_ error: Error) -> String {
        let ns = error as NSError
        if ns.code == -10868 {
            return "输入格式不匹配 -10868"
        }
        return "错误 \(ns.code)"
    }

    var isEngineRunning: Bool { engine.isRunning }
    var hasLoadedFile: Bool { audioFile != nil }
    var isActivelyPlaying: Bool { playing && engine.isRunning }

    private func invalidateScheduledSegments() {
        generationLock.lock()
        segmentID &+= 1
        generationLock.unlock()
    }

    private func nextSegmentID() -> UInt64 {
        generationLock.lock()
        defer { generationLock.unlock() }
        segmentID &+= 1
        return segmentID
    }

    private var currentSegmentID: UInt64 {
        generationLock.lock()
        defer { generationLock.unlock() }
        return segmentID
    }

    static func shouldFireTrackFinished(
        segmentID: UInt64,
        currentSegmentID: UInt64,
        isPlaying: Bool,
        position: TimeInterval,
        duration: TimeInterval
    ) -> Bool {
        guard isPlaying, segmentID == currentSegmentID, duration > 0 else { return false }
        return position >= max(0, duration - 2.0)
    }

    func musicPlayerStopForTest() { musicPlayer.stop() }

    func refreshMicChain(preferBluetoothMic: Bool? = nil) {
        if let prefer = preferBluetoothMic { currentPreferBluetoothMic = prefer }
        micGraphFailedOnce = false
        let wasPlaying = playing
        let pos = currentPosition
        let fmt = audioFile?.processingFormat
        if wasPlaying { pause() }
        do {
            try startGraph(fileFormat: fmt, preferMic: true)
            if wasPlaying, audioFile != nil {
                anchorPosition = pos
                scheduleSegment(from: pos, gen: currentGeneration)
                musicPlayer.play()
                anchorHostTime = ProcessInfo.processInfo.systemUptime
                playing = true
            }
            onRouteChanged?()
        } catch {
            playing = false
            onPlaybackError?(error.localizedDescription)
        }
    }

    // MARK: - Playback controls

    func loadAndPlay(fileURL: URL, startAt: TimeInterval = 0) throws {
        generationLock.lock()
        loadGeneration &+= 1
        let gen = loadGeneration
        generationLock.unlock()

        let file = try AVAudioFile(forReading: fileURL)
        let sr = file.processingFormat.sampleRate > 0 ? file.processingFormat.sampleRate : file.fileFormat.sampleRate
        duration = Double(file.length) / max(1, sr)

        try startGraph(fileFormat: file.processingFormat, preferMic: true)

        audioFile = file
        anchorPosition = max(0, startAt)
        scheduleSegment(from: anchorPosition, gen: gen)
        musicPlayer.play()
        anchorHostTime = ProcessInfo.processInfo.systemUptime
        playing = true
        guard engine.isRunning else {
            throw KaraokeAudioError.engineStartFailed("音频引擎启动后未运行")
        }
    }

    private func scheduleSegment(from offset: TimeInterval, gen: UInt64) {
        guard let file = audioFile else { return }
        let seg = nextSegmentID()
        let sr = file.processingFormat.sampleRate
        let clampedStart = max(0, min(duration, offset))
        let startFrame = AVAudioFramePosition(clampedStart * sr)
        let maxFrames = AVAudioFrameCount(max(0, file.length - startFrame))
        guard maxFrames > 0 else { return }
        musicPlayer.scheduleSegment(file, startingFrame: startFrame, frameCount: maxFrames, at: nil) { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.generationLock.lock()
                let currentGen = self.loadGeneration
                self.generationLock.unlock()
                guard gen == currentGen else { return }
                let pos = self.currentPosition
                guard Self.shouldFireTrackFinished(
                    segmentID: seg,
                    currentSegmentID: self.currentSegmentID,
                    isPlaying: self.playing && self.engine.isRunning,
                    position: pos,
                    duration: self.duration
                ) else { return }
                self.playing = false
                self.anchorPosition = self.duration
                self.onTrackFinished?()
            }
        }
    }

    func pause() {
        guard playing else { return }
        anchorPosition = currentPosition
        musicPlayer.pause()
        playing = false
        invalidateScheduledSegments()
    }

    func resume() {
        guard audioFile != nil, !playing else { return }
        do {
            if !engine.isRunning {
                try startGraph(fileFormat: audioFile?.processingFormat, preferMic: true)
            } else {
                try configureSession(preferBluetoothMic: currentPreferBluetoothMic)
            }
            if anchorPosition >= duration - 0.2 { anchorPosition = 0 }
            musicPlayer.stop()
            scheduleSegment(from: anchorPosition, gen: currentGeneration)
            musicPlayer.play()
            anchorHostTime = ProcessInfo.processInfo.systemUptime
            playing = true
        } catch {
            playing = false
            onPlaybackError?(error.localizedDescription)
        }
    }

    private var currentGeneration: UInt64 {
        generationLock.lock()
        defer { generationLock.unlock() }
        return loadGeneration
    }

    func seek(to seconds: TimeInterval) {
        guard let file = audioFile else { return }
        let clamped = max(0, min(duration, seconds))
        let wasPlaying = playing
        let gen: UInt64 = {
            generationLock.lock()
            loadGeneration &+= 1
            let g = loadGeneration
            generationLock.unlock()
            return g
        }()
        musicPlayer.stop()
        anchorPosition = clamped
        playing = wasPlaying
        if wasPlaying {
            do {
                if !engine.isRunning {
                    try startGraph(fileFormat: file.processingFormat, preferMic: true)
                } else {
                    try configureSession(preferBluetoothMic: currentPreferBluetoothMic)
                }
                scheduleSegment(from: clamped, gen: gen)
                musicPlayer.play()
                anchorHostTime = ProcessInfo.processInfo.systemUptime
            } catch {
                playing = false
                onPlaybackError?(error.localizedDescription)
            }
        }
    }

    func stopPlayback() {
        generationLock.lock()
        loadGeneration &+= 1
        segmentID &+= 1
        generationLock.unlock()
        musicPlayer.stop()
        playing = false
        audioFile = nil
        anchorPosition = 0
    }

    var currentPosition: TimeInterval {
        guard playing, audioFile != nil else { return anchorPosition }
        if let nodeTime = musicPlayer.lastRenderTime,
           let playerTime = musicPlayer.playerTime(forNodeTime: nodeTime),
           playerTime.sampleRate > 0 {
            let frames = Double(playerTime.sampleTime)
            if frames >= 0 {
                let pos = anchorPosition + frames / playerTime.sampleRate
                return duration > 0 ? min(duration, pos) : max(0, pos)
            }
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - anchorHostTime
        let pos = anchorPosition + max(0, elapsed)
        return duration > 0 ? min(duration, pos) : pos
    }

    // MARK: - Parameters

    func setMicEQ(bands: [Double]) {
        applyEQ(micEQ, bands: bands)
    }

    func setMusicEQ(bands: [Double]) {
        applyEQ(musicEQ, bands: bands)
    }

    private func applyEQ(_ eq: AVAudioUnitEQ, bands: [Double]) {
        let count = min(eq.bands.count, bands.count)
        for i in 0..<count {
            eq.bands[i].gain = Float(max(-24.0, min(24.0, bands[i])))
        }
    }

    func setMicVolume(_ value: Double) {
        micGainMixer.outputVolume = Float(max(0, min(3.0, value)))
    }

    func setMusicVolume(_ value: Double) {
        musicGainMixer.outputVolume = Float(max(0, min(2.0, value)))
    }

    func setPitch(semitones: Double) {
        let clamped = max(-12.0, min(12.0, semitones))
        currentPitchCents = Float(clamped * 100.0)
        musicTimePitch.pitch = currentPitchCents
        musicTimePitch.bypass = abs(currentPitchCents) < 0.5
    }

    func setReverb(presetRawValue: Int, wetMix: Double) {
        currentReverbRaw = presetRawValue
        if presetRawValue <= 0 || wetMix <= 0.5 {
            micReverb.bypass = true
            lastAppliedReverbPresetRaw = -1
        } else {
            micReverb.bypass = false
            applyReverbPreset()
            micReverb.wetDryMix = Float(max(0, min(100, wetMix)))
        }
    }

    private func applyReverbPreset() {
        if lastAppliedReverbPresetRaw != currentReverbRaw {
            lastAppliedReverbPresetRaw = currentReverbRaw
            let preset = reverbPresetItems.first(where: { $0.id == currentReverbRaw })?.preset ?? .largeRoom
            micReverb.loadFactoryPreset(preset)
        }
    }

    func setDelay(enabled: Bool, delayTime: Double, feedback: Double, mix: Double) {
        micDelay.bypass = !enabled
        micDelay.delayTime = max(0.01, min(2.0, delayTime))
        micDelay.feedback = Float(max(0, min(95, feedback)))
        micDelay.wetDryMix = Float(max(0, min(100, mix)))
    }

    func forceSpeaker(_ on: Bool) {
        let session = AVAudioSession.sharedInstance()
        try? session.overrideOutputAudioPort(on ? .speaker : .none)
    }

    // MARK: - Route info

    var routeName: String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let first = outputs.first else { return "扬声器" }
        switch first.portType {
        case .bluetoothA2DP, .bluetoothLE:
            return "蓝牙音箱 · \(first.portName)"
        case .bluetoothHFP:
            return "蓝牙耳机/免提 · \(first.portName)"
        case .headphones, .usbAudio:
            return first.portName
        case .builtInSpeaker:
            return "本机扬声器"
        case .builtInReceiver:
            return "听筒（请切换输出设备）"
        default:
            return first.portName
        }
    }

    var isBluetoothOutput: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            $0.portType == .bluetoothA2DP || $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE
        }
    }

    var isHFPOutput: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains {
            $0.portType == .bluetoothHFP
        }
    }

    func applyLowLatencyDirectSetting() {
        guard audioFile != nil else { return }
        refreshMicChain(preferBluetoothMic: currentPreferBluetoothMic)
    }

    // MARK: - Recovery & Notifications

    private func recoverAfterRouteEvent() {
        guard !isRecoveringGraph else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // While engine is running, AVAudioEngine + AVAudioMixerNode handle route & sample-rate
        // changes automatically. Never stop/rebuild it from its own configuration notifications.
        guard !engine.isRunning else {
            onRouteChanged?()
            return
        }
        guard playing, audioFile != nil else {
            onRouteChanged?()
            return
        }
        if now < suppressRouteRecoveryUntil { return }
        guard now - lastRecoveryAttemptAt > 2.0 else { return }

        isRecoveringGraph = true
        lastRecoveryAttemptAt = now
        suppressRouteRecoveryUntil = now + 2.0
        defer { isRecoveringGraph = false }
        let pos = currentPosition
        let gen = currentGeneration
        musicPlayer.stop()
        playing = false
        do {
            try startGraph(fileFormat: audioFile?.processingFormat, preferMic: true)
            anchorPosition = pos
            scheduleSegment(from: pos, gen: gen)
            musicPlayer.play()
            anchorHostTime = ProcessInfo.processInfo.systemUptime
            playing = true
            onRouteChanged?()
        } catch {
            playing = false
            onPlaybackError?(error.localizedDescription)
        }
    }

    @objc private func handleRouteChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.recoverAfterRouteEvent()
        }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        if type == .began {
            let pos = currentPosition
            musicPlayer.pause()
            playing = false
            anchorPosition = pos
            invalidateScheduledSegments()
            DispatchQueue.main.async { [weak self] in self?.onPlaybackInterrupted?() }
        } else if type == .ended {
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                DispatchQueue.main.async { [weak self] in self?.resume() }
            }
        }
    }

    @objc private func handleMediaReset(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.recoverAfterRouteEvent() }
    }

    @objc private func handleConfigurationChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.recoverAfterRouteEvent() }
    }
}

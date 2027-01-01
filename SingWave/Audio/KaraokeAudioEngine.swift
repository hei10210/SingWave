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
///  - Music: AVAudioPlayerNode -> TimePitch (key shift) -> 10-band EQ -> MusicVolume -> mainMixer
///  - Mic:   inputNode -> MicEQ -> Reverb -> Delay -> MicVolume -> mainMixer
/// Design rules learned from device testing:
///  1. `setPreferredIOBufferDuration` failure on Bluetooth A2DP must NEVER skip `setActive(true)`.
///  2. Never install a tap on `mainMixerNode` (known to stall output with hardware input attached).
///  3. Connect `inputNode` with `format: nil` and build mic chain idempotently (not rebuilt per song).
///  4. Engine start errors are thrown / reported, never swallowed while UI pretends to play.
///  5. Playback position comes from real rendered frames (`lastRenderTime`/`playerTime`).
final class KaraokeAudioEngine: NSObject {
    let engine = AVAudioEngine()

    // Music chain
    private let musicPlayer = AVAudioPlayerNode()
    private let musicTimePitch = AVAudioUnitTimePitch()
    private let musicEQ = AVAudioUnitEQ(numberOfBands: 10)
    private let musicGainMixer = AVAudioMixerNode()

    // Mic chain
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
    private var generationLock = NSLock()

    private var micInputConnected = false
    private var tapsInstalled = false
    private var currentPreferBluetoothMic = false
    private var currentPitchCents: Float = 0
    private var currentMusicBands: [Double] = Array(repeating: 0, count: 10)
    private var currentMicBands: [Double] = Array(repeating: 0, count: 10)
    private var currentReverbRaw = 0
    private var lastAppliedReverbPresetRaw: Int = -1

    var onTrackFinished: (() -> Void)?
    var onMicLevel: ((Float) -> Void)?
    var onSpectrum: (([Float]) -> Void)?
    var onRouteChanged: (() -> Void)?
    var onPlaybackError: ((String) -> Void)?
    var onPlaybackInterrupted: (() -> Void)?

    private let eqFrequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    override init() {
        super.init()
        setupMusicChainOnce()
        setupMicDownstreamOnce()
        configureEQNodes()
        applyReverbPreset()
        musicTimePitch.overlap = 8
        micDelay.delayTime = 0.18
        micDelay.feedback = 25
        micDelay.lowPassCutoff = 7000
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

    // MARK: - Static graph (built once)

    private func setupMusicChainOnce() {
        let main = engine.mainMixerNode
        engine.attach(musicPlayer)
        engine.attach(musicTimePitch)
        engine.attach(musicEQ)
        engine.attach(musicGainMixer)
        engine.connect(musicTimePitch, to: musicEQ, format: nil)
        engine.connect(musicEQ, to: musicGainMixer, format: nil)
        engine.connect(musicGainMixer, to: main, format: nil)
        musicGainMixer.outputVolume = 0.85
        musicTimePitch.bypass = true
        main.outputVolume = 1.0
    }

    private func setupMicDownstreamOnce() {
        engine.attach(micEQ)
        engine.attach(micReverb)
        engine.attach(micDelay)
        engine.attach(micGainMixer)
        engine.connect(micEQ, to: micReverb, format: nil)
        engine.connect(micReverb, to: micDelay, format: nil)
        engine.connect(micDelay, to: micGainMixer, format: nil)
        engine.connect(micGainMixer, to: engine.mainMixerNode, format: nil)
        micGainMixer.outputVolume = 1.0
        micDelay.bypass = true
    }

    private func configureEQNodes() {
        for (index, freq) in eqFrequencies.enumerated() {
            let band = micEQ.bands[index]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false

            let mBand = musicEQ.bands[index]
            mBand.filterType = .parametric
            mBand.frequency = freq
            mBand.bandwidth = 1.0
            mBand.gain = 0
            mBand.bypass = false
        }
    }

    private func installTapsIfNeeded() {
        guard !tapsInstalled else { return }
        tapsInstalled = true

        micGainMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self = self, let data = buffer.floatChannelData else { return }
            let count = Int(buffer.frameLength)
            guard count > 0 else { return }
            var sum: Float = 0
            let channels = Int(buffer.format.channelCount)
            for ch in 0..<max(1, channels) {
                let ptr = data[ch]
                for i in 0..<count { sum += ptr[i] * ptr[i] }
            }
            let rms = sqrtf(sum / Float(count * max(1, channels)))
            DispatchQueue.main.async { self.onMicLevel?(min(1.0, rms * 6.0)) }
        }

        // Spectrum from music output bus (never from mainMixerNode!) via Goertzel band energies.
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

    private func configureSession(preferBluetoothMic: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        let micGranted = session.recordPermission == .granted
        let category: AVAudioSession.Category = micGranted ? .playAndRecord : .playback
        let options: AVAudioSession.CategoryOptions = micGranted
            ? [.allowBluetoothA2DP, .allowAirPlay, .defaultToSpeaker]
            : [.allowBluetoothA2DP, .allowAirPlay, .defaultToSpeaker]

        do {
            try session.setCategory(category, mode: .default, options: options)
        } catch {
            throw KaraokeAudioError.sessionFailed("设置音频会话失败：\(error.localizedDescription)")
        }

        // Non-fatal: many Bluetooth speakers reject 20ms IO buffer request.
        // Previously `try` here jumped over `setActive(true)` and caused 100% silence.
        try? session.setPreferredIOBufferDuration(0.02)

        do {
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            // Retry plain setActive once (interruption settling).
            do {
                try session.setActive(true)
            } catch {
                throw KaraokeAudioError.sessionFailed("激活音频输出失败：\(error.localizedDescription)")
            }
        }

        if micGranted && !preferBluetoothMic, let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(builtIn)
        }
    }

    private func ensureMicChain() {
        let micGranted = AVAudioSession.sharedInstance().recordPermission == .granted
        if micInputConnected && !micGranted {
            // Permission revoked: disconnect input node only, keep downstream chain intact.
            engine.disconnectNodeInput(micEQ)
            micInputConnected = false
            return
        }
        guard micGranted, !micInputConnected else { return }
        // Opt out of automatic voice processing so iOS does not switch output to HFP or duck music.
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        // `format: nil` lets AVAudioEngine use native hardware input format and insert conversion.
        engine.connect(engine.inputNode, to: micEQ, format: nil)
        micInputConnected = true
    }

    private func startEngineIfNeeded() throws {
        installTapsIfNeeded()
        guard !engine.isRunning else { return }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            // Clean restart once on configuration change failure
            engine.stop()
            engine.prepare()
            do {
                try engine.start()
            } catch {
                throw KaraokeAudioError.engineStartFailed("音频引擎启动失败：\(error.localizedDescription)")
            }
        }
        guard engine.isRunning else {
            throw KaraokeAudioError.engineStartFailed("音频引擎未能进入运行状态")
        }
    }

    var isEngineRunning: Bool { engine.isRunning }
    var isActivelyPlaying: Bool { playing && engine.isRunning }

    func refreshMicChain(preferBluetoothMic: Bool? = nil) {
        if let prefer = preferBluetoothMic { currentPreferBluetoothMic = prefer }
        do {
            try configureSession(preferBluetoothMic: currentPreferBluetoothMic)
            if micInputConnected || AVAudioSession.sharedInstance().recordPermission == .granted {
                let wasRunning = engine.isRunning
                if wasRunning { engine.stop() }
                if micInputConnected {
                    engine.disconnectNodeInput(micEQ)
                    micInputConnected = false
                }
                ensureMicChain()
                if wasRunning {
                    engine.prepare()
                    try engine.start()
                }
            }
            onRouteChanged?()
        } catch {
            onPlaybackError?(error.localizedDescription)
        }
    }

    // MARK: - Playback controls

    func loadAndPlay(fileURL: URL, startAt: TimeInterval = 0) throws {
        generationLock.lock()
        loadGeneration &+= 1
        let gen = loadGeneration
        generationLock.unlock()

        try configureSession(preferBluetoothMic: currentPreferBluetoothMic)
        ensureMicChain()

        let file = try AVAudioFile(forReading: fileURL)
        let fileSampleRate = file.processingFormat.sampleRate > 0 ? file.processingFormat.sampleRate : file.fileFormat.sampleRate
        duration = Double(file.length) / max(1, fileSampleRate)

        musicPlayer.stop()
        engine.disconnectNodeOutput(musicPlayer)
        engine.connect(musicPlayer, to: musicTimePitch, format: file.processingFormat)

        try startEngineIfNeeded()

        audioFile = file
        anchorPosition = startAt
        scheduleSegment(from: startAt, gen: gen)
        musicPlayer.play()
        anchorHostTime = ProcessInfo.processInfo.systemUptime
        playing = true
    }

    private func scheduleSegment(from offset: TimeInterval, gen: UInt64) {
        guard let file = audioFile else { return }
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
                self.playing = false
                self.onTrackFinished?()
            }
        }
    }

    func pause() {
        guard playing else { return }
        anchorPosition = currentPosition
        musicPlayer.pause()
        playing = false
    }

    func resume() {
        guard audioFile != nil, !playing else { return }
        do {
            try configureSession(preferBluetoothMic: currentPreferBluetoothMic)
            ensureMicChain()
            try startEngineIfNeeded()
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
        if wasPlaying {
            do {
                try configureSession(preferBluetoothMic: currentPreferBluetoothMic)
                try startEngineIfNeeded()
                scheduleSegment(from: clamped, gen: gen)
                musicPlayer.play()
                anchorHostTime = ProcessInfo.processInfo.systemUptime
                playing = true
            } catch {
                playing = false
                onPlaybackError?(error.localizedDescription)
            }
        }
    }

    func stopPlayback() {
        generationLock.lock()
        loadGeneration &+= 1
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
        // Fallback to wall clock only if render timestamps not yet available
        let elapsed = ProcessInfo.processInfo.systemUptime - anchorHostTime
        let pos = anchorPosition + max(0, elapsed)
        return duration > 0 ? min(duration, pos) : pos
    }

    // MARK: - Parameters

    func setMicEQ(bands: [Double]) {
        currentMicBands = bands
        applyEQ(micEQ, bands: bands)
    }

    func setMusicEQ(bands: [Double]) {
        currentMusicBands = bands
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

    // MARK: - Notifications

    @objc private func handleRouteChange(_ note: Notification) {
        let typeValue = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.onRouteChanged?()
            try? self.configureSession(preferBluetoothMic: self.currentPreferBluetoothMic)
            if self.playing, !self.engine.isRunning {
                // Route switch stopped engine: restart cleanly
                do {
                    try self.startEngineIfNeeded()
                    self.musicPlayer.play()
                } catch {
                    self.playing = false
                    self.onPlaybackError?("切换音频设备后播放中断：\(error.localizedDescription)")
                }
            }
            _ = typeValue
        }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        if type == .began {
            anchorPosition = currentPosition
            musicPlayer.pause()
            playing = false
            DispatchQueue.main.async { [weak self] in
                self?.onPlaybackInterrupted?()
            }
        } else if type == .ended {
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                DispatchQueue.main.async { [weak self] in self?.resume() }
            }
        }
    }

    @objc private func handleMediaReset(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.micInputConnected = false
            do {
                try self.configureSession(preferBluetoothMic: self.currentPreferBluetoothMic)
                self.ensureMicChain()
                try self.startEngineIfNeeded()
                if self.playing { self.musicPlayer.play() }
            } catch {
                self.onPlaybackError?(error.localizedDescription)
            }
        }
    }

    @objc private func handleConfigurationChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.onRouteChanged?()
            if self.playing, !self.engine.isRunning {
                do {
                    try self.configureSession(preferBluetoothMic: self.currentPreferBluetoothMic)
                    try self.startEngineIfNeeded()
                    self.musicPlayer.play()
                } catch {
                    self.playing = false
                    self.onPlaybackError?(error.localizedDescription)
                }
            }
        }
    }
}

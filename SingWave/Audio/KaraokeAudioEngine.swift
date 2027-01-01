import Foundation
import AVFoundation
import UIKit

struct EQPreset: Identifiable {
    let id: Int
    let name: String
    let bands: [Double]
    let reverbPreset: Int?
    let reverbMix: Double?
}

let micEQPresets: [EQPreset] = [
    EQPreset(id: 0, name: "原声", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 1, name: "甜美人声", bands: [-2, -1, 0, 1, 2, 3, 4, 4, 3, 2], reverbPreset: 3, reverbMix: 24),
    EQPreset(id: 2, name: "磁性低音", bands: [4, 4, 3, 1, 0, -1, 1, 2, 1, 0], reverbPreset: 1, reverbMix: 20),
    EQPreset(id: 3, name: "KTV 包厢", bands: [3, 2, 0, -1, 1, 2, 3, 3, 2, 1], reverbPreset: 4, reverbMix: 32),
    EQPreset(id: 4, name: "清澈透亮", bands: [0, 0, -1, -1, 0, 2, 3, 4, 4, 3], reverbPreset: 1, reverbMix: 22),
    EQPreset(id: 5, name: "摇滚现场", bands: [4, 3, 2, 0, -1, 1, 2, 3, 4, 4], reverbPreset: 3, reverbMix: 18)
]

let musicEQPresets: [EQPreset] = [
    EQPreset(id: 0, name: "原声", bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 1, name: "流行", bands: [2, 1, 0, -1, 1, 3, 3, 2, 2, 1], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 2, name: "摇滚", bands: [4, 3, 2, 0, -1, 1, 2, 3, 4, 4], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 3, name: "古典大厅", bands: [2, 1, 0, 0, 1, 1, 2, 3, 2, 2], reverbPreset: nil, reverbMix: nil),
    EQPreset(id: 4, name: "重低音", bands: [5, 4, 3, 1, 0, -1, -1, 0, 1, 1], reverbPreset: nil, reverbMix: nil)
]

struct ReverbPresetOption: Identifiable {
    let id: Int
    let name: String
    let preset: AVAudioUnitReverbPreset
    let defaultMix: Float
}

let reverbPresetItems: [ReverbPresetOption] = [
    ReverbPresetOption(id: 0, name: "关闭", preset: .smallRoom, defaultMix: 0),
    ReverbPresetOption(id: 1, name: "小房间", preset: .smallRoom, defaultMix: 20),
    ReverbPresetOption(id: 2, name: "录音棚", preset: .mediumRoom, defaultMix: 26),
    ReverbPresetOption(id: 3, name: "KTV 包厢", preset: .largeRoom, defaultMix: 32),
    ReverbPresetOption(id: 4, name: "音乐厅", preset: .largeHall, defaultMix: 38),
    ReverbPresetOption(id: 5, name: "教堂混响", preset: .cathedral, defaultMix: 45)
]

final class KaraokeAudioEngine: NSObject {
    private let engine = AVAudioEngine()
    private let musicPlayer = AVAudioPlayerNode()
    private let musicTimePitch = AVAudioUnitTimePitch()
    private let musicEQ = AVAudioUnitEQ(numberOfBands: 10)
    private let musicGainMixer = AVAudioMixerNode()

    private let micEQ = AVAudioUnitEQ(numberOfBands: 10)
    private let micReverb = AVAudioUnitReverb()
    private let micDelay = AVAudioUnitDelay()
    private let micGainMixer = AVAudioMixerNode()

    private let eqFrequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    private var micChainConnected = false
    private var currentFile: AVAudioFile?
    private var fileSampleRate: Double = 44100
    private var playGeneration: Int = 0

    private var anchorPosition: TimeInterval = 0
    private var anchorHostTime: TimeInterval = 0
    private var playing = false

    private var tapsInstalled = false
    private var lastMeterTime: TimeInterval = 0

    // Published to UI on main thread
    var onMicLevel: ((Float) -> Void)?
    var onSpectrum: (([Float]) -> Void)?
    var onTrackFinished: (() -> Void)?
    var onRouteChanged: (() -> Void)?

    private(set) var isBluetoothOutput = false
    private(set) var routeName = "扬声器"

    override init() {
        super.init()
        setupEQ(micEQ)
        setupEQ(musicEQ)
        micReverb.loadFactoryPreset(.mediumRoom)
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

        musicGainMixer.outputVolume = 1.0
        micGainMixer.outputVolume = 1.0

        attachNodes()
        connectMusicStaticChain()

        NotificationCenter.default.addObserver(self, selector: #selector(handleRouteChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleMediaReset(_:)), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupEQ(_ eq: AVAudioUnitEQ) {
        for i in 0..<10 {
            eq.bands[i].filterType = .parametric
            eq.bands[i].frequency = eqFrequencies[i]
            eq.bands[i].bandwidth = 1.0
            eq.bands[i].gain = 0
            eq.bands[i].bypass = false
        }
        eq.globalGain = 0
    }

    private func attachNodes() {
        engine.attach(musicPlayer)
        engine.attach(musicTimePitch)
        engine.attach(musicEQ)
        engine.attach(musicGainMixer)

        engine.attach(micEQ)
        engine.attach(micReverb)
        engine.attach(micDelay)
        engine.attach(micGainMixer)
    }

    private func connectMusicStaticChain() {
        // Input edge to musicPlayer is (re)connected per file sample rate; downstream uses nil format.
        engine.connect(musicTimePitch, to: musicEQ, format: nil)
        engine.connect(musicEQ, to: musicGainMixer, format: nil)
        engine.connect(musicGainMixer, to: engine.mainMixerNode, format: nil)
    }

    // MARK: - Session & routing

    func configureSession(preferBluetoothMic: Bool = false) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .allowAirPlay, .defaultToSpeaker])
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            if !preferBluetoothMic, let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                try? session.setPreferredInput(builtIn)
            }
        } catch {
            print("[Audio] Session config error: \(error.localizedDescription)")
        }
        updateRouteInfo()
    }

    func ensureMicChain(preferBluetoothMic: Bool = false) {
        configureSession(preferBluetoothMic: preferBluetoothMic)
        guard AVAudioSession.sharedInstance().recordPermission == .granted else {
            installTapsIfNeeded()
            startEngineIfNeeded()
            return
        }
        let inputNode = engine.inputNode
        engine.disconnectNodeOutput(micEQ)
        // Rebuild mic chain cleanly from inputNode onward.
        engine.disconnectNodeInput(micEQ)

        var format = inputNode.outputFormat(forBus: 0)
        if format.channelCount == 0 || format.sampleRate <= 0 {
            format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        }

        engine.connect(inputNode, to: micEQ, format: format)
        engine.connect(micEQ, to: micReverb, format: nil)
        engine.connect(micReverb, to: micDelay, format: nil)
        engine.connect(micDelay, to: micGainMixer, format: nil)
        engine.connect(micGainMixer, to: engine.mainMixerNode, format: nil)
        micChainConnected = true

        installTapsIfNeeded()
        startEngineIfNeeded()
    }

    func startEngineIfNeeded() {
        if !engine.isRunning {
            engine.prepare()
            do {
                try engine.start()
            } catch {
                print("[Audio] Engine start error: \(error.localizedDescription)")
            }
        }
    }

    private func installTapsIfNeeded() {
        guard !tapsInstalled else { return }
        tapsInstalled = true

        micGainMixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self = self else { return }
            let rms = Self.rmsLevel(buffer: buffer)
            let now = Date().timeIntervalSince1970
            guard now - self.lastMeterTime >= 0.03 else { return }
            self.lastMeterTime = now
            let level = min(1.0, rms * 3.0)
            DispatchQueue.main.async {
                self.onMicLevel?(level)
            }
        }

        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self = self else { return }
            let bars = Self.simpleBands(buffer: buffer, count: 14)
            DispatchQueue.main.async {
                self.onSpectrum?(bars)
            }
        }
    }

    private static func rmsLevel(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        let ptr = channelData[0]
        var sum: Float = 0
        let stride = max(1, frames / 512)
        var count: Float = 0
        var i = 0
        while i < frames {
            let s = ptr[i]
            sum += s * s
            count += 1
            i += stride
        }
        return sqrt(sum / max(count, 1))
    }

    private static func simpleBands(buffer: AVAudioPCMBuffer, count: Int) -> [Float] {
        guard let channelData = buffer.floatChannelData else { return Array(repeating: 0, count: count) }
        let frames = Int(buffer.frameLength)
        guard frames > count else { return Array(repeating: 0, count: count) }
        let ptr = channelData[0]
        var result = [Float](repeating: 0, count: count)
        let chunk = frames / count
        for b in 0..<count {
            var peak: Float = 0
            // Energy decays faster for higher pseudo-bands via subsampling to give multi-band feel
            let step = max(1, b / 3)
            var j = b * chunk
            while j < min(frames, (b + 1) * chunk) {
                let v = abs(ptr[j])
                if v > peak { peak = v }
                j += step
            }
            result[b] = min(1.0, peak * (1.6 - Float(b) * 0.05))
        }
        return result
    }

    // MARK: - Parameters

    func setMicEQ(bands: [Double]) {
        for i in 0..<min(10, bands.count) {
            micEQ.bands[i].gain = Float(bands[i])
        }
    }

    func setMusicEQ(bands: [Double]) {
        for i in 0..<min(10, bands.count) {
            musicEQ.bands[i].gain = Float(bands[i])
        }
    }

    func setMicVolume(_ value: Double) {
        micGainMixer.outputVolume = Float(max(0, min(3.0, value)))
    }

    func setMusicVolume(_ value: Double) {
        musicGainMixer.outputVolume = Float(max(0, min(2.0, value)))
    }

    func setPitch(semitones: Double) {
        let clamped = max(-12, min(12, semitones))
        musicTimePitch.pitch = Float(clamped * 100.0)
        musicTimePitch.bypass = abs(clamped) < 0.01
    }

    func setReverb(presetRawValue: Int, wetMix: Double) {
        if presetRawValue <= 0 || wetMix <= 0.5 {
            micReverb.bypass = true
        } else {
            micReverb.bypass = false
            let preset = reverbPresetItems.first(where: { $0.id == presetRawValue })?.preset ?? .largeRoom
            micReverb.loadFactoryPreset(preset)
            micReverb.wetDryMix = Float(max(0, min(100, wetMix)))
        }
    }

    func setDelay(enabled: Bool, delayTime: Double, feedback: Double, mix: Double) {
        micDelay.bypass = !enabled || mix <= 0.5
        micDelay.delayTime = max(0.01, min(0.5, delayTime))
        micDelay.feedback = Float(max(0, min(80, feedback)))
        micDelay.wetDryMix = Float(max(0, min(100, mix)))
    }

    // MARK: - Playback

    var currentPosition: TimeInterval {
        guard playing else { return anchorPosition }
        let elapsed = (ProcessInfo.processInfo.systemUptime - anchorHostTime)
        return anchorPosition + elapsed
    }

    func loadAndPlay(fileURL: URL, startAt: TimeInterval = 0) throws {
        playGeneration += 1
        let gen = playGeneration

        ensureMicChainIfMissing()
        musicPlayer.stop()

        let file = try AVAudioFile(forReading: fileURL)
        currentFile = file
        fileSampleRate = file.processingFormat.sampleRate

        engine.disconnectNodeOutput(musicPlayer)
        engine.connect(musicPlayer, to: musicTimePitch, format: file.processingFormat)

        startEngineIfNeeded()
        scheduleCurrentSegment(from: startAt, generation: gen)
        musicPlayer.play()
        anchorPosition = startAt
        anchorHostTime = ProcessInfo.processInfo.systemUptime
        playing = true
        updateRouteInfo()
    }

    private func ensureMicChainIfMissing() {
        if AVAudioSession.sharedInstance().recordPermission != .granted {
            startEngineIfNeeded()
            return
        }
        if !micChainConnected {
            ensureMicChain()
        } else {
            startEngineIfNeeded()
        }
    }

    func refreshMicChain() {
        ensureMicChain()
    }

    private func scheduleCurrentSegment(from startAt: TimeInterval, generation: Int) {
        guard let file = currentFile else { return }
        let startFrame = AVAudioFramePosition(max(0, startAt) * fileSampleRate)
        let totalFrames = file.length
        guard startFrame < totalFrames else { return }
        let count = AVAudioFrameCount(min(Int64(UInt32.max), totalFrames - startFrame))
        let remainingSeconds = Double(totalFrames - startFrame) / fileSampleRate
        if remainingSeconds < 0.2 { return }

        musicPlayer.scheduleSegment(
            file,
            startingFrame: startFrame,
            frameCount: count,
            at: nil
        ) { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard generation == self.playGeneration, self.playing else { return }
                self.playing = false
                self.anchorPosition = Double(totalFrames) / self.fileSampleRate
                self.onTrackFinished?()
            }
        }
    }

    func pause() {
        guard playing else { return }
        anchorPosition = currentPosition
        playing = false
        musicPlayer.pause()
    }

    func resume() {
        guard !playing, currentFile != nil else { return }
        let durationSec = Double(currentFile?.length ?? 0) / fileSampleRate
        if anchorPosition >= durationSec - 0.3 {
            seek(to: 0)
            return
        }
        startEngineIfNeeded()
        musicPlayer.play()
        anchorHostTime = ProcessInfo.processInfo.systemUptime
        playing = true
    }

    func seek(to seconds: TimeInterval) {
        guard let file = currentFile else { return }
        playGeneration += 1
        let gen = playGeneration
        let durationSec = Double(file.length) / fileSampleRate
        let clamped = max(0, min(durationSec, seconds))
        let wasPlaying = playing
        musicPlayer.stop()
        anchorPosition = clamped
        anchorHostTime = ProcessInfo.processInfo.systemUptime
        playing = wasPlaying
        scheduleCurrentSegment(from: clamped, generation: gen)
        if wasPlaying {
            startEngineIfNeeded()
            musicPlayer.play()
        }
    }

    func stopPlayback() {
        playGeneration += 1
        musicPlayer.stop()
        playing = false
        anchorPosition = 0
        currentFile = nil
    }

    // MARK: - Route & interruptions

    func updateRouteInfo() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        isBluetoothOutput = outputs.contains { $0.portType == .bluetoothA2DP || $0.portType == .bluetoothLE }
        if let first = outputs.first {
            switch first.portType {
            case .bluetoothA2DP, .bluetoothLE: routeName = "蓝牙音箱 · \(first.portName)"
            case .headphones: routeName = first.portName
            case .builtInSpeaker: routeName = "iPhone 扬声器"
            case .builtInReceiver: routeName = "手机听筒"
            default: routeName = first.portName
            }
        }
    }

    func forceSpeaker(_ speaker: Bool) {
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .speaker : .none)
        } catch { }
        updateRouteInfo()
    }

    @objc private func handleRouteChange(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.updateRouteInfo()
            self.onRouteChanged?()
            // Keep mic format aligned with current hardware after route switch.
            if self.micChainConnected, self.engine.isRunning {
                if AVAudioSession.sharedInstance().recordPermission != .granted { return }
                let inFmt = self.engine.inputNode.outputFormat(forBus: 0)
                if inFmt.sampleRate > 0, abs(inFmt.sampleRate - self.micEQ.inputFormat(forBus: 0).sampleRate) > 1 {
                    self.ensureMicChain()
                }
            }
        }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch type {
            case .began:
                if self.playing {
                    self.pause()
                }
            case .ended:
                self.startEngineIfNeeded()
                if self.musicPlayer.isPlaying || self.currentFile != nil {
                    self.resume()
                }
            @unknown default:
                break
            }
        }
    }

    @objc private func handleMediaReset(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.micChainConnected = false
            self.ensureMicChain()
        }
    }
}

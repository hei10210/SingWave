import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import Combine

@MainActor
final class PlayerController: ObservableObject {
    let audioEngine = KaraokeAudioEngine()

    // Queue & playback
    @Published private(set) var queue: [Song] = []
    @Published private(set) var currentSong: Song?
    @Published private(set) var currentIndex: Int = -1
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var position: Double = 0
    @Published var lyrics: [LyricLine] = []
    @Published var showStage: Bool = false
    @Published var toastMessage: String?

    // Live meters
    @Published var micLevel: Float = 0
    @Published var spectrum: [Float] = Array(repeating: 0.05, count: 14)
    @Published var routeName: String = "扬声器"
    @Published var isBluetoothOutput: Bool = false
    @Published var isHFPOutput: Bool = false
    @Published var latencyInputMs: Int = 0
    @Published var latencyOutputMs: Int = 0
    @Published var latencyBufferMs: Int = 0

    // Audio parameters (persisted)
    @Published var micBands: [Double] { didSet { audioEngine.setMicEQ(bands: micBands); scheduleSave() } }
    @Published var musicBands: [Double] { didSet { audioEngine.setMusicEQ(bands: musicBands); scheduleSave() } }
    @Published var micPresetID: Int { didSet { scheduleSave() } }
    @Published var musicPresetID: Int { didSet { scheduleSave() } }
    @Published var micVolume: Double { didSet { applyMicVolume(); scheduleSave() } }
    @Published var musicVolume: Double { didSet { applyMusicVolume(); scheduleSave() } }
    @Published var pitchSemitones: Double { didSet { audioEngine.setPitch(semitones: pitchSemitones); scheduleSave() } }
    @Published var reverbPreset: Int { didSet { audioEngine.setReverb(presetRawValue: reverbPreset, wetMix: reverbMix); scheduleSave() } }
    @Published var reverbMix: Double { didSet { audioEngine.setReverb(presetRawValue: reverbPreset, wetMix: reverbMix); scheduleSave() } }
    @Published var delayEnabled: Bool { didSet { applyDelay(); scheduleSave() } }
    @Published var delayTime: Double { didSet { applyDelay(); scheduleSave() } }
    @Published var delayFeedback: Double { didSet { applyDelay(); scheduleSave() } }
    @Published var delayMix: Double { didSet { applyDelay(); scheduleSave() } }
    @Published var lyricOffset: Double { didSet { scheduleSave() } }
    @Published var quality: String { didSet { scheduleSave() } }
    @Published var preferBluetoothMic: Bool { didSet { audioEngine.refreshMicChain(preferBluetoothMic: preferBluetoothMic); scheduleSave() } }
    @Published var lowLatencyDirect: Bool { didSet { audioEngine.applyLowLatencyDirectSetting() } }
    @Published var micMuted: Bool { didSet { applyMicVolume(); scheduleSave() } }
    @Published var clearVoiceMode: Bool { didSet { applyMusicVolume(); scheduleSave() } }
    @Published var forceSpeakerOutput: Bool { didSet { audioEngine.forceSpeaker(forceSpeakerOutput); refreshRouteInfo(); scheduleSave() } }

    // Injected by AppState
    var backendURLProvider: (() -> URL?)?
    var sessionCookieProvider: (() -> String?)?

    private var loadTask: Task<Void, Never>?
    private var loadGeneration: UUID = UUID()
    private var positionTimer: Timer?
    private var saveWorkItem: DispatchWorkItem?
    private var remoteCommandsRegistered = false
    private var userPaused: Bool = false
    private var latencyTick: Int = 0

    private static let defaultsKey = "singwave_audio_settings_v1"

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.defaultsKey),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            micBands = Self.doubleArray(dict["micBands"], fallback: Array(repeating: 0, count: 10))
            musicBands = Self.doubleArray(dict["musicBands"], fallback: Array(repeating: 0, count: 10))
            micPresetID = (dict["micPresetID"] as? NSNumber)?.intValue ?? 0
            musicPresetID = (dict["musicPresetID"] as? NSNumber)?.intValue ?? 0
            micVolume = (dict["micVolume"] as? NSNumber)?.doubleValue ?? 1.0
            musicVolume = (dict["musicVolume"] as? NSNumber)?.doubleValue ?? 0.85
            pitchSemitones = (dict["pitchSemitones"] as? NSNumber)?.doubleValue ?? 0.0
            reverbPreset = (dict["reverbPreset"] as? NSNumber)?.intValue ?? 2
            reverbMix = (dict["reverbMix"] as? NSNumber)?.doubleValue ?? 24.0
            delayEnabled = (dict["delayEnabled"] as? Bool) ?? false
            delayTime = (dict["delayTime"] as? NSNumber)?.doubleValue ?? 0.18
            delayFeedback = (dict["delayFeedback"] as? NSNumber)?.doubleValue ?? 25.0
            delayMix = (dict["delayMix"] as? NSNumber)?.doubleValue ?? 22.0
            lyricOffset = (dict["lyricOffset"] as? NSNumber)?.doubleValue ?? 0.15
            quality = (dict["quality"] as? String) ?? "320"
            preferBluetoothMic = (dict["preferBluetoothMic"] as? Bool) ?? false
            micMuted = (dict["micMuted"] as? Bool) ?? false
            clearVoiceMode = (dict["clearVoiceMode"] as? Bool) ?? false
            forceSpeakerOutput = (dict["forceSpeakerOutput"] as? Bool) ?? false
            lowLatencyDirect = (dict["lowLatencyDirect"] as? Bool) ?? false
        } else {
            micBands = Array(repeating: 0, count: 10)
            musicBands = Array(repeating: 0, count: 10)
            micPresetID = 0
            musicPresetID = 0
            micVolume = 1.0
            musicVolume = 0.85
            pitchSemitones = 0.0
            reverbPreset = 2
            reverbMix = 24.0
            delayEnabled = false
            delayTime = 0.18
            delayFeedback = 25.0
            delayMix = 22.0
            lyricOffset = 0.15
            quality = "320"
            preferBluetoothMic = false
            micMuted = false
            clearVoiceMode = false
            forceSpeakerOutput = false
            lowLatencyDirect = false
        }

        audioEngine.onMicLevel = { [weak self] level in self?.micLevel = level }
        audioEngine.onSpectrum = { [weak self] bars in self?.spectrum = bars }
        audioEngine.onTrackFinished = { [weak self] in self?.handleTrackFinished() }
        audioEngine.onRouteChanged = { [weak self] in self?.refreshRouteInfo() }
        audioEngine.onWarning = { [weak self] message in self?.toastMessage = message }
        audioEngine.onPlaybackError = { [weak self] message in
            guard let self = self else { return }
            self.isPlaying = false
            self.toastMessage = message
        }
        audioEngine.onPlaybackInterrupted = { [weak self] in
            guard let self = self else { return }
            self.isPlaying = false
            self.toastMessage = "音频被系统打断，点播放可恢复"
        }

        applyAudioParameters()
        startPositionTimer()
    }

    private static func doubleArray(_ v: Any?, fallback: [Double]) -> [Double] {
        guard let arr = v as? [Any] else { return fallback }
        let doubles = arr.compactMap { ($0 as? NSNumber)?.doubleValue }
        return doubles.count == 10 ? doubles : fallback
    }

    private func applyAudioParameters() {
        audioEngine.setMicEQ(bands: micBands)
        audioEngine.setMusicEQ(bands: musicBands)
        applyMicVolume()
        applyMusicVolume()
        audioEngine.setPitch(semitones: pitchSemitones)
        audioEngine.setReverb(presetRawValue: reverbPreset, wetMix: reverbMix)
        applyDelay()
        audioEngine.forceSpeaker(forceSpeakerOutput)
    }

    private func applyMicVolume() {
        audioEngine.setMicVolume(micMuted ? 0 : micVolume)
    }

    private func applyMusicVolume() {
        audioEngine.setMusicVolume(clearVoiceMode ? 0 : musicVolume)
    }

    private func applyDelay() {
        audioEngine.setDelay(enabled: delayEnabled, delayTime: delayTime, feedback: delayFeedback, mix: delayMix)
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let snapshot: [String: Any] = [
            "micBands": micBands, "musicBands": musicBands,
            "micPresetID": micPresetID, "musicPresetID": musicPresetID,
            "micVolume": micVolume, "musicVolume": musicVolume,
            "pitchSemitones": pitchSemitones, "reverbPreset": reverbPreset, "reverbMix": reverbMix,
            "delayEnabled": delayEnabled, "delayTime": delayTime, "delayFeedback": delayFeedback, "delayMix": delayMix,
            "lyricOffset": lyricOffset, "quality": quality, "preferBluetoothMic": preferBluetoothMic,
            "micMuted": micMuted, "clearVoiceMode": clearVoiceMode, "forceSpeakerOutput": forceSpeakerOutput,
            "lowLatencyDirect": lowLatencyDirect
        ]
        let item = DispatchWorkItem {
            if let data = try? JSONSerialization.data(withJSONObject: snapshot) {
                UserDefaults.standard.set(data, forKey: Self.defaultsKey)
            }
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    func applyMicPreset(_ preset: EQPreset) {
        micPresetID = preset.id
        micBands = preset.bands
        if let rp = preset.reverbPreset, let rm = preset.reverbMix {
            reverbPreset = rp
            reverbMix = rm
        }
    }

    func applyMusicPreset(_ preset: EQPreset) {
        musicPresetID = preset.id
        musicBands = preset.bands
    }

    func resetMicEQ() {
        micPresetID = 0
        micBands = Array(repeating: 0, count: 10)
    }

    // MARK: - Queue & playback control

    func play(song: Song, in list: [Song]) {
        if list.isEmpty {
            queue = [song]
            currentIndex = 0
        } else if let idx = list.firstIndex(where: { $0.id == song.id }) {
            queue = list
            currentIndex = idx
        } else {
            queue = [song] + list
            currentIndex = 0
        }
        userPaused = false
        Task { await startCurrentTrack() }
    }

    func playFromQueue(index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        userPaused = false
        Task { await startCurrentTrack() }
    }

    func next() {
        guard !queue.isEmpty else { return }
        currentIndex = (currentIndex + 1) % queue.count
        userPaused = false
        Task { await startCurrentTrack() }
    }

    func previous() {
        if position > 4 {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        currentIndex = (currentIndex - 1 + queue.count) % queue.count
        userPaused = false
        Task { await startCurrentTrack() }
    }

    func togglePlayPause() {
        if isLoading { return }
        if isPlaying {
            audioEngine.pause()
            isPlaying = false
            userPaused = true
            updateNowPlayingInfo()
        } else if currentSong != nil {
            userPaused = false
            // If previous load/start failed before a file was loaded, reload full track.
            guard audioEngine.hasLoadedFile else {
                Task { await self.startCurrentTrack() }
                return
            }
            audioEngine.resume()
            isPlaying = audioEngine.isActivelyPlaying
            updateNowPlayingInfo()
        }
    }

    func seek(to seconds: TimeInterval) {
        guard currentSong != nil else { return }
        audioEngine.seek(to: seconds)
        position = seconds
        if isPlaying { updateNowPlayingInfo() }
    }

    func refreshRouteInfo() {
        routeName = audioEngine.routeName
        isBluetoothOutput = audioEngine.isBluetoothOutput
        isHFPOutput = audioEngine.isHFPOutput
        let s = audioEngine.latencyStats
        latencyInputMs = s.inputMs
        latencyOutputMs = s.outputMs
        latencyBufferMs = s.bufferMs
    }

    private func handleTrackFinished() {
        // Never advance a track that has not actually reached its end.
        guard isPlaying, !isLoading, duration > 0, position >= duration - 2.5 else { return }
        next()
    }

    private func startCurrentTrack() async {
        guard queue.indices.contains(currentIndex) else { return }
        let song = queue[currentIndex]
        currentSong = song
        isLoading = true
        isPlaying = false
        position = 0
        duration = song.duration
        lyrics = []
        let gen = UUID()
        loadGeneration = gen
        loadTask?.cancel()
        audioEngine.stopPlayback()
        updateNowPlayingInfo()

        let task = Task { [weak self] in
            guard let self = self else { return }

            // Request mic permission in parallel with network work.
            async let micGrantedTask: Bool = AVAudioApplication.requestRecordPermission()

            // Fetch lyrics concurrently (non-blocking for playback start).
            Task { [weak self] in
                let parsed = await QQNetworkClient.shared.fetchLyrics(for: song)
                await MainActor.run {
                    guard let self = self, self.currentSong?.id == song.id else { return }
                    self.lyrics = parsed
                }
            }

            do {
                let backend = self.backendURLProvider?()
                let cookie = self.sessionCookieProvider?()
                let resolved = try await QQNetworkClient.shared.resolvePlayURL(
                    for: song, quality: self.quality, backend: backend, cookie: cookie
                )

                if Task.isCancelled { return }
                guard self.loadGeneration == gen else { return }

                let localURL: URL
                if let cached = AudioCache.findCachedAudio(song: song, qualityTag: resolved.qualityTag) {
                    localURL = cached
                } else {
                    let dest = AudioCache.localAudioURL(for: song, qualityTag: resolved.qualityTag)
                    localURL = try await AudioCache.download(url: resolved.url, destination: dest, qualityTag: resolved.qualityTag) { _ in }
                }

                if Task.isCancelled { return }
                guard self.loadGeneration == gen else { return }

                _ = await micGrantedTask
                // Pass preferred mic setting without rebuilding graph twice; loadAndPlay builds graph once.

                try self.audioEngine.loadAndPlay(fileURL: localURL, startAt: 0)
                self.applyAudioParameters()
                self.isLoading = false
                self.isPlaying = true
                self.position = 0
                self.refreshRouteInfo()
                self.registerRemoteCommandsIfNeeded()
                self.loadCoverForNowPlaying(song: song)
            } catch is CancellationError {
                return
            } catch {
                guard self.loadGeneration == gen else { return }
                self.isLoading = false
                self.isPlaying = false
                self.toastMessage = error.localizedDescription
            }
        }
        loadTask = task
    }

    private func loadCoverForNowPlaying(song: Song) {
        guard let url = song.coverURL(size: 500) else { return }
        Task.detached {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) else { return }
            await MainActor.run { [weak self] in
                guard let self = self, self.currentSong?.id == song.id else { return }
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                let size = CGSize(width: 600, height: 600)
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: size) { _ in image }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
    }

    private func updateNowPlayingInfo() {
        guard let song = currentSong else { return }
        var info: [String: Any] = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = song.title
        info[MPMediaItemPropertyArtist] = song.artistText
        info[MPMediaItemPropertyPlaybackDuration] = duration > 0 ? duration : song.duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func registerRemoteCommandsIfNeeded() {
        guard !remoteCommandsRegistered else { return }
        remoteCommandsRegistered = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                if self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: e.positionTime) }
            return .success
        }
    }

    private func startPositionTimer() {
        positionTimer?.invalidate()
        positionTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.isPlaying {
                    if !self.audioEngine.isEngineRunning {
                        self.isPlaying = false
                        self.toastMessage = "音频引擎已停止，点播放恢复"
                    } else {
                        self.position = self.audioEngine.currentPosition
                        if self.duration <= 0, let song = self.currentSong { self.duration = song.duration }
                    }
                }
                // Refresh measured route latency about once per second.
                self.latencyTick = (self.latencyTick + 1) % 30
                if self.latencyTick == 0 {
                    self.refreshRouteInfo()
                }
            }
        }
    }

    func clearToast() {
        toastMessage = nil
    }
}

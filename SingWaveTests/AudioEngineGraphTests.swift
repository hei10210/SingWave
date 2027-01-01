import XCTest
import AVFoundation
@testable import SingWave

final class AudioEngineGraphTests: XCTestCase {
    private func makeTestToneFile() throws -> (URL, AVAudioFile) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("tone.caf")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100) else {
            throw NSError(domain: "test", code: -1)
        }
        buffer.frameLength = 44100
        if let int16Data = buffer.int16ChannelData {
            for ch in 0..<2 {
                for i in 0..<44100 {
                    int16Data[ch][i] = Int16(sin(2.0 * Double.pi * 440.0 * Double(i) / 44100.0) * 12000)
                }
            }
        }
        try file.write(from: buffer)
        return (url, try AVAudioFile(forReading: url))
    }

    func testLoadAndPlayStartsEngineAndAdvancesPosition() async throws {
        let (url, _) = try makeTestToneFile()
        let karaoke = KaraokeAudioEngine()
        try karaoke.loadAndPlay(fileURL: url, startAt: 0)
        XCTAssertTrue(karaoke.isEngineRunning)
        XCTAssertTrue(karaoke.isActivelyPlaying)

        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(karaoke.isEngineRunning, "Engine stopped unexpectedly during playback")
        XCTAssertGreaterThan(karaoke.currentPosition, 0.1, "Position should advance from real rendered frames")

        karaoke.stopPlayback()
        karaoke.engine.stop()
    }

    func testMicStereoGraphDoesNotThrowInvalidFormat10868() async throws {
        _ = await AVAudioApplication.requestRecordPermission()
        let (url, file) = try makeTestToneFile()
        let karaoke = KaraokeAudioEngine()
        _ = try? karaoke.loadAndPlay(fileURL: url, startAt: 0)
        karaoke.engine.stop()
        karaoke.musicPlayerStopForTest()

        karaoke.rebuildConnections(fileFormat: file.processingFormat, includeMic: true)
        karaoke.engine.prepare()
        do {
            try karaoke.engine.start()
            XCTAssertTrue(karaoke.engine.isRunning)
        } catch let error as NSError {
            // -10868 is kAudioUnitErr_InvalidFormat — must NEVER happen with stereo bridge format.
            XCTAssertNotEqual(error.code, -10868, "Mic stereo graph produced invalid format -10868: \(error)")
            // Other errors (e.g. headless simulator mic permission) are tolerated.
        }
        karaoke.engine.stop()
    }
}

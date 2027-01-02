import XCTest
import AVFoundation
@testable import SingWave

final class AudioEngineGraphTests: XCTestCase {
    /// Verify graph topology & stereo bridging format without starting hardware
    /// (starting AVAudioEngine on headless Simulators can block or prompt for mic access).
    func testGraphTopologyAndStereoBridgeFormatWithoutStartingHardware() throws {
        let karaoke = KaraokeAudioEngine()
        karaoke.engine.stop()
        karaoke.musicPlayerStopForTest()

        let mainFormat = karaoke.engine.mainMixerNode.outputFormat(forBus: 0)
        XCTAssertEqual(mainFormat.channelCount, 2, "Main mixer output must be stereo")

        let file = try AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        karaoke.rebuildConnections(fileFormat: file, includeMic: true)

        // Rebuilding both mic+music graph and music-only graph while stopped must not trap.
        karaoke.rebuildConnections(fileFormat: file, includeMic: true)
        karaoke.rebuildConnections(fileFormat: file, includeMic: false)
        XCTAssertFalse(karaoke.engine.isRunning)
    }
}

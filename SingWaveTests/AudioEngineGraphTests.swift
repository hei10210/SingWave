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

        // micEQ receives stereo outFmt from micInputMixer; its output format channel count must be 2.
        XCTAssertEqual(karaoke.micEQ.outputFormat(forBus: 0).channelCount, 2,
                       "Mic EQ must output stereo into Reverb to avoid kAudioUnitErr_InvalidFormat (-10868)")
        XCTAssertFalse(karaoke.engine.isRunning)
    }
}

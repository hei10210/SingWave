import XCTest
@testable import SingWave

final class AudioEngineGraphTests: XCTestCase {
    func testStaleSegmentCallbackNeverFinishesTrack() {
        XCTAssertFalse(KaraokeAudioEngine.shouldFireTrackFinished(
            segmentID: 10, currentSegmentID: 11, isPlaying: true, position: 0.4, duration: 226
        ))
    }

    func testZeroPositionCompletionNeverFinishesTrack() {
        XCTAssertFalse(KaraokeAudioEngine.shouldFireTrackFinished(
            segmentID: 10, currentSegmentID: 10, isPlaying: true, position: 0.0, duration: 226
        ))
    }

    func testFinishRequiresActivePlayingAndNearEndPosition() {
        XCTAssertFalse(KaraokeAudioEngine.shouldFireTrackFinished(
            segmentID: 10, currentSegmentID: 10, isPlaying: false, position: 225, duration: 226
        ))
        XCTAssertTrue(KaraokeAudioEngine.shouldFireTrackFinished(
            segmentID: 10, currentSegmentID: 10, isPlaying: true, position: 225.5, duration: 226
        ))
        XCTAssertFalse(KaraokeAudioEngine.shouldFireTrackFinished(
            segmentID: 10, currentSegmentID: 10, isPlaying: true, position: 10, duration: 0
        ))
    }
}

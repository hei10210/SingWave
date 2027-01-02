import XCTest

// Audio engine startup is verified on-device; AVAudioEngine instantiation in
// headless Simulator unit tests can block on CoreAudio hardware services.
final class AudioEngineGraphTests: XCTestCase {
}

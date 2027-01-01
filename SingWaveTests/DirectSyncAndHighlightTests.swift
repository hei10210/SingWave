import XCTest
@testable import SingWave

final class DirectSyncAndHighlightTests: XCTestCase {
    func testLyricHighlightStateMakesSungWordsColoredBeforeCurrent() {
        let w1 = LyricWord(text: "制", start: 10, duration: 0.5)
        let w2 = LyricWord(text: "作", start: 10.5, duration: 0.5)
        let w3 = LyricWord(text: "人", start: 11.0, duration: 0.5)

        XCTAssertEqual(w1.state(at: 11.2), .sung)
        XCTAssertEqual(w2.state(at: 11.2), .sung)
        if case .active(let p) = w3.state(at: 11.25) {
            XCTAssertEqual(p, 0.5, accuracy: 0.001)
        } else {
            XCTFail("Expected active state for currently singing word")
        }
        XCTAssertEqual(w3.state(at: 9.5), .upcoming)
    }

    func testDirectCredentialOptionalEncryptUinBackwardDecoding() throws {
        // Old Keychain JSON without encryptUin must still decode.
        let legacy = #"{"uin":"123456","musicid":"123456","musickey":"KEY"}"#
        let decoded = try JSONDecoder().decode(DirectQMCredential.self, from: Data(legacy.utf8))
        XCTAssertNil(decoded.encryptUin)
        XCTAssertEqual(decoded.uin, "123456")

        let withEnc = DirectQMCredential(uin: "123456", musicid: "123456", musickey: "KEY", encryptUin: "ENC_UIN")
        let roundTrip = try JSONDecoder().decode(DirectQMCredential.self, from: JSONEncoder().encode(withEnc))
        XCTAssertEqual(roundTrip.encryptUin, "ENC_UIN")
    }

    func testNormalizePlaylistItemsFromVPlaylistAndFavList() {
        let vlist: [Any] = [
            ["tid": 112233, "name": "自建流行歌单", "songnum": 35, "picUrl": "https://example.com/a.jpg"],
            ["tid": "0", "name": "无效条目"],
            ["dissid": "112233", "dissname": "重复歌单"]
        ]
        let playlists = DirectMusicuParser.playlists(from: vlist)
        XCTAssertEqual(playlists.count, 1)
        XCTAssertEqual(playlists.first?.pid, "112233")
        XCTAssertEqual(playlists.first?.title, "自建流行歌单")
        XCTAssertEqual(playlists.first?.songCount, 35)
        XCTAssertEqual(playlists.first?.coverString, "https://example.com/a.jpg")
    }

    func testSonglistDataParsesSongsTitleAndEncryptUin() {
        let data: [String: Any] = [
            "dirinfo": ["title": "我喜欢", "encrypt_uin": "ENC_FROM_DIR", "dirid": 201],
            "hasmore": 1,
            "songlist": [
                ["mid": "003OughI2XgODh", "id": 65528, "name": "夜曲", "interval": 226,
                 "singer": [["name": "周杰伦", "mid": "0025NhlN2yWrP4"]],
                 "album": ["name": "十一月的萧邦", "mid": "003YyARk3gg0h1"]]
            ]
        ]
        let parsed = DirectMusicuParser.songlistData(from: data)
        XCTAssertEqual(parsed.title, "我喜欢")
        XCTAssertEqual(parsed.encryptUin, "ENC_FROM_DIR")
        XCTAssertTrue(parsed.hasMore)
        XCTAssertEqual(parsed.songs.count, 1)
        XCTAssertEqual(parsed.songs.first?.title, "夜曲")
        XCTAssertEqual(parsed.songs.first?.artists.first, "周杰伦")
    }

    func testLikedPlaylistIdDiscoveryPrefersDirId201() {
        let arr: [Any] = [
            ["tid": 999, "name": "普通歌单", "dirid": 2],
            ["tid": 888777, "name": "我喜欢", "dirid": 201]
        ]
        XCTAssertEqual(DirectMusicuParser.likedPlaylistId(fromPlaylistsArray: arr), 888777)
    }
}

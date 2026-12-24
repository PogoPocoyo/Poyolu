import XCTest
@testable import PoyoluCore

final class NativeVideoPolicyTests: XCTestCase {
    func testOnlyStablePublicNativeSources() {
        for address in ["http://example.com/a.mp4", "https://example.com/a.mp4?token=x",
                        "https://user:pass@example.com/a.mp4", "blob:https://example.com/a",
                        "https://example.com/a.webm", "https://example.com/a.mp3",
                        "https://example.com/a.mp4#x", "https://example.com/page?mime=video/mp4"] {
            XCTAssertNil(NativeVideoPolicy.source(URL(string: address)), address)
        }
        XCTAssertEqual(NativeVideoPolicy.source(URL(string: "https://example.com/clip.MP4")), .file)
        XCTAssertEqual(NativeVideoPolicy.source(URL(string: "https://example.com/master.m3u8")), .stream)
    }

    func testQualityLimitsAreUniqueSortedAndOnlyRealVariants() {
        let base = URL(string: "https://example.com/master.m3u8")!
        let text = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
        1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=854x480
        480.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080
        lower.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=640x360
        http://example.com/360.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720
        720.m3u8?secret=1
        """
        let choices = NativeVideoPolicy.qualities(HLSPlaylist.variants(in: text, base: base))
        XCTAssertEqual(choices.map(\.height), [480, 1080])
        XCTAssertEqual(choices.last?.bandwidth, 5_000_000)
    }

    func testRejectEncryptedAndMalformedPlaylists() {
        XCTAssertTrue(NativeVideoPolicy.isClearPlaylist("#EXTM3U\n#EXTINF:4,\nseg.ts"))
        XCTAssertTrue(NativeVideoPolicy.isClearPlaylist("#EXTM3U\n#EXT-X-KEY:METHOD=NONE"))
        XCTAssertFalse(NativeVideoPolicy.isClearPlaylist("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key\""))
        XCTAssertFalse(NativeVideoPolicy.isClearPlaylist("#EXTM3U\n#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI=\"skd://key\""))
        XCTAssertFalse(NativeVideoPolicy.isClearPlaylist("<html>Sign in</html>"))
    }
}

import XCTest
@testable import PoyoluCore

final class VideoSourcesTests: XCTestCase {
    func testKinds() {
        XCTAssertEqual(VideoSources.kind(of: URL(string: "https://a.com/v/master.m3u8?t=1")!), .stream)
        XCTAssertEqual(VideoSources.kind(of: URL(string: "https://a.com/clip_1080p.MP4")!), .file)
        XCTAssertNil(VideoSources.kind(of: URL(string: "https://a.com/page.html")!))
        XCTAssertNil(VideoSources.kind(of: URL(string: "blob:https://a.com/123")!))
    }

    func testHeights() {
        XCTAssertEqual(VideoSources.height(in: "video_720p_and_1080p.mp4"), 1080)
        XCTAssertEqual(VideoSources.height(in: "4K HDR"), 2160)
        XCTAssertNil(VideoSources.height(in: "id=10800"))
    }

    func testBestPrefersStreamThenTallest() {
        let a = VideoSources.Candidate(url: URL(string: "https://a.com/480.mp4")!, kind: .file, height: 480)
        let b = VideoSources.Candidate(url: URL(string: "https://a.com/1080.mp4")!, kind: .file, height: 1080)
        let s = VideoSources.Candidate(url: URL(string: "https://a.com/m.m3u8")!, kind: .stream)
        XCTAssertEqual(VideoSources.best([a, b]), b)
        XCTAssertEqual(VideoSources.best([a, s, b]), s)
        XCTAssertNil(VideoSources.best([]))
    }

    func testMasterPlaylist() {
        let text = """
        #EXTM3U
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="English",URI="audio/en.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2",AUDIO="aud"
        low/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2"
        https://cdn.b.com/hi/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720
        mid/index.m3u8
        """
        let base = URL(string: "https://a.com/v/master.m3u8")!
        XCTAssertTrue(HLSPlaylist.isMaster(text))
        let variants = HLSPlaylist.variants(in: text, base: base)
        XCTAssertEqual(variants.count, 3)
        XCTAssertEqual(variants[0].url.absoluteString, "https://a.com/v/low/index.m3u8")
        XCTAssertEqual(variants[0].height, 360)
        let best = HLSPlaylist.best(variants)
        XCTAssertEqual(best?.height, 1080)
        XCTAssertEqual(best?.bandwidth, 5_000_000)
        XCTAssertEqual(best?.url.host, "cdn.b.com")
    }

    func testProtected() {
        XCTAssertTrue(HLSPlaylist.isProtected("#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://key\""))
        XCTAssertFalse(HLSPlaylist.isProtected("#EXT-X-KEY:METHOD=AES-128,URI=\"https://a.com/k\""))
        XCTAssertFalse(HLSPlaylist.isProtected("#EXTM3U\n#EXTINF:4,\nseg1.ts"))
    }
}

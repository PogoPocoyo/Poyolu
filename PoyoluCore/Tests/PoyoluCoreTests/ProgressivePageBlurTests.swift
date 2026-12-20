import XCTest
@testable import PoyoluCore

final class ProgressivePageBlurTests: XCTestCase {
    func testSeamAndIncreasingSpread() {
        let width = 121, height = 90, top = 60
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in top..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = x < 60 ? 255 : 0
                pixels[i+3] = 255
            }
        }
        let original = pixels
        ProgressivePageBlur.extend(&pixels, width: width, height: height,
                                   top: top, bottom: 0, left: 0, right: 0)
        let seam = top * width * 4
        XCTAssertEqual(pixels[seam...], original[seam...])
        XCTAssertEqual(pixels[(seam - width * 4)..<seam], original[seam..<(seam + width * 4)])
        // Light from the red side reaches progressively farther into black.
        func red(_ distance: Int) -> UInt8 { pixels[((top - distance) * width + 75) * 4] }
        XCTAssertEqual(red(1), 0)
        XCTAssertGreaterThan(red(16), red(1))
        XCTAssertGreaterThan(red(60), red(16))
    }

    func testLandscapeAndAsymmetricInsets() {
        let width = 96, height = 51
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 5..<41 {
            for x in 14..<89 {
                let i = (y * width + x) * 4
                pixels[i + (y < 23 ? 0 : 2)] = 180
                pixels[i+3] = 255
            }
        }
        ProgressivePageBlur.extend(&pixels, width: width, height: height,
                                   top: 5, bottom: 10, left: 14, right: 7)
        XCTAssertGreaterThan(pixels[40 * 4], 0)
        XCTAssertEqual(pixels[40 * 4 + 2], 0)
        XCTAssertGreaterThan(pixels[((height-1) * width + 40) * 4 + 2], 0)
        XCTAssertEqual(pixels[(20 * width + 13) * 4], 180)
        XCTAssertEqual(pixels[(30 * width + 89) * 4 + 2], 180)
        for i in stride(from: 3, to: pixels.count, by: 4) { XCTAssertEqual(pixels[i], 255) }
    }

    func testFractionalSnapshotPaddingDoesNotLeakIntoSafeAreas() {
        let width = 64, height = 84
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 23..<60 {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i+1] = 160
                pixels[i+3] = 255
            }
        }
        ProgressivePageBlur.extend(&pixels, width: width, height: height,
                                   top: 20, bottom: 20, left: 0, right: 0)
        for y in Array(0..<20) + Array(64..<height) {
            let i = (y * width + 24) * 4
            XCTAssertEqual(pixels[i+3], 255)
            XCTAssertGreaterThan(pixels[i+1], 110)
        }
    }

    func testDegenerateSizes() {
        var pixel: [UInt8] = [10, 20, 30, 255]
        for inset in [0, -1, 2, Int.max] {
            ProgressivePageBlur.extend(&pixel, width: 1, height: 1,
                                       top: inset, bottom: 0, left: 0, right: 0)
            XCTAssertEqual(pixel, [10, 20, 30, 255])
        }
        pixel += [0, 0, 0, 0]
        ProgressivePageBlur.extend(&pixel, width: 1, height: 2,
                                   top: 0, bottom: 1, left: 0, right: 0)
        XCTAssertEqual(Array(pixel.suffix(4)), [10, 20, 30, 255])
    }
}

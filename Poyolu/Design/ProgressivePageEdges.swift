import PoyoluCore
import SwiftUI
import UIKit

/// The live WKWebView keeps its safe viewport. This noninteractive layer
/// fills only the space outside it, using WebTab's document-checked preview.
struct ProgressivePageEdges: View {
    let snapshot: UIImage
    let size: CGSize
    let insets: EdgeInsets
    let monochrome: Bool
    @Environment(\.layoutDirection) private var direction
    @Environment(\.poyoluLowPower) private var lowPower
    @State private var rendered: CGImage?

    private struct Request: Equatable {
        let image: ObjectIdentifier
        let size: CGSize
        let insets: EdgeInsets
        let rtl: Bool
        let lowPower: Bool
    }

    var body: some View {
        let request = Request(image: ObjectIdentifier(snapshot), size: size, insets: insets,
                              rtl: direction == .rightToLeft, lowPower: lowPower)
        Color.clear
            .frame(width: size.width, height: size.height)
            .overlay {
                if let rendered {
                    Image(decorative: rendered, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .saturation(monochrome ? 0 : 1)
                        .transition(.identity)
                }
            }
            .task(id: request) {
                guard let source = snapshot.cgImage else { return }
                let output = await Self.render(source, request)
                guard !Task.isCancelled else { return }
                rendered = output
            }
    }

    // Compute once per settled preview or geometry change. There is no
    // display link, live backdrop filter, or additional WebKit capture.
    nonisolated private static func render(_ source: CGImage, _ request: Request) async -> CGImage? {
        let size = request.size
        let edges = request.insets
        guard !Task.isCancelled, size.width > 0, size.height > 0 else { return nil }
        let scale = min(request.lowPower ? 0.65 : 1, 980 / max(size.width, size.height))
        func pixels(_ value: CGFloat) -> Int { max(0, Int((value * scale).rounded())) }
        let width = pixels(size.width), height = pixels(size.height)
        let left = pixels(request.rtl ? edges.trailing : edges.leading)
        let right = pixels(request.rtl ? edges.leading : edges.trailing)
        let top = pixels(edges.top), bottom = pixels(edges.bottom)
        let w = width - left - right, h = height - top - bottom
        guard w > 0, h > 0 else { return nil }
        // Quartz has a bottom-left drawing origin. Bitmap row zero is the
        // top row of the resulting CGImage.
        let page = CGRect(x: left, y: bottom, width: w, height: h)
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let flags = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: flags) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: page)
            return true
        }
        guard drawn, !Task.isCancelled else { return nil }
        ProgressivePageBlur.extend(&rgba, width: width, height: height, top: top, bottom: bottom,
                                   left: left, right: right)
        guard !Task.isCancelled else { return nil }
        // Leave a narrow opaque overlap under WebKit. Otherwise linear
        // interpolation picks up clear pixels through the last screen row.
        let overlap = min(3, min(w, h) / 2)
        for y in top..<(height - bottom) {
            for x in left..<(width - right) {
                let i = (y * width + x) * 4
                let offset: Int
                if top > 0 && y < top + overlap {
                    offset = ((top - 1) * width + x) * 4
                } else if bottom > 0 && y >= height - bottom - overlap {
                    offset = ((height - bottom) * width + x) * 4
                } else if left > 0 && x < left + overlap {
                    offset = (y * width + left - 1) * 4
                } else if right > 0 && x >= width - right - overlap {
                    offset = (y * width + width - right) * 4
                } else {
                    rgba[i] = 0
                    rgba[i+1] = 0
                    rgba[i+2] = 0
                    rgba[i+3] = 0
                    continue
                }
                for c in 0..<4 { rgba[i+c] = rgba[offset+c] }
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: flags),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

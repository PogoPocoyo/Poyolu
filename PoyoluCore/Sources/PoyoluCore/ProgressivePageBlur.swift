/// Extends the boundary pixels of a premultiplied RGBA page into its safe
/// areas. The caller draws the page into the inset rectangle first. No
/// pixels in that rectangle are changed. Dimensions are in preview pixels.
public enum ProgressivePageBlur {
    public static func extend(_ pixels: inout [UInt8], width: Int, height: Int,
                              top: Int, bottom: Int, left: Int, right: Int) {
        guard width > 0, height > 0, width <= pixels.count / 4,
              height <= pixels.count / 4 / width,
              top >= 0, top < height, bottom >= 0, bottom < height - top,
              left >= 0, left < width, right >= 0, right < width - left else { return }
        let w = width - left - right
        let h = height - top - bottom
        band(&pixels, origin: top * width + left, along: 1, inward: width,
             length: w, available: h, depth: top)
        band(&pixels, origin: (height - bottom - 1) * width + left, along: 1, inward: -width,
             length: w, available: h, depth: bottom)
        // Extend the finished rows sideways as well, including the corners.
        band(&pixels, origin: left, along: width, inward: 1,
             length: height, available: w, depth: left)
        band(&pixels, origin: width - right - 1, along: width, inward: -1,
             length: height, available: w, depth: right)
    }

    private typealias Pixel = SIMD4<Float>

    private static func band(_ bytes: inout [UInt8], origin: Int, along: Int, inward: Int,
                             length: Int, available: Int, depth: Int) {
        guard depth > 0 else { return }
        // WebKit may pad the last few preview rows with transparency when
        // scaling to a fractional point size. Extend the nearest opaque
        // sample through that padding before averaging the edge.
        var firstOpaque = [Int](repeating: 0, count: length)
        for x in 0..<length {
            let start = origin + x * along
            for d in 0..<min(available, 10) {
                if bytes[(start + d * inward) * 4 + 3] == 255 {
                    firstOpaque[x] = d
                    break
                }
            }
        }
        var accumulated = [Pixel](repeating: .zero, count: length)
        var row = accumulated
        var scratch = accumulated
        var samples = 0
        for y in 0..<depth {
            // Match the page exactly at the seam. Widen the source strip
            // gradually to avoid reflecting text into the system bars.
            let t = Float(y) / Float(max(depth - 1, 1))
            let amount = t * (2 - t)
            let count = min(available, 1 + Int(15 * amount))
            while samples < count {
                for x in 0..<length {
                    let i = (origin + x * along + max(samples, firstOpaque[x]) * inward) * 4
                    accumulated[x] += Pixel(Float(bytes[i]), Float(bytes[i+1]),
                                            Float(bytes[i+2]), Float(bytes[i+3]))
                }
                samples += 1
            }
            for x in 0..<length { row[x] = accumulated[x] / Float(count) }
            // Three sliding box filters approximate a Gaussian. Cost per
            // pixel stays bounded as the radius grows towards the bezel.
            let radius = min(length - 1, Int((min(Float(depth) * 0.43, 24) * amount).rounded()))
            if radius > 0 {
                for _ in 0..<3 {
                    var sum = row[0] * Float(radius + 1)
                    for j in 1...radius { sum += row[j] }
                    for x in 0..<length {
                        scratch[x] = sum / Float(2 * radius + 1)
                        sum += row[min(length - 1, x + radius + 1)] - row[max(0, x - radius)]
                    }
                    swap(&row, &scratch)
                }
            }
            for x in 0..<length {
                let i = (origin + x * along - (y + 1) * inward) * 4
                let color = row[x]
                // Keep the seam unshaded. Give white indicators more
                // contrast over bright pages than over dark photographs.
                let light = (color.x * 0.213 + color.y * 0.715 + color.z * 0.072) / 255
                let gain = 1 - amount * (0.08 + 0.42 * light * light)
                for c in 0..<3 {
                    bytes[i+c] = UInt8(clamping: Int((color[c] * gain).rounded()))
                }
                bytes[i+3] = UInt8(clamping: Int(color.w.rounded()))
            }
        }
    }
}

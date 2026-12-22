// The drifting background behind Poyolu's own screens: the current page's
// colours, heavily blurred and slowly warped.
//
// A Metal port of Kawarp (https://github.com/better-lyrics/kawarp), the
// renderer behind Spicy Lyrics' dynamic cover background, using the settings
// Spicy Lyrics gives it. Kawarp is MIT licensed:
//
//   Copyright (c) 2026 Better Lyrics
//   Permission is hereby granted, free of charge, to any person obtaining a
//   copy of this software and associated documentation files (the
//   "Software"), to deal in the Software without restriction, including
//   without limitation the rights to use, copy, modify, merge, publish,
//   distribute, sublicense, and/or sell copies of the Software, and to permit
//   persons to whom the Software is furnished to do so, subject to the
//   following conditions: The above copyright notice and this permission
//   notice shall be included in all copies or substantial portions of the
//   Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.
//
// Differences from Spicy Lyrics: the drift runs at one steady speed. Its
// music-driven clock (tempo, loudness and beat pulses) is left out. With
// Reduce Motion or Low Power Mode enabled the background holds still.
//
// Cost: the shaders are compiled once per launch, off the main thread
// (DriftGPU), not once per background. The picture is so blurred that the
// warp is computed on a small texture and the view draws at 1× scale; the
// compositor's upscaling is invisible on content this soft. That is about
// 1/36 of the warp work and 1/9 of the pixels of drawing it at full
// resolution, and ~40 MB less GPU memory per background.

import MetalKit
import SwiftUI
import UIKit

/// Spicy Lyrics' Kawarp settings.
enum DriftSettings {
    static let warpIntensity: Float = 1.0
    static let blurPasses = 8
    static let saturation: Float = 1.5
    static let dithering: Float = 0.008
    static let tintColor = SIMD3<Float>(0.157, 0.157, 0.235)
    static let tintIntensity: Float = 0
    static let transitionDuration: Double = 1.0
    static let speed: Double = 1.0
    static let blurSize = 128
    /// The view draws at this scale (points to pixels).
    static let drawScale: CGFloat = 1
    /// The warp is computed at this fraction of the drawable's size.
    static let warpScale = 0.5
    /// The slow camera push-in (start page): from 1.02 to 1.14 and back.
    static let pushInPeriod: Double = 52
}

/// Metal state shared by every drifting background: the device, the queue
/// and the compiled pipelines. Built once, in the background at launch.
final class DriftGPU: @unchecked Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let tint: MTLRenderPipelineState
    let blur: MTLRenderPipelineState
    let blend: MTLRenderPipelineState
    let warp: MTLRenderPipelineState
    let output: MTLRenderPipelineState

    /// Nil where Metal isn't available.
    static let shared: DriftGPU? = DriftGPU()

    /// Compiles the shaders off the main thread, so the first background
    /// that appears doesn't wait for them.
    static func prewarm() {
        Task.detached(priority: .userInitiated) { _ = DriftGPU.shared }
    }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: DriftRenderer.shaderSource, options: nil)
        else { return nil }
        func pipeline(_ fragment: String, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "drift_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let tint = pipeline("drift_tint", .rgba16Float),
              let blur = pipeline("drift_blur", .rgba16Float),
              let blend = pipeline("drift_blend", .rgba16Float),
              let warp = pipeline("drift_warp", .rgba16Float),
              let output = pipeline("drift_output", .bgra8Unorm)
        else { return nil }
        self.device = device
        self.queue = queue
        self.tint = tint
        self.blur = blur
        self.blend = blend
        self.warp = warp
        self.output = output
    }
}

/// Shows a page's colours drifting behind the content.
struct DriftBackground: UIViewRepresentable {
    /// The picture the colours come from (a page snapshot). Nil shows Poyolu's
    /// own earthy palette.
    var image: UIImage?
    var isActive = true
    /// A slow camera push-in, drawn by the shader (no SwiftUI animation).
    var pushIn = false
    /// Holds the picture still (the drift switched off).
    var still = false
    /// How strongly the picture warps.
    var warp: Float = 1
    /// Draws in black and white only (Private browsing).
    var monochrome = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.poyoluLowPower) private var lowPower

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        guard let renderer = context.coordinator.renderer else {
            let fallback = UIImageView(image: image ?? DriftPalette.defaultImage)
            fallback.contentMode = .scaleAspectFill
            fallback.clipsToBounds = true
            let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
            blur.frame = fallback.bounds
            blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            fallback.addSubview(blur)
            return fallback
        }
        let view = MTKView(frame: .zero, device: renderer.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.contentScaleFactor = DriftSettings.drawScale
        view.isPaused = true
        view.preferredFramesPerSecond = 30
        view.isOpaque = true
        view.backgroundColor = .black
        view.delegate = renderer
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let source = image ?? DriftPalette.defaultImage
        if let mtk = view as? MTKView, let renderer = context.coordinator.renderer {
            let visible = isActive && scenePhase == .active
            let frozen = still || lowPower || reduceMotion
            let paused = !visible || frozen
            if mtk.isPaused != paused { mtk.isPaused = paused }
            if mtk.enableSetNeedsDisplay != paused { mtk.enableSetNeedsDisplay = paused }
            let cache = context.coordinator
            guard visible else { cache.frozenImage = nil; return }
            if frozen, source === cache.frozenImage, cache.monochrome == monochrome,
               cache.warp == warp, cache.frozenSize == mtk.drawableSize { return }
            cache.frozenImage = frozen ? source : nil
            cache.monochrome = monochrome
            cache.warp = warp
            cache.frozenSize = mtk.drawableSize
            renderer.speed = frozen ? 0 : DriftSettings.speed
            renderer.warpScale = warp
            renderer.saturation = monochrome ? 0 : DriftSettings.saturation
            renderer.pushIn = pushIn && !reduceMotion
            renderer.setImage(source)
            if frozen {
                renderer.finishTransition()
                mtk.setNeedsDisplay()
            }
        } else if let imageView = view as? UIImageView, imageView.image !== source {
            if reduceMotion || lowPower || !isActive { imageView.image = source; return }
            UIView.transition(with: imageView, duration: 0.6, options: .transitionCrossDissolve) {
                imageView.image = source
            }
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        (view as? MTKView)?.isPaused = true
    }

    @MainActor
    final class Coordinator {
        weak var frozenImage: UIImage?
        var frozenSize: CGSize = .zero
        var monochrome = false
        var warp: Float = 1
        let renderer = DriftGPU.shared.flatMap(DriftRenderer.init(gpu:))
    }
}

/// Poyolu's own colours, used before any page has been seen.
enum DriftPalette {
    static let defaultImage: UIImage = {
        let size = CGSize(width: 96, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.23, green: 0.17, blue: 0.13, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let blobs: [(CGRect, UIColor)] = [
                (CGRect(x: -20, y: -10, width: 90, height: 80), UIColor(red: 0.78, green: 0.73, blue: 0.64, alpha: 1)),
                (CGRect(x: 40, y: 30, width: 80, height: 70), UIColor(red: 0.55, green: 0.44, blue: 0.33, alpha: 1)),
                (CGRect(x: -10, y: 80, width: 70, height: 70), UIColor(red: 0.36, green: 0.40, blue: 0.31, alpha: 1)),
                (CGRect(x: 50, y: 110, width: 70, height: 60), UIColor(red: 0.42, green: 0.29, blue: 0.21, alpha: 1)),
            ]
            for (rect, color) in blobs {
                color.setFill()
                context.cgContext.fillEllipse(in: rect)
            }
        }
    }()
}

/// Kawarp's pipeline on Metal: tint → Kawase blur (on a 128×128 texture,
/// only when the picture changes) → crossfade → domain warp → saturation,
/// vignette and dithering.
@MainActor
final class DriftRenderer: NSObject, MTKViewDelegate {
    private let gpu: DriftGPU
    var device: MTLDevice { gpu.device }
    private var queue: MTLCommandQueue { gpu.queue }
    private var tint: MTLRenderPipelineState { gpu.tint }
    private var blur: MTLRenderPipelineState { gpu.blur }
    private var blend: MTLRenderPipelineState { gpu.blend }
    private var warp: MTLRenderPipelineState { gpu.warp }
    private var output: MTLRenderPipelineState { gpu.output }
    private let blurA: MTLTexture
    private let blurB: MTLTexture
    private var currentAlbum: MTLTexture
    private var nextAlbum: MTLTexture
    private var warpTexture: MTLTexture?
    private let loader: MTKTextureLoader

    private weak var lastImage: UIImage?
    private var hasImage = false
    private var transitionStart: CFTimeInterval?
    private var lastFrame: CFTimeInterval?
    private var time: Double = Double.random(in: 0...200)
    var speed: Double = DriftSettings.speed
    var pushIn = false
    /// How strongly the picture warps (1 = Spicy Lyrics' setting).
    var warpScale: Float = 1
    /// Colour strength of the output (0 = black and white).
    var saturation: Float = DriftSettings.saturation

    init?(gpu: DriftGPU) {
        let device = gpu.device
        func texture(_ size: Int) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: size, height: size, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        guard let blurA = texture(DriftSettings.blurSize), let blurB = texture(DriftSettings.blurSize),
              let currentAlbum = texture(DriftSettings.blurSize), let nextAlbum = texture(DriftSettings.blurSize)
        else { return nil }
        self.gpu = gpu
        loader = MTKTextureLoader(device: device)
        self.blurA = blurA
        self.blurB = blurB
        self.currentAlbum = currentAlbum
        self.nextAlbum = nextAlbum
        super.init()
    }

    /// Starts a crossfade to a new picture (ignored if it's the same one).
    func setImage(_ image: UIImage) {
        guard image !== lastImage, let cgImage = image.cgImage,
              let source = try? loader.newTexture(cgImage: cgImage, options: [
                  .SRGB: false, .textureUsage: MTLTextureUsage.shaderRead.rawValue,
                  .textureStorageMode: MTLStorageMode.private.rawValue,
              ]),
              let buffer = queue.makeCommandBuffer()
        else { return }
        lastImage = image
        if !hasImage {
            blurSource(source, into: nextAlbum, buffer)
            // The next change swaps the two textures before writing.
            // The first frame samples only nextAlbum.
            hasImage = true
            transitionStart = nil
        } else {
            (currentAlbum, nextAlbum) = (nextAlbum, currentAlbum)
            blurSource(source, into: nextAlbum, buffer)
            transitionStart = CACurrentMediaTime()
        }
        buffer.commit()
    }

    func finishTransition() {
        transitionStart = nil
        lastFrame = nil
    }

    private func pass(_ buffer: MTLCommandBuffer, target: MTLTexture, clear: Bool = false,
                      _ encode: (MTLRenderCommandEncoder) -> Void) {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = clear ? .clear : .dontCare
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encode(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func blurSource(_ source: MTLTexture, into target: MTLTexture, _ buffer: MTLCommandBuffer) {
        var tintColor = DriftSettings.tintColor
        var tintIntensity = DriftSettings.tintIntensity
        pass(buffer, target: blurA) { encoder in
            encoder.setRenderPipelineState(tint)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentBytes(&tintColor, length: MemoryLayout<SIMD3<Float>>.stride, index: 0)
            encoder.setFragmentBytes(&tintIntensity, length: MemoryLayout<Float>.stride, index: 1)
        }
        var read = blurA
        var write = blurB
        var resolution = SIMD2<Float>(Float(DriftSettings.blurSize), Float(DriftSettings.blurSize))
        for index in 0..<DriftSettings.blurPasses {
            var offset = Float(index) + 0.5
            pass(buffer, target: write) { encoder in
                encoder.setRenderPipelineState(blur)
                encoder.setFragmentTexture(read, index: 0)
                encoder.setFragmentBytes(&resolution, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                encoder.setFragmentBytes(&offset, length: MemoryLayout<Float>.stride, index: 1)
            }
            swap(&read, &write)
        }
        var zero: Float = 0
        pass(buffer, target: target) { encoder in
            encoder.setRenderPipelineState(blur)
            encoder.setFragmentTexture(read, index: 0)
            encoder.setFragmentBytes(&resolution, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            encoder.setFragmentBytes(&zero, length: MemoryLayout<Float>.stride, index: 1)
        }
    }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    nonisolated func draw(in view: MTKView) {
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated { render(in: view) }
    }

    private func render(in view: MTKView) {
        guard hasImage, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        let dt = lastFrame.map { min(now - $0, 0.1) } ?? 0
        lastFrame = now
        time += dt * speed

        let width = drawable.texture.width
        let height = drawable.texture.height
        // The warped picture is pure soft colour: a small texture holds it.
        let warpWidth = max(32, Int(Double(width) * DriftSettings.warpScale))
        let warpHeight = max(32, Int(Double(height) * DriftSettings.warpScale))
        if warpTexture?.width != warpWidth || warpTexture?.height != warpHeight {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float, width: warpWidth, height: warpHeight, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            warpTexture = device.makeTexture(descriptor: descriptor)
        }
        guard let warpTexture else { return }

        var album = nextAlbum
        if let start = transitionStart {
            let progress = min(1, (now - start) / DriftSettings.transitionDuration)
            if progress >= 1 {
                transitionStart = nil
            } else {
                var eased = Float(0.5 - 0.5 * cos(progress * .pi))
                let from = currentAlbum
                let to = nextAlbum
                pass(buffer, target: blurA) { encoder in
                    encoder.setRenderPipelineState(blend)
                    encoder.setFragmentTexture(from, index: 0)
                    encoder.setFragmentTexture(to, index: 1)
                    encoder.setFragmentBytes(&eased, length: MemoryLayout<Float>.stride, index: 0)
                }
                album = blurA
            }
        }

        var warpTime = Float(time.truncatingRemainder(dividingBy: 10_000))
        var intensity = DriftSettings.warpIntensity * warpScale
        var aspect = Float(width) / Float(max(height, 1))
        pass(buffer, target: warpTexture) { encoder in
            encoder.setRenderPipelineState(warp)
            encoder.setFragmentTexture(album, index: 0)
            encoder.setFragmentBytes(&warpTime, length: MemoryLayout<Float>.stride, index: 0)
            encoder.setFragmentBytes(&intensity, length: MemoryLayout<Float>.stride, index: 1)
            encoder.setFragmentBytes(&aspect, length: MemoryLayout<Float>.stride, index: 2)
        }

        // The push-in eases between 1.02 and 1.14 over the period.
        let scale = pushIn
            ? Float(1.08 - 0.06 * cos(2 * .pi * time / DriftSettings.pushInPeriod))
            : 1
        var uniforms = OutputUniforms(saturation: saturation, dithering: DriftSettings.dithering,
                                      time: warpTime, scale: scale,
                                      resolution: SIMD2<Float>(Float(width), Float(height)))
        pass(buffer, target: drawable.texture) { encoder in
            encoder.setRenderPipelineState(output)
            encoder.setFragmentTexture(warpTexture, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<OutputUniforms>.stride, index: 0)
        }
        buffer.present(drawable)
        buffer.commit()
    }

    private struct OutputUniforms {
        var saturation: Float
        var dithering: Float
        var time: Float
        var scale: Float
        var resolution: SIMD2<Float>
    }

    /// Kawarp's GLSL shaders, translated to the Metal Shading Language.
    nonisolated static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 position [[position]]; float2 uv; };

    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);

    vertex VOut drift_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        VOut out;
        out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(p.x, 1.0 - p.y);
        return out;
    }

    fragment float4 drift_tint(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                               constant float3 &tintColor [[buffer(0)]],
                               constant float &tintIntensity [[buffer(1)]]) {
        float4 color = tex.sample(linearSampler, in.uv);
        float luma = dot(color.rgb, float3(0.299, 0.587, 0.114));
        float darkMask = 1.0 - smoothstep(0.0, 0.5, luma);
        color.rgb = mix(color.rgb, tintColor, darkMask * tintIntensity);
        return color;
    }

    fragment float4 drift_blur(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                               constant float2 &resolution [[buffer(0)]],
                               constant float &offset [[buffer(1)]]) {
        float2 texel = 1.0 / resolution;
        float4 color = float4(0.0);
        color += tex.sample(linearSampler, in.uv + float2(-offset, -offset) * texel);
        color += tex.sample(linearSampler, in.uv + float2(offset, -offset) * texel);
        color += tex.sample(linearSampler, in.uv + float2(-offset, offset) * texel);
        color += tex.sample(linearSampler, in.uv + float2(offset, offset) * texel);
        return color * 0.25;
    }

    fragment float4 drift_blend(VOut in [[stage_in]], texture2d<float> from [[texture(0)]],
                                texture2d<float> to [[texture(1)]], constant float &amount [[buffer(0)]]) {
        return mix(from.sample(linearSampler, in.uv), to.sample(linearSampler, in.uv), amount);
    }

    float3 mod289(float3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
    float2 mod289(float2 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
    float3 permute(float3 x) { return mod289(((x * 34.0) + 1.0) * x); }

    float snoise(float2 v) {
        const float4 C = float4(0.211324865405187, 0.366025403784439,
                                -0.577350269189626, 0.024390243902439);
        float2 i = floor(v + dot(v, C.yy));
        float2 x0 = v - i + dot(i, C.xx);
        float2 i1 = (x0.x > x0.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
        float4 x12 = x0.xyxy + C.xxzz;
        x12.xy -= i1;
        i = mod289(i);
        float3 p = permute(permute(i.y + float3(0.0, i1.y, 1.0)) + i.x + float3(0.0, i1.x, 1.0));
        float3 m = max(0.5 - float3(dot(x0, x0), dot(x12.xy, x12.xy), dot(x12.zw, x12.zw)), 0.0);
        m = m * m; m = m * m;
        float3 x = 2.0 * fract(p * C.www) - 1.0;
        float3 h = abs(x) - 0.5;
        float3 ox = floor(x + 0.5);
        float3 a0 = x - ox;
        m *= 1.79284291400159 - 0.85373472095314 * (a0 * a0 + h * h);
        float3 g;
        g.x = a0.x * x0.x + h.x * x0.y;
        g.yz = a0.yz * x12.xz + h.yz * x12.yw;
        return 130.0 * dot(m, g);
    }

    fragment float4 drift_warp(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                               constant float &time [[buffer(0)]],
                               constant float &intensity [[buffer(1)]],
                               constant float &aspect [[buffer(2)]]) {
        // Poyolu: the noise runs in square (aspect-corrected) space and the
        // displacement is mapped back per axis, so on a tall screen the drift
        // moves the same in every direction instead of stretching sideways.
        float2 s = aspect < 1.0 ? float2(aspect, 1.0) : float2(1.0, 1.0 / aspect);
        float2 uv = (in.uv - 0.5) * s + 0.5;
        float t = time * 0.05;
        float2 center = uv - 0.5;
        float centerWeight = 1.0 - smoothstep(0.0, 0.7, length(center));
        float n1 = snoise(uv * 0.35 + float2(t, t * 0.7));
        float n2 = snoise(uv * 0.35 + float2(-t * 0.8, t * 0.5) + float2(50.0, 50.0));
        float n3 = snoise(uv * 0.9 + float2(t * 1.2, -t) + float2(100.0, 0.0));
        float n4 = snoise(uv * 0.9 + float2(-t, t * 1.1) + float2(0.0, 100.0));
        float2 warp = float2(n1 * 0.65 + n3 * 0.35, n2 * 0.65 + n4 * 0.35) * centerWeight;
        float2 warped = clamp(in.uv + warp * intensity / s, 0.0, 1.0);
        return tex.sample(linearSampler, warped);
    }

    struct OutputUniforms { float saturation; float dithering; float time; float scale; float2 resolution; };

    float hash3(float3 p) {
        p = fract(p * 0.1031);
        p += dot(p, p.zyx + 31.32);
        return fract((p.x + p.y) * p.z);
    }

    fragment float4 drift_output(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                                 constant OutputUniforms &u [[buffer(0)]]) {
        float2 uv = clamp((in.uv - 0.5) / u.scale + 0.5, 0.0, 1.0);
        float4 color = tex.sample(linearSampler, uv);
        float2 center = in.uv - 0.5;
        color.rgb *= 1.0 - dot(center, center) * 0.3;
        float gray = dot(color.rgb, float3(0.299, 0.587, 0.114));
        color.rgb = mix(float3(gray), color.rgb, u.saturation);
        float2 pixel = floor(in.uv * u.resolution);
        float noise = hash3(float3(pixel, floor(u.time * 60.0)));
        color.rgb += (noise - 0.5) * u.dithering;
        return float4(color.rgb, 1.0);
    }
    """
}

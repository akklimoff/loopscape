import AppKit
import Metal
import QuartzCore
import os.log

/// Field order and types must match `Uniforms` in the shader source below.
struct SceneUniforms {
    var size = SIMD2<Float>(1, 1)
    var flow: Float = 0
    var pulse: Float = 0
    var levels = SIMD4<Float>(repeating: 0)
    var deep = SIMD4<Float>(repeating: 0)
    var first = SIMD4<Float>(repeating: 0)
    var second = SIMD4<Float>(repeating: 0)
    var third = SIMD4<Float>(repeating: 0)
}

/// Ribbons of silk moved by what the player plays, in the colours of the album cover. One scene is
/// drawn on every display, so all of them breathe together.
final class MusicScene {
    /// Between two tracks without a clip the colours flow over instead of the curtain falling.
    private static let recolouring: Double = 1.6

    /// The newest samples the player played; nil while nothing is being listened to.
    var hear: (() -> (samples: [Float], sampleRate: Double)?)?
    /// Holds the scene on its frame wherever it is drawn, the panel's preview included.
    var isPaused = false
    private(set) var trackID: String
    private var meter = SceneMeter()
    private var from: ScenePalette
    private(set) var palette: ScenePalette
    private var recolouredAt = -Double.infinity
    private var flow: Float
    private var last: TimeInterval?
    private var current = SceneUniforms()

    init(trackID: String) {
        self.trackID = trackID
        palette = ScenePalette(seed: trackID)
        from = palette
        flow = Float.random(in: 0..<100)
    }

    func change(to trackID: String) { self.trackID = trackID }

    func recolour(_ new: ScenePalette, at time: TimeInterval = CACurrentMediaTime()) {
        guard new != palette else { return }
        from = palette
        palette = new
        recolouredAt = time
    }

    /// Every display asks once per refresh; the music is measured once for all of them.
    func uniforms(at time: TimeInterval) -> SceneUniforms {
        if let last, isPaused || time - last < 0.006 { return current }
        let elapsed = Float(min(0.1, last.map { time - $0 } ?? 0.016))
        last = time
        let heard = hear?()
        meter.update(heard?.samples ?? [], sampleRate: heard?.sampleRate ?? 0, elapsed: elapsed)
        let loudness = (meter.levels * SIMD4(0.4, 0.3, 0.2, 0.1)).sum()
        flow += elapsed * (0.16 + 0.75 * loudness + 0.5 * meter.pulse)

        let progress = Float(min(1, max(0, (time - recolouredAt) / Self.recolouring)))
        let blend = progress * progress * (3 - 2 * progress)
        func mixed(_ path: KeyPath<ScenePalette, SIMD3<Float>>) -> SIMD4<Float> {
            SIMD4(from[keyPath: path] * (1 - blend) + palette[keyPath: path] * blend, 1)
        }
        current = SceneUniforms(flow: flow, pulse: meter.pulse, levels: meter.levels, deep: mixed(\.deep),
                                first: mixed(\.first), second: mixed(\.second), third: mixed(\.third))
        return current
    }

    /// What the menu bar tints itself with and what stays up when the app is not running.
    static func stillUniforms(_ palette: ScenePalette) -> SceneUniforms {
        SceneUniforms(flow: 12, pulse: 0, levels: SIMD4(0.45, 0.4, 0.35, 0.2), deep: SIMD4(palette.deep, 1),
                      first: SIMD4(palette.first, 1), second: SIMD4(palette.second, 1), third: SIMD4(palette.third, 1))
    }
}

final class SceneLayer: MetalOutput {
    /// The picture is soft, so the pixels past this only cost power.
    private static let widest: CGFloat = 1920

    var scene: MusicScene?

    init(frame: CGRect, scale: CGFloat, displayID: CGDirectDisplayID) {
        super.init(device: SceneRenderer.shared?.device, frame: frame, scale: scale, displayID: displayID,
                   widestDrawable: Self.widest, framesPerSecond: 30)
        layer.isOpaque = true
    }

    override func render(pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable) {
        guard let scene else { return }
        SceneRenderer.shared?.draw(scene.uniforms(at: CACurrentMediaTime()), pass: pass, drawable: drawable)
    }
}

final class SceneRenderer {
    static let shared = SceneRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: shaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "sceneVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "sceneFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            os_log("scene: shader failed: %{public}@", String(describing: error))
            return nil
        }
        self.device = device
        self.queue = queue
    }

    func draw(_ uniforms: SceneUniforms, pass: MTLRenderPassDescriptor, drawable: CAMetalDrawable) {
        guard let buffer = encode(uniforms, pass: pass, size: drawable.texture) else { return }
        buffer.present(drawable)
        buffer.commit()
    }

    func image(_ uniforms: SceneUniforms, width: Int, height: Int) -> CGImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = encode(uniforms, pass: pass, size: texture) else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = context.data else { return nil }
        texture.getBytes(data, bytesPerRow: context.bytesPerRow, from: MTLRegionMake2D(0, 0, width, height),
                         mipmapLevel: 0)
        return context.makeImage()
    }

    private func encode(_ uniforms: SceneUniforms, pass: MTLRenderPassDescriptor,
                        size texture: MTLTexture) -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var uniforms = uniforms
        uniforms.size = SIMD2(Float(texture.width), Float(texture.height))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }
}

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 size;
    float flow;
    float pulse;
    float4 levels;
    float4 deep;
    float4 first;
    float4 second;
    float4 third;
};

struct VOut { float4 position [[position]]; };

vertex VOut sceneVertex(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    VOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

static float hash(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }

constant int RIBBONS = 6;

fragment float4 sceneFragment(VOut in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
    float aspect = u.size.x / u.size.y;
    float2 p = (in.position.xy / u.size - 0.5) * float2(aspect, 1.0);
    float bass = u.levels.x, low = u.levels.y, mid = u.levels.z, high = u.levels.w;
    float t = u.flow;

    float2 heart = float2(0.35 * aspect * sin(t * 0.11), 0.10 + 0.06 * sin(t * 0.17));
    float glow = exp(-dot(p - heart, p - heart) * mix(3.4, 2.0, bass));
    float3 color = u.deep.rgb * (0.55 + 0.75 * (0.5 - p.y));
    color += mix(u.first.rgb, u.second.rgb, 0.5 + 0.5 * sin(t * 0.13)) * glow * (0.05 + 0.10 * bass + 0.07 * u.pulse);

    for (int i = 0; i < RIBBONS; i++) {
        float n = float(i) / float(RIBBONS - 1);
        float seed = float(i) * 1.73;
        float level = i < 2 ? bass : (i < 4 ? low : mid);
        float drift = t * (0.32 + 0.09 * n);
        float swell = 0.075 + 0.13 * level;
        float wave = swell * sin(p.x * (1.5 + 0.45 * n) + drift + seed)
                   + (0.035 + 0.05 * mid) * sin(p.x * (3.3 - 0.8 * n) - drift * 1.4 + seed * 2.1)
                   + 0.016 * high * sin(p.x * 11.0 + t * 2.6 + seed);
        float twist = 0.5 + 0.5 * sin(p.x * 1.1 - drift * 0.8 + seed * 1.3);
        float d = p.y - (mix(-0.30, 0.34, n) + wave);

        float width = mix(0.05, 0.20, twist) * (1.0 + 0.45 * level);
        float body = d > 0.0 ? exp(-d / width) : exp(d / 0.006);
        float edge = exp(-abs(d) / mix(0.0022, 0.0050, level));
        float threads = 0.72 + 0.28 * sin(d * 420.0 / (1.0 + 2.0 * twist) + p.x * 5.0 + seed * 3.0);
        float sheen = pow(0.5 + 0.5 * sin(p.x * 2.1 + t * 0.55 + seed * 2.7), 3.0);

        float3 tint = n < 0.5 ? mix(u.first.rgb, u.second.rgb, n * 2.0)
                              : mix(u.second.rgb, u.third.rgb, n * 2.0 - 1.0);
        color += tint * body * threads * (0.085 + 0.15 * level) * (0.55 + 0.9 * sheen);
        color += mix(tint, float3(1.0), 0.35) * edge * (0.20 + 0.50 * level) * (0.25 + sheen);
    }

    color *= 1.0 + 0.18 * u.pulse;
    color *= 1.0 - 0.32 * dot(p / float2(aspect, 1.0), p / float2(aspect, 1.0)) * 2.0;
    color = 1.0 - exp(-color * 1.55);
    color += (hash(in.position.xy + fract(t) * 61.0) - 0.5) / 160.0;
    return float4(color, 1.0);
}
"""

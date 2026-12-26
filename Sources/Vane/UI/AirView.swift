// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.
import SwiftUI
import MetalKit
import VaneCore

/// Moving air, drawn on the graphics chip as soft, lit wisps in three depths.
///
/// The processor works out where air goes and how warm it is (`AirField`), and only when something changes. The
/// graphics chip then slides wisps along that field, so moving air costs the processor almost nothing.
struct AirView: View, Animatable {
    /// One for each fan.
    var speeds: Speeds
    /// 1 while a fan runs, 0 when the air is still; in between, both are drawn and cross-fade.
    var running: Double
    let parts: [AirflowPart]
    let stillParts: [AirflowPart]
    let isDark: Bool
    /// Size of the wisps, to match the parts.
    let scale: CGFloat
    let isMoving: Bool

    nonisolated var animatableData: AnimatablePair<Speeds, Double> {
        get { .init(speeds, running) }
        set {
            speeds = newValue.first
            running = newValue.second
        }
    }

    /// Any number of speeds that can ease together.
    struct Speeds: VectorArithmetic {
        var values: [Double]

        static var zero: Speeds { Speeds(values: []) }
        static func + (a: Speeds, b: Speeds) -> Speeds { combine(a, b, +) }
        static func - (a: Speeds, b: Speeds) -> Speeds { combine(a, b, -) }
        mutating func scale(by factor: Double) { values = values.map { $0 * factor } }
        var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

        private static func combine(_ a: Speeds, _ b: Speeds, _ join: (Double, Double) -> Double) -> Speeds {
            Speeds(values: (0..<max(a.values.count, b.values.count)).map { index in
                join(index < a.values.count ? a.values[index] : 0, index < b.values.count ? b.values[index] : 0)
            })
        }
    }

    var body: some View {
        AirSurface(input: .init(
            speeds: speeds.values.isEmpty ? [0] : speeds.values,
            running: running,
            parts: parts,
            stillParts: stillParts,
            isDark: isDark,
            scale: scale,
            isMoving: isMoving
        ))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct AirSurface: NSViewRepresentable {
    let input: AirMetalView.Input

    func makeNSView(context: Context) -> AirMetalView { AirMetalView() }
    func updateNSView(_ view: AirMetalView, context: Context) { view.input = input }
}

/// Compiled once and shared by the window and the menu bar panel.
@MainActor
private enum AirPipeline {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()
    static let state: MTLRenderPipelineState? = {
        guard let device, let library = try? device.makeLibrary(source: airShader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "airVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "airFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }()
}

private final class AirMetalView: MTKView {
    struct Input: Equatable {
        var speeds: [Double] = [0]
        var running = 0.0
        var parts: [AirflowPart] = []
        var stillParts: [AirflowPart] = []
        var isDark = false
        var scale: CGFloat = 1
        var isMoving = false
    }

    /// Matches `Uniforms` in the shader.
    private struct Uniforms {
        var size: SIMD2<Float>
        var travel: SIMD4<Float>
        var rise: Float
        var running: Float
        var scale: Float
        var isDark: Float
    }

    private struct FieldKey: Equatable {
        let size: CGSize
        let speeds: [Double]
        let parts: [AirflowPart]
    }

    /// Wisps repeat after this many lengths, far too long to notice, so distances never lose precision.
    private static let wrap = 1024.0
    private static let length = 120.0

    var input = Input() {
        didSet {
            guard input != oldValue else { return }
            if input.isDark != oldValue.isDark { colours = nil }
            // Changes ease in over many frames. Draw them at this view's own steady rate, not once per screen refresh.
            drawBriefly()
        }
    }

    private var drawUntil: CFTimeInterval = 0
    private var driven: (key: FieldKey, texture: MTLTexture)?
    private var still: (key: FieldKey, texture: MTLTexture)?
    private var colours: MTLTexture?
    /// How far the air has moved. Added up frame by frame, so a change of speed changes the pace, never the place.
    private var travel = SIMD4<Double>(repeating: 0)
    private var rise = 0.0
    private var last: CFTimeInterval?

    init() {
        super.init(frame: .zero, device: AirPipeline.device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        layer?.isOpaque = false
        // Air is soft: drawing it at one pixel per point looks the same and is a quarter of the work.
        autoResizeDrawable = false
        preferredFramesPerSecond = 30
        enableSetNeedsDisplay = false
        isPaused = false
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width >= 1, newSize.height >= 1 else { return }
        drawableSize = CGSize(width: newSize.width.rounded(), height: newSize.height.rounded())
        drawBriefly()
    }

    private var hasDrawn = false
    private var isOnScreen: Bool { window?.occlusionState.contains(.visible) == true }

    /// Nothing is drawn while hidden, covered or closed, so catch up as soon as it shows again.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window else {
            isPaused = true
            return
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window
        )
        visibilityChanged()
    }

    @objc private func visibilityChanged() {
        drawBriefly()
    }

    /// Off screen the timer must stay stopped: left running it wakes the processor 30 times a second for nothing.
    private func drawBriefly() {
        drawUntil = CACurrentMediaTime() + 0.25
        isPaused = window == nil || (!isOnScreen && hasDrawn)
    }

    override func draw(_ dirtyRect: NSRect) {
        // The first picture is always drawn: Mission Control can show a window that is covered.
        guard isOnScreen || !hasDrawn else {
            last = nil
            isPaused = true
            return
        }
        guard bounds.width > 8, bounds.height > 8,
              let state = AirPipeline.state,
              let driven = drivenField(), let still = stillField(), let colours = colourRamp(),
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = AirPipeline.queue?.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        advance()
        if !input.isMoving && CACurrentMediaTime() > drawUntil { isPaused = true }
        var uniforms = Uniforms(
            size: SIMD2(Float(bounds.width), Float(bounds.height)),
            travel: SIMD4<Float>(travel),
            rise: Float(rise),
            running: Float(input.running),
            scale: Float(Self.length * input.scale),
            isDark: input.isDark ? 1 : 0
        )
        encoder.setRenderPipelineState(state)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(driven, index: 0)
        encoder.setFragmentTexture(still, index: 1)
        encoder.setFragmentTexture(colours, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        hasDrawn = true
    }

    private func advance() {
        guard input.isMoving else { last = nil; return }
        let now = CACurrentMediaTime()
        // After a pause, carry on from where the air stopped.
        let elapsed = max(0, min(0.1, now - (last ?? now)))
        last = now
        let length = Self.length * input.scale
        for index in 0..<4 {
            let speed = index < input.speeds.count ? input.speeds[index] : input.speeds[0]
            travel[index] = (travel[index] + elapsed * Airflow.pace(forSpeed: speed) / length)
                .truncatingRemainder(dividingBy: Self.wrap)
        }
        rise = (rise + elapsed * Airflow.risingPace / length).truncatingRemainder(dividingBy: Self.wrap)
    }

    // MARK: - Textures

    private func drivenField() -> MTLTexture? {
        // While the fan is off, whatever is there will do: it is not visible.
        if input.running < 0.001, let driven { return driven.texture }
        let key = FieldKey(size: bounds.size, speeds: input.speeds, parts: input.parts)
        if let driven, driven.key == key { return driven.texture }
        guard let texture = texture(Airflow.driven(size: key.size, speeds: key.speeds, parts: key.parts)) else { return nil }
        driven = (key, texture)
        return texture
    }

    private func stillField() -> MTLTexture? {
        if input.running > 0.999, let still { return still.texture }
        let key = FieldKey(size: bounds.size, speeds: [], parts: input.stillParts)
        if let still, still.key == key { return still.texture }
        guard let texture = texture(Airflow.rising(size: key.size, parts: key.parts)) else { return nil }
        still = (key, texture)
        return texture
    }

    /// A new texture each time: the graphics chip may still be reading the last one.
    private func texture(_ field: AirField) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float, width: field.columns, height: field.rows, mipmapped: false
        )
        guard let texture = device?.makeTexture(descriptor: descriptor) else { return nil }
        field.samples.withUnsafeBytes {
            texture.replace(
                region: MTLRegionMake2D(0, 0, field.columns, field.rows),
                mipmapLevel: 0,
                withBytes: $0.baseAddress!,
                bytesPerRow: field.columns * MemoryLayout<SIMD4<Float>>.stride
            )
        }
        return texture
    }

    /// Air colours from 30 to 100 degrees, taken from `Heat`.
    private func colourRamp() -> MTLTexture? {
        if let colours { return colours }
        let count = 64
        let ramp: [SIMD4<Float>] = (0..<count).map { index in
            let rgb = Heat.airRGB(30 + 70 * Double(index) / Double(count - 1), isDark: input.isDark)
            return SIMD4(Float(rgb.0), Float(rgb.1), Float(rgb.2), 1)
        }
        colours = texture(AirField(columns: count, rows: 1, samples: ramp))
        return colours
    }
}

/// Kept as source so that building Vane needs nothing beyond the Swift tools.
private let airShader = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms { float2 size; float4 travel; float rise; float running; float scale; float isDark; };
struct Corner { float4 position [[position]]; float2 uv; };

vertex Corner airVertex(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return { float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv };
}

static float hash(int2 p) {
    // Repeats every 128 cells along the flow, to match the distance wrapping round.
    uint n = uint(p.x & 127) * 1597334677u ^ uint(p.y + 4096) * 3812015801u;
    n = (n ^ (n >> 15)) * 2246822519u;
    n ^= n >> 13;
    return float(n & 0xFFFFFFu) / 16777215.0;
}

static float noise(float2 p) {
    float2 c = floor(p), f = p - c;
    f = f * f * f * (f * (f * 6 - 15) + 10);
    int2 i = int2(c);
    return mix(mix(hash(i), hash(i + int2(1, 0)), f.x),
               mix(hash(i + int2(0, 1)), hash(i + int2(1, 1)), f.x), f.y);
}

// One sheet of wisps: long along the flow, thin across it, with a slow curl.
static float sheet(float along, float across, float seed) {
    float2 p = float2(along, across + seed);
    p.y += (noise(float2(along, across * 0.5 + seed + 40)) - 0.5) * 1.5;
    float n = noise(p) * 0.55 + noise(float2(p.x * 2, p.y * 2 + 17)) * 0.3 + noise(float2(p.x * 4, p.y * 4 + 31)) * 0.15;
    return smoothstep(0.38, 0.78, n);
}

// Three sheets, near to far. Nearer air is larger and passes faster, which is what gives depth.
static float3 sheets(float along, float across, float travel) {
    return float3(sheet(along * 0.75 - travel * 1.25, across * 2.6, 11),
                  sheet(along - travel, across * 4.6, 53),
                  sheet(along * 1.5 - travel * 0.75, across * 8.0, 97));
}

static float4 air(float4 field, float along, float travel, float lanes, texture2d<float> colours, float isDark, float haze) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float across = field.x * lanes;
    float3 here = sheets(along, across, travel);
    // Light falls from above: compare with the air a little higher up.
    float3 above = sheets(along - 0.03, across - 0.07, travel);
    float3 weight = float3(0.46, 0.34, 0.20);
    float density = dot(here, weight);
    float relief = dot(here - above, weight);

    float warm = clamp((field.y - 30) / 70, 0.0, 1.0);
    float3 colour = colours.sample(smooth, float2(warm * 63 / 64 + 0.5 / 64, 0.5)).rgb;
    float lit = clamp(0.5 + relief * 2.4, 0.0, 1.0);
    colour *= mix(isDark > 0.5 ? 0.62 : 0.80, 1.12, lit);
    colour += pow(lit, 3.0) * density * (isDark > 0.5 ? 0.24 : 0.10);

    float heat = smoothstep(0.02, 0.35, warm);
    float body = mix(haze, 1.0, heat);
    float alpha = field.z * body * clamp(0.10 + density * 1.15, 0.0, 0.94);
    return float4(min(colour, 1.0) * alpha, alpha);
}

fragment float4 airFragment(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                            texture2d<float> driven [[texture(0)]], texture2d<float> still [[texture(1)]],
                            texture2d<float> colours [[texture(2)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 at = in.uv * u.size;
    float4 result = float4(0);
    if (u.running > 0.001) {
        float4 field = driven.sample(smooth, in.uv);
        float travel = u.travel[clamp(int(field.w + 0.5), 0, 3)];
        result += air(field, at.x / u.scale, travel, 1.0, colours, u.isDark, 0.72) * u.running;
    }
    if (u.running < 0.999) {
        // Only a haze: nothing is blowing.
        float4 field = still.sample(smooth, in.uv);
        result += air(field, (u.size.y - at.y) / u.scale, u.rise, 2.4, colours, u.isDark, 0.10) * (1 - u.running) * 0.5;
    }
    return result;
}
"""

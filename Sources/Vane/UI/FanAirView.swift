// Vane, a fan controller for macOS. Copyright (C) 2026 Puttapaka (https://github.com/Puttapaka)
// SPDX-License-Identifier: GPL-3.0-or-later
// Additional terms under GPL section 7 apply: keep this credit. See NOTICE.md.

import SwiftUI
import MetalKit
import VaneCore

/// The parts that move: the fan wheels, and the air they blow out through the fins.
///
/// Drawn on the graphics chip in one small picture that lies over the cooling layer. With the fan off nothing is
/// drawn at all, which is how most Macs spend most of their time.
struct FanAirView: View {
    let model: MacModel
    /// From `Airflow.drive`, one for each wheel.
    let drives: [Double]
    let celsius: Double
    let isMoving: Bool
    let crop: CGRect
    let scale: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let area = Self.area(of: model).intersection(crop)
        FanAirSurface(input: .init(
            wheels: model.wheels,
            drives: drives,
            heat: Heat.rgb(celsius.rounded()),
            isDark: colorScheme == .dark,
            isMoving: isMoving,
            area: area,
            scale: scale
        ))
        .frame(width: area.width * scale, height: area.height * scale)
        .offset(x: (area.minX - crop.minX) * scale, y: (area.minY - crop.minY) * scale)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Just large enough for the wheels and the longest stream of air.
    static func area(of model: MacModel) -> CGRect {
        let reach = CGFloat(Airflow.reach(drive: 1))
        let box = model.wheels.reduce(CGRect.null) { box, wheel in
            box.union(CGRect(x: wheel.x - 50, y: wheel.y - 50, width: 100, height: 100).applying(MacModel.transform(at: MacModel.Layer.cooling.level)))
                .union(CGRect(x: wheel.x - 86, y: -reach, width: 172, height: reach).applying(MacModel.transform(at: MacModel.Layer.cooling.level)))
        }
        return CGRect(x: box.minX, y: max(0, box.minY), width: box.width, height: box.maxY - max(0, box.minY)).integral
    }
}

private struct FanAirSurface: NSViewRepresentable {
    let input: FanAirMetalView.Input

    func makeNSView(context: Context) -> FanAirMetalView { FanAirMetalView() }
    func updateNSView(_ view: FanAirMetalView, context: Context) { view.input = input }
}

/// Compiled once and shared by the window and the menu bar panel.
@MainActor
private enum FanAirPipeline {
    static let device = MTLCreateSystemDefaultDevice()
    static let queue = device?.makeCommandQueue()
    static let state: MTLRenderPipelineState? = {
        guard let device, let library = try? device.makeLibrary(source: fanAirShader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fanVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "fanFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }()
}

private final class FanAirMetalView: MTKView {
    struct Input: Equatable {
        var wheels: [CGPoint] = []
        var drives: [Double] = []
        var heat: Heat.RGB = .init(0, 0, 0)
        var isDark = false
        var isMoving = false
        var area = CGRect.zero
        var scale: CGFloat = 1
    }

    /// Air repeats after this many lengths, far too long to notice, so distances never lose precision.
    private static let wrap = 1024.0
    private static let length = 130.0

    var input = Input() {
        didSet {
            guard input != oldValue else { return }
            if !input.isMoving || !hasDrawn { shown = target }
            wake()
        }
    }

    private var target: SIMD2<Double> {
        SIMD2(input.drives.first ?? 0, input.drives.count > 1 ? input.drives[1] : 0)
    }
    /// The speed being drawn, which eases towards the real one.
    private var shown = SIMD2<Double>(repeating: 0)
    /// Added up frame by frame, so a change of speed changes the pace, never the place.
    private var turn = SIMD2<Double>(repeating: 0)
    private var travel = SIMD2<Double>(repeating: 0)
    private var last: CFTimeInterval?
    private var drawUntil: CFTimeInterval = 0
    private var hasDrawn = false

    init() {
        super.init(frame: .zero, device: FanAirPipeline.device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        layer?.isOpaque = false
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
        // Fan blades need finer detail than air alone, but not every pixel of a large window.
        let detail = min(window?.backingScaleFactor ?? 2, max(1, 1000 / newSize.width))
        drawableSize = CGSize(width: (newSize.width * detail).rounded(), height: (newSize.height * detail).rounded())
        wake()
    }

    private var isOnScreen: Bool { window?.occlusionState.contains(.visible) == true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window else {
            isPaused = true
            return
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(wake), name: NSWindow.didChangeOcclusionStateNotification, object: window
        )
        setFrameSize(frame.size)
    }

    /// Off screen the timer must stay stopped: left running it wakes the processor 30 times a second for nothing.
    @objc private func wake() {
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
        guard input.area.width > 1, let state = FanAirPipeline.state,
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let commands = FanAirPipeline.queue?.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        advance()
        let still = !input.isMoving || (shown == target && target == .zero)
        if still && CACurrentMediaTime() > drawUntil {
            isPaused = true
            last = nil
        }

        let inverse = MacModel.transform(at: MacModel.Layer.cooling.level).inverted()
        let wheels = input.wheels
        let first = wheels.first ?? .zero, second = wheels.count > 1 ? wheels[1] : CGPoint(x: -9999, y: 0)
        func four(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) }
        // Matches the numbered entries in the shader. All fours, so both sides agree on the layout.
        var values = [
            four(inverse.a, inverse.b, inverse.c, inverse.d),
            four(inverse.tx, inverse.ty, input.area.minX, input.area.minY),
            four(input.area.width, input.area.height, 1.1 * input.area.width / max(1, drawableSize.width), input.isDark ? 1 : 0),
            four(first.x, first.y, second.x, second.y),
            four(shown.x, shown.y, turn.x, turn.y),
            four(travel.x, travel.y, Airflow.reach(drive: shown.x), Airflow.reach(drive: shown.y)),
            four(input.heat.red, input.heat.green, input.heat.blue, Double(wheels.count))
        ]
        encoder.setRenderPipelineState(state)
        encoder.setFragmentBytes(&values, length: MemoryLayout<SIMD4<Float>>.stride * values.count, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        hasDrawn = true
    }

    private func advance() {
        guard input.isMoving else {
            last = nil
            shown = target
            return
        }
        let now = CACurrentMediaTime()
        // After a pause, carry on from where everything stopped.
        let elapsed = max(0, min(0.1, now - (last ?? now)))
        last = now
        for index in 0..<2 {
            let gap = target[index] - shown[index]
            shown[index] = abs(gap) < 0.004 ? target[index] : shown[index] + gap * min(1, elapsed * 2.6)
            turn[index] = (turn[index] + elapsed * Airflow.turns(drive: shown[index])).truncatingRemainder(dividingBy: 1)
            travel[index] = (travel[index] + elapsed * Airflow.pace(drive: shown[index]) / Self.length)
                .truncatingRemainder(dividingBy: Self.wrap)
        }
    }
}

/// Kept as source so that building Vane needs nothing beyond the Swift tools.
private let fanAirShader = """
#include <metal_stdlib>
using namespace metal;

struct Corner { float4 position [[position]]; float2 uv; };

vertex Corner fanVertex(uint id [[vertex_id]]) {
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

// Long soft wisps with a slow curl.
static float wisps(float along, float across, float seed) {
    float2 p = float2(along, across + seed);
    p.y += (noise(float2(along, across * 0.5 + seed + 40)) - 0.5) * 1.3;
    float n = noise(p) * 0.66 + noise(float2(p.x * 2, p.y * 2 + 17)) * 0.26 + noise(float2(p.x * 4, p.y * 3 + 31)) * 0.08;
    return smoothstep(0.22, 0.86, n);
}

// The wheel, seen from above in the plane of the fan.
static float4 wheel(float2 d, float drive, float turn, float pixel) {
    float r = length(d);
    float edge = 1 - smoothstep(49 - pixel, 49 + pixel, r);
    if (edge <= 0) return float4(0);
    float angle = atan2(d.y, d.x);
    float tau = 6.2831853;
    // Blades sweep back as they leave the hub.
    float swept = angle - turn * tau + (r - 18) * 0.026;
    float wave = cos(swept * 29);
    float width = max(0.10, 29 * pixel / max(r, 1.0));
    float blade = smoothstep(0.12 - width, 0.12 + width, wave);
    // Faster than the eye can follow, the blades melt into a sheen that turns with the wheel.
    float blur = smoothstep(0.10, 0.52, drive);
    float sheen = 0.40 + 0.13 * cos(swept * 3) + 0.06 * cos(swept * 7 + 1);
    float cover = mix(blade, sheen, blur) * smoothstep(17.5, 19, r) * (1 - smoothstep(45, 46.5, r));
    // Light from the upper left of the picture.
    float light = 0.72 + 0.28 * cos(angle + 2.35 + (r - 30) * 0.01);
    float depth = mix(0.72, 1.0, smoothstep(18.0, 44.0, r));
    float3 colour = mix(float3(0.028, 0.031, 0.034), float3(0.66, 0.69, 0.72) * light * depth, cover);
    // Hub: a shallow metal dome with a mark, so its turning can be seen.
    float hub = 1 - smoothstep(18 - pixel, 18 + pixel, r);
    float dome = 0.30 + 0.12 * dot(normalize(d + 0.0001), float2(-0.95, 0.3)) * (r / 18);
    float3 metal = float3(dome, dome * 1.03, dome * 1.06);
    metal += 0.28 * smoothstep(1.3, 0.2, abs(r - 16.6));
    float mark = abs(fract((angle - turn * tau) / tau + 0.5) - 0.5);
    metal += 0.42 * smoothstep(1.7, 0.7, abs(r - 10.5)) * (1 - smoothstep(0.10, 0.10 + 0.16 * (0.2 + blur), mark)) * (1 - 0.6 * blur);
    metal = mix(metal, float3(0.80, 0.82, 0.84), 1 - smoothstep(3.4 - pixel, 3.4 + pixel, r));
    colour = mix(colour, metal, hub);
    return float4(colour * edge, edge);
}

fragment float4 fanFragment(Corner in [[stage_in]], constant float4 *u [[buffer(0)]]) {
    float2 scene = u[1].zw + in.uv * u[2].xy;
    float pixel = u[2].z, isDark = u[2].w;
    float2x2 flat = float2x2(u[0].xy, u[0].zw);
    float4 result = float4(0);
    int count = int(u[6].w + 0.5);

    for (int fan = 0; fan < count; fan++) {
        float2 middle = fan == 0 ? u[3].xy : u[3].zw;
        float drive = u[4][fan], turn = u[4][fan + 2];
        float4 disc = wheel(flat * scene + u[1].xy - middle, drive, turn, pixel);
        result = disc + result * (1 - disc.a);
        if (drive < 0.004) continue;

        float travel = u[5][fan], reach = u[5][fan + 2];
        // Three sheets of air, one above the other, so the stream has thickness.
        for (int sheet = 0; sheet < 3; sheet++) {
            float height = float(sheet) * 9 - 5;
            float2 at = flat * (scene + float2(0, height)) + u[1].xy;
            float out = 9 - at.y;
            if (out < 0 || out > reach) continue;
            float far = out / reach;
            float spread = 53 * (1 + 0.42 * far * far) * (1 + 0.05 * (noise(float2(out / 40 - travel * 2, sheet * 9 + fan * 5)) - 0.5));
            float across = (at.x - middle.x) / spread;
            if (abs(across) > 1.0) continue;
            float along = out / 130;
            float n = sheet == 0 ? wisps(along * 0.75 - travel * 0.75, across * 1.7, 11 + fan * 60)
                    : sheet == 1 ? wisps(along - travel, across * 2.5, 53 + fan * 60)
                                 : wisps(along * 1.5 - travel * 1.5, across * 3.6, 97 + fan * 60);
            float lit = sheet == 0 ? wisps((along - 0.05) * 0.75 - travel * 0.75, across * 1.7 - 0.10, 11 + fan * 60)
                      : sheet == 1 ? wisps(along - 0.05 - travel, across * 2.5 - 0.10, 53 + fan * 60)
                                   : wisps((along - 0.05) * 1.5 - travel * 1.5, across * 3.6 - 0.10, 97 + fan * 60);
            float side = 1 - smoothstep(0.52, 1.0, abs(across));
            float fade = smoothstep(0.0, 0.05, far) * (1 - smoothstep(0.30, 1.0, far));
            float3 colour = mix(u[6].rgb, isDark > 0.5 ? float3(0.62) : float3(0.97), far * 0.45);
            colour *= 0.94 + clamp((n - lit) * 1.1, -0.06, 0.30);
            float alpha = clamp((0.10 + n * 0.62) * side * fade * mix(0.62, 1.0, drive), 0.0, 1.0) * smoothstep(0.0, 0.12, drive);
            result = float4(min(colour, 1.0) * alpha, alpha) + result * (1 - alpha);
        }
    }
    return result;
}
"""

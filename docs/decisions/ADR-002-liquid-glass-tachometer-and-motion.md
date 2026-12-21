# ADR-002: Native Liquid Glass curved tachometer and unified motion system

## Status
Superseded by [ADR-003](ADR-003-vent-interface.md)

## Date
2026-12-21

## Context
Earlier UI iterations (a circular turbine dial and a flat linear Vernier ruler) felt either too generic or visually flat. The user explicitly requested:
- A luxury car RPM meter look for the main speed control.
- Native macOS Liquid Glass styling.
- Smooth, non-jittery animations in both the main window and menu bar popover.
- Low RAM and battery consumption (no continuous idle animation loops).

## Decision
1. **Curved hypercar tachometer (`LuxuryTachometerView.swift`)** rendered with native SwiftUI `Canvas` inside a Liquid Glass housing: 49 graduated ticks on a rising concave arc, 3-zone color scale (cruise pearl/graphite → amber powerband → crimson redline), 9-segment shift-light bar, tapered needle, and actual-RPM ghost marker. No continuous `TimelineView` loop — redraws only on telemetry updates, drags, or animated mode transitions.
2. **Native Liquid Glass wrapper (`View.vaneLiquidGlass` in `Theme.swift`)** using macOS 26/27 `.glassEffect(_:in:)` with `.ultraThinMaterial` fallback on macOS 14–25, paired with an AppKit `NSVisualEffectView` (`.underWindowBackground`, `.behindWindow`) window backdrop.
3. **Synchronized, non-jittery motion:**
   - Single critically-damped curve (`VaneMotion.seamless = .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.34)`).
   - `AnimatableTachometerCanvas` (`AnimatablePair<Double, Double>`) interpolates target and actual fractions smoothly on mode changes while dragging stays 1:1 with zero spring lag.
   - Shift lights read from `animatedTarget` so they illuminate as the needle sweeps past.
   - Mode bars use a single GPU-offset sliding `Capsule` (fixed button weights and widths) instead of `matchedGeometryEffect`, and static glass containers keep `interactive: false` to avoid competing with macOS 27 hover-morphing.
   - `NSPopover` uses an explicit fixed content size (`312 × 266`) and skips redundant `button.title` updates.

## Alternatives Considered

### Circular spinning-blade dial with 24 fps `TimelineView`
- Pros: Familiar fan metaphor.
- Cons: Felt cliché and consumed continuous GPU/battery cycles even while idle.
- Rejected: User disliked the aesthetic and prioritized battery life.

### `matchedGeometryEffect` + `.interactive()` Liquid Glass on mode bars
- Pros: Built-in SwiftUI morphing.
- Cons: Inside `NSPopover`, macOS 27 hover-morphing glass, `matchedGeometryEffect`, and varying font weights conflicted and produced visible jitter.
- Rejected: Replaced with fixed-geometry GPU-offset capsule and `interactive: false` containers.

## Consequences
- Zero idle GPU/CPU redraw loops while preserving smooth 120 Hz ProMotion needle sweeps on user actions.
- Clean compatibility across macOS 14–27 via `#available(macOS 26.0, *)` runtime checks.
- Respects `accessibilityReduceMotion`.

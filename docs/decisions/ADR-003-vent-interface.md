# ADR-003: The vent interface

## Status
Superseded by [ADR-004](ADR-004-wind-tunnel-interface.md). Supersedes ADR-002.

## Date
2026-12-21

## Context
The Liquid Glass tachometer read as generic: repeated grey pills and rounded cards, system blue on everything, and a screen that looked dead when the fan was off, which is the normal state on an M5 MacBook Pro. The user asked for a redesign from scratch.

## Decision
1. **The control is a vent.** A full-width bank of vanes (`VentView`) opens from the left up to the requested speed. Light behind the vanes reaches as far as the measured speed. With the fan off the vanes close and only slits of light remain.
2. **Colour means temperature, always.** `Heat` is the only source of hue: `Heat.light` inside the duct, `Heat.mark` for marks on the body, with deeper tones in light appearance. Modes and warnings carry no colour of their own.
3. **One machined body.** Aluminium in light appearance, graphite in dark. Areas are separated by panel seams, not cards. No glass or blur.
4. **Modes are keys.** Metal caps stand in a dark channel. The selected key sinks and light escapes around its edge; milled slots show how each mode runs the fan over time. Cool down is a fifth, momentary key whose edge light runs down as a countdown.
5. **Only real readings.** History starts empty and fills in. The previous build seeded it with a generated sine wave.
6. **Light lives only inside openings.** `Recess` is the shared opening and `drawLight` the shared light. Temperatures are lit columns, history is a second vent whose slots open as readings arrive, and the curve is a row of slots lit to the speed for each temperature. Text sits on the metal beside each opening.
7. **Settings uses the same parts.** It is a separate window (`⌘,`) built from key caps, channels and metal switches that uncover light when on. Menus such as `CurveMenu` are drawn inside the window so they cannot spill past its edge.

## Consequences
- No idle animation; the canvas redraws only on new readings, drags and transitions.
- Honours Reduce Motion, and supports VoiceOver adjustment and arrow keys on the vent.
- Any new coloured element must represent a temperature. Use ink weight or position for other states.

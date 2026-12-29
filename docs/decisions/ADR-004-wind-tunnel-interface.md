# ADR-004: The wind tunnel interface

## Status
Superseded by [ADR-006](ADR-006-taken-apart-interface.md). Supersedes ADR-003.

## Date
2026-12-26

## Context
The user asked for a redesign from scratch and chose this direction from three pictures (wind tunnel, chart recorder, colour field).

## Decision
1. **The window shows air moving through the Mac.** `Airflow` samples a stream function that is held constant along the edge of every part, so air can go around any shape and through narrow gaps, but never through a part. Air picks up heat near warm parts and carries it downstream.
2. **The intake is the control.** The gap between two shutters is the speed that was asked for. The width of the stream, and how fast the air moves, are the speed the fan has reached.
3. **With the fan off, warm air rises.** This is the usual state on many Macs, so it is a finished picture, not an empty one.
4. **Colour means temperature, always.** `Heat` is the only source of hue. Air that has not warmed is slate.
5. **History and curve are the same idea.** History is a ribbon: thickness is fan speed, colour is temperature. The curve is a stream that widens with heat.
6. **The parts look like what they are.** The user asked for real components and circuits. `BoardLayout` is the one source for both the drawing and the air's obstacles: chip packages with dies, heat sink fins, memory beside the SoC, and a battery of three cells. Board, circuits and parts without a sensor stay neutral.
7. **The board is an illustration.** It is laid out for clear airflow and is not a map of the Mac. On Apple silicon the CPU and GPU share one chip; Vane shows them apart because they have separate readings. The blocks on the CPU and GPU match the core counts of the Mac Vane runs on, up to 24 in a row.

## Drawing the air
The first version drew lines with specks sliding along them. The user asked for something that looks like air blowing, with depth. `AirView` is a Metal view that slides three sheets of noise along the field: near sheets are larger and faster, and each is lit from above. Parts have side walls and shadows.

- **Pace** grows by the same factor for each step in fan speed (40 to 440 points a second). Distance is added up frame by frame, so the air never jumps when the speed changes.
- **With two fans**, each fan's air moves at its own pace.
- The shader is compiled from source at launch, so building needs only the Swift tools.

## Keeping it light
- The processor works out the field only when a rounded speed or temperature changes. Everything that moves is done by the graphics chip, at one pixel per point.
- The air is drawn 30 times a second. It stops when the window is not in use, with Reduce Motion, or when **Show air moving** is off.
- No blurred shadows or rolling digits: both were measured to cost far more than the airflow.
- A closed window or panel is thrown away and made again when needed. Kept, it was laid out for every reading.
- Measured on an M5 MacBook Pro: 4 to 7% of one core and about 95 MB with air moving. With only the menu bar icon, 0.2%, 30 MB and no idle wakeups.

## Consequences
- With two fans, each has its own intake and half of the tunnel.
- The first click on an inactive window only activates it, as macOS does by default.

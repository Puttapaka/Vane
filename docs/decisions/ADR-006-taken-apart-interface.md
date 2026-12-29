# ADR-006: The Mac, taken apart

## Status
Accepted. Supersedes ADR-004.

## Date
2026-12-29

## Context
The user asked for a redesign from scratch, ignoring the wind tunnel, and chose this direction from three interactive samples (taken apart, windsock, map).

## Decision
1. **The window shows the Mac in layers.** Cooling on top, logic board and battery in the middle, case below. `MacModel` places the parts; each layer is drawn flat and tilted by one transform.
2. **Controls sit beside the part they belong to.** A thin line joins each label to its part.
3. **The slider shows two things.** The knob is the speed that was asked for, the dark line the speed the fan has reached.
4. **Warm colour means heat.** Parts keep their real material colours, such as copper and board green. Cool is plain metal; heat runs from amber to red. Buttons and switches are black or white, never coloured.
5. **It is an illustration.** Macs differ inside, so the picture is not a map of any one Mac. It shows one or two fans, leaves out the battery on a Mac without one, and draws the chip's blocks from the cores of the Mac it runs on.
6. **Other pages replace the picture.** Fan curve, Today and Busy apps use the whole space instead of a strip below.
7. **The Mac comes apart once**, when the window opens. Reduce Motion skips this.

## Keeping it light
- Layers are drawn once and kept. Only the chip is drawn again when a rounded temperature changes.
- The blades and air are one small Metal view (`FanAirView`) at 30 frames a second. It stops when the fan is off, when the window is covered or not in use, with Reduce Motion, or when **Show the fan and air moving** is off.
- Real fans turn too fast to see, so `Airflow` maps speed to a slower turn. Above about half speed the blades blur, which also hides the backwards-turning effect.
- Measured on an M5 MacBook Pro in a release build: about 5% of one core and 112 MB at full speed.

## Consequences
- The window is wider: 1000 by 720 points, and at least 860 by 640. Its position is saved under a new name, so the old size does not carry over.
- Macs with more than two fans show two in the picture and a slider for each.

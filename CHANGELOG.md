# Changelog

## 2.0.0

A new design, drawn from scratch. Your Mac, taken apart.

- The fan, heat pipe, chip, batteries and case float apart in 3D. The blades turn faster and the air blows harder as the fan speeds up, and the chip changes colour with heat.
- Every control sits beside the part it belongs to: the speed by the fan, the busiest app by the chip, and **Auto on battery** by the battery.
- Set the speed with a slider. The knob is the speed you asked for, and the dark line shows how close the fan is.
- **Fan curve**, **Today** and **Busy apps** each have a full page. The curve also shows where your Mac has just been.
- Macs with two fans show both, each with its own slider.
- New menu bar panel, Settings, app icon and menu bar icon, in light and dark.

## 1.2.1

- With its window closed, Vane now uses about a tenth of the processor time it did, and about half the memory.
- Vane reads the sensors less often while its window is completely covered.

## 1.2.0

Vane now shows why your Mac is hot, and can deal with it by itself.

- **Busy apps:** see which apps are working hardest, next to how hot your Mac is.
- **App modes:** choose a mode for an app, such as Boost for a video editor. Vane goes back to your mode when the app closes.
- **Quiet hours:** keep the fan in Silent at night. Heat protection still works.
- **Heat alerts:** get a notification when Vane hands the fan back because of heat. Turn it on in Settings.
- **Saved curves:** keep up to six fan curves, and switch between them from the menu bar.
- **Today:** the last 24 hours of heat and fan speed, with the app that was working hardest.
- **Fan check:** run the fan at three speeds to see if it reaches them.
- The board shows your own chip's name and cores.
- Settings has three pages: General, Automatic and Fan.
- Opening a second copy of Vane, for example after an update, closes the first, so two copies never fight over the fan.

## 1.1.0

A new design. Vane now shows the air moving through your Mac.

- See a logic board with its chips, memory, circuits and battery. Air flows around each part, through the heat sink fins and between the battery cells, and takes on their heat as it passes.
- Drag the intake to set the speed. The stream widens as the fan catches up.
- The air is soft, lit and layered, like real air. It drifts when the fan is slow and races when it is fast.
- When the fan is off, warm air rises from the hottest parts.
- The last 90 seconds is one ribbon: thicker is faster, warmer colour is hotter.
- New menu bar panel, Settings, app icon and menu bar icon.
- Turn off **Show air moving** in Settings if you prefer a still picture.

Fixes:

- Dragging a point on the fan curve no longer piles up speed changes, which could make the fan lag and quitting slow.
- If Vane stopped unexpectedly while holding the fan, opening it in Auto now hands the fan back to macOS.
- Force-stopping Vane hands the fan back too.
- If macOS takes the fan back, or a speed change fails, Vane tries again and clears the error once it works.
- The heat message goes away when you choose another mode.
- An interrupted drag no longer leaves its speed on screen.
- Broken sensor readings are ignored.

## 1.0.1

- If Vane can't read your Mac's temperatures, it now says so and leaves the fan to macOS. Before, it could act on a made-up or old temperature.
- On Macs with two fans, holding one by hand no longer stops the other from following your curve.
- If you cancel the password request, Vane goes back to Auto and only asks again when you choose a mode.
- Removing fan access hands the fan back to macOS first.
- Vane stays responsive while the password window is open.
- Scrolling over the vent no longer changes the speed. Hold Option and scroll for small steps.
- Settings now offers an update when the installed fan helper is out of date.
- The history shows the full 90 seconds, and the Dock icon always brings back the main window.

## 1.0.0

The first public release, free and open source, by [Puttapaka](https://github.com/Puttapaka).

- Set your fan's speed by dragging across a vent that shows both the speed you asked for and the speed it has reached.
- Choose Auto, Silent, Boost or Custom, or cool down at full speed for 60 seconds.
- Draw your own fan curve and pick which temperature it follows.
- See CPU, GPU, SoC and battery temperatures, plus the last 90 seconds of heat and fan speed.
- Control everything from the menu bar.
- Have macOS take over when your Mac gets too hot, runs on battery, or when you quit Vane.

**Before you install:** Vane isn't notarized, so macOS will ask you to approve it in System Settings > Privacy & Security. The README has the steps. It needs an Apple silicon Mac with a fan and macOS 14 or later, and has only been tested on an M5 MacBook Pro.

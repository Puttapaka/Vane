# Developing Vane

Vane is a Swift 6 package with no third-party dependencies. You need Xcode 16 or later.

## Quick Start

### Build and run

```bash
./scripts/build_app.sh
open "build/Vane.app"
```

### Run tests

```bash
mkdir -p /tmp/clang-module-cache /tmp/swift-module-cache
CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache \
SWIFT_MODULECACHE_PATH=/tmp/swift-module-cache \
swift test --disable-sandbox --scratch-path .build
```

*(Temporary module cache env vars avoid permission errors in sandboxed shells; outside a sandbox, `swift test` also works directly.)*

### Optional: Launch at login

Move `build/Vane.app` to `/Applications/Vane.app`, then enable **Open at login** in Settings (`⌘,`). `SMAppService.mainApp` requires the app to reside in `/Applications`.

## Commands

| Command | Description |
|---------|-------------|
| `./scripts/build_app.sh` | Builds release `Vane` + `vane-smc-helper`, generates `AppIcon.icns`, assembles and ad-hoc signs `build/Vane.app` |
| `./scripts/package_release.sh` | Builds and packs `build/Vane-<version>.zip` with its SHA-256 |
| `swift test --scratch-path .build` | Runs unit test suite (29 tests) |
| `killall Vane 2>/dev/null \|\| true; open "build/Vane.app"` | Restarts the running app |
| `VANE_PREVIEW=1 .build/debug/Vane` | Runs with simulated fans (`1` to `4`) and never touches hardware. Add `VANE_PREVIEW_HEAT=26` to raise temperatures |
| `swift scripts/generate_icon.swift build/AppIcon.icns` | Regenerates only the app icon via `ImageIO` |

## Keyboard Shortcuts

| Shortcut | Action |
|----------|--------|
| `⌘1` | Auto mode |
| `⌘2` | Silent mode |
| `⌘3` | Boost mode (100%) |
| `⌘4` | Custom curve / manual mode |
| `⌘R` | Return to Auto |
| `⌘B` | Start or stop the 60-second cool-down |
| `⌘,` | Open Settings |
| `⌘M` / `⌘W` | Minimize / Close window (stays in menu bar) |
| `⌘Q` | Quit Vane (restores Auto if enabled) |

## Project Structure

```text
Package.swift                          Swift 6 package (macOS 14+)
Resources/Info.plist                   App bundle metadata
scripts/
  build_app.sh                         Release build, icon generation, bundle assembly, ad-hoc signing
  generate_icon.swift                  CoreGraphics + ImageIO AppIcon.icns generator
Sources/
  VaneHelper/main.swift                Standalone 59 KB privileged SMC writer CLI
  Vane/
    VaneApp.swift                      AppKit delegate, window lifecycle, menu shortcuts, wake observer
    Core/
      Models.swift                     Value types, enums, RingBuffer, TemperatureUnit, MenuBarStyle
      Automation.swift                 App rules, quiet hours and saved curves
      BusyApps.swift                   Finds the apps using the most processor time
      ChipInfo.swift                   This Mac's chip name and cores
      DayHistory.swift                 The last 24 hours, saved on this Mac
      FanCheck.swift                   The three-speed fan check
      Airflow.swift                    Works out where air goes and how warm it gets
      ThermalCurve.swift               Piecewise-linear curve presets and evaluator
      FanController.swift              Adaptive polling, serial write queue, cooldown, safety, prefs
    SMC/
      SMCClient.swift                  Direct IOKit AppleSMC reader (80-byte ABI struct)
      PrivilegedWriter.swift           One-time helper installer and sudo -n executor
    MenuBar/
      StatusBarController.swift        NSStatusItem + fixed-size NSPopover controller
    UI/
      Theme.swift                      Surface colours, Heat colour scale, type, scroll listener
      TunnelView.swift                 The tunnel: parts, intake control and air drawing
      ModeBar.swift                    Modes and cool down
      Readouts.swift                   Fan speed and status
      HistoryRibbon.swift              Last 90 seconds as a ribbon
      CurveEditorView.swift            4-point response curve editor
      AutomationSettings.swift         App rules and time controls in Settings
      BusyAppsView.swift               The busy apps list
      SavedCurvesMenu.swift            Choose, name, add and remove curves
      AirView.swift                    Draws the moving air with Metal
      BoardView.swift                  Board layout, circuits, chips, fins and battery cells
      CurveMenu.swift                  In-window menu for the temperature the curve follows
      MainWindowView.swift             Main window layout
      PopoverView.swift                Menu bar panel
      SettingsView.swift               Settings window
      Credit.swift                     Author credit and About panel
Tests/VaneTests/VaneCoreTests.swift    Unit tests for RingBuffer, curve, clamping, units, SMC layout/decode
docs/
  decisions/
    ADR-001-smc-and-one-time-helper.md
    ADR-002-liquid-glass-tachometer-and-motion.md   (superseded)
    ADR-003-vent-interface.md                       (superseded)
    ADR-004-wind-tunnel-interface.md
```

## Documentation & Decisions

- [ADR-001: Direct AppleSMC and one-time scoped helper](decisions/ADR-001-smc-and-one-time-helper.md)
- [ADR-002: Native Liquid Glass tachometer and motion system](decisions/ADR-002-liquid-glass-tachometer-and-motion.md) (superseded)
- [ADR-003: The vent interface](decisions/ADR-003-vent-interface.md) (superseded)
- [ADR-004: The wind tunnel interface](decisions/ADR-004-wind-tunnel-interface.md)
- [ADR-005: Working by itself](decisions/ADR-005-automation.md)

## Requirements

- macOS 14.0+.
- Tested on Apple M5 (`Mac17,2`), macOS 27.3, Swift 6.4.4, Xcode 27.3.

## Rules worth knowing

- **`SMCKeyData` must stay exactly 80 bytes**, in both `SMCClient.swift` and `Sources/VaneHelper/main.swift`. A test guards it.
- **Apple Silicon uses `F{i}md`** for fan mode; Intel uses `F{i}Md`. Writing the wrong one fails silently.
- **Never write to the fan from the main thread.** Go through `writeQueue` in `FanController`.
- **The helper runs as root.** Keep it tiny, validate every argument, and never write a speed outside the hardware's own range.
- **Rebuilding does not replace an installed helper.** After changing `Sources/VaneHelper`, open Settings and click **Update** next to fan access.
- **Only a user action may ask for a password.** Automatic writes fail with `accessNeeded` instead.
- **Never decide anything from a temperature unless `hasTemperatures` is true.**
- **Test control logic with `FakeMac`** in `FanControlTests.swift`, which stands in for the fans, sensors and password prompt.
- **Measure before adding motion, blur or shadows.** They can cost more than everything else in the window.
- **Colour means temperature.** Read [ADR-004](decisions/ADR-004-wind-tunnel-interface.md) before changing the interface.

## Publishing a release

1. Update `CFBundleShortVersionString` in `Resources/Info.plist` and add an entry to `CHANGELOG.md`.
2. Run `./scripts/package_release.sh`.
3. Create a GitHub release tagged `v<version>` and attach the `.zip` and `.sha256` from `build/`.

# ADR-001: Direct AppleSMC access and one-time scoped sudoers helper

## Status
Accepted

## Date
2026-12-21

## Context
Controlling MacBook fan speeds on Apple Silicon requires:
- Reading `AppleSMC` keys (`FNum`, `F{i}Ac`, `F{i}Mn`, `F{i}Mx`, `F{i}Tg`, `F{i}md`, thermal sensors) directly via `IOKit`.
- Root privileges to write `F{i}md` and `F{i}Tg`.
- Minimal idle RAM and battery usage (no persistent background process).
- Avoiding repeated administrator password prompts on every speed or mode change.

## Decision
1. Read `AppleSMC` directly in-process via `IOKit` (`SMCClient.swift`) using the exact 80-byte `SMCKeyData` C ABI layout and `F{i}md` (Apple Silicon) with `F{i}Md` (Intel) fallback.
2. Bundle a tiny standalone CLI binary (`vane-smc-helper`, 59 KB) that strictly accepts `auto <fanIndex>` or `set <fanIndex> <rpm>` and clamps RPM to hardware `[F{i}Mn, F{i}Mx]`.
3. On the user's very first fan change, install `vane-smc-helper` to `/Library/Application Support/Vane/vane-smc-helper` (`root:wheel`, `0755`) and write a `visudo`-validated rule to `/etc/sudoers.d/vane-smc-helper` (`root:wheel`, `0440`) granting `%admin` passwordless execution for only that single binary.
4. Execute writes asynchronously via `/usr/bin/sudo -n` on a dedicated serial `DispatchQueue` (`com.vane.smc.write`).

## Alternatives Considered

### Persistent `SMAppService` LaunchDaemon (XPC helper)
- Pros: Standard Apple pattern for signed/notarized Mac App Store-adjacent apps.
- Cons: Keeps a privileged process resident in RAM continuously, requires Apple Developer ID signing and matching code-signing requirements (harder for local ad-hoc builds), and adds XPC boilerplate.
- Rejected: Conflicts with the goal of zero idle daemon footprint and simple local ad-hoc builds.

### `osascript ... with administrator privileges` on every change
- Pros: Zero system files written outside the app bundle.
- Cons: Prompts the user for their password on every single mode switch or slider drag, and blocks the flow.
- Rejected: Unacceptable UX.

### Spawning `powermetrics` / `istats` on a timer
- Pros: Reuses existing CLI tools.
- Cons: High CPU/battery cost, subprocess overhead, and read-only.
- Rejected: Violates low battery/RAM requirement.

## Consequences
- Zero background daemon (`0 MB` idle RAM, `0%` idle CPU) and instant silent fan control after one single authorization.
- Users can remove the helper and sudoers file anytime from Preferences (**Remove helper**).
- Rebuilding `build/Vane.app` does not overwrite the already-installed root-owned helper; if `Sources/VaneHelper/main.swift` changes, reinstall the helper once via Preferences.
- Because `Vane` is ad-hoc signed, it runs outside the App Sandbox so it can open `AppleSMC` and call `sudo -n`.
- The installer stages everything in a freshly created root-owned folder. An earlier version staged the sudoers file in `/tmp`, where another process could have swapped it between validation and installation.

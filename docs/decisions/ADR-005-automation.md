# ADR-005: Working by itself

## Status
Accepted

## Date
2026-12-26

## Context
Vane showed heat well but not its cause, and every change of mode was up to the user. Version 1.2 adds app rules, quiet hours, heat alerts, a list of busy apps and a day of history.

## Decision
1. **One automation at a time, in a fixed order.** The battery setting comes first, then the first matching app rule, then quiet hours.
2. **The user always wins.** Choosing a mode or speed overrules the current automation until it ends. The next time it starts, it applies again.
3. **Afterwards, everything goes back.** The mode or held speeds from before are restored. An automatic mode is never saved as the user's own, so quitting in the middle does no harm.
4. **Heat protection is never switched off by an automation**, and Vane does not go back to a quiet mode after it stepped in.
5. **Automations never ask for a password.** Without fan access they do nothing, and Settings says so.
6. **A cool down or fan check finishes first.** Both use the same temporary control, which gives the fan back to whatever was running it.

## Privacy
- Busy apps are found with public system calls. macOS only shows Vane the user's own processes, so system services are not listed.
- The last 24 hours, including the name of the busiest app each minute, are kept in `~/Library/Application Support/Vane/day.json`, readable only by the user. Nothing leaves the Mac.

## Consequences
- Vane has to be open for any of this to work.
- Rules react to an app being open, not to it being in front.

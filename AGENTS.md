# PimpMyMacbook: notes for maintainers (human or AI)

Native AppKit menu bar app. No SwiftUI and no Xcode project: `swiftc` compiles every `.swift` file under `Sources/`. Apple silicon only (arm64), macOS 13+.

## Layout

- `Sources/App/main.swift`: entry point and `--dump`.
- `Sources/App/ModuleHost.swift`:
  - `ModuleRegistry`: **the list of modules**.
  - The host: the main menu bar icon, each module's submenu and its own menu bar item, the On / Show in Menu Bar switches, updates and login item.
- `Sources/App/Module.swift`:
  - The `Module` protocol and its stability rules.
  - `Row`: live menu lines.
  - `LiveSection`: updates menu rows in place while a menu is open.
  - `ModuleSetting`: module checkboxes.
  - `ModulePrefs`: `module.<id>.enabled` / `module.<id>.menuBar` in UserDefaults, default on.
- `Sources/App/CrashGuard.swift`: turns off a module that crashes in `start()`, and turns on safe mode after two quick crashes in a row.
- `Sources/App/Errors.swift`: error catalogue (`PM-` codes). Every code must also be in `ERRORS.md`; `release.sh` refuses to build otherwise.
- `Sources/App/Updater.swift`: the GitHub self-updater (reads `updates/latest.json` from this repo).
- `Sources/Modules/<Name>/`: one folder per module.

## Stability rules (the most important part)

PimpMyMacbook must never put the Mac at risk. Every module must follow these rules:

1. **User space only.** No kernel or system extensions, launch daemons, privileged helpers, `sudo`, or `AuthorizationExecuteWithPrivileges`.
2. **Read-only by default.** Never change a system setting, file or another app's state unless the user clicked something that plainly says so. Never do it on a timer.
3. **No new permissions without asking.** That means no Accessibility, Input Monitoring, Screen Recording, event taps or private frameworks. If a module truly needs one, it is opt-in with a clear explanation, and the updater's swap script must reset it.
4. **Never block the main thread.** Do I/O and IOKit reads on the module's own serial queue. Skip a tick if the last read hasn't finished, rather than queueing reads.
5. **Never crash.** No `!` force-unwraps, `as!`, `try!` or `fatalError` in module code. Treat every registry or system value as optional.
6. **Cheap when idle.** Poll no faster than every 5 s while no menu is open (1 s while one is, via `setWatched`). Give timers tolerance. Run nothing at all while off.
7. **`stop()` leaves nothing behind.** Invalidate timers, remove observers, and drop any reference to the host.
8. **Starting another program is a last resort.** If a module must (AI Usage asks the Codex client), run one at a time on the module's queue, with a hard deadline that terminates and then SIGKILLs it, and stop it in `stop()`. Read its output with `poll()` + POSIX `read()`, never `FileHandle.availableData`: that raises an Objective-C exception Swift can't catch. SIGPIPE is ignored app-wide in `main.swift`, so writes to a program that quit throw instead of killing the app.

## Adding a module

1. Create `Sources/Modules/<Name>/<Name>Module.swift` with a class conforming to `Module`. Use `Sources/Modules/Charger/ChargerModule.swift` as the template.
2. Add it to `ModuleRegistry.make()`.
3. Call `host.moduleDidChange(self)` on the main thread whenever its menu bar title, icon or rows change.
4. Put module settings in UserDefaults keys prefixed `<id>.`, and expose them through `settings()`.
5. Error codes: claim the next free hundred-block (7xx, 8xx…; 1xx updates, 2xx Charger, 3xx host, 4xx login, 5xx AI Usage, 6xx installers and 9xx are taken). Add them to `Errors.swift` and `ERRORS.md`.
6. Add a row to the Modules table in `README.md`.

## Charger module: where the data is

Everything comes from the `AppleSmartBattery` I/O Registry entry, and no permissions are needed.

- **Offers per port:** `PortControllerInfo[i].PortControllerPortPDO`, with the count in `PortControllerNPDOs`. These are USB-PD PDOs, decoded in `ChargerPower.swift`. Chargers on standby are listed here too.
- **Port in use:** the entry whose `PortControllerMaxPower` is above 0.
- **Live draw:** `PowerTelemetryData.SystemPowerIn`, `SystemVoltageIn` and `SystemCurrentIn` (mW, mV, mA).
- **Negotiated level:** `AdapterDetails`. Don't use the `ActiveContractRdo` object position: it didn't match.
- **Port names:** sort the `AppleHPMBusDevice` hpmN entries by N. Each one holds the port's `IOPortFeaturePowerIn` description, and its `SOP` gives the vendor ID.

## AI Usage module: where the data is

- **Claude:** read-only files, no network or credentials (ported from Claude Usage Bar, minus its API/Keychain path).
  - `~/Library/Mobile Documents/iCloud~dk~simonbs~Scriptable/Documents/claude-usage-reading.json`: the iPhone widget's relay. Exact resets and per-model caps. Used while under 90 min old.
  - `~/Library/Application Support/Claude/plan-usage-history.json`: Claude Desktop's cache, `samples[].u.fh` (5-hour %) and `.sd` (7-day %). Only written while Claude Desktop is open. Reset times are worked out from the history, so they're shown as "about".
- **Codex:** `codex app-server --stdio`, JSON-RPC `initialize` → `initialized` → `account/rateLimits/read`. `rateLimitsByLimitId.codex` (or `rateLimits`): `primary` = session, `secondary` = week; `usedPercent`, `resetsAt` (Unix seconds). Ported from Codex Usage. Checked every 2 min, or on menu open if the last check is over a minute old; 15 s deadline, SIGKILL 2 s later.
- **Antigravity:** `~/.gemini/antigravity/daemon/hub_<port>.json` holds `pid`, `httpPort` and `csrfToken` for local clients. POST `{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en"}}` to `http://127.0.0.1:<httpPort>/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary` with headers `X-Codeium-Csrf-Token` and `Connect-Protocol-Version: 1`. `response.groups[]` ("Gemini Models", "Claude and GPT models") each have `buckets[]` with `window` "5h" or "weekly", `remainingFraction` and `resetTime` (both left out when the bucket is full). Never call `ClaimBankedQuotaReset`: it changes the account. `GetUserStatus` only has per-model 5-hour quotas. The token goes to 127.0.0.1 only: no proxy, no redirects. Nothing is started if Antigravity isn't running (PM-508, not logged).
- **Menu bar bars:** `UsageBars.swift`, copied from Codex Usage's `usageImage`. Preview with `PimpMyMacbook --bars out.png`. Modules can return `statusImage` to replace the symbol and title.

## Releasing

Bump `VERSION`, write `RELEASE_NOTES.txt`, run `./release.sh`, then commit and push, including `updates/`. Installed copies check `updates/latest.json` 5 s after launch and every 6 h.

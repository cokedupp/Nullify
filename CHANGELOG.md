# Changelog
## 2.8
- Loader lost its mirror chain. Seven hosts now race in order, each response is
  validated for length, doctype and a version marker before being trusted, and
  the full result table is printed.
- Payload had been rewritten shorter than 2.6. Every removed feature is back:
  remote spy, output capture, manifest diff, trial, watchdog re-arm, dump,
  steps listing.
- `manifestDepth` was fixed at 3 and now reads from boot.
- `spy` step: wraps client remote callbacks in both directions with a ring
  buffer, `spyPrint()`.
- `capture` step: records `print` and `warn` with recursion guard,
  `capturedPrint()`.
- `manifest` / `manifestDiff()`: depth-limited tree snapshot and set diff.
- `trial(ms)`: install, observe, uninstall, report lag and kick count.
- Watchdog: re-arms a hook that something removed, logs only on change.
- `stepsPrint()`, `dump()`, `costClear()`, `lagReset()`.
- Loader records the winning host in `getgenv().NULLIFY_MIRROR`.
- `standard` now includes spy, capture and gui; `full` adds manifest.

## 2.7
- Loader returned nil. Hash is now computed locally from the payload source
  instead of a fetched hash file, and `return hash` is the last top-level
  statement, so the return value is structural rather than conditional.
- Freeze after arming. Every scan loop now runs through a cooperative slicer
  with a millisecond budget and yields inside the step body, not only between
  steps.
- `full` was reached by auto-escalation from an empty boot table. Default is
  `standard`; escalation is now opt-in.
- `slicer` with per-slice `budget`.
- Kick capture by wrapping client remote callbacks, with remote name, message
  and offset recorded. Suppression returns before the handler runs.
- `tamperTest()` stepwise installer that prints the active step first.
- Per-step `on` / `off` live toggles and `isolate(name)`.
- `safeMode()` and `panic()`.
- `verify()` expectation map, so a step that is off is no longer reported broken.
- Loader emits the hash on five paths and returns it.

## 2.6
- **`freeze()` / `reapply()` / `rollback()`** — pull every hook at once and put them back, or undo
  the most recent single hook. `freeze` is the panic button when a game starts fighting
- **`timeline()` / `timelineDump()` / `timelineClear()`** — detections, kicks, stalls, installs and
  unhooks in one chronological feed, folded into `dump()`. `dump()` is now a single artifact
- **`installCost` accounting** — every installer is timed in ms and reported as `install:<hook>` in
  `costPrint`, so a slow `hookmetamethod` is visible instead of inferred
- **`protect()`** — reads the Humanoid's own WalkSpeed/JumpPower and locks them, rather than
  assuming 16/50
- **`characterSnapshot()` / `characterDiff()`** — part-list diffing; detectors that bolt marker
  parts onto the character show up
- **`export()` / `import()` / `preset(name, save)`** — portable config as JSON, saved presets on disk
- **Loader returns the payload hash** and writes it to `getgenv().NULLIFY_HASH`, `print`, `warn`,
  `nullify_hash.txt` and `Nullify/hash.txt` with a `makefolder` fallback
- GUI: `time` button, `freeze` / `reapply` row
- `CONFIG.isolate` was never initialised, so `isolate = true` in `NULLIFY_BOOT` was silently ignored
- `namecall` installs last now — `hookmetamethod` on the DataModel is the expensive call and it
  should not delay the cheap hooks

## 2.5
- **`cost()` / `costPrint()` / `costReset()`** — per-hook microsecond accounting. Sorted by total time,
  so a freeze names itself instead of needing a bisect. Enable with `cost = true`
- **`lag()` / `lagReport()` / `lagClear()`** — every frame over 80ms with a timestamp, kept in a
  120-entry ring and folded into `dump()`
- **`isolate()` / `isolateReport()` / `isolateReset()`** — installs one hook per session, persisting
  the step in `nullify_isolate.json`. The session that kicks leaves the step where it stopped
- **`manifest()` / `manifestDiff()`** — hashes every `LuaSourceContainer` with `getscriptbytecode`
  into `nullify_scripts.json`; a later run reports `+`/`-`/`~` per script. Detector modules show up
  as diffs after a game update
- **Loader hash output** — written with `warn` and to `nullify_hash.txt`; the console no longer
  has to cooperate for the pin to be usable
- GUI gains `cost` and `lag` buttons
- **`getfenv` on a hooked function returned the global environment.** `hookfunction` swaps in a C
  closure and C closures report the global env. Each function's env is now captured before its
  closure is replaced, in `Nullify.envs`, and served back. `setfenv` updates the same table
- **Stack levels were off by two.** `safe()` adds a `pcall` frame. Level-sensitive hooks
  (`info`, `getinfo`, `getfenv`, `setfenv`, `traceback`) now skip `safe` and pcall internally with
  a fixed +2 offset, so the arithmetic is deterministic instead of path-dependent
- `verify` compares against a real `getfenv` result instead of an unset local
- `getfenv.zero` check added
- Install spacing is `stepDelay` (150ms) rather than one frame
- `cloakTraceback` off in `standard`, on in `full`; strips frames only when the traceback exceeds
  200 characters
- `manifest` and `census` share the captured `getinstances`

## 2.4
- `realGetfenv` / `realSetfenv` read `origGetfenv` / `origSetfenv` before those locals existed, so
  they resolved to globals and returned nil. Every `getfenv()` call handed back nil, game code
  indexing the result threw, and the detector's pcall caught it — the repeating internal-error
  kick, and the tamper report. All originals now live in one block above every reader
- `INSTALLERS.debug` / `env` / `traceback` guard each body for nil before hooking
- Unified lifecycle: `HOOKS` array, `addHook` / `addMetaHook` to create, `removeHook` to restore,
  `Nullify.restoreAll()` to tear down. `uninstall` uses it. `blockKill` records each hook
- Bodies read `REALS.key or origX` inline; the `realX()` form survives only as `safe`'s getter
- `verify` and `bench` add and remove real records instead of leaking hooks
- `cloakTraceback` on by default in standard and full
- `getfenv.zero` verify check added; `getfenv.level` now reports the value it got

## 2.3
- `safe()`: every hook body runs under pcall and calls the original on failure, so the game's own
  pcall can never see a Nullify error. This is what the repeating 0x2 was
- `trial(stepDelay)` / `trialReport()` / `clearTrial()`: installs one hook per step, logs each to
  `nullify_trial.log`. The last line before a kick names the culprit
- `Nullify.live` tracks installed hooks and is stamped into every kick record
- Per-installer functions; `ORDER` drives both install and trial
- `realGetfenv` / `realSetfenv` used before declaration
- `guardNewIndex` captured its original in a closure param instead of a getter
- `hookmetamethod` on the namecall path was unguarded

## 2.2.2
- Hooks resolved their original through an upvalue bound in the same statement as the function
  literal. Replaced with a REALS table that makeHook writes *before* returning, and every hook
  now reads `REALS.key or origX`. Six sites: warn, print, getconnections, getgc, require,
  __newindex
- `mute`, `audit`, `blockKill` use captured originals and type-check the connection list
- `watchRequire` guards on the captured original, not the live `renv.require`
- `connections.hook` and `getfenv.level` verify checks
- Optional traceback cloak (`cloakTraceback`): shifts the level and strips Nullify frames

## 2.2.1
- Six hooks captured their original with `local w, old = makeHook(fn, function() ... old(...) end)`.
  A local's scope starts after the whole statement, so `old` resolved to a nil global and every one
  of those hooks threw on first call. `warn` and `print` were among them, so `log()` and any
  `print()` died with "attempt to call a nil value". All six now declare `old` on its own line
  first: `warn`, `print`, `getconnections`, `getgc`, `require`, `__newindex`
- `verify()` asserts `warn` and `print` are callable when capture is on, so a repeat of this
  fails a check instead of looking healthy

## 2.2
- `debug.info`, `debug.getinfo`, `getfenv` and `setfenv` did not shift stack levels. The wrapper
  adds a frame, so `getfenv(1)` handed back Nullify's own environment and `debug.info(1, …)`
  reported Nullify's chunk. Numeric levels shift by one; the no-argument form resolves to the
  caller
- `setfenv` with a numeric level or no argument resolved to the wrong frame
- Kick capture stores `debug.traceback`, so the failing check is identifiable
- `blockKick(on, patterns)`: swallows matching client-side kicks. Default off
- Output capture over `warn` and `print`, 300-entry ring, optional file append via `captureFile`
- Remote spy with argument previews, 200-entry ring
- `muteRemote(patterns)`: drop `FireServer`/`InvokeServer` calls by remote name
- `exempt(name)`: census and kill skip these
- GUI panel with verify, bench, audit, kick, copy and uninstall
- `rejoin()`
- Per-place config via a `places` map
- `shield` alias, `ladder()`
- Numeric comparison in locks tolerates float drift
- `warn` and `print` added to selftest as optional

## 2.1
- Kick capture. `__namecall` sees `Kick`, records the reason with a timestamp to
  `nullify_kicks.log` before the process dies, and keeps it in `Nullify.lastKick`. Survives the
  kick, so the reason can be read on the next join
- `Nullify.kicks()` / `Nullify.clearKicks()`
- `Nullify.trace(on)` / `Nullify.traceDump()`: 250-entry ring buffer of namecall methods with
  class and instance name. `trace = false` by default
- `Nullify.audit()`: every connection on the hot signals grouped by owning script, suspicious
  ones first
- Remote call counting behind `CONFIG.remotes`
- Cross-session profile ladder. `Nullify.mark()` writes the profile and timestamp to
  `nullify_state.json`; on the next join on the same place, a run that outlived 90s climbs one
  rung. `autoProfile = false` disables it
- `stealth` profile: no hooks, no identity change, no scrub
- `__namecall` installed via `hookmetamethod`, falling back to the raw metatable
- `hookmetamethod` and `getnamecallmethod` added to selftest; namecall disables itself if absent

## 2.0
- Install is sliced one step per frame; a failing step costs a frame instead of blocking.
  `deferInstall` turns it off
- `blockKill` chunks over `getgc` with a yield every 400 objects
- Spoofs take a no-pcall fast path. Only calls whose argument is one of our hooks pay for pcall
- Watchdog reads fields only and touches `setreadonly` solely on drift
- Added `verify()` (functional assertions), `bench()`, `status()`
- `dump()` includes verify results
- README rewritten around verification and profiles

## 1.9
- Fixed: hooks called the pre-hook reference, which dispatches to the hook, so every hooked
  path recursed. In tail position (`return fn(...)`) that spins instead of erroring, which
  froze the game on the first HttpGet or require. `makeHook` now returns `(wrapper, original)`
  and every call site uses the original
- Fixed: `mute` went through the filtered `getconnections`, so a script's own connections
  were never visible to it
- `census` uses the unfiltered `getinstances`
- `blockKill` uses the true `debug.info`

## 1.8
- Fixed: `_G` scrub also removed `require` and `loadstring` from the global env, which broke
  the game's own client loader. Only `_G` and `shared` are scrubbed now, once, plus one
  rescan at `rescanDelay`
- Fixed: `blockKill` matched any table with an `Init`/`Check`/`Detect` method and hooked
  hundreds of unrelated functions. Now requires a `Kick` sibling or an anti/cheat/detect source
- Fixed: spoofs threw on odd argument shapes. All spoofs are pcall'd with fallbacks
- Added `profile` (`clean` / `standard` / `full`). `clean` hooks nothing
- `newindexGuard` off by default and only applied in `full`
- Scrub no longer runs every frame

## 1.7
- `blockKill` now only hooks tables that look like a detector (source contains anti/cheat/detect,
  or the table carries Kick/Check/Detect/Init). Previously every table with a Kill method was
  swallowed, including the game's own respawn logic. `killFilter` turns the filter off
- `guardNewIndex` no longer assigns unguarded, and restores the metatable's previous readonly
  state instead of forcing it locked
- Failures are collected in `Nullify.failures` and surfaced in `dump()`. Repeated identical
  failures log once
- `compat` value renamed to `strict`; identity stays 2 and is overridable
- Loader version bumped to 1.7

## 1.6
- Default identity is now 2, not 8. Adonis' AE treats elevated identity as a tell
  (`0x16471`); the published universal bypass opens with `setthreadidentity(2)`
- Added `compat` with an `adonis` preset: blocks `Kill` methods on AE tables and
  installs a `__newindex` passthrough
- Added `Nullify.yield(path)` to stop locking a property the server owns
- `Nullify.hide` elevates to identity 7 only for the reparent, then restores
- `adonis` added to the census and URL patterns

## 1.5
- Fixed: field writes to `debug` / the global env failed on executors that mark library
  tables readonly. Tables are unlocked with `setreadonly` and every write is pcall'd;
  the hook is installed first so a failed write degrades to hook-only instead of aborting
- Fixed: an orphaned watchdog from a previous run retried the failing write every frame
  and flooded the console. `uninstall` now disconnects every tracked connection
- `uninstall` restores the field's pre-hook value instead of leaving a stale wrapper
- Watchdog only rewrites a field that actually drifted, and skips locked tables
- `setreadonly` added to selftest as optional

## 1.4
- Fixed: `HttpService.HttpGet` raises instead of returning nil on executors that only
  expose `game.HttpGet`; members are now resolved through pcall and both locations are tried
- Fixed: `signalFor` raised on every signal that isn't a `RunService` member, so `mute`
  never connected to anything. Same fix, and it now walks RunService -> LocalPlayer -> Players -> game
- `probe.lua` and `killswitch.lua` had the identical signal-lookup bug; fixed
- `protectgui` reported as `optional` rather than `MISSING`
- Loader: version bumped, mirror restored, empty URLs skipped

## 1.3
- Fixed: debug/env spoofs are now assigned to their fields as C closures and
  registered with the watchdog (previously the field exposed a Lua closure)
- Fixed: `applyLocks` iterated `ipairs` and could never reach instance-keyed
  entries; locks are now a single array with `path`/`value` or `inst`/`props`
- Added `lockInstance`
- Watchdog clears readonly on the game metatable before restoring it

## 1.2
- Renamed from AAC to Nullify (`Nullify`, `NULLIFY_BOOT`, `[NUL]` log prefix)
- Added `census`, `kill`, `mute`, `watchScript`
- Added `globalDiff` and a boot snapshot of `_G` / `shared`
- Added `metatableGuard` (opt-in, restores `__index` / `__namecall`)
- Added HttpGet blocklist (`useBlocklist`, `blockUrls`, `blockReturn`)
- Added `guard`, `dump`, `copy`
- Added disk config (`nullify_config.json`) and multi-instance teardown
- Added `probe.lua` and `killswitch.lua` companion tools
- Selftest now degrades instead of erroring on missing primitives

## 1.1
- Loader with transports, integrity pin, disk cache, teleport re-injection
- Remote config, detection sink, respawn-safe locks

## 1.0
- Initial cloak framework: identity, globals, debug/env cloak, connection/gc cloak, module watch, gui cloak, locks, watchdog

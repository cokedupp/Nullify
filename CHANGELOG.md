# Changelog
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

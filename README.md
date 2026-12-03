# Nullify

Client-side anticheat cloaking for Roblox executors.

Nullify makes an exploit thread look like part of the game. Client-side detection has nothing to
fingerprint: debug introspection returns the real functions, shared globals are scrubbed of executor
API, injected instances live in a hidden container, and a watchdog re-arms every hook the moment
something stomps it. It also ships reconnaissance so you can find out *what* is watching you before
you decide how much to care.

## Quick start

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/nullify.lua"))()
```

Mirror, if raw is rate-limited: `https://cdn.jsdelivr.net/gh/cokedupp/Nullify@main/nullify.lua`

Prefer `loader.lua` for anything long-running — it adds integrity pinning, a disk cache for offline
re-runs, and `queue_on_teleport` re-injection:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/loader.lua"))()
```

## Recon before you commit

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/probe.lua"))()
```

`probe.lua` hooks nothing. It prints your executor and identity, every script in the tree whose name
looks like a detector, every connection on the hot signals with the script that owns it, and every
executor global still visible in `_G` and `shared`. Read that output first; it tells you whether a
game is worth cloaking at all.

If the probe finds a specific script, `killswitch.lua` can go straight at it:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/killswitch.lua"))()
```

## Modules

| Module | What it defeats |
| --- | --- |
| identity | Threads below identity 8, where `checkcaller` and CoreGui access misbehave |
| globals | `_G` / `shared` / global env scanning for `getgenv`, `hookfunction`, `syn`, ... |
| debug cloak | `debug.info(f,"s") == "[C]"`, arity checks, upvalue enumeration on hooks |
| env cloak | `getfenv(hookedFn)` returning the global env instead of the script's env |
| connection/gc cloak | `getconnections` and `getgc` counting your callbacks and closures |
| metatable guard | Anticheats overwriting `__namecall` / `__index` after you hook |
| module watch | Silent anticheat module loads through `HttpGet` / `require` |
| blocklist | Known anticheat asset URLs, answered with a stub instead of the real body |
| census | Anticheat scripts anywhere in the tree, including nil-parented |
| kill / mute | Disabling a detector and disconnecting the connections it owns |
| gui cloak | `CoreGui:GetChildren()` enumeration of injected GUIs |
| locks | Anticheat resetting `WalkSpeed`, `JumpPower`, `Health` back to defaults |
| watchdog | The game reassigning `debug.info` / `getfenv` over your hooks |
| dump | One-shot recon report you can paste into an issue |

## Configuration

Defaults live in the `CONFIG` table at the top of `nullify.lua`. Three ways to override, in
precedence order:

1. `getgenv().NULLIFY_BOOT` — set before loading, for per-session switches.
2. `nullify_config.json` next to your executor — read at boot, survives re-pastes.
3. A remote JSON at `NULLIFY_BOOT.configUrl` — for fleet-wide changes without a commit.

See `config.example.json`. Every key is optional; unknown keys are ignored.

```lua
getgenv().NULLIFY_BOOT = { verbose = false, reportOnDetect = true }
loadstring(game:HttpGet(".../nullify.lua"))()
```

Locking a property, respawn-safe:

```lua
Nullify.lock("Humanoid.WalkSpeed", 60)
Nullify.lock("Humanoid.JumpPower", 120)
Nullify.lockInstance(workspace.SomePart, { Transparency = 0.5 })
```

Killing a detector you found in the probe output:

```lua
for _, hit in ipairs(Nullify.census(true)) do
    if hit.path:find("AntiCheat") then Nullify.kill(hit.instance) end
end
```

## API

| Call | Returns | Notes |
| --- | --- | --- |
| `Nullify.census(includeNil)` | array of `{instance, hit, path}` | read-only, no side effects |
| `Nullify.kill(inst)` | boolean | mutes, disables, destroys |
| `Nullify.mute(inst)` | count | disconnects connections owned by `inst` |
| `Nullify.watchScript(pattern, interval)` | handle | auto-kills census matches |
| `Nullify.lock(path, value)` | — | re-applied on respawn and on a timer |
| `Nullify.lockInstance(inst, props)` | — | same, keyed by instance |
| `Nullify.guard(name, fn)` | wrapped fn | pcall + logs failures |
| `Nullify.dump()` | string | full recon report |
| `Nullify.copy()` | — | `dump()` to clipboard |
| `Nullify.globalDiff()` | array of strings | globals added since boot |
| `Nullify.selftest()` | array of strings | which primitives your executor has |
| `Nullify.uninstall()` | — | restores every hook |

## What Nullify does not do

Being straight about the ceiling:

- **Server physics validation is untouched.** If the server rejects your position deltas, debug
  spoofing does not save you. Pair with a sane speed/teleport method.
- **Already-running code survives a kill.** `Disabled` and `Destroy` stop future execution; the
  script's current coroutine keeps going. `mute` is what actually stops its callbacks, and only on
  the signals in its list.
- **Pre-cached originals win.** An anticheat that caches `local info = debug.info` before Nullify
  loads is still covered, because hooks patch the function object. One that caches `getfenv` and
  compares it to `getrenv()` by identity will notice.
- **Global hooks are global.** Other exploit scripts on the same client see the same spoofed
  `debug.info`. Behavior is preserved, but identity comparison against the original closure fails.
- **`metatableGuard` stomps other hookers.** It restores `__namecall` from a boot snapshot, so a
  script that hooks after you gets overwritten. Off by default.
- **`killswitch.lua` is a blunt instrument.** Detectors that the server also runs will resync, and
  some games re-`require` their module on respawn.

## Layout

- `loader.lua` — entry point: transports, integrity pin, cache, teleport re-injection
- `nullify.lua` — the core
- `probe.lua` — recon, no hooks
- `killswitch.lua` — find-and-disable, no hooks
- `config.example.json` — every config key with defaults

## License

MIT. See `LICENSE`.

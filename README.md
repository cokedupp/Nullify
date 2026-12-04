# Nullify

Client-side anticheat cloaking for Roblox executors.

Nullify makes an exploit thread look like part of the game, then proves it did. Debug
introspection returns the real functions, shared globals are scrubbed of executor API, injected
instances live in a hidden container, and a watchdog re-arms anything that gets stomped. It also
ships its own test harness, because "seems fine" is not a measurement.

## Quick start

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/nullify.lua"))()
```

Loader, with integrity pinning and teleport re-injection:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/loader.lua"))()
```

## Verify it, don't assume it

```lua
task.wait(2)
print(Nullify.status())
```

`status()` hooks a throwaway function and asserts that `debug.info` reports its real source and
that `getfenv` returns its real environment. Presence checks lie; these don't. Output is
`n/m checks` plus a `broken:` list.

```lua
print(Nullify.bench(20000).perCallUs)
```

Microseconds per intercepted call. Under `5` is free. Hundreds means the debug hook is costing
you frames and you should drop a profile.

```lua
Nullify.copy()
```

Full report to clipboard: checks, failures, hooks, globals added since boot, detector scripts.
## Kick log

When the game kicks you, Nullify writes the reason to `nullify_kicks.log` with a timestamp before
the process dies. On the next join:

```lua
print(Nullify.kicks())
```

That is the fastest way to learn which check fired. Clear it with `Nullify.clearKicks()`.

## Audit and trace

```lua
for _, row in ipairs(Nullify.audit()) do
    print(row.hit and "!" or " ", row.count, row.signal, row.owner)
end
```

Every connection on the hot signals, grouped by the script that owns it, suspicious ones first.

```lua
Nullify.trace(true)
-- reproduce
print(Nullify.traceDump())
```

250-entry ring buffer of namecall methods. Expensive; turn it off when done.

## Adaptive profiles

A run that survives 90 seconds promotes the next one a rung: `clean` → `standard` → `full`.
State lives in `nullify_state.json`, per place. `autoProfile = false` pins the profile.
## Profiles

Start at `clean`, climb only as far as you need.

| Profile | Installs | Use when |
| --- | --- | --- |
| `clean` | globals, identity, locks | nothing works yet; proves Nullify isn't the problem |
| `standard` | + debug, env, connection cloaks, module watch | default |
| `full` | + Kill blocker, newindex guard | you know a detector exists and want it choked |

```lua
getgenv().NULLIFY_BOOT = { profile = "clean" }
```

Install is sliced one step per frame, so a step that goes wrong costs one frame, not ten seconds.
`deferInstall = false` runs it all synchronously.

## Recon

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/probe.lua"))()
```

`probe.lua` hooks nothing. It prints your identity, every script whose name looks like a detector,
every connection on the hot signals with the owning script, and every executor global still
visible in `_G` and `shared`. Read that before choosing a profile.

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/killswitch.lua"))()
```

Standalone find-and-disable, no cloak.

## Modules

| Module | Defeats |
| --- | --- |
| identity | elevated-thread tells; default 2 |
| globals | `_G` / `shared` scanning for `getgenv`, `hookfunction`, `syn` |
| debug cloak | `debug.info(f,"s") == "[C]"`, arity and upvalue checks on hooks |
| env cloak | `getfenv(hookedFn)` returning the global env |
| connection/gc | `getconnections` / `getgc` counting your callbacks |
| module watch | silent loads through `HttpGet` / `require` |
| blocklist | known detector asset URLs, answered with a stub |
| census | detector scripts anywhere, including nil-parented |
| kill / mute | disabling a detector, cutting its connections |
| strict | `Kill` wrappers on kick tables |
| gui cloak | `CoreGui:GetChildren()` enumeration |
| locks | properties the server resets, respawn-safe |
| watchdog | fields reassigned over your hooks |

## API

| Call | Returns |
| --- | --- |
| `Nullify.status()` | line, checks |
| `Nullify.verify()` | array of `{name, ok, detail}` |
| `Nullify.bench(n)` | `{n, plainMs, hookedMs, perCallUs}` |
| `Nullify.census(includeNil)` | `{instance, hit, path}` |
| `Nullify.kill(inst)` / `Nullify.mute(inst)` | bool / count |
| `Nullify.watchScript(pattern, interval)` | handle |
| `Nullify.lock(path, value)` / `lockInstance(inst, props)` | — |
| `Nullify.yield(path)` | stop fighting a property |
| `Nullify.dump()` / `copy()` | report |
| `Nullify.uninstall()` | restore everything |

## What it does not do

- **Server physics validation.** If the server rejects your deltas, debug spoofing is irrelevant.
- **Already-running code survives a kill.** `Disabled` and `Destroy` stop future execution only;
  `mute` stops the callbacks, on the signals in its list.
- **Pre-cached originals win.** Caching `getfenv` before Nullify loads and comparing it to
  `getrenv()` defeats the env cloak. Caching `debug.info` does not, because hooks patch the
  function object.
- **Global hooks are global.** Other exploit scripts see the same spoofed `debug.info`.
- **`metatableGuard` fights other hookers.** Off by default.
- **Kill wrappers are heuristic.** The filter matches a `Kick` sibling or an anti/cheat/detect
  source. `killFilter = false` hooks every `Kill` method and will break games that use the name.

## Config

Defaults in `CONFIG` at the top of `nullify.lua`. Precedence: `NULLIFY_BOOT`, then
`nullify_config.json`, then `NULLIFY_BOOT.configUrl`. See `config.example.json`.

## License

MIT.

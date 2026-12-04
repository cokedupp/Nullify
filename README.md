# Nullify

Client-side anticheat cloaking for Roblox executors, with the diagnostics to prove it works and
the tools to find out what's watching you.

Nullify makes an exploit thread look like part of the game, then proves it did. Debug introspection returns the real functions, shared globals are scrubbed of executor API, injected instances live in a hidden container, and a watchdog re-arms anything that gets stomped. It also ships its own test harness, because "seems fine" is not a measurement.

## Quick start

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/cokedupp/Nullify/main/nullify.lua"))()
```

```lua
Nullify.gui()
```

A draggable panel with `verify`, `bench`, `audit`, `kick` and `copy`. `verify` runs functional
assertions, not presence checks — it hooks a throwaway function and confirms `debug.info` reports
its real source and `getfenv` returns its real environment.

## It kicked me

Rejoin and run:

```lua
print(Nullify.lastKick.trace)
```

The kick reason and the call stack at the moment it fired are both written to `nullify_kicks.log`
before the process dies. That stack names the check.

To stay connected while a detector is mid-breakage:

```lua
getgenv().NULLIFY_BOOT = { blockKick = true }
```

Swallows client-side `Kick` calls whose reason contains any of `blockKickPatterns`, default
`{"report it to"}` — the generic internal-error string. Keep it off once you understand the game.

## Output capture

Adonis-style detectors `warn` the real error and then kick with a placeholder. Nullify hooks
`warn` and `print` into a 300-line ring buffer:

```lua
print(Nullify.captured())
```

Set `captureFile = true` to append to `nullify_output.log` so it outlives the kick.

## Finding the reporter

```lua
Nullify.spy(true)      -- record remote sends with argument previews
print(Nullify.spyDump())
```

```lua
for _, row in ipairs(Nullify.audit()) do
    print(row.hit and "!" or " ", row.count, row.signal, row.owner)
end
```

`audit` groups every connection on the hot signals by owning script, suspicious ones first.

Once you know the remote, choke it:

```lua
Nullify.muteRemote("AntiCheat")
```

## Profiles

| Profile | Installs |
| --- | --- |
| `stealth` | nothing, no identity change |
| `clean` | globals, identity, locks |
| `standard` | + debug/env/connection cloaks, module watch, capture, kick log |
| `full` | + Kill blocker, newindex guard |

```lua
getgenv().NULLIFY_BOOT = { profile = "clean" }
```

A run that survives 90 seconds promotes the next one a rung, per place, via `nullify_state.json`.
`autoProfile = false` pins it.

## Per-place config

`nullify_config.json` takes a `places` map keyed by `PlaceId`, merged over the global keys:

```json
{ "places": { "321602473": { "profile": "full", "verbose": false } } }
```

## API

| Call | Does |
| --- | --- |
| `status()` / `verify()` / `bench(n)` | check, assert, time |
| `kicks()` / `clearKicks()` / `lastKick` | kick history |
| `blockKick(on, patterns)` | swallow matching kicks |
| `captured()` / `clearCaptured()` / `capture(on)` | output ring |
| `spy(on)` / `spyDump()` / `clearSpy()` | remote spy |
| `muteRemote(patterns)` | drop remote sends |
| `audit()` | connection audit |
| `census(includeNil)` | detector scripts |
| `kill(inst)` / `mute(inst)` / `watchScript(p)` | neutralize |
| `exempt(name)` | never kill this |
| `lock(path, v)` / `lockInstance(i, p)` / `shield` | hold properties |
| `yield(path)` | stop holding |
| `trace(on)` / `traceDump()` | namecall ring |
| `remotes()` | remote call counts |
| `gui()` / `hide(inst)` | panel, hidden parenting |
| `rejoin()` | back to the place |
| `dump()` / `copy()` | report |
| `uninstall()` | restore everything |

## What it does not do

- Server physics validation. If the server rejects your deltas, this is irrelevant.
- Already-running code survives a kill; `mute` stops the callbacks, on its signal list.
- Pre-cached `getfenv` compared to `getrenv()` defeats the env cloak. Pre-cached `debug.info`
  does not.
- Global hooks are global; other exploit scripts see the spoofed `debug.info`.
- `killFilter = false` hooks every `Kill` method and breaks games that use the name.
- `blockKick` also swallows admin kicks that match the pattern.

## License

MIT.

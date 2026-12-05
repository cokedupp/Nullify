--===============================================================
--  Nullify v2.8 - cloak, capture, spy, manifest, diagnostics
--===============================================================

local VERSION = "2.8"
local START   = os.clock()

local BOOT = getgenv().NULLIFY_BOOT
if type(BOOT) ~= "table" then BOOT = {} end

--===============================================================
--  1. originals
--===============================================================
local ORIG = {
  hookfunction = hookfunction,
  hookmetamethod = hookmetamethod,
  newcclosure = newcclosure,
  getrawmetatable = getrawmetatable,
  setreadonly = setreadonly,
  isreadonly = isreadonly,
  getgc = getgc,
  getconnections = getconnections,
  getinstances = getinstances,
  getgenv = getgenv,
  getrenv = getrenv,
  getfenv = getfenv,
  setfenv = setfenv,
  debuginfo = debug.info,
  debuggetinfo = debug.getinfo,
  traceback = debug.traceback,
  setthreadidentity = setthreadidentity,
  getthreadidentity = getthreadidentity,
  getnamecallmethod = getnamecallmethod,
  getscriptbytecode = getscriptbytecode,
  identifyexecutor = identifyexecutor,
  gethui = gethui,
  protectgui = protectgui,
  queue_on_teleport = queue_on_teleport,
  writefile = writefile,
  makefolder = makefolder,
  getupvalue = debug.getupvalue,
  setupvalue = debug.setupvalue,
}

--===============================================================
--  2. helpers
--===============================================================
local function log(...)
  print("[NUL]", ...)
end

local function pack(...)
  return { n = select("#", ...), ... }
end

local function safe(fn)
  return ORIG.newcclosure(function(...)
    local r = pack(pcall(fn, ...))
    if r[1] then return table.unpack(r, 2, r.n) end
  end)
end

local function writable(t)
  if type(t) ~= "table" then return false end
  if ORIG.setreadonly then pcall(ORIG.setreadonly, t, false) end
  return true
end

local function member(inst, name)
  local ok, v = pcall(function() return inst[name] end)
  if ok and v ~= nil then return v end
  ok, v = pcall(function() return game:GetService(name) end)
  if ok then return v end
  return nil
end

local function brief(v, cap)
  cap = cap or 60
  local t = type(v)
  if t == "string" then
    if #v > cap then return '"' .. v:sub(1, cap) .. '..."' end
    return '"' .. v .. '"'
  end
  if t == "table" then return "{table}" end
  local ok, s = pcall(tostring, v)
  if not ok then return "<" .. t .. ">" end
  if #s > cap then return s:sub(1, cap) .. "..." end
  return s
end

local function briefArgs(a, n)
  local out = {}
  for i = 1, math.min(a.n, n or 5) do out[i] = brief(a[i]) end
  return table.concat(out, ", ")
end

local function pushRing(ring, item, max)
  ring[#ring + 1] = item
  if #ring > max then table.remove(ring, 1) end
end

--===============================================================
--  3. state
--===============================================================
local Nullify = {
  version = VERSION,
  profile = type(BOOT.profile) == "string" and BOOT.profile or "standard",
  armed = false,
  config = {},
  hooks = {},
  envs = {},
  cost = {},
  costLog = {},
  kicks = {},
  captured = {},
  spy = {},
  timeline = {},
  manifest = {},
  manifestAt = nil,
  gui = nil,
  identity = nil,
  mirror = getgenv().NULLIFY_MIRROR,
  hash = getgenv().NULLIFY_HASH,
  watchdog = nil,
  rearmed = 0,
}

do
  if ORIG.getthreadidentity then
    local ok, id = pcall(ORIG.getthreadidentity)
    if ok and type(id) == "number" then Nullify.identity = id end
  end
end

local MINE, OURS, HOOKED, REALS = {}, {}, {}, {}
local STEPS, ORDER = {}, {}
local HOOKS = {}

local function mark(w)
  if w then MINE[w] = true; OURS[w] = true end
  return w
end

local function event(name, extra)
  pushRing(Nullify.timeline, {
    at = math.floor((os.clock() - START) * 1000),
    name = name,
    extra = extra,
  }, 400)
end

--===============================================================
--  4. slicer
--===============================================================
local slice = { t0 = os.clock(), n = 0, budget = tonumber(BOOT.budget) or 0.006 }

local function tick(every)
  slice.n = slice.n + 1
  if slice.n % (every or 250) == 0 or (os.clock() - slice.t0) > slice.budget then
    task.wait()
    slice.t0 = os.clock()
  end
end

--===============================================================
--  5. hook registry
--===============================================================
local function track(restore)
  HOOKS[#HOOKS + 1] = restore
  Nullify.hooks[#Nullify.hooks + 1] = restore
  return restore
end

local function restoreAll()
  for i = #HOOKS, 1, -1 do pcall(HOOKS[i]) end
  HOOKS = {}
  Nullify.hooks = {}
end

local function resolveReal(f)
  if type(f) ~= "function" then return nil end
  for k, w in next, HOOKED do
    if w == f then return REALS[k] end
  end
  return nil
end

local function makeHook(key, target, wrapper)
  if type(target) ~= "function" then return nil end
  if HOOKED[key] then return REALS[key] end
  local ok, real = pcall(ORIG.hookfunction, target, wrapper)
  if not ok or type(real) ~= "function" then return nil end
  REALS[key] = real
  HOOKED[key] = wrapper
  mark(wrapper)
  track(function() pcall(ORIG.hookfunction, target, real) end)
  event("hook:" .. key)
  return real
end

local function real(key, fallback)
  return REALS[key] or fallback
end

--===============================================================
--  6. cost meter
--===============================================================
local function cost(name, fn, ...)
  local t = os.clock()
  local r = pack(pcall(fn, ...))
  local ms = (os.clock() - t) * 1000
  local row = Nullify.cost[name]
  if not row then row = { total = 0, calls = 0 }; Nullify.cost[name] = row end
  row.total = row.total + ms
  row.calls = row.calls + 1
  if ms > 0.5 then
    pushRing(Nullify.costLog, { name = name, ms = ms }, 200)
  end
  if r[1] then return table.unpack(r, 2, r.n) end
  return nil
end

function Nullify.costPrint()
  local names = {}
  for n in next, Nullify.cost do names[#names + 1] = n end
  table.sort(names, function(a, b)
    return Nullify.cost[a].total > Nullify.cost[b].total
  end)
  local out = { string.format("%-22s %10s %8s %9s", "hook", "total ms", "calls", "avg us") }
  for _, n in next, names do
    local r = Nullify.cost[n]
    out[#out + 1] = string.format("%-22s %10.2f %8d %9.2f",
      n, r.total, r.calls, (r.total / math.max(r.calls, 1)) * 1000)
  end
  if #names == 0 then out[#out + 1] = "(no cost recorded)" end
  return table.concat(out, "\n")
end

function Nullify.costClear()
  Nullify.cost = {}
  Nullify.costLog = {}
end

--===============================================================
--  7. lag
--===============================================================
local lagStat = { max = 0, n = 0, on = true }

task.spawn(function()
  while lagStat.on do
    local t = os.clock()
    task.wait()
    local d = (os.clock() - t) * 1000
    if d > lagStat.max then lagStat.max = d end
    lagStat.n = lagStat.n + 1
  end
end)

function Nullify.lag()
  return { maxMs = math.floor(lagStat.max * 100) / 100, samples = lagStat.n }
end

function Nullify.lagReset()
  lagStat.max = 0
  lagStat.n = 0
end

--===============================================================
--  8. profiles
--===============================================================
local PROFILES = {
  clean    = { identity = true },
  stealth  = { identity = true, env = true, info = true, conn = true },
  standard = { identity = true, env = true, info = true, conn = true, gc = true,
               kill = true, kick = true, spy = true, watch = true, gui = true,
               capture = true },
  full     = { identity = true, env = true, info = true, conn = true, gc = true,
               kill = true, kick = true, spy = true, watch = true, gui = true,
               capture = true, namecall = true, newindex = true, scrub = true,
               manifest = true },
}

local function enabled(name)
  local s = STEPS[name]
  if not s then return false end
  local v = Nullify.config[name]
  if v == nil then
    local p = PROFILES[Nullify.profile] or PROFILES.standard
    v = p[name] == true
  end
  return v == true
end

local function step(name, weight, risky, run, undo)
  STEPS[name] = { name = name, weight = weight, risky = risky, run = run, undo = undo }
  ORDER[#ORDER + 1] = name
  Nullify.steps[name] = STEPS[name]
end

--===============================================================
--  9. patterns
--===============================================================
local KILL_PATTERNS = { "anti", "cheat", "detect", "guard", "monitor", "bypass", "0x" }

local function isKillMessage(s)
  if type(s) ~= "string" or #s == 0 then return false end
  local l = s:lower()
  for _, p in next, KILL_PATTERNS do
    if l:find(p, 1, true) then return true end
  end
  if l:find("kick", 1, true) or l:find("tamper", 1, true) then return true end
  return false
end

--===============================================================
-- 10. remote scanner
--===============================================================
local function eachRemote(fn, cap)
  local list
  if type(getinstances) == "function" then
    list = cost("instances", ORIG.getinstances)
  else
    list = {}
    local ok = pcall(function()
      for _, d in next, game:GetDescendants() do list[#list + 1] = d end
    end)
    if not ok then return 0 end
  end
  if type(list) ~= "table" then return 0 end
  local n = 0
  for i = 1, #list do
    local inst = list[i]
    local ok, cls = pcall(function() return inst.ClassName end)
    if ok and (cls == "RemoteEvent" or cls == "RemoteFunction") then
      pcall(fn, inst)
      n = n + 1
      if cap and n >= cap then break end
    end
    tick(400)
  end
  return n
end

--===============================================================
-- 11. steps
--===============================================================

-- identity ------------------------------------------------------
step("identity", 1, false, function()
  if ORIG.setthreadidentity then pcall(ORIG.setthreadidentity, 2) end
end, function()
  if ORIG.setthreadidentity and Nullify.identity then
    pcall(ORIG.setthreadidentity, Nullify.identity)
  end
end)

-- env -----------------------------------------------------------
local ENVFUNCS = {}

step("env", 4, true, function()
  for _, f in next, ENVFUNCS do
    local ok, e = pcall(real("getfenv", ORIG.getfenv), f)
    if ok and type(e) == "table" then Nullify.envs[f] = e end
  end

  local hg = mark(safe(function(f)
    local r = real("getfenv", ORIG.getfenv)
    if type(f) == "number" then return r(f + 2) end
    if type(f) == "function" then
      local rr = resolveReal(f)
      if rr then return r(rr) end
      local e = Nullify.envs[f]
      if e then return e end
    end
    return r(f)
  end))

  local hs = mark(safe(function(f, t)
    local r = real("setfenv", ORIG.setfenv)
    if type(f) == "number" then return r(f + 2, t) end
    local rr = type(f) == "function" and resolveReal(f) or nil
    local key = rr or f
    if type(key) == "function" and type(t) == "table" then Nullify.envs[key] = t end
    return r(key, t)
  end))

  for _, name in next, { "getfenv", "setfenv" } do
    local fn = member(game, name) or _G[name]
    if type(fn) == "function" then
      ENVFUNCS[#ENVFUNCS + 1] = fn
      makeHook(name, fn, name == "getfenv" and hg or hs)
      pcall(function() _G[name] = HOOKED[name] end)
    end
  end
end, function()
  for _, name in next, { "getfenv", "setfenv" } do
    if REALS[name] then pcall(function() _G[name] = REALS[name] end) end
  end
end)

-- debug.info / debug.getinfo ------------------------------------
local function infoFields(opts)
  if type(opts) == "string" then
    local out = {}
    for ch in opts:gmatch(".") do
      if ch == "s" or ch == "f" or ch == "n" then out[#out + 1] = "[C]"
      elseif ch == "l" or ch == "a" then out[#out + 1] = -1
      else out[#out + 1] = 0 end
    end
    return table.unpack(out)
  end
  return "[C]", -1, -1, "[C]", 0
end

local function infoHook(key, fallback)
  return mark(safe(function(f, opts)
    local r = REALS[key] or fallback
    if type(f) == "number" then return r(f + 2, opts) end
    if type(f) == "function" then
      local rr = resolveReal(f)
      if rr then return r(rr, opts) end
      if MINE[f] then return infoFields(opts) end
    end
    return r(f, opts)
  end))
end

step("info", 3, true, function()
  if type(debug.info) == "function" then
    makeHook("debug.info", debug.info, infoHook("debug.info", ORIG.debuginfo))
    pcall(function() debug.info = HOOKED["debug.info"] end)
  end
  if type(debug.getinfo) == "function" then
    makeHook("debug.getinfo", debug.getinfo, infoHook("debug.getinfo", ORIG.debuggetinfo))
    pcall(function() debug.getinfo = HOOKED["debug.getinfo"] end)
  end
end, function()
  if REALS["debug.info"] then pcall(function() debug.info = REALS["debug.info"] end) end
  if REALS["debug.getinfo"] then pcall(function() debug.getinfo = REALS["debug.getinfo"] end) end
end)

-- getconnections ------------------------------------------------
step("conn", 3, true, function()
  if type(getconnections) ~= "function" then return end
  local h = mark(safe(function(sig)
    local list = real("getconnections", ORIG.getconnections)(sig)
    if type(list) ~= "table" then return list end
    local out = {}
    for i = 1, #list do
      local c = list[i]
      local ok, fn = pcall(function() return c.Function end)
      if not (ok and MINE[fn]) then out[#out + 1] = c end
    end
    return out
  end))
  makeHook("getconnections", getconnections, h)
end, nil)

-- getgc ---------------------------------------------------------
step("gc", 4, true, function()
  if type(getgc) ~= "function" then return end
  local h = mark(safe(function(tables)
    local list = real("getgc", ORIG.getgc)(tables)
    if not tables or type(list) ~= "table" then return list end
    local out = {}
    for i = 1, #list do
      local v = list[i]
      if not OURS[v] then out[#out + 1] = v end
      if i % 400 == 0 then tick(400) end
    end
    return out
  end))
  makeHook("getgc", getgc, h)
end, nil)

-- kill blocker --------------------------------------------------
local blocked = 0
local killedTables = {}

local function looksDetector(t)
  local ok, kick = pcall(function() return t.Kick end)
  if ok and type(kick) == "function" then return true end
  local ok2, f = pcall(function() return t.Kill end)
  if not ok2 or type(f) ~= "function" then return false end
  local ok3, src = pcall(real("debug.info", ORIG.debuginfo), f, "s")
  if ok3 and type(src) == "string" then
    local l = src:lower()
    for _, p in next, KILL_PATTERNS do
      if l:find(p, 1, true) then return true end
    end
  end
  return false
end

step("kill", 6, true, function()
  if type(getgc) ~= "function" then return end
  local max = tonumber(BOOT.maxGc) or 8000
  local list = cost("getgc", real("getgc", ORIG.getgc), true)
  if type(list) ~= "table" then return end
  local n = math.min(#list, max)
  for i = 1, n do
    local t = list[i]
    if type(t) == "table" and not killedTables[t] and not OURS[t] and looksDetector(t) then
      local ok, f = pcall(function() return t.Kill end)
      if ok and type(f) == "function" then
        local box = {}
        local w = mark(safe(function(self, ...)
          if Nullify.config.blockKill ~= false then return end
          local r = box.real
          if r then return r(self, ...) end
        end))
        local ok2, rr = pcall(ORIG.hookfunction, f, w)
        if ok2 and type(rr) == "function" then
          box.real = rr
          killedTables[t] = true
          blocked = blocked + 1
          track(function() pcall(ORIG.hookfunction, f, rr) end)
        end
      end
    end
    tick(300)
  end
end, function()
  killedTables = {}
  blocked = 0
end)

-- kick capture --------------------------------------------------
local function wrapKick(rem)
  local ok, sig = pcall(function() return rem.OnClientEvent end)
  if not ok or not sig then return end
  local ok2, list = pcall(real("getconnections", ORIG.getconnections), sig)
  if not ok2 or type(list) ~= "table" then return end
  for _, c in next, list do
    local ok3, fn = pcall(function() return c.Function end)
    if ok3 and type(fn) == "function" and not MINE[fn] then
      local box = {}
      local w = mark(safe(function(...)
        local a = pack(...)
        for i = 1, a.n do
          local v = a[i]
          if type(v) == "string" and isKillMessage(v) then
            local okn, full = pcall(function() return rem:GetFullName() end)
            pushRing(Nullify.kicks, {
              remote = okn and full or "?",
              msg = v,
              at = math.floor((os.clock() - START) * 1000),
            }, 50)
            event("kick", v)
            if Nullify.config.blockKick ~= false then return end
            break
          end
        end
        local r = box.real
        if r then return r(...) end
      end))
      local ok4, rr = pcall(ORIG.hookfunction, fn, w)
      if ok4 and type(rr) == "function" then
        box.real = rr
        track(function() pcall(ORIG.hookfunction, fn, rr) end)
      end
    end
  end
end

step("kick", 5, true, function()
  eachRemote(wrapKick, 120)
end, nil)

-- spy -----------------------------------------------------------
local spied = 0

local function wrapSpy(rem)
  local ok, sig = pcall(function() return rem.OnClientEvent end)
  if not ok or not sig then return end
  local ok2, list = pcall(real("getconnections", ORIG.getconnections), sig)
  if not ok2 or type(list) ~= "table" then return end
  for _, c in next, list do
    local ok3, fn = pcall(function() return c.Function end)
    if ok3 and type(fn) == "function" and not MINE[fn] then
      local box = {}
      local name = "?"
      local okn, full = pcall(function() return rem:GetFullName() end)
      if okn then name = full end
      local w = mark(safe(function(...)
        local a = pack(...)
        pushRing(Nullify.spy, {
          dir = "in", remote = name, args = briefArgs(a, 5),
          at = math.floor((os.clock() - START) * 1000),
        }, 120)
        local r = box.real
        if r then return r(...) end
      end))
      local ok4, rr = pcall(ORIG.hookfunction, fn, w)
      if ok4 and type(rr) == "function" then
        box.real = rr
        spied = spied + 1
        track(function() pcall(ORIG.hookfunction, fn, rr) end)
      end
    end
  end
end

step("spy", 5, false, function()
  eachRemote(wrapSpy, 150)
end, function()
  spied = 0
end)

-- watch ---------------------------------------------------------
local watchConns = {}

step("watch", 2, false, function()
  local list = BOOT.watch
  if type(list) ~= "table" then list = { "ReplicatedStorage", "StarterGui" } end
  for _, p in next, list do
    local ok, inst = pcall(function() return game:GetService(p) end)
    if ok and inst then
      local c = inst.ChildAdded:Connect(function(ch)
        local okn, full = pcall(function() return ch:GetFullName() end)
        event("child", okn and full or "?")
      end)
      watchConns[#watchConns + 1] = c
    end
  end
end, function()
  for _, c in next, watchConns do pcall(function() c:Disconnect() end) end
  watchConns = {}
end)

-- gui -----------------------------------------------------------
step("gui", 1, false, function()
  local parent
  if ORIG.gethui then
    local ok, h = pcall(ORIG.gethui)
    if ok and typeof(h) == "Instance" then parent = h end
  end
  if not parent then
    local ok, plr = pcall(function() return game:GetService("Players").LocalPlayer end)
    if ok and plr then parent = plr:FindFirstChild("PlayerGui") end
  end
  if not parent then return end
  local sg = Instance.new("ScreenGui")
  sg.Name = "Nullify"
  sg.ResetOnSpawn = false
  sg.DisplayOrder = 1e6
  sg.IgnoreGuiInset = true
  pcall(function() sg.Parent = parent end)
  if ORIG.protectgui then pcall(ORIG.protectgui, sg) end
  Nullify.gui = sg
end, function()
  if Nullify.gui then pcall(function() Nullify.gui:Destroy() end) end
  Nullify.gui = nil
end)

-- capture -------------------------------------------------------
local capBusy = false

local function makeCapture(kind, fallback)
  return mark(safe(function(...)
    local r = REALS["capture." .. kind] or fallback
    if capBusy then return r(...) end
    capBusy = true
    local a = pack(...)
    pushRing(Nullify.captured, {
      k = kind, s = briefArgs(a, 6),
      at = math.floor((os.clock() - START) * 1000),
    }, 200)
    capBusy = false
    return r(...)
  end))
end

step("capture", 2, false, function()
  if type(_G.print) == "function" then
    local h = makeCapture("print", ORIG.print or _G.print)
    ORIG.print = ORIG.print or _G.print
    makeHook("capture.print", _G.print, h)
    pcall(function() _G.print = HOOKED["capture.print"] end)
  end
  if type(_G.warn) == "function" then
    local h = makeCapture("warn", ORIG.warn or _G.warn)
    ORIG.warn = ORIG.warn or _G.warn
    makeHook("capture.warn", _G.warn, h)
    pcall(function() _G.warn = HOOKED["capture.warn"] end)
  end
end, function()
  if REALS["capture.print"] then pcall(function() _G.print = REALS["capture.print"] end) end
  if REALS["capture.warn"] then pcall(function() _G.warn = REALS["capture.warn"] end) end
end)

-- manifest ------------------------------------------------------
local MANIFEST_DEPTH = 3

local function snapManifest()
  local out = {}
  local seen = 0
  local function walk(inst, depth)
    if depth > MANIFEST_DEPTH then return end
    for _, ch in next, inst:GetChildren() do
      seen = seen + 1
      out[#out + 1] = string.rep(" ", depth) .. ch.ClassName .. ":" .. ch.Name
      if depth < MANIFEST_DEPTH then walk(ch, depth + 1) end
      if seen % 150 == 0 then tick(150) end
      if seen > 4000 then return end
    end
  end
  pcall(walk, game, 0)
  table.sort(out)
  return out
end

step("manifest", 4, false, function()
  Nullify.manifest = snapManifest()
  Nullify.manifestAt = math.floor((os.clock() - START) * 1000)
  event("manifest", #Nullify.manifest)
end, function()
  Nullify.manifest = {}
  Nullify.manifestAt = nil
end)

-- namecall ------------------------------------------------------
step("namecall", 8, true, function()
  local gm = getrawmetatable(game)
  if not gm then return end
  writable(gm)
  local box = {}
  local h = mark(safe(function(self, ...)
    local m = ORIG.getnamecallmethod and ORIG.getnamecallmethod()
    if m and Nullify.config.muteRemote and self ~= game then
      if m == "FireServer" or m == "InvokeServer" then
        local okn, full = pcall(function() return self:GetFullName() end)
        pushRing(Nullify.spy, {
          dir = "out", remote = okn and full or "?", args = briefArgs(pack(...), 5),
          at = math.floor((os.clock() - START) * 1000),
        }, 120)
      end
    end
    local r = box.real
    if r then return r(self, ...) end
  end))
  local ok, old = pcall(ORIG.hookmetamethod, game, "__namecall", h)
  if ok and type(old) == "function" then
    box.real = old
    HOOKED["__namecall"] = h
    REALS["__namecall"] = old
    track(function() pcall(ORIG.hookmetamethod, game, "__namecall", old) end)
    event("hook:__namecall")
  end
end, nil)

-- newindex ------------------------------------------------------
step("newindex", 6, true, function()
  local gm = getrawmetatable(game)
  if not gm then return end
  writable(gm)
  local box = {}
  local h = mark(safe(function(self, k, v)
    local r = box.real
    if r then return r(self, k, v) end
  end))
  local ok, old = pcall(ORIG.hookmetamethod, game, "__newindex", h)
  if ok and type(old) == "function" then
    box.real = old
    HOOKED["__newindex"] = h
    REALS["__newindex"] = old
    track(function() pcall(ORIG.hookmetamethod, game, "__newindex", old) end)
    event("hook:__newindex")
  end
end, nil)

-- scrub ---------------------------------------------------------
local scrubbed = {}

step("scrub", 4, true, function()
  local seen = {}
  local function sweep(t)
    if type(t) ~= "table" then return end
    for k, v in next, t do
      if type(k) == "string" then
        seen[t] = seen[t] or {}
        if not seen[t][k] then
          seen[t][k] = true
          local l = k:lower()
          local hit = false
          for _, p in next, KILL_PATTERNS do
            if l:find(p, 1, true) then hit = true; break end
          end
          if hit then
            scrubbed[#scrubbed + 1] = { t = t, k = k, v = v }
            pcall(function() t[k] = nil end)
          end
        end
      end
      tick(200)
    end
  end
  pcall(sweep, _G)
  pcall(sweep, getgenv())
  local sh = rawget(_G, "shared")
  if type(sh) == "table" then pcall(sweep, sh) end
end, function()
  for i = #scrubbed, 1, -1 do
    local r = scrubbed[i]
    pcall(function() r.t[r.k] = r.v end)
  end
  scrubbed = {}
end)

--===============================================================
-- 12. watchdog
--===============================================================
local function watchdogStart()
  if Nullify.watchdog then return end
  local last = nil
  Nullify.watchdog = task.spawn(function()
    while Nullify.armed do
      task.wait(2)
      local missing = {}
      for name, key in next, {
        env = "getfenv", info = "debug.info", conn = "getconnections",
        gc = "getgc", namecall = "__namecall", newindex = "__newindex",
      } do
        if enabled(name) and not HOOKED[key] then missing[#missing + 1] = key end
      end
      local sig = table.concat(missing, ",")
      if sig ~= "" and sig ~= last then
        last = sig
        Nullify.rearmed = Nullify.rearmed + 1
        event("rearm", sig)
        log("watchdog re-arming: " .. sig)
        for name in next, { env = 1, info = 1, conn = 1, gc = 1, namecall = 1, newindex = 1 } do
          if enabled(name) then pcall(STEPS[name].run) end
        end
      elseif sig == "" then
        last = nil
      end
    end
  end)
end

local function watchdogStop()
  Nullify.armed = false
  Nullify.watchdog = nil
end

--===============================================================
-- 13. install / uninstall
--===============================================================
local installToken = 0

function Nullify.install(profile)
  if type(profile) == "string" then Nullify.profile = profile end
  local token = installToken + 1
  installToken = token

  task.spawn(function()
    local plan = {}
    for _, name in next, ORDER do
      if enabled(name) then plan[#plan + 1] = name end
    end

    for _, name in next, plan do
      if installToken ~= token then return end
      local s = STEPS[name]
      if s.run then
        local t = os.clock()
        local ok, err = pcall(s.run)
        local ms = (os.clock() - t) * 1000
        local row = Nullify.cost["install:" .. name]
        if not row then row = { total = 0, calls = 0 }; Nullify.cost["install:" .. name] = row end
        row.total = row.total + ms
        row.calls = row.calls + 1
        event("install:" .. name, ms)
        if not ok then log("step failed: " .. name .. " -> " .. tostring(err)) end
      end
      task.wait()
    end

    if installToken ~= token then return end
    Nullify.armed = true
    Nullify.armedAt = math.floor((os.clock() - START) * 1000)
    watchdogStart()
    log(("armed v%s profile=%s steps=%d"):format(VERSION, Nullify.profile, #plan))
    if enabled("kill") then
      log(("detect [compat] blocked %d Kill methods"):format(blocked))
    end
    if enabled("spy") then log(("spy attached to %d callbacks"):format(spied)) end
    if #Nullify.kicks > 0 then
      log(("captured %d kick message(s) - Nullify.kickPrint()"):format(#Nullify.kicks))
    end
  end)
end

function Nullify.uninstall()
  installToken = installToken + 1
  watchdogStop()
  restoreAll()
  for _, name in next, ORDER do
    local s = STEPS[name]
    if s.undo then pcall(s.undo) end
  end
  event("uninstall")
end

function Nullify.reapply()
  Nullify.uninstall()
  task.wait()
  Nullify.install()
end

function Nullify.freeze()
  Nullify._frozen = {}
  for k, v in next, Nullify.config do Nullify._frozen[k] = v end
  Nullify._frozenProfile = Nullify.profile
  log("config frozen")
end

function Nullify.rollback()
  if type(Nullify._frozen) ~= "table" then return log("nothing frozen") end
  Nullify.config = Nullify._frozen
  Nullify.profile = Nullify._frozenProfile or Nullify.profile
  Nullify._frozen = nil
  Nullify._frozenProfile = nil
  Nullify.reapply()
end

--===============================================================
-- 14. control api
--===============================================================
function Nullify.on(name)
  if not STEPS[name] then return log("no such step: " .. tostring(name)) end
  Nullify.config[name] = true
  if not Nullify.armed then return Nullify.install() end
  pcall(STEPS[name].run)
  log("on: " .. name)
end

function Nullify.off(name)
  if not STEPS[name] then return log("no such step: " .. tostring(name)) end
  Nullify.config[name] = false
  if STEPS[name].undo then pcall(STEPS[name].undo) end
  log("off: " .. name)
end

function Nullify.preset(name)
  if not PROFILES[name] then return log("no such profile") end
  Nullify.config = {}
  Nullify.profile = name
  Nullify.reapply()
end

function Nullify.safeMode()
  for _, name in next, ORDER do
    if STEPS[name].risky then Nullify.config[name] = false end
  end
  Nullify.reapply()
  log("safeMode on - risky steps disabled")
end

function Nullify.isolate(name)
  Nullify.uninstall()
  Nullify.config = {}
  for _, n in next, ORDER do
    Nullify.config[n] = (n == name or n == "identity" or n == "env")
  end
  Nullify.install()
end

function Nullify.tamperTest()
  task.spawn(function()
    local plan = {}
    for _, name in next, ORDER do plan[#plan + 1] = name end
    log("tamperTest start - 2s per step, last line before a kick is the culprit")
    for _, name in next, plan do
      log("tamperTest -> " .. name)
      local s = STEPS[name]
      if s.run then pcall(s.run) end
      task.wait(2)
    end
    log("tamperTest done - nothing kicked")
  end)
end

function Nullify.trial(ms)
  ms = tonumber(ms) or 8000
  task.spawn(function()
    log(("trial %.0fs - install, observe, uninstall"):format(ms / 1000))
    Nullify.lagReset()
    Nullify.install()
    task.wait(ms / 1000)
    local l = Nullify.lag()
    log(("trial lag max %.0fms  kicks %d  verify %s")
      :format(l.maxMs, #Nullify.kicks, Nullify.verify()))
    Nullify.uninstall()
    log("trial end")
  end)
end

function Nullify.panic()
  Nullify.uninstall()
  lagStat.on = false
  log("panic - everything restored")
end

function Nullify.protect(t)
  if type(t) ~= "table" then return false end
  pcall(ORIG.setreadonly, t, true)
  return true
end

--===============================================================
-- 15. diagnostics
--===============================================================
function Nullify.characterDiff()
  local ok, plr = pcall(function() return game:GetService("Players").LocalPlayer end)
  if not ok or not plr then return "no character" end
  local ch = plr.Character
  if not ch then return "no character" end
  local out = {}
  for _, d in next, ch:GetDescendants() do
    out[#out + 1] = d.ClassName .. ":" .. d.Name
  end
  table.sort(out)
  return table.concat(out, "\n")
end

function Nullify.manifestDiff()
  if #Nullify.manifest == 0 then return "no manifest - run Nullify.on('manifest')" end
  local now = snapManifest()
  local before = {}
  for _, v in next, Nullify.manifest do before[v] = true end
  local out = {}
  for _, v in next, now do
    if not before[v] then out[#out + 1] = "+ " .. v end
  end
  local after = {}
  for _, v in next, now do after[v] = true end
  for _, v in next, Nullify.manifest do
    if not after[v] then out[#out + 1] = "- " .. v end
  end
  if #out == 0 then return "no change since " .. tostring(Nullify.manifestAt) .. "ms" end
  return table.concat(out, "\n")
end

function Nullify.timelinePrint()
  local out = {}
  for _, e in next, Nullify.timeline do
    out[#out + 1] = string.format("%6dms %s %s", e.at, e.name,
      e.extra and tostring(e.extra) or "")
  end
  return table.concat(out, "\n")
end

function Nullify.kickPrint()
  if #Nullify.kicks == 0 then return "(no kicks captured)" end
  local out = {}
  for _, k in next, Nullify.kicks do
    out[#out + 1] = string.format("%6dms %s :: %s", k.at, k.remote, k.msg)
  end
  return table.concat(out, "\n")
end

function Nullify.spyPrint()
  if #Nullify.spy == 0 then return "(no traffic captured)" end
  local out = {}
  for _, s in next, Nullify.spy do
    out[#out + 1] = string.format("%6dms %s %s(%s)", s.at, s.dir, s.remote, s.args)
  end
  return table.concat(out, "\n")
end

function Nullify.capturedPrint()
  if #Nullify.captured == 0 then return "(no output captured)" end
  local out = {}
  for _, c in next, Nullify.captured do
    out[#out + 1] = string.format("%6dms %s %s", c.at, c.k, c.s)
  end
  return table.concat(out, "\n")
end

function Nullify.stepsPrint()
  local out = {}
  for _, name in next, ORDER do
    local s = STEPS[name]
    out[#out + 1] = string.format("%-10s %-4s %-5s %d",
      name, enabled(name) and "on" or "off", s.risky and "risk" or "safe", s.weight)
  end
  return table.concat(out, "\n")
end

local VERIFY_MAP = {
  env = "getfenv", info = "debug.info", conn = "getconnections",
  gc = "getgc", namecall = "__namecall", newindex = "__newindex",
}

function Nullify.status()
  local live = 0
  for _ in next, HOOKED do live = live + 1 end
  local want = 0
  for _, name in next, ORDER do
    if enabled(name) and VERIFY_MAP[name] then want = want + 1 end
  end
  local state = Nullify.armed and "armed" or "idle"
  return ("v%s %s %s hooks.live=%d/%d blocked=%d kicks=%d spy=%d lag=%.0fms")
    :format(VERSION, Nullify.profile, state, live, want, blocked, #Nullify.kicks,
            spied, Nullify.lag().maxMs)
end

function Nullify.verify()
  local live = 0
  for _ in next, HOOKED do live = live + 1 end
  local bad = {}
  for name, key in next, VERIFY_MAP do
    if enabled(name) and not HOOKED[key] then bad[#bad + 1] = key end
  end
  if live == 0 and Nullify.armed then bad[#bad + 1] = "hooks.live" end
  if #bad == 0 then return "ok" end
  return "broken: " .. table.concat(bad, ", ")
end

function Nullify.bench()
  local t = os.clock()
  for _ = 1, 2000 do
    local _ = debug.info(Nullify.install, "s")
    local _ = getfenv(Nullify.install)
  end
  return ("%d calls in %.2fms"):format(4000, (os.clock() - t) * 1000)
end

function Nullify.audit()
  local out = { Nullify.status(), "verify: " .. Nullify.verify() }
  out[#out + 1] = Nullify.kickPrint()
  out[#out + 1] = Nullify.stepsPrint()
  return table.concat(out, "\n")
end

function Nullify.dump()
  local out = {
    "== Nullify dump v" .. VERSION,
    "executor " .. tostring(Nullify.executor or "?"),
    "mirror " .. tostring(Nullify.mirror or "?"),
    "hash " .. tostring(Nullify.hash or "?"),
    Nullify.status(),
    "verify " .. Nullify.verify(),
    "timeline " .. #Nullify.timeline .. " entries",
    "cost " .. Nullify.costPrint(),
    "kicks " .. Nullify.kickPrint(),
    "spy " .. #Nullify.spy .. " entries",
    "captured " .. #Nullify.captured .. " entries",
  }
  return table.concat(out, "\n")
end

--===============================================================
-- 16. export / import
--===============================================================
function Nullify.export()
  local parts = { "profile=" .. Nullify.profile }
  for _, name in next, ORDER do
    parts[#parts + 1] = name .. "=" .. tostring(enabled(name))
  end
  return table.concat(parts, ";")
end

function Nullify.import(s)
  if type(s) ~= "string" then return end
  for k, v in s:gmatch("([%w_]+)=([^;]+)") do
    if k == "profile" then
      if PROFILES[v] then Nullify.profile = v end
    elseif STEPS[k] then
      Nullify.config[k] = (v == "true")
    end
  end
  Nullify.reapply()
end

--===============================================================
-- 17. boot options
--===============================================================
local KNOWN = { profile = true, cost = true, manual = true, silent = true,
                maxGc = true, budget = true, blockKick = true, blockKill = true,
                muteRemote = true, manifestDepth = true }

for k, v in next, BOOT do
  if KNOWN[k] or STEPS[k] then Nullify.config[k] = v end
end
if type(BOOT.profile) == "string" and PROFILES[BOOT.profile] then
  Nullify.profile = BOOT.profile
end
if tonumber(BOOT.manifestDepth) then
  MANIFEST_DEPTH = math.floor(tonumber(BOOT.manifestDepth))
end

--===============================================================
-- 18. boot
--===============================================================
getgenv().Nullify = Nullify

if ORIG.identifyexecutor then
  local ok, e = pcall(ORIG.identifyexecutor)
  if ok and type(e) == "string" then Nullify.executor = e end
end

log(("v%s on %s"):format(VERSION, tostring(Nullify.executor or "?")))
log("mirror " .. tostring(Nullify.mirror or "(direct)"))
log("hash " .. tostring(Nullify.hash or "(none - load through loader.lua)"))

if not BOOT.manual then
  Nullify.install()
else
  log("manual - call Nullify.install()")
end

return Nullify

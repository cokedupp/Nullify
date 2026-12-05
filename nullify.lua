--!nocheck
--[[================================================================
    Nullify  ·  v2.6

    Rules:
      1. Every `orig*` local is declared before any reader.
      2. Hooks never propagate errors; level-sensitive hooks pcall
         internally with a fixed +2 offset instead of using safe().
      3. A hooked function's environment is captured BEFORE hooking.
      4. One lifecycle: HOOKS, addHook/addMetaHook, removeHook,
         restoreAll.

    Diagnostics
      cost()      µs per hook AND ms per installer, sorted.
      lag()       frame stalls over 80ms.
      timeline()  detections, kicks, stalls and installs in order.
      isolate()   one hook per session, persisted.
      manifest()  script hashes; manifestDiff() shows changes.

    Control
      freeze() / reapply() / rollback()
      export() / import() / preset()
================================================================]]

local NUL_VERSION = "2.6"

local function pick(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v ~= nil then return v end
	end
end

local function member(inst, name)
	if not inst then return nil end
	local ok, v = pcall(function() return inst[name] end)
	if ok then return v end
	return nil
end

local function writable(tbl)
	if not tbl then return false end
	if setreadonly then pcall(setreadonly, tbl, false) end
	return true
end

local function same(a, b)
	if type(a) == "number" and type(b) == "number" then
		return math.abs(a - b) < 0.001
	end
	return a == b
end

local function trim(s, n)
	s = tostring(s)
	if #s > n then return s:sub(1, n) .. "..." end
	return s
end

local function djb2(s)
	local h = 5381
	for i = 1, #s do h = (h * 33 + string.byte(s, i)) % 4294967296 end
	return string.format("%08x", h)
end

local function safe(body, getOriginal)
	return function(...)
		local ok, res = pcall(body, ...)
		if ok then return res end
		local original = getOriginal()
		if original then
			local ok2, res2 = pcall(original, ...)
			if ok2 then return res2 end
		end
		return nil
	end
end

local hookfn   = pick(hookfunction, replaceclosure, hookfunc, detour_function)
local hookmm   = pick(hookmetamethod)
local newcc    = pick(newcclosure) or function(f) return f end
local ncMethod = pick(getnamecallmethod)
local bcGet    = pick(getscriptbytecode)
local genv     = pick(getgenv) and getgenv() or _G
local renv     = pick(getrenv) and getrenv() or getfenv(0)
local setid    = pick(setthreadidentity, set_thread_identity)
local getid    = pick(getthreadidentity, get_thread_identity)

if genv.Nullify and genv.Nullify.installed and genv.Nullify.uninstall then
	pcall(genv.Nullify.uninstall)
end

local BOOT = genv.NULLIFY_BOOT or {}

local CONFIG = {
	profile           = "standard",
	identity          = 2,
	cleanGlobals      = true,
	cloakDebug        = true,
	cloakEnvironments = true,
	cloakConnections  = true,
	cloakTraceback    = false,
	watchHttp         = true,
	watchRequire      = true,
	namecall          = true,
	capture           = true,
	captureFile       = false,
	cost              = false,
	isolate           = false,
	trace             = false,
	spy               = false,
	remotes           = false,
	muteRemotes       = {},
	blockKick         = false,
	blockKickPatterns = { "report it to" },
	exempt            = {},
	newindexGuard     = false,
	metatableGuard    = false,
	useBlocklist      = false,
	blockUrls         = {},
	blockReturn       = "{}",
	compat            = "",
	autoProfile       = true,
	deferInstall      = true,
	stepDelay         = 0.15,
	rescanDelay       = 5,
	lockInterval      = 0.25,
	verbose           = true,
	reportOnDetect    = false,
	watchPatterns     = {},
}

local PROFILES = {
	stealth = {
		identity = false, cleanGlobals = false, cloakDebug = false, cloakEnvironments = false,
		cloakConnections = false, watchHttp = false, watchRequire = false, namecall = false,
		capture = false, cloakTraceback = false, compat = "",
		newindexGuard = false, metatableGuard = false,
	},
	clean = {
		cleanGlobals = true, cloakDebug = false, cloakEnvironments = false,
		cloakConnections = false, watchHttp = false, watchRequire = false, namecall = false,
		capture = false, cloakTraceback = false, compat = "",
		newindexGuard = false, metatableGuard = false,
	},
	standard = {
		cleanGlobals = true, cloakDebug = true, cloakEnvironments = true,
		cloakConnections = true, watchHttp = true, watchRequire = true, namecall = true,
		capture = true, cloakTraceback = false, compat = "",
		newindexGuard = false, metatableGuard = false,
	},
	full = {
		cleanGlobals = true, cloakDebug = true, cloakEnvironments = true,
		cloakConnections = true, watchHttp = true, watchRequire = true, namecall = true,
		capture = true, cloakTraceback = true, compat = "strict",
		newindexGuard = true, metatableGuard = false,
	},
}

local function log(fmt, ...)
	if CONFIG.verbose then
		warn("[NUL] " .. string.format(fmt, ...))
	end
end

local Game        = pick(cloneref) and cloneref(game) or game
local Players     = Game:GetService("Players")
local RunService  = Game:GetService("RunService")
local HttpService = Game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer

local Nullify = {}
genv.Nullify = Nullify
Nullify.version     = NUL_VERSION
Nullify.hooks       = {}
Nullify.envs        = {}
Nullify.closures    = {}
Nullify.connections = {}
Nullify.locks       = {}
Nullify.detections  = {}
Nullify.failures    = {}
Nullify.killed      = {}
Nullify.live        = {}
Nullify.cost        = {}
Nullify.calls       = {}
Nullify.installCost = {}
Nullify.lag         = {}
Nullify.timeline    = {}
Nullify.installed   = false
Nullify.ready       = false
Nullify.frozen      = false
Nullify.lastKick    = nil

local REALS = {}
local HOOKS = {}

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local TL_MAX = 200
local function tl(kind, text)
	Nullify.timeline[#Nullify.timeline + 1] = {
		t = os.clock(), k = kind, m = tostring(text),
	}
	if #Nullify.timeline > TL_MAX then table.remove(Nullify.timeline, 1) end
end

local SEEN_FAIL = {}
local function fail(where, err)
	local key = tostring(where)
	Nullify.failures[#Nullify.failures + 1] = key .. ": " .. tostring(err)
	tl("fail", key .. ": " .. tostring(err))
	if not SEEN_FAIL[key] then
		SEEN_FAIL[key] = true
		log("fail %s: %s", key, tostring(err))
	end
end

local function track(conn)
	Nullify.connections[conn] = true
	return conn
end

-- every original, declared before anything reads one ------------
local dbg            = renv.debug
local origWarn       = renv.warn
local origPrint      = renv.print
local origRequire    = renv.require
local origConns      = pick(getconnections)
local origGc         = pick(getgc)
local origInstances  = pick(getinstances)
local origInfo       = dbg and dbg.info
local origGetinfo    = dbg and dbg.getinfo
local origGetUp      = dbg and dbg.getupvalue
local origSetUp      = dbg and dbg.setupvalue
local origGetUps     = dbg and dbg.getupvalues
local origTraceback  = dbg and dbg.traceback
local origGetfenv    = renv.getfenv
local origSetfenv    = renv.setfenv

local function realInfo() return REALS.info or origInfo end
local function realGetinfo() return REALS.getinfo or origGetinfo end
local function realGetUp() return REALS.getupvalue or origGetUp end
local function realSetUp() return REALS.setupvalue or origSetUp end
local function realGetUps() return REALS.getupvalues or origGetUps end
local function realTraceback() return REALS.traceback or origTraceback end
local function realGetfenv() return REALS.getfenv or origGetfenv end
local function realSetfenv() return REALS.setfenv or origSetfenv end
local function realWarn() return REALS.warn or origWarn end
local function realPrint() return REALS.print or origPrint end
local function realRequire() return REALS.require or origRequire end
local function realConns() return REALS.getconnections or origConns end
local function realGc() return REALS.getgc or origGc end
local function realNamecall() return REALS.namecall end

-- lifecycle -----------------------------------------------------
local function costWrap(key, fn)
	return function(...)
		local t0 = os.clock()
		local res = fn(...)
		Nullify.cost[key] = (Nullify.cost[key] or 0) + (os.clock() - t0)
		Nullify.calls[key] = (Nullify.calls[key] or 0) + 1
		return res
	end
end

local function record(rec)
	HOOKS[#HOOKS + 1] = rec
	Nullify.live[rec.key] = true
	tl("hook", rec.key)
	return rec
end

local function addHook(original, key, body, getter, tbl, field, noSafe)
	if not original or not body or not hookfn then return nil end
	local rec = { key = key, tbl = tbl, field = field }

	local inner = noSafe and body or safe(body, getter)
	if CONFIG.cost then inner = costWrap(key, inner) end
	rec.wrapped = newcc(inner)

	if origGetfenv then
		local oke, env = pcall(origGetfenv, original)
		if oke and env ~= nil then Nullify.envs[original] = env end
	end

	local ok, ret = pcall(hookfn, original, rec.wrapped)
	if not ok then
		fail("hook." .. tostring(key), ret)
		return nil
	end
	rec.original = original
	rec.restoreHook = ret or original
	REALS[key] = rec.restoreHook
	Nullify.hooks[rec.wrapped] = rec.restoreHook
	Nullify.closures[rec.wrapped] = true

	if tbl and field then
		rec.prev = member(tbl, field)
		if writable(tbl) then
			rec.field = pcall(function() tbl[field] = rec.wrapped end)
		end
		if not rec.field then log("field %s locked, hook only", field) end
	end
	return record(rec)
end

local function addMetaHook(instance, name, key, body, getter)
	if not hookmm or not body then return nil end
	local rec = { key = key, meta = true }
	local inner = safe(body, getter)
	if CONFIG.cost then inner = costWrap(key, inner) end
	rec.wrapped = newcc(inner)

	local ok, old = pcall(hookmm, instance, name, rec.wrapped)
	if not ok or type(old) ~= "function" then
		fail("meta." .. tostring(key), old)
		return nil
	end
	rec.original = old
	rec.restore = function() pcall(hookmm, instance, name, old) end
	REALS[key] = old
	Nullify.hooks[rec.wrapped] = old
	Nullify.closures[rec.wrapped] = true
	return record(rec)
end

local function removeHook(rec)
	if not rec or rec.done then return end
	rec.done = true
	if rec.restore then
		pcall(rec.restore)
	elseif rec.original then
		pcall(hookfn, rec.original, rec.restoreHook)
	end
	if rec.tbl and rec.field then
		pcall(setreadonly, rec.tbl, false)
		pcall(function() rec.tbl[rec.field] = rec.prev end)
	end
	Nullify.live[rec.key] = nil
	Nullify.hooks[rec.wrapped] = nil
	tl("unhook", rec.key)
end

function Nullify.restoreAll()
	for i = #HOOKS, 1, -1 do removeHook(HOOKS[i]) end
	HOOKS = {}
	for k in pairs(REALS) do REALS[k] = nil end
	Nullify.cost = {}
	Nullify.calls = {}
end

function Nullify.rollback()
	local rec = HOOKS[#HOOKS]
	if not rec then return false end
	removeHook(rec)
	HOOKS[#HOOKS] = nil
	return true
end

function Nullify.freeze()
	Nullify.frozen = true
	Nullify.restoreAll()
	tl("freeze", "all hooks removed")
	return true
end

function Nullify.reapply()
	Nullify.frozen = false
	for _, key in ipairs(ORDER) do
		if Nullify.enabled(key) and not Nullify.live[key] then runInstaller(key) end
	end
	return true
end

-- profile -------------------------------------------------------
CONFIG.autoProfile = BOOT.autoProfile ~= false

local STATE_FILE   = "nullify_state.json"
local TRIAL_FILE   = "nullify_trial.log"
local ISO_FILE     = "nullify_isolate.json"
local SCRIPT_FILE  = "nullify_scripts.json"
local LADDER = { clean = "standard", standard = "full" }
local ORDER = { "debug", "env", "warn", "print", "require", "http", "conn", "traceback", "namecall" }

local function readJson(path)
	if not (isfile and readfile and isfile(path)) then return nil end
	local ok, body = pcall(readfile, path)
	if not ok or not body then return nil end
	local ok2, decoded = pcall(HttpService.JSONDecode, HttpService, body)
	if not ok2 then return nil end
	return decoded
end

local function writeJson(path, tbl)
	if not writefile then return false end
	local ok = pcall(writefile, path, HttpService:JSONEncode(tbl))
	if not ok and makefolder then
		pcall(makefolder, "Nullify")
		ok = pcall(writefile, "Nullify/" .. path, HttpService:JSONEncode(tbl))
	end
	return ok
end

function Nullify.mark()
	writeJson(STATE_FILE, { profile = CONFIG.profile, at = os.time(), place = tostring(game.PlaceId) })
end

function Nullify.adapt()
	local state = readJson(STATE_FILE)
	if not state or tostring(state.place) ~= tostring(game.PlaceId) then return CONFIG.profile, "no state" end
	local age = os.time() - (tonumber(state.at) or 0)
	if age > 90 then return CONFIG.profile, "stale" end
	local nxt = LADDER[CONFIG.profile]
	if not nxt then return CONFIG.profile, "already top" end
	return nxt, ("%s survived %ds"):format(CONFIG.profile, age)
end

function Nullify.ladder()
	return CONFIG.profile, LADDER[CONFIG.profile]
end

if BOOT.profile then
	CONFIG.profile = BOOT.profile
elseif CONFIG.autoProfile then
	local chosen, why = Nullify.adapt()
	CONFIG.profile = chosen
	log("auto profile %s (%s)", chosen, why)
end

local prof = PROFILES[CONFIG.profile] or PROFILES.standard
for k, v in pairs(prof) do CONFIG[k] = v end

local function merge(tbl)
	if type(tbl) ~= "table" then return end
	for k, v in pairs(tbl) do
		if CONFIG[k] ~= nil then CONFIG[k] = v end
	end
	if type(tbl.locks) == "table" then
		for _, spec in ipairs(tbl.locks) do
			Nullify.locks[#Nullify.locks + 1] = spec
		end
	end
	if type(tbl.exempt) == "table" then
		for _, name in ipairs(tbl.exempt) do
			CONFIG.exempt[#CONFIG.exempt + 1] = name
		end
	end
end

merge(BOOT)

local fileCfg = readJson("nullify_config.json")
if fileCfg then
	merge(fileCfg)
	if type(fileCfg.places) == "table" then
		local perPlace = fileCfg.places[tostring(game.PlaceId)]
		if type(perPlace) == "table" then
			merge(perPlace)
			log("per-place config applied")
		end
	end
end

if BOOT.configUrl and BOOT.configUrl ~= "" then
	task.spawn(function()
		local req = pick(request, http_request, syn and syn.request)
		local body
		if req then
			local ok, res = pcall(req, { Url = BOOT.configUrl, Method = "GET" })
			if ok and type(res) == "table" and res.StatusCode == 200 then body = res.Body end
		end
		if not body then
			local g = member(Game, "HttpGet")
			if g then
				local ok, b = pcall(g, BOOT.configUrl)
				if ok then body = b end
			end
		end
		if not body then return end
		local ok, decoded = pcall(HttpService.JSONDecode, HttpService, body)
		if ok then merge(decoded) end
	end)
end

-- config export -------------------------------------------------
function Nullify.export()
	local out = {}
	for k, v in pairs(CONFIG) do
		local tv = type(v)
		if tv == "boolean" or tv == "number" or tv == "string" then out[k] = v end
	end
	return HttpService:JSONEncode(out)
end

function Nullify.import(json)
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, json)
	if not ok or type(decoded) ~= "table" then return false end
	merge(decoded)
	return true
end

function Nullify.preset(name, save)
	if type(name) ~= "string" then return false end
	local path = "nullify_preset_" .. name .. ".json"
	if save then return writeJson(path, HttpService:JSONDecode(Nullify.export())) end
	local saved = readJson(path)
	if not saved then return false end
	merge(saved)
	return true
end

-- isolate -------------------------------------------------------
local iso = readJson(ISO_FILE)
Nullify.isolateStep = tonumber(iso and iso.step) or 0

function Nullify.isolate(on)
	CONFIG.isolate = on ~= false
	return CONFIG.isolate
end

function Nullify.isolateReport()
	return ("isolate step %d of %d"):format(Nullify.isolateStep, #ORDER)
end

local function bumpIsolate()
	if not CONFIG.isolate then return end
	if Nullify.isolateStep >= #ORDER then return end
	Nullify.isolateStep = Nullify.isolateStep + 1
	writeJson(ISO_FILE, { step = Nullify.isolateStep, place = tostring(game.PlaceId) })
end

function Nullify.isolateReset()
	Nullify.isolateStep = 0
	writeJson(ISO_FILE, { step = 0, place = tostring(game.PlaceId) })
end

-- trial log -----------------------------------------------------
local function note(text)
	local line = ("%s  place=%s  %s"):format(
		os.date("%Y-%m-%d %H:%M:%S"), tostring(game.PlaceId), text)
	if appendfile then
		pcall(appendfile, TRIAL_FILE, line .. "\n")
	elseif writefile then
		pcall(writefile, TRIAL_FILE, line)
	end
end

function Nullify.trialReport()
	if not (isfile and readfile and isfile(TRIAL_FILE)) then return "no trial log" end
	local ok, body = pcall(readfile, TRIAL_FILE)
	return ok and body or "unreadable"
end

function Nullify.clearTrial()
	if writefile then pcall(writefile, TRIAL_FILE, "") end
end

-- kick capture --------------------------------------------------
function Nullify.kicks()
	if not (isfile and readfile and isfile("nullify_kicks.log")) then return "" end
	local ok, body = pcall(readfile, "nullify_kicks.log")
	return ok and body or ""
end

function Nullify.clearKicks()
	if writefile then pcall(writefile, "nullify_kicks.log", "") end
end

function Nullify.blockKick(on, patterns)
	CONFIG.blockKick = on ~= false
	if type(patterns) == "table" then CONFIG.blockKickPatterns = patterns end
	return CONFIG.blockKick
end

local function liveList()
	local keys = {}
	for k in pairs(Nullify.live) do keys[#keys + 1] = k end
	table.sort(keys)
	return table.concat(keys, ",")
end

local function recordKick(reason)
	local text = tostring(reason)
	Nullify.lastKick = { t = os.time(), reason = text, trace = "", live = liveList() }
	local okt, trace = pcall(debug.traceback, "", 2)
	if okt and type(trace) == "string" then Nullify.lastKick.trace = trace end
	local body = ("%s  place=%s  live=[%s]  %s"):format(
		os.date("%Y-%m-%d %H:%M:%S"), tostring(game.PlaceId), Nullify.lastKick.live, text)
	if Nullify.lastKick.trace ~= "" then body = body .. "\n" .. Nullify.lastKick.trace end
	Nullify.detect("kick", text)
	if appendfile then
		pcall(appendfile, "nullify_kicks.log", body .. "\n---\n")
	elseif writefile then
		pcall(writefile, "nullify_last_kick.txt", body)
	end
end

-- output capture ------------------------------------------------
local CAP_MAX = 300
local CAP = { n = 0, buf = {} }

local function pushCapture(kind, ...)
	local parts = {}
	for i = 1, math.min(select("#", ...), 6) do
		parts[#parts + 1] = trim(select(i, ...), 200)
	end
	local n = CAP.n + 1
	CAP.n = n
	CAP.buf[(n - 1) % CAP_MAX + 1] = { t = os.clock(), k = kind, m = table.concat(parts, " ") }
	if CONFIG.captureFile and appendfile then
		pcall(appendfile, "nullify_output.log",
			("%s %s %s\n"):format(os.date("%H:%M:%S"), kind, table.concat(parts, " ")))
	end
end

function Nullify.capture(on)
	CONFIG.capture = on ~= false
	return CONFIG.capture
end

function Nullify.captured()
	local out = {}
	for i = 1, math.min(CAP.n, CAP_MAX) do
		local e = CAP.buf[i]
		if e then out[#out + 1] = string.format("%7.3f %-5s %s", e.t, e.k, e.m) end
	end
	return table.concat(out, "\n")
end

function Nullify.clearCaptured()
	CAP.buf = {}
	CAP.n = 0
end

-- cost ----------------------------------------------------------
function Nullify.costReport()
	local rows = {}
	for key, total in pairs(Nullify.cost) do
		local calls = Nullify.calls[key] or 0
		rows[#rows + 1] = {
			key = key, totalMs = total * 1000, calls = calls,
			avgUs = calls > 0 and (total * 1e6 / calls) or 0,
		}
	end
	for key, ms in pairs(Nullify.installCost) do
		rows[#rows + 1] = { key = "install:" .. key, totalMs = ms, calls = 1, avgUs = ms * 1000 }
	end
	table.sort(rows, function(a, b) return a.totalMs > b.totalMs end)
	return rows
end

function Nullify.costPrint()
	local out = { "hook                     total ms    calls   avg us" }
	for _, r in ipairs(Nullify.costReport()) do
		out[#out + 1] = ("%-22s %9.2f %8d %8.2f"):format(r.key, r.totalMs, r.calls, r.avgUs)
	end
	return table.concat(out, "\n")
end

function Nullify.costReset()
	Nullify.cost = {}
	Nullify.calls = {}
	Nullify.installCost = {}
end

-- lag -----------------------------------------------------------
local LAG_MAX = 120

function Nullify.lagReport()
	local out = {}
	for i = 1, #Nullify.lag do
		local e = Nullify.lag[i]
		out[#out + 1] = string.format("%7.3f  %5.0f ms", e.t, e.ms)
	end
	if #out == 0 then return "no stalls over 80ms" end
	return table.concat(out, "\n")
end

function Nullify.lagClear()
	Nullify.lag = {}
end

-- timeline ------------------------------------------------------
function Nullify.timelineDump()
	local out = {}
	for i = 1, #Nullify.timeline do
		local e = Nullify.timeline[i]
		out[#out + 1] = string.format("%7.3f  %-6s %s", e.t, e.k, e.m)
	end
	if #out == 0 then return "empty" end
	return table.concat(out, "\n")
end

function Nullify.timelineClear()
	Nullify.timeline = {}
end

-- trace ring ----------------------------------------------------
local TRACE_MAX = 250
local TRACE = { n = 0, buf = {} }

local function pushTrace(method, self)
	local n = TRACE.n + 1
	TRACE.n = n
	local isInst = typeof(self) == "Instance"
	TRACE.buf[(n - 1) % TRACE_MAX + 1] = {
		t = os.clock(), m = method,
		c = isInst and self.ClassName or "?", n = isInst and self.Name or "?",
	}
end

function Nullify.trace(on)
	CONFIG.trace = on ~= false
	return CONFIG.trace
end

function Nullify.traceDump()
	local out = {}
	for i = 1, math.min(TRACE.n, TRACE_MAX) do
		local e = TRACE.buf[i]
		if e then out[#out + 1] = string.format("%7.3f  %-28s %s.%s", e.t, e.m, e.c, e.n) end
	end
	return table.concat(out, "\n")
end

-- remote spy ----------------------------------------------------
local SPY_MAX = 200
local SPY = { n = 0, buf = {} }

local function pushSpy(method, remote, ...)
	local n = SPY.n + 1
	SPY.n = n
	local ok, name = pcall(function() return remote:GetFullName() end)
	local parts = {}
	for i = 1, math.min(select("#", ...), 4) do
		parts[#parts + 1] = trim(select(i, ...), 60)
	end
	SPY.buf[(n - 1) % SPY_MAX + 1] = {
		t = os.clock(), m = method,
		r = ok and name or tostring(remote), a = table.concat(parts, ", "),
	}
end

function Nullify.spy(on)
	CONFIG.spy = on ~= false
	return CONFIG.spy
end

function Nullify.spyDump()
	local out = {}
	for i = 1, math.min(SPY.n, SPY_MAX) do
		local e = SPY.buf[i]
		if e then out[#out + 1] = string.format("%7.3f %s %s(%s)", e.t, e.m, e.r, e.a) end
	end
	return table.concat(out, "\n")
end

function Nullify.clearSpy()
	SPY.buf = {}
	SPY.n = 0
end

function Nullify.muteRemote(patterns)
	if type(patterns) == "string" then patterns = { patterns } end
	if type(patterns) == "table" then CONFIG.muteRemotes = patterns end
	return CONFIG.muteRemotes
end

function Nullify.exempt(name)
	CONFIG.exempt[#CONFIG.exempt + 1] = tostring(name)
end

-- remote counter ------------------------------------------------
local REMOTES = {}

local function bumpRemote(inst)
	local ok, key = pcall(function() return inst:GetFullName() end)
	key = ok and key or tostring(inst)
	REMOTES[key] = (REMOTES[key] or 0) + 1
end

function Nullify.remotes()
	local out = {}
	for k, v in pairs(REMOTES) do out[#out + 1] = { name = k, count = v } end
	table.sort(out, function(a, b) return a.count > b.count end)
	return out
end

function Nullify.report()
	local url = BOOT.reportUrl
	if not url or url == "" then return end
	local req = pick(request, http_request, syn and syn.request)
	if not req then return end
	pcall(req, {
		Url = url,
		Method = "POST",
		Headers = { ["Content-Type"] = "application/json" },
		Body = HttpService:JSONEncode({
			executor = tostring(pick(identifyexecutor) and identifyexecutor() or "?"),
			place = tostring(game.PlaceId),
			version = NUL_VERSION,
			profile = CONFIG.profile,
			live = liveList(),
			detections = Nullify.detections,
			failures = Nullify.failures,
			lastKick = Nullify.lastKick,
		}),
	})
end

function Nullify.detect(kind, detail)
	Nullify.detections[#Nullify.detections + 1] = {
		t = os.clock(), kind = tostring(kind), detail = tostring(detail),
	}
	tl("detect", kind .. " " .. tostring(detail))
	log("detect [%s] %s", kind, detail)
	if CONFIG.reportOnDetect then task.spawn(Nullify.report) end
end

-- script manifest -----------------------------------------------
function Nullify.manifest()
	local list = {}
	local ok, all = pcall(origInstances or getinstances)
	if ok and type(all) == "table" then
		for i = 1, #all do
			local inst = all[i]
			if typeof(inst) == "Instance" and inst:IsA("LuaSourceContainer") then
				local hash = "?"
				if bcGet then
					local okb, code = pcall(bcGet, inst)
					if okb and type(code) == "string" then hash = djb2(code) end
				end
				local okp, path = pcall(function() return inst:GetFullName() end)
				list[#list + 1] = { path = okp and path or inst.Name, class = inst.ClassName, hash = hash }
			end
		end
	end
	writeJson(SCRIPT_FILE, list)
	tl("manifest", tostring(#list) .. " scripts")
	return #list
end

function Nullify.manifestDiff()
	local saved = readJson(SCRIPT_FILE)
	if type(saved) ~= "table" then return "no saved manifest" end
	local before = {}
	for _, row in ipairs(saved) do
		if type(row) == "table" and row.path then before[row.path] = row.hash end
	end
	local out, seen = {}, {}
	local ok, all = pcall(origInstances or getinstances)
	if ok and type(all) == "table" then
		for i = 1, #all do
			local inst = all[i]
			if typeof(inst) == "Instance" and inst:IsA("LuaSourceContainer") then
				local okp, path = pcall(function() return inst:GetFullName() end)
				path = okp and path or inst.Name
				seen[path] = true
				local hash = "?"
				if bcGet then
					local okb, code = pcall(bcGet, inst)
					if okb and type(code) == "string" then hash = djb2(code) end
				end
				local was = before[path]
				if was == nil then
					out[#out + 1] = "+ " .. path
				elseif was ~= hash then
					out[#out + 1] = "~ " .. path .. "  " .. was .. " -> " .. hash
				end
			end
		end
	end
	for path in pairs(before) do
		if not seen[path] then out[#out + 1] = "- " .. path end
	end
	table.sort(out)
	if #out == 0 then return "no changes" end
	return table.concat(out, "\n")
end

-- selftest ------------------------------------------------------
local PRIMITIVES = {
	"hookfunction", "replaceclosure", "hookfunc", "hookmetamethod", "newcclosure",
	"getnamecallmethod", "getrenv", "getgenv", "setthreadidentity", "getconnections",
	"gethui", "getinstances", "getnilinstances", "request", "httpget", "setreadonly",
	"getgc", "appendfile", "protectgui", "warn", "print",
}

local OPTIONAL = {
	protectgui = true, setreadonly = true, appendfile = true, hookmetamethod = true,
	warn = true, print = true,
}

function Nullify.selftest()
	local report = {}
	for _, name in ipairs(PRIMITIVES) do
		local ok = false
		if name == "setthreadidentity" then ok = setid ~= nil
		elseif name == "gethui" then ok = pick(gethui, get_hidden_gui) ~= nil
		elseif name == "request" then ok = pick(request, http_request) ~= nil
		elseif name == "protectgui" then ok = pick(protectgui, syn and syn.protect_gui) ~= nil
		elseif name == "httpget" then ok = member(HttpService, "HttpGet") ~= nil or member(Game, "HttpGet") ~= nil
		elseif name == "getnamecallmethod" then ok = ncMethod ~= nil
		elseif name == "hookmetamethod" then ok = hookmm ~= nil
		else ok = _G[name] ~= nil or genv[name] ~= nil end
		if ok then
			report[#report + 1] = name .. "=ok"
		elseif OPTIONAL[name] then
			report[#report + 1] = name .. "=optional"
		else
			report[#report + 1] = name .. "=MISSING"
			log("degraded: %s", name)
		end
	end
	if not hookfn then
		CONFIG.cloakDebug, CONFIG.cloakEnvironments, CONFIG.cloakConnections = false, false, false
	end
	if not pick(getrenv) then CONFIG.cloakDebug, CONFIG.cloakEnvironments = false, false end
	if not ncMethod or (not hookmm and not getrawmetatable) then CONFIG.namecall = false end
	log("profile=%s selftest: %s", CONFIG.profile, table.concat(report, " "))
	return report
end

Nullify.selftest()

if CONFIG.identity and setid then
	pcall(setid, CONFIG.identity)
end

-- globals -------------------------------------------------------
local DENY = {
	"getgenv", "getrenv", "getreg", "getgc", "getinstances", "getnilinstances",
	"getloadedmodules", "getrawmetatable", "setreadonly", "isreadonly",
	"make_writeable", "hookfunction", "replaceclosure", "hookfunc", "hookmetamethod",
	"newcclosure", "checkcaller", "getnamecallmethod", "getconnections",
	"firesignal", "fireclickdetector", "firetouchinterest", "fireproximityprompt",
	"identifyexecutor", "getexecutorname", "decompile", "getscriptbytecode",
	"getscriptclosure", "getcallingscript", "getsenv", "compareinstances",
	"cloneref", "setthreadidentity", "getthreadidentity", "gethui", "get_hidden_gui",
	"protectgui", "sethiddenproperty", "gethiddenproperty", "getupvalue",
	"setupvalue", "getupvalues", "getconstants", "getproto", "islclosure",
	"iscclosure", "getfunctionhash", "getcustomasset", "queue_on_teleport",
	"setfpscap", "request", "http_request", "syn", "Krnl", "Fluxus",
	"setclipboard", "writefile", "readfile", "isfile", "listfiles", "delfile",
	"appendfile", "makefolder", "loadstring", "mousemoverel", "mouse1click",
	"keypress", "keyrelease", "isrbxactive", "getwindow", "Nullify", "NULLIFY_BOOT",
}

local DENY_SET = {}
for _, k in ipairs(DENY) do DENY_SET[k] = true end

local BOOT_SNAPSHOT = {}
local function snapshot()
	BOOT_SNAPSHOT = {}
	pcall(function()
		for k in pairs(renv._G) do BOOT_SNAPSHOT[k] = true end
		for k in pairs(renv.shared) do BOOT_SNAPSHOT[k] = true end
	end)
end
snapshot()

function Nullify.globalDiff()
	local added = {}
	pcall(function()
		for k in pairs(renv._G) do
			if not BOOT_SNAPSHOT[k] then added[#added + 1] = "_G." .. tostring(k) end
		end
		for k in pairs(renv.shared) do
			if not BOOT_SNAPSHOT[k] then added[#added + 1] = "shared." .. tostring(k) end
		end
	end)
	return added
end

local function scrub(tbl)
	if type(tbl) ~= "table" then return end
	writable(tbl)
	for i = 1, #DENY do
		local k = DENY[i]
		if rawget(tbl, k) ~= nil then
			local ok, err = pcall(function() tbl[k] = nil end)
			if not ok then fail("scrub." .. k, err) end
		end
	end
end

local function scrubAll()
	pcall(function()
		scrub(renv._G)
		scrub(renv.shared)
	end)
end

-- cloak bodies (level-sensitive ones are not safe()-wrapped) -----
local rawInfo, rawGetinfo, rawGetUp, rawSetUp, rawGetUps, rawTraceback
local rawGetfenv, rawSetfenv

if CONFIG.cloakDebug and origInfo then
	rawInfo = function(a, b, c)
		local real = REALS.info or origInfo
		if not real then return "[C]" end
		if typeof(a) == "thread" then
			local hooked = Nullify.hooks[b]
			if hooked then
				local ok, res = pcall(real, a, hooked, c)
				if ok then return res end
				return "[C]"
			end
			if type(b) == "number" then
				local ok, res = pcall(real, a, b + 2, c)
				return ok and res or "[C]"
			end
			local ok, res = pcall(real, a, b, c)
			return ok and res or "[C]"
		end
		if type(a) == "number" then
			local ok, res = pcall(real, a + 2, b)
			return ok and res or "[C]"
		end
		local hooked = Nullify.hooks[a]
		if hooked then
			local ok, res = pcall(real, hooked, b)
			if ok then return res end
			return "[C]"
		end
		local ok, res = pcall(real, a, b)
		if ok then
			if res == nil and b == "s" then return "[C]" end
			return res
		end
		return "[C]"
	end

	if origGetinfo then
		rawGetinfo = function(target, ...)
			local real = REALS.getinfo or origGetinfo
			if not real then return nil end
			if type(target) == "function" then
				local hooked = Nullify.hooks[target]
				if hooked then
					local ok, info = pcall(real, hooked, ...)
					if ok and type(info) == "table" then info.func = hooked end
					return ok and info or nil
				end
			elseif type(target) == "number" then
				target = target + 2
			end
			local ok, info = pcall(real, target, ...)
			return ok and info or nil
		end
	end

	rawGetUp = function(f, i)
		local real = REALS.getupvalue or origGetUp
		if not real then return nil end
		local ok, res = pcall(real, Nullify.hooks[f] or f, i)
		return ok and res or nil
	end

	rawSetUp = function(f, i, v)
		local real = REALS.setupvalue or origSetUp
		if not real then return nil end
		local ok, res = pcall(real, Nullify.hooks[f] or f, i, v)
		return ok and res or nil
	end

	if origGetUps then
		rawGetUps = function(f)
			local real = REALS.getupvalues or origGetUps
			if not real then return nil end
			local ok, res = pcall(real, Nullify.hooks[f] or f)
			return ok and res or nil
		end
	end

	if CONFIG.cloakTraceback and origTraceback then
		rawTraceback = function(msg, level)
			local real = REALS.traceback or origTraceback
			if not real then return "" end
			local ok, res = pcall(real, msg, (tonumber(level) or 1) + 2)
			if not ok or type(res) ~= "string" then return ok and res or "" end
			if #res < 200 then return res end
			local kept = {}
			for line in res:gmatch("[^\n]+") do
				if not line:find("=nullify:", 1, true) then kept[#kept + 1] = line end
			end
			return table.concat(kept, "\n")
		end
	end
end

if CONFIG.cloakEnvironments and origGetfenv then
	rawGetfenv = function(f)
		local real = REALS.getfenv or origGetfenv
		if not real then return nil end
		if type(f) == "function" then
			local hooked = Nullify.hooks[f]
			if hooked then
				local env = Nullify.envs[hooked]
				if env ~= nil then return env end
				local ok, res = pcall(real, hooked)
				return ok and res or nil
			end
			local env = Nullify.envs[f]
			if env ~= nil then return env end
			local ok, res = pcall(real, f)
			return ok and res or nil
		end
		local n = tonumber(f) or 1
		local ok, res = pcall(real, n + 2)
		return ok and res or nil
	end
	if origSetfenv then
		rawSetfenv = function(f, t)
			local real = REALS.setfenv or origSetfenv
			if not real then return nil end
			local target = f
			if type(f) == "function" then
				target = Nullify.hooks[f] or f
			elseif type(f) == "number" then
				target = f + 2
			end
			local ok, res = pcall(real, target, t)
			if ok then
				if type(target) == "function" then Nullify.envs[target] = t end
				return res
			end
			return nil
		end
	end
end

local MT
if CONFIG.metatableGuard and getrawmetatable then
	local ok, mt = pcall(getrawmetatable, Game)
	if ok and type(mt) == "table" then
		MT = { mt = mt, index = mt.__index, namecall = mt.__namecall }
	end
end

-- module watch --------------------------------------------------
local PATTERNS = { "anti", "cheat", "guard", "detect", "secur", "protect", "hyperion", "exploit" }

local function matches(url)
	url = string.lower(tostring(url))
	for i = 1, #PATTERNS do
		if string.find(url, PATTERNS[i], 1, true) then return PATTERNS[i] end
	end
	return nil
end

local function blocked(url)
	if not CONFIG.useBlocklist then return false end
	url = string.lower(tostring(url))
	for i = 1, #CONFIG.blockUrls do
		if string.find(url, string.lower(CONFIG.blockUrls[i]), 1, true) then return true end
	end
	return false
end

-- census --------------------------------------------------------
local CENSUS = {
	"anti", "cheat", "guard", "detect", "secur", "protect", "hyperion",
	"monitor", "sanity", "verif", "warn",
}

local function suspect(name)
	if type(name) ~= "string" or name == "" then return nil end
	local n = string.lower(name)
	for i = 1, #CENSUS do
		if string.find(n, CENSUS[i], 1, true) then return CENSUS[i] end
	end
	return nil
end

local function exempted(path)
	local lo = string.lower(path)
	for _, pat in ipairs(CONFIG.exempt) do
		if string.find(lo, string.lower(pat), 1, true) then return true end
	end
	return false
end

function Nullify.census(includeNil)
	local out = {}
	local pool = {}
	local ok, all = pcall(REALS.getinstances or origInstances or getinstances)
	if ok and type(all) == "table" then
		for i = 1, #all do pool[#pool + 1] = all[i] end
	end
	if includeNil and getnilinstances then
		local ok2, nilly = pcall(getnilinstances)
		if ok2 and type(nilly) == "table" then
			for i = 1, #nilly do pool[#pool + 1] = nilly[i] end
		end
	end
	for i = 1, #pool do
		local inst = pool[i]
		if typeof(inst) == "Instance" and inst:IsA("LuaSourceContainer") then
			local hit = suspect(inst.Name)
			if not hit and inst.Parent then hit = suspect(inst.Parent.Name) end
			if hit then
				local okp, path = pcall(function() return inst:GetFullName() end)
				path = okp and path or inst.Name
				if not exempted(path) then
					out[#out + 1] = { instance = inst, hit = hit, path = path }
				end
			end
		end
	end
	return out
end

-- kill / mute ---------------------------------------------------
local MUTE_SIGNALS = {
	"Heartbeat", "Stepped", "RenderStepped", "PreRender",
	"CharacterAdded", "CharacterRemoving", "DescendantAdded", "ChildAdded", "PlayerAdded",
}

local function signalFor(name)
	local sig = member(RunService, name)
	if sig then return sig end
	if name == "CharacterAdded" or name == "CharacterRemoving" then
		return member(LocalPlayer, name)
	end
	if name == "PlayerAdded" then return member(Players, name) end
	return member(Game, name)
end

function Nullify.mute(inst)
	if typeof(inst) ~= "Instance" or not origConns then return 0 end
	local gc = REALS.getconnections or origConns
	local n = 0
	for _, name in ipairs(MUTE_SIGNALS) do
		local ok, sig = pcall(signalFor, name)
		if ok and sig then
			local okc, conns = pcall(gc, sig)
			if okc and type(conns) == "table" then
				for i = 1, #conns do
					local c = conns[i]
					local owner
					pcall(function() owner = c.Script end)
					if owner == inst then
						pcall(function() c:Disconnect() end)
						n = n + 1
					end
				end
			end
		end
	end
	return n
end

function Nullify.kill(inst)
	if typeof(inst) ~= "Instance" then return false end
	local label = inst.Name
	local muted = Nullify.mute(inst)
	pcall(function() inst.Disabled = true end)
	pcall(function() inst:Destroy() end)
	Nullify.killed[inst] = true
	Nullify.detect("kill", label .. " (muted " .. muted .. ")")
	return true
end

function Nullify.watchScript(pattern, interval)
	local lo = string.lower(pattern)
	local handle = { active = true, last = 0 }
	local conn = RunService.Heartbeat:Connect(function()
		if not handle.active then return end
		if os.clock() - handle.last < (interval or 2) then return end
		handle.last = os.clock()
		for _, hit in ipairs(Nullify.census(true)) do
			if not Nullify.killed[hit.instance] and string.find(string.lower(hit.path), lo, 1, true) then
				Nullify.kill(hit.instance)
			end
		end
	end)
	track(conn)
	function handle.stop()
		handle.active = false
		pcall(function() conn:Disconnect() end)
	end
	return handle
end

-- audit ----------------------------------------------------------
function Nullify.audit()
	local gc = REALS.getconnections or origConns
	if not gc then return {} end
	local map = {}
	for _, name in ipairs(MUTE_SIGNALS) do
		local ok, sig = pcall(signalFor, name)
		if ok and sig then
			local okc, conns = pcall(gc, sig)
			if okc and type(conns) == "table" then
				for i = 1, #conns do
					local owner
					pcall(function() owner = conns[i].Script end)
					local key
					if owner then
						local okn, path = pcall(function() return owner:GetFullName() end)
						key = okn and path or owner.Name
					else
						key = "(native)"
					end
					local rec = map[key]
					if not rec then
						rec = { owner = key, count = 0, signal = name, hit = suspect(owner and owner.Name or "") }
						map[key] = rec
					end
					rec.count = rec.count + 1
				end
			end
		end
	end
	local out = {}
	for _, rec in pairs(map) do out[#out + 1] = rec end
	table.sort(out, function(a, b)
		if (a.hit ~= nil) ~= (b.hit ~= nil) then return a.hit ~= nil end
		return a.count > b.count
	end)
	return out
end

-- strict --------------------------------------------------------
function Nullify.blockKill()
	if not origGc then return end
	local gc = REALS.getgc or origGc
	local seen, hits = {}, 0

	task.spawn(function()
		local ok, pool = pcall(gc, true)
		if not ok or type(pool) ~= "table" then return end
		for i = 1, #pool do
			local v = pool[i]
			if type(v) == "table" then
				local kill = rawget(v, "Kill")
				if type(kill) == "function" and not seen[kill] then
					local specific = not CONFIG.killFilter
					if not specific and type(rawget(v, "Kick")) == "function" then specific = true end
					if not specific and origInfo then
						local oks, src = pcall(REALS.info or origInfo, kill, "s")
						if oks and type(src) == "string" then
							local s = string.lower(src)
							specific = string.find(s, "anti", 1, true)
								or string.find(s, "cheat", 1, true)
								or string.find(s, "detect", 1, true)
						end
					end
					if specific then
						seen[kill] = true
						if addHook(kill, "kill" .. (hits + 1), function() end, function() end) then
							hits = hits + 1
						end
					end
				end
			end
			if i % 400 == 0 then task.wait() end
		end
		Nullify.detect("compat", "blocked " .. hits .. " Kill methods")
	end)
end

function Nullify.guardNewIndex()
	if not getrawmetatable then return false end
	local ok, mt = pcall(getrawmetatable, Game)
	if not ok or type(mt) ~= "table" then return false end
	local orig = rawget(mt, "__newindex")
	if type(orig) ~= "function" then return false end
	local wasReadonly
	if isreadonly then
		local ok2, ro = pcall(isreadonly, mt)
		if ok2 then wasReadonly = ro end
	end
	pcall(setreadonly, mt, false)
	local rec = addHook(orig, "newindex", function(t, k, v)
		return (REALS.newindex or orig)(t, k, v)
	end, function() return REALS.newindex or orig end)
	if rec and wasReadonly ~= nil then pcall(setreadonly, mt, wasReadonly) end
	return rec ~= nil
end

function Nullify.strict()
	if setid then pcall(setid, 2) end
	if CONFIG.newindexGuard then Nullify.guardNewIndex() end
	Nullify.blockKill()
end

-- protect -------------------------------------------------------
function Nullify.protect()
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum then return false end
	Nullify.lockInstance(hum, { WalkSpeed = hum.WalkSpeed, JumpPower = hum.JumpPower })
	tl("protect", "humanoid " .. tostring(hum.WalkSpeed) .. "/" .. tostring(hum.JumpPower))
	return true
end

function Nullify.characterSnapshot()
	local char = LocalPlayer.Character
	if not char then return false end
	local names = {}
	for _, part in ipairs(char:GetChildren()) do names[#names + 1] = part.Name end
	Nullify.charParts = names
	return true
end

function Nullify.characterDiff()
	local char = LocalPlayer.Character
	if not char or not Nullify.charParts then return "no snapshot" end
	local before = {}
	for _, n in ipairs(Nullify.charParts) do before[n] = true end
	local out = {}
	for _, part in ipairs(char:GetChildren()) do
		if not before[part.Name] then out[#out + 1] = "+ " .. part.Name end
		before[part.Name] = nil
	end
	for name in pairs(before) do out[#out + 1] = "- " .. name end
	if #out == 0 then return "no changes" end
	return table.concat(out, "\n")
end

-- gui -----------------------------------------------------------
function Nullify.gui()
	if Nullify.frame and Nullify.frame.Parent then
		Nullify.frame.Parent.Enabled = not Nullify.frame.Parent.Enabled
		return Nullify.frame.Parent
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "Nullify"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	sg.DisplayOrder = 999
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(320, 300)
	frame.Position = UDim2.new(0, 20, 0, 90)
	frame.BackgroundColor3 = Color3.fromRGB(16, 16, 18)
	frame.BorderSizePixel = 0
	frame.Active = true
	frame.Parent = sg

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(56, 56, 62)
	stroke.Parent = frame

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -20, 0, 26)
	title.Position = UDim2.fromOffset(10, 0)
	title.BackgroundTransparency = 1
	title.Text = "Nullify " .. NUL_VERSION .. "  " .. CONFIG.profile
	title.TextColor3 = Color3.fromRGB(235, 235, 240)
	title.Font = Enum.Font.GothamMedium
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = frame

	local status = Instance.new("TextLabel")
	status.Size = UDim2.new(1, -20, 0, 30)
	status.Position = UDim2.fromOffset(10, 26)
	status.BackgroundTransparency = 1
	status.Text = ""
	status.TextColor3 = Color3.fromRGB(140, 200, 150)
	status.Font = Enum.Font.Code
	status.TextSize = 11
	status.TextWrapped = true
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextYAlignment = Enum.TextYAlignment.Top
	status.Parent = frame

	local output = Instance.new("TextLabel")
	output.Size = UDim2.new(1, -20, 0, 160)
	output.Position = UDim2.fromOffset(10, 58)
	output.BackgroundColor3 = Color3.fromRGB(24, 24, 28)
	output.BorderSizePixel = 0
	output.Text = ""
	output.TextColor3 = Color3.fromRGB(186, 186, 196)
	output.Font = Enum.Font.Code
	output.TextSize = 10
	output.TextWrapped = true
	output.TextXAlignment = Enum.TextXAlignment.Left
	output.TextYAlignment = Enum.TextYAlignment.Top
	output.Parent = frame

	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, -20, 0, 24)
	row.Position = UDim2.fromOffset(10, 226)
	row.BackgroundTransparency = 1
	row.Parent = frame

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 3)
	layout.Parent = row

	local function button(text, fn, width)
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(0, width or 47, 1, 0)
		b.BackgroundColor3 = Color3.fromRGB(32, 32, 38)
		b.BorderSizePixel = 0
		b.Text = text
		b.TextColor3 = Color3.fromRGB(222, 222, 230)
		b.Font = Enum.Font.GothamMedium
		b.TextSize = 10
		b.Parent = row
		b.MouseButton1Click:Connect(function()
			local ok, res = pcall(fn)
			if not ok then output.Text = tostring(res) end
		end)
	end

	button("verify", function() output.Text = (Nullify.status()) end)
	button("cost", function() output.Text = Nullify.costPrint() end)
	button("lag", function() output.Text = Nullify.lagReport() end)
	button("time", function() output.Text = Nullify.timelineDump() end)
	button("audit", function()
		local lines = {}
		for i, r in ipairs(Nullify.audit()) do
			if i > 8 then break end
			lines[#lines + 1] = ("%s %dx %s"):format(r.hit and "!" or " ", r.count, r.owner)
		end
		output.Text = table.concat(lines, "\n")
	end)
	button("kick", function()
		local t = Nullify.lastKick
		output.Text = t and (t.reason .. "\n" .. t.trace) or "no kick recorded"
	end)

	local bottom = Instance.new("Frame")
	bottom.Size = UDim2.new(1, -20, 0, 34)
	bottom.Position = UDim2.fromOffset(10, 256)
	bottom.BackgroundTransparency = 1
	bottom.Parent = frame

	local bl = Instance.new("UIListLayout")
	bl.FillDirection = Enum.FillDirection.Horizontal
	bl.Padding = UDim.new(0, 3)
	bl.Parent = bottom

	local function mini(text, fn)
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(0, 62, 1, 0)
		b.BackgroundColor3 = Color3.fromRGB(28, 28, 34)
		b.BorderSizePixel = 0
		b.Text = text
		b.TextColor3 = Color3.fromRGB(200, 200, 210)
		b.Font = Enum.Font.GothamMedium
		b.TextSize = 10
		b.Parent = bottom
		b.MouseButton1Click:Connect(function()
			local ok, res = pcall(fn)
			if not ok then output.Text = tostring(res) end
		end)
	end

	mini("copy", function() output.Text = Nullify.copy() and "copied" or "no clipboard" end)
	mini("freeze", function() Nullify.freeze(); output.Text = "frozen" end)
	mini("reapply", function() Nullify.reapply(); output.Text = "reapplied" end)
	mini("uninstall", function() Nullify.uninstall(); sg.Enabled = false end)

	local dragging, dragStart, startPos
	title.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			dragStart = input.Position
			startPos = frame.Position
		end
	end)
	title.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end)
	local uis = Game:GetService("UserInputService")
	track(uis.InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			local d = input.Position - dragStart
			frame.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + d.X,
				startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end))

	local last = 0
	track(RunService.Heartbeat:Connect(function()
		if os.clock() - last < 1 then return end
		last = os.clock()
		local line = Nullify.status()
		status.Text = line
		status.TextColor3 = line:find("broken:") and Color3.fromRGB(220, 150, 120)
			or Color3.fromRGB(140, 200, 150)
	end))

	Nullify.frame = frame
	Nullify.hide(sg)
	return sg
end

function Nullify.rejoin()
	local ts = Game:GetService("TeleportService")
	if not pcall(function() ts:Teleport(game.PlaceId) end) then
		pcall(function() ts:TeleportToPlaceInstance(game.PlaceId, game.JobId) end)
	end
end

-- gui cloak -----------------------------------------------------
function Nullify.hide(inst)
	local prev = getid and getid() or nil
	if setid then pcall(setid, 7) end
	local hui = pick(gethui, get_hidden_gui)
	if hui then
		if not pcall(function() inst.Parent = hui() end) then
			pcall(function() inst.Parent = Game:GetService("CoreGui") end)
		end
	end
	local pg = pick(protectgui, syn and syn.protect_gui)
	if pg then pcall(pg, inst) end
	if setid and prev then pcall(setid, prev) end
	return inst
end

-- locks ---------------------------------------------------------
local function resolve(path)
	local node = LocalPlayer.Character
	if not node then return nil end
	for seg in string.gmatch(path, "[^%.]+") do
		node = node[seg]
		if not node then return nil end
	end
	return node
end

function Nullify.lock(path, value)
	Nullify.locks[#Nullify.locks + 1] = { path = path, value = value }
	local inst = resolve(path)
	if inst and inst.Parent then pcall(function() inst.Value = value end) end
end

function Nullify.lockInstance(inst, props)
	Nullify.locks[#Nullify.locks + 1] = { inst = inst, props = props }
	for prop, value in pairs(props) do
		pcall(function() inst[prop] = value end)
	end
end

Nullify.shield = Nullify.lockInstance

function Nullify.yield(path)
	for i = #Nullify.locks, 1, -1 do
		if Nullify.locks[i].path == path then table.remove(Nullify.locks, i) end
	end
end

local function applyLocks()
	for _, spec in ipairs(Nullify.locks) do
		if spec.path then
			local inst = resolve(spec.path)
			if inst and inst.Parent then
				pcall(function()
					if not same(inst.Value, spec.value) then inst.Value = spec.value end
				end)
			end
		elseif spec.inst and spec.inst.Parent then
			for prop, value in pairs(spec.props) do
				pcall(function()
					if not same(spec.inst[prop], value) then spec.inst[prop] = value end
				end)
			end
		end
	end
end

track(LocalPlayer.CharacterAdded:Connect(function()
	task.wait(0.5)
	pcall(applyLocks)
end))

-- diagnostics ---------------------------------------------------
function Nullify.guard(name, fn)
	return function(...)
		local ok, res = pcall(fn, ...)
		if not ok then fail(tostring(name), res) end
		return res
	end
end

function Nullify.verify()
	local checks = {}
	local function check(name, ok, detail)
		checks[#checks + 1] = { name = name, ok = ok and true or false, detail = detail }
	end

	if CONFIG.cleanGlobals then
		check("scrub._G", rawget(renv._G, "getgenv") == nil, "getgenv still in _G")
		check("scrub.shared", rawget(renv.shared, "hookfunction") == nil, "hookfunction still in shared")
	end

	if CONFIG.cloakDebug and hookfn then
		local dummy = function() return 1 end
		local rec = addHook(dummy, "verify", function() return 1 end, function() return nil end)
		if rec then
			local ok, src = pcall(debug.info, rec.wrapped, "s")
			check("debug.source", ok and type(src) == "string" and src ~= "[C]",
				"debug.info reports " .. tostring(src))
			if CONFIG.cloakEnvironments then
				local okg, env = pcall(getfenv, rec.wrapped)
				check("debug.env", okg and env == getfenv(dummy), "got " .. tostring(env))
			end
			removeHook(rec)
		else
			check("debug.source", false, "could not install test hook")
		end
	end

	if CONFIG.cloakEnvironments then
		local function probe() return getfenv(1) end
		local okp, env = pcall(probe)
		check("getfenv.level", okp and type(env) == "table", "returned " .. tostring(env))
		local okz, zero = pcall(getfenv)
		check("getfenv.zero", okz and type(zero) == "table", "returned " .. tostring(zero))
	end

	if CONFIG.capture then
		local okw = pcall(warn, "")
		local okp = pcall(print, "")
		check("capture.hooks", okw and okp, "warn or print hook threw")
	end

	if CONFIG.cloakConnections and origConns then
		local okc = pcall(REALS.getconnections or origConns, RunService.Heartbeat)
		check("connections.hook", okc, "getconnections hook threw")
	end

	if setid and getid then
		check("identity", getid() == CONFIG.identity, "identity is " .. tostring(getid()))
	end

	check("hooks.live", count(HOOKS) > 0 or CONFIG.profile == "stealth",
		tostring(count(HOOKS)) .. " hooks")
	return checks
end

function Nullify.bench(n)
	n = n or 20000
	local plain = function() end
	local rec = addHook(function() end, "bench", function() end, function() return nil end)

	local t0 = os.clock()
	for _ = 1, n do debug.info(plain, "s") end
	local plainMs = (os.clock() - t0) * 1000

	t0 = os.clock()
	local target = rec and rec.wrapped or plain
	for _ = 1, n do debug.info(target, "s") end
	local hookedMs = (os.clock() - t0) * 1000

	if rec then removeHook(rec) end

	return {
		n = n, plainMs = plainMs, hookedMs = hookedMs,
		perCallUs = (plainMs + hookedMs) * 1000 / (n * 2),
	}
end

function Nullify.status()
	local checks = Nullify.verify()
	local pass, failed = 0, {}
	for _, c in ipairs(checks) do
		if c.ok then
			pass = pass + 1
		else
			failed[#failed + 1] = c.name
		end
	end
	local line = ("Nullify v%s %s  %d/%d  hooks=%d  fail=%d"):format(
		NUL_VERSION, CONFIG.profile, pass, #checks, count(HOOKS), #Nullify.failures)
	if #failed > 0 then line = line .. "  broken: " .. table.concat(failed, ",") end
	return line, checks
end

function Nullify.dump()
	local out = {
		"Nullify " .. NUL_VERSION .. " profile=" .. CONFIG.profile,
		"executor: " .. tostring(pick(identifyexecutor) and identifyexecutor() or "?"),
		"identity: " .. tostring(getid and getid() or "?"),
		"place: " .. tostring(game.PlaceId) .. " job: " .. tostring(game.JobId),
		"hooks: " .. tostring(count(HOOKS)) .. " live: " .. liveList(),
		"detections: " .. tostring(#Nullify.detections),
		"failures: " .. tostring(#Nullify.failures),
	}
	for _, f in ipairs(Nullify.failures) do table.insert(out, "  ! " .. f) end
	for _, c in ipairs(Nullify.verify()) do
		table.insert(out, "  " .. (c.ok and "+ " or "- ") .. c.name .. "  " .. tostring(c.detail))
	end
	local diff = Nullify.globalDiff()
	table.insert(out, "globals added since boot: " .. tostring(#diff))
	for _, k in ipairs(diff) do
		table.insert(out, "  " .. k .. (DENY_SET[(k:gsub("^%a+%.", ""))] and "  [executor]" or ""))
	end
	local kicks = Nullify.kicks()
	if kicks ~= "" then
		table.insert(out, "kicks.log:")
		for line in kicks:gmatch("[^\n]+") do table.insert(out, "  " .. line) end
	end
	local captured = Nullify.captured()
	if captured ~= "" then
		table.insert(out, "output:")
		for line in captured:gmatch("[^\n]+") do table.insert(out, "  " .. line) end
	end
	local cost = Nullify.costPrint()
	table.insert(out, "cost:")
	for line in cost:gmatch("[^\n]+") do table.insert(out, "  " .. line) end
	local lag = Nullify.lagReport()
	if lag ~= "no stalls over 80ms" then
		table.insert(out, "lag:")
		for line in lag:gmatch("[^\n]+") do table.insert(out, "  " .. line) end
	end
	local tlDump = Nullify.timelineDump()
	if tlDump ~= "empty" then
		table.insert(out, "timeline:")
		for line in tlDump:gmatch("[^\n]+") do table.insert(out, "  " .. line) end
	end
	local census = Nullify.census(true)
	table.insert(out, "suspect scripts: " .. tostring(#census))
	for _, hit in ipairs(census) do
		table.insert(out, "  [" .. hit.hit .. "] " .. hit.path)
	end
	for _, d in ipairs(Nullify.detections) do
		table.insert(out, string.format("  t=%.2f [%s] %s", d.t, d.kind, d.detail))
	end
	return table.concat(out, "\n")
end

function Nullify.copy()
	local ok = pcall(setclipboard, Nullify.dump())
	if not ok then log("setclipboard unavailable") end
	return ok
end

-- installers ----------------------------------------------------
local INSTALLERS = {}

INSTALLERS.warn = function()
	if not origWarn then return end
	addHook(origWarn, "warn", function(...)
		pushCapture("warn", ...)
		return realWarn()(...)
	end, realWarn)
end

INSTALLERS.print = function()
	if not origPrint then return end
	addHook(origPrint, "print", function(...)
		pushCapture("print", ...)
		return realPrint()(...)
	end, realPrint)
end

INSTALLERS.namecall = function()
	if not ncMethod then return end
	local body = function(self, ...)
		local method = ncMethod()
		if method == "Kick" then
			local reason = select(1, ...)
			recordKick(reason)
			if CONFIG.blockKick then
				local text = string.lower(tostring(reason))
				for _, pat in ipairs(CONFIG.blockKickPatterns) do
					if string.find(text, string.lower(pat), 1, true) then return end
				end
			end
		end
		if method == "FireServer" or method == "InvokeServer" then
			if CONFIG.spy then pushSpy(method, self, ...) end
			if CONFIG.remotes then bumpRemote(self) end
			if #CONFIG.muteRemotes > 0 then
				local okn, name = pcall(function() return self.Name end)
				if okn and name then
					local lo = string.lower(name)
					for _, pat in ipairs(CONFIG.muteRemotes) do
						if string.find(lo, string.lower(pat), 1, true) then
							Nullify.detect("mute", method .. " " .. name)
							return
						end
					end
				end
			end
		end
		if CONFIG.trace then pushTrace(method, self) end
		return (REALS.namecall)(self, ...)
	end

	if hookmm then
		addMetaHook(Game, "__namecall", "namecall", body, realNamecall)
	elseif getrawmetatable then
		local ok, mt = pcall(getrawmetatable, Game)
		if ok and type(mt) == "table" then
			local orig = rawget(mt, "__namecall")
			if type(orig) == "function" then addHook(orig, "namecall", body, realNamecall) end
		end
	end
end

INSTALLERS.debug = function()
	if rawInfo then addHook(origInfo, "info", rawInfo, realInfo, dbg, "info", true) end
	if rawGetinfo then addHook(origGetinfo, "getinfo", rawGetinfo, realGetinfo, dbg, "getinfo", true) end
	if rawGetUp then addHook(origGetUp, "getupvalue", rawGetUp, realGetUp, dbg, "getupvalue", true) end
	if rawSetUp then addHook(origSetUp, "setupvalue", rawSetUp, realSetUp, dbg, "setupvalue", true) end
	if rawGetUps then addHook(origGetUps, "getupvalues", rawGetUps, realGetUps, dbg, "getupvalues", true) end
end

INSTALLERS.env = function()
	if rawGetfenv then addHook(origGetfenv, "getfenv", rawGetfenv, realGetfenv, renv, "getfenv", true) end
	if rawSetfenv then addHook(origSetfenv, "setfenv", rawSetfenv, realSetfenv, renv, "setfenv", true) end
end

INSTALLERS.traceback = function()
	if rawTraceback then
		addHook(origTraceback, "traceback", rawTraceback, realTraceback, dbg, "traceback", true)
	end
end

INSTALLERS.conn = function()
	if origConns then
		addHook(origConns, "getconnections", function(signal)
			local list = (REALS.getconnections or origConns)(signal)
			if type(list) ~= "table" then return list end
			local out = {}
			for i = 1, #list do
				if not Nullify.connections[list[i]] then out[#out + 1] = list[i] end
			end
			return out
		end, realConns)
	end
	if origGc then
		addHook(origGc, "getgc", function(includeTables)
			local list = (REALS.getgc or origGc)(includeTables)
			if type(list) ~= "table" then return list end
			local out = {}
			for i = 1, #list do
				if not Nullify.closures[list[i]] then out[#out + 1] = list[i] end
			end
			return out
		end, realGc)
	end
end

INSTALLERS.http = function()
	local seen = {}
	local function hookHttp(fn, key)
		if not fn or seen[fn] then return end
		seen[fn] = true
		addHook(fn, key, function(url, ...)
			if blocked(url) then
				Nullify.detect("block", tostring(url))
				return CONFIG.blockReturn
			end
			local hit = matches(url)
			if hit then Nullify.detect("http", hit .. " -> " .. tostring(url)) end
			return fn(url, ...)
		end, function() return fn end)
	end
	hookHttp(member(HttpService, "HttpGet"), "http:svc")
	hookHttp(member(HttpService, "HttpGetAsync"), "http:svcasync")
	hookHttp(member(Game, "HttpGet"), "http:game")
end

INSTALLERS.require = function()
	if not origRequire then return end
	addHook(origRequire, "require", function(target)
		local label
		if type(target) == "number" then label = "asset:" .. tostring(target)
		elseif typeof(target) == "Instance" then label = target:GetFullName() end
		local result = realRequire()(target)
		if label and type(result) == "table" then
			local hits = {}
			for _, k in ipairs({ "Init", "Start", "Run", "AntiCheat", "Detector", "Enable" }) do
				if result[k] ~= nil then hits[#hits + 1] = k end
			end
			if #hits > 0 then
				Nullify.detect("module", label .. " exposes " .. table.concat(hits, ","))
			end
		end
		return result
	end, realRequire)
end

function Nullify.enabled(key)
	if key == "debug" then return CONFIG.cloakDebug end
	if key == "env" then return CONFIG.cloakEnvironments end
	if key == "conn" then return CONFIG.cloakConnections end
	if key == "http" then return CONFIG.watchHttp end
	if key == "require" then return CONFIG.watchRequire end
	if key == "namecall" then return CONFIG.namecall end
	if key == "traceback" then return CONFIG.cloakTraceback end
	return CONFIG.capture
end

local function runInstaller(key)
	local fn = INSTALLERS[key]
	if not fn then return false end
	local t0 = os.clock()
	local ok, err = pcall(fn)
	local ms = (os.clock() - t0) * 1000
	Nullify.installCost[key] = (Nullify.installCost[key] or 0) + ms
	if not ok then
		fail("installer." .. key, err)
		return false
	end
	if ms > 120 then tl("slow", ("install %s %.0fms"):format(key, ms)) end
	return true
end

function Nullify.trial(stepDelay)
	if writefile then pcall(writefile, TRIAL_FILE, "") end
	note("trial start")
	task.spawn(function()
		for _, key in ipairs(ORDER) do
			if not Nullify.live[key] then
				note(("%s %s"):format(key, runInstaller(key) and "ok" or "FAIL"))
				task.wait(stepDelay or 4)
			end
		end
		note("trial complete")
	end)
end

-- install -------------------------------------------------------
local STEPS = {}
local function step(fn) STEPS[#STEPS + 1] = fn end

if CONFIG.cleanGlobals then
	step(function()
		scrubAll()
		task.delay(CONFIG.rescanDelay, function()
			if CONFIG.cleanGlobals then scrubAll() end
		end)
	end)
end

local limit = CONFIG.isolate and math.min(Nullify.isolateStep, #ORDER) or #ORDER
for i = 1, limit do
	local key = ORDER[i]
	if Nullify.enabled(key) then step(function() runInstaller(key) end) end
end

if CONFIG.compat == "strict" then
	step(function() Nullify.strict() end)
end

Nullify.installed = true

task.spawn(function()
	for i = 1, #STEPS do
		local ok, err = pcall(STEPS[i])
		if not ok then fail("step." .. i, err) end
		if CONFIG.deferInstall then task.wait(CONFIG.stepDelay) end
	end
	Nullify.ready = true
	Nullify.mark()
	log("armed v%s profile=%s steps=%d", NUL_VERSION, CONFIG.profile, #STEPS)
end)

-- watchdog ------------------------------------------------------
local prevBeat = os.clock()
track(RunService.Heartbeat:Connect(function()
	local now = os.clock()
	local delta = now - prevBeat
	prevBeat = now
	if delta > 0.08 then
		Nullify.lag[#Nullify.lag + 1] = { t = now, ms = delta * 1000 }
		tl("stall", ("%.0fms"):format(delta * 1000))
		if #Nullify.lag > LAG_MAX then table.remove(Nullify.lag, 1) end
	end

	for i = 1, #HOOKS do
		local rec = HOOKS[i]
		if rec.field and rec.tbl and rec.tbl[rec.field] ~= rec.wrapped then
			if writable(rec.tbl) then
				local ok, err = pcall(function() rec.tbl[rec.field] = rec.wrapped end)
				rec.field = ok
				if not ok then fail("field." .. rec.key, err) end
			end
		end
	end
	if MT then
		if MT.mt.__index ~= MT.index or MT.mt.__namecall ~= MT.namecall then
			pcall(setreadonly, MT.mt, false)
			MT.mt.__index = MT.index
			MT.mt.__namecall = MT.namecall
		end
	end
end))

task.spawn(function()
	local alive = 0
	while Nullify.installed do
		pcall(applyLocks)
		pcall(Nullify.mark)
		alive = alive + 5
		if alive % 60 == 0 then pcall(bumpIsolate) end
		task.wait(5)
	end
end)

for _, pattern in ipairs(CONFIG.watchPatterns) do
	pcall(Nullify.watchScript, pattern)
end

function Nullify.uninstall()
	Nullify.installed = false
	Nullify.restoreAll()
	for conn in pairs(Nullify.connections) do
		pcall(function() conn:Disconnect() end)
	end
	Nullify.connections = {}
	log("uninstalled")
end

return Nullify

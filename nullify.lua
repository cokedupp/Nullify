--!nocheck
--[[================================================================
    Nullify  ·  v1.8  ·  core

    Profiles
      clean     no hooks at all. globals + identity + locks only
      standard  clean + debug/env/connection cloaks + module watch
      full      standard + Kill blocker + newindex guard

    Modules
      0. teardown    remove a previous instance, fully
      1. profile     apply a preset, explicit config still wins
      2. selftest    report primitives, degrade
      3. identity    default 2
      4. globals     scrub _G and shared once, rescan once at 5s
      5. debug       total pcall'd spoofs, never throws
      6. env         same for getfenv / setfenv
      7. conn/gc     hide our closures and connections
      8. metatable   optional __index / __namecall restore
      9. module      HttpGet / require fingerprints + blocklist
     10. census      enumerate detector scripts
     11. kill/mute   disable a detector, cut its connections
     12. strict      Kill blocker (Kill key only), newindex guard
     13. gui         gethui + protectgui, elevates briefly
     14. locks       respawn-safe, yieldable
     15. diagnostics dump, globalDiff, failures
     16. watchdog    re-arm fields only
================================================================]]

local NUL_VERSION = "1.8"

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

local hookfn = pick(hookfunction, replaceclosure, hookfunc, detour_function)
local newcc  = pick(newcclosure) or function(f) return f end
local genv   = pick(getgenv) and getgenv() or _G
local renv   = pick(getrenv) and getrenv() or getfenv(0)
local setid  = pick(setthreadidentity, set_thread_identity)
local getid  = pick(getthreadidentity, get_thread_identity)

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
	watchHttp         = true,
	watchRequire      = true,
	newindexGuard     = false,
	metatableGuard    = false,
	useBlocklist      = false,
	blockUrls         = {},
	blockReturn       = "{}",
	compat            = "",
	rescanDelay       = 5,
	lockInterval      = 0.25,
	verbose           = true,
	reportOnDetect    = false,
	watchPatterns     = {},
}

local PROFILES = {
	clean = {
		cloakDebug = false, cloakEnvironments = false, cloakConnections = false,
		watchHttp = false, watchRequire = false, compat = "",
		newindexGuard = false, metatableGuard = false,
	},
	standard = {
		cloakDebug = true, cloakEnvironments = true, cloakConnections = true,
		watchHttp = true, watchRequire = true, compat = "",
		newindexGuard = false, metatableGuard = false,
	},
	full = {
		cloakDebug = true, cloakEnvironments = true, cloakConnections = true,
		watchHttp = true, watchRequire = true, compat = "strict",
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

-- registry ------------------------------------------------------
local Nullify = {}
genv.Nullify = Nullify
Nullify.version     = NUL_VERSION
Nullify.hooks       = {}
Nullify.restore     = {}
Nullify.closures    = {}
Nullify.connections = {}
Nullify.locks       = {}
Nullify.detections  = {}
Nullify.failures    = {}
Nullify.killed      = {}
Nullify.installed   = false

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local SEEN_FAIL = {}
local function fail(where, err)
	local key = tostring(where)
	Nullify.failures[#Nullify.failures + 1] = key .. ": " .. tostring(err)
	if not SEEN_FAIL[key] then
		SEEN_FAIL[key] = true
		log("fail %s: %s", key, tostring(err))
	end
end

local function makeHook(original, replacement)
	if not original or not hookfn then return nil end
	local wrapped = newcc(replacement)
	Nullify.hooks[wrapped] = original
	Nullify.closures[wrapped] = true
	local ok, ret = pcall(hookfn, original, wrapped)
	if not ok then
		Nullify.hooks[wrapped] = nil
		fail("hook", ret)
		return nil
	end
	Nullify.restore[original] = ret or original
	return wrapped
end

local function track(conn)
	Nullify.connections[conn] = true
	return conn
end

-- 1. profile ----------------------------------------------------
CONFIG.profile = BOOT.profile or CONFIG.profile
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
end

merge(BOOT)

if isfile and readfile and isfile("nullify_config.json") then
	local ok, body = pcall(readfile, "nullify_config.json")
	if ok and body then
		local ok2, decoded = pcall(HttpService.JSONDecode, HttpService, body)
		if ok2 then merge(decoded) end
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
			detections = Nullify.detections,
			failures = Nullify.failures,
		}),
	})
end

function Nullify.detect(kind, detail)
	Nullify.detections[#Nullify.detections + 1] = {
		t = os.clock(),
		kind = tostring(kind),
		detail = tostring(detail),
	}
	log("detect [%s] %s", kind, detail)
	if CONFIG.reportOnDetect then task.spawn(Nullify.report) end
end

-- 2. selftest ---------------------------------------------------
local PRIMITIVES = {
	"hookfunction", "replaceclosure", "hookfunc", "newcclosure", "getrenv",
	"getgenv", "setthreadidentity", "getconnections", "gethui", "getinstances",
	"getnilinstances", "request", "httpget", "setreadonly", "getgc", "protectgui",
}

local OPTIONAL = { protectgui = true, setreadonly = true }

function Nullify.selftest()
	local report = {}
	for _, name in ipairs(PRIMITIVES) do
		local ok = false
		if name == "setthreadidentity" then ok = setid ~= nil
		elseif name == "gethui" then ok = pick(gethui, get_hidden_gui) ~= nil
		elseif name == "request" then ok = pick(request, http_request) ~= nil
		elseif name == "protectgui" then ok = pick(protectgui, syn and syn.protect_gui) ~= nil
		elseif name == "httpget" then ok = member(HttpService, "HttpGet") ~= nil or member(Game, "HttpGet") ~= nil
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
	log("profile=%s selftest: %s", CONFIG.profile, table.concat(report, " "))
	return report
end

Nullify.selftest()

-- 3. identity ---------------------------------------------------
if CONFIG.identity and setid then
	pcall(setid, CONFIG.identity)
end

-- 4. globals ----------------------------------------------------
-- only _G and shared. the global env itself is left alone so
-- require / loadstring / debug stay where the game expects them.
local DENY = {
	"getgenv", "getrenv", "getreg", "getgc", "getinstances", "getnilinstances",
	"getloadedmodules", "getrawmetatable", "setreadonly", "isreadonly",
	"make_writeable", "hookfunction", "replaceclosure", "hookfunc",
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

if CONFIG.cleanGlobals then
	scrubAll()
	task.delay(CONFIG.rescanDelay, function()
		if CONFIG.cleanGlobals then scrubAll() end
	end)
end

-- 5. debug cloak ------------------------------------------------
local dbg = renv.debug
local origInfo    = dbg and dbg.info
local origGetinfo = dbg and dbg.getinfo
local origGetUp   = dbg and dbg.getupvalue
local origSetUp   = dbg and dbg.setupvalue
local origGetUps  = dbg and dbg.getupvalues

local spoofInfo, spoofGetinfo, spoofGetUp, spoofSetUp, spoofGetUps

if CONFIG.cloakDebug and origInfo then
	spoofInfo = function(a, b, c)
		if typeof(a) == "thread" then
			local real = Nullify.hooks[b]
			if real then
				local ok, res = pcall(origInfo, a, real, c)
				if ok then return res end
			end
			local ok, res = pcall(origInfo, a, b, c)
			if ok then return res end
			return "[C]"
		end
		local real = Nullify.hooks[a]
		if real then
			local ok, res = pcall(origInfo, real, b)
			if ok then return res end
		end
		local ok, res = pcall(origInfo, a, b)
		if ok then return res end
		return "[C]"
	end

	if origGetinfo then
		spoofGetinfo = function(target, ...)
			if type(target) == "function" then
				local real = Nullify.hooks[target]
				if real then
					local ok, info = pcall(origGetinfo, real, ...)
					if ok and type(info) == "table" then
						info.func = real
						return info
					end
				end
			end
			local ok, info = pcall(origGetinfo, target, ...)
			if ok then return info end
			return nil
		end
	end

	spoofGetUp = function(f, i)
		local ok, res = pcall(origGetUp, Nullify.hooks[f] or f, i)
		if ok then return res end
		return nil
	end

	spoofSetUp = function(f, i, v)
		local ok, res = pcall(origSetUp, Nullify.hooks[f] or f, i, v)
		if ok then return res end
		return nil
	end

	if origGetUps then
		spoofGetUps = function(f)
			local ok, res = pcall(origGetUps, Nullify.hooks[f] or f)
			if ok then return res end
			return nil
		end
	end
end

-- 6. env cloak --------------------------------------------------
local origGetfenv = renv.getfenv
local origSetfenv = renv.setfenv
local spoofGetfenv, spoofSetfenv

if CONFIG.cloakEnvironments and origGetfenv then
	spoofGetfenv = function(f)
		if type(f) == "function" then
			local real = Nullify.hooks[f]
			if real then
				local ok, res = pcall(origGetfenv, real)
				if ok then return res end
			end
		end
		local ok, res = pcall(origGetfenv, f)
		if ok then return res end
		return nil
	end
	if origSetfenv then
		spoofSetfenv = function(f, t)
			if type(f) == "function" then f = Nullify.hooks[f] or f end
			local ok, res = pcall(origSetfenv, f, t)
			if ok then return res end
			return nil
		end
	end
end

-- 7. connection / gc cloak --------------------------------------
if CONFIG.cloakConnections and getconnections then
	local origGetConnections = getconnections
	makeHook(origGetConnections, function(signal)
		local list = origGetConnections(signal)
		local out = {}
		for i = 1, #list do
			if not Nullify.connections[list[i]] then out[#out + 1] = list[i] end
		end
		return out
	end)
	if getgc then
		local origGetGc = getgc
		makeHook(origGetGc, function(includeTables)
			local list = origGetGc(includeTables)
			local out = {}
			for i = 1, #list do
				if not Nullify.closures[list[i]] then out[#out + 1] = list[i] end
			end
			return out
		end)
	end
end

-- 8. metatable guard --------------------------------------------
local MT
if CONFIG.metatableGuard and getrawmetatable then
	local ok, mt = pcall(getrawmetatable, Game)
	if ok and type(mt) == "table" then
		MT = { mt = mt, index = mt.__index, namecall = mt.__namecall }
	end
end

-- 9. module watch -----------------------------------------------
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

if CONFIG.watchHttp then
	local seen = {}
	local function hookHttp(fn)
		if not fn or seen[fn] then return end
		seen[fn] = true
		makeHook(fn, function(url, ...)
			if blocked(url) then
				Nullify.detect("block", tostring(url))
				return CONFIG.blockReturn
			end
			local hit = matches(url)
			if hit then Nullify.detect("http", hit .. " -> " .. tostring(url)) end
			return fn(url, ...)
		end)
	end
	hookHttp(member(HttpService, "HttpGet"))
	hookHttp(member(HttpService, "HttpGetAsync"))
	hookHttp(member(Game, "HttpGet"))
end

if CONFIG.watchRequire and renv.require then
	local origRequire = renv.require
	makeHook(origRequire, function(target)
		local label
		if type(target) == "number" then label = "asset:" .. tostring(target)
		elseif typeof(target) == "Instance" then label = target:GetFullName() end
		local result = origRequire(target)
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
	end)
end

-- 10. census ----------------------------------------------------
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

function Nullify.census(includeNil)
	local out = {}
	local pool = {}
	local ok, all = pcall(getinstances)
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
				out[#out + 1] = { instance = inst, hit = hit, path = okp and path or inst.Name }
			end
		end
	end
	return out
end

-- 11. kill / mute -----------------------------------------------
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
	if typeof(inst) ~= "Instance" or not getconnections then return 0 end
	local n = 0
	for _, name in ipairs(MUTE_SIGNALS) do
		local ok, sig = pcall(signalFor, name)
		if ok and sig then
			local okc, conns = pcall(getconnections, sig)
			if okc then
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

-- 12. strict ----------------------------------------------------
-- a kick wrapper is a table with Kill + Kick. nothing else is
-- touched unless killFilter is off.
function Nullify.blockKill()
	if not getgc then return 0 end
	local seen, n = {}, 0
	local ok, pool = pcall(getgc, true)
	if not ok or type(pool) ~= "table" then return 0 end
	for _, v in ipairs(pool) do
		if type(v) == "table" then
			local kill = rawget(v, "Kill")
			if type(kill) == "function" and not seen[kill] then
				local specific = false
				if CONFIG.killFilter then
					if type(rawget(v, "Kick")) == "function" then
						specific = true
					elseif origInfo then
						local oks, src = pcall(origInfo, kill, "s")
						if oks and type(src) == "string" then
							local s = string.lower(src)
							specific = string.find(s, "anti", 1, true)
								or string.find(s, "cheat", 1, true)
								or string.find(s, "detect", 1, true)
						end
					end
				else
					specific = true
				end
				if specific then
					seen[kill] = true
					if makeHook(kill, function() end) then n = n + 1 end
				end
			end
		end
	end
	return n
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
	local w = makeHook(orig, function(t, k, v) return orig(t, k, v) end)
	if w and wasReadonly ~= nil then pcall(setreadonly, mt, wasReadonly) end
	return w ~= nil
end

function Nullify.strict()
	if setid then pcall(setid, 2) end
	local n = Nullify.blockKill()
	if CONFIG.newindexGuard then Nullify.guardNewIndex() end
	Nullify.detect("compat", "strict, blocked " .. n .. " Kill methods")
end

-- 13. gui cloak -------------------------------------------------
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

-- 14. locks -----------------------------------------------------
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
					if inst.Value ~= spec.value then inst.Value = spec.value end
				end)
			end
		elseif spec.inst and spec.inst.Parent then
			for prop, value in pairs(spec.props) do
				pcall(function()
					if spec.inst[prop] ~= value then spec.inst[prop] = value end
				end)
			end
		end
	end
end

track(LocalPlayer.CharacterAdded:Connect(function()
	task.wait(0.5)
	pcall(applyLocks)
end))

-- 15. diagnostics ------------------------------------------------
function Nullify.guard(name, fn)
	return function(...)
		local ok, res = pcall(fn, ...)
		if not ok then fail(tostring(name), res) end
		return res
	end
end

function Nullify.dump()
	local out = {
		"Nullify " .. NUL_VERSION .. " profile=" .. CONFIG.profile,
		"executor: " .. tostring(pick(identifyexecutor) and identifyexecutor() or "?"),
		"identity: " .. tostring(getid and getid() or "?"),
		"place: " .. tostring(game.PlaceId) .. " job: " .. tostring(game.JobId),
		"hooks: " .. tostring(count(Nullify.hooks)),
		"detections: " .. tostring(#Nullify.detections),
		"failures: " .. tostring(#Nullify.failures),
	}
	for _, f in ipairs(Nullify.failures) do table.insert(out, "  ! " .. f) end
	local diff = Nullify.globalDiff()
	table.insert(out, "globals added since boot: " .. tostring(#diff))
	for _, k in ipairs(diff) do
		table.insert(out, "  " .. k .. (DENY_SET[(k:gsub("^%a+%.", ""))] and "  [executor]" or ""))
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

-- install debug/env hooks ---------------------------------------
local guard = {}

local function install(tbl, field, original, spoof)
	if not original or not spoof then return end
	local w = makeHook(original, spoof)
	if not w then return end
	guard[tbl] = guard[tbl] or {}
	local rec = { hook = w, prev = member(tbl, field), field = false }
	guard[tbl][field] = rec
	if writable(tbl) then
		local ok, err = pcall(function() tbl[field] = w end)
		rec.field = ok
		if not ok then fail("field." .. field, err) end
	end
	if not rec.field then
		log("field %s locked, hook only", field)
	end
end

install(dbg, "info", origInfo, spoofInfo)
install(dbg, "getinfo", origGetinfo, spoofGetinfo)
install(dbg, "getupvalue", origGetUp, spoofGetUp)
install(dbg, "setupvalue", origSetUp, spoofSetUp)
install(dbg, "getupvalues", origGetUps, spoofGetUps)
install(renv, "getfenv", origGetfenv, spoofGetfenv)
install(renv, "setfenv", origSetfenv, spoofSetfenv)

if CONFIG.compat == "strict" then
	Nullify.strict()
end

-- 16. watchdog ---------------------------------------------------
Nullify.installed = true

track(RunService.Heartbeat:Connect(function()
	pcall(function()
		for tbl, fields in pairs(guard) do
			if writable(tbl) then
				for field, rec in pairs(fields) do
					if tbl[field] ~= rec.hook then
						local ok, err = pcall(function() tbl[field] = rec.hook end)
						rec.field = ok
						if not ok then fail("field." .. field, err) end
					end
				end
			end
		end
		if MT then
			pcall(setreadonly, MT.mt, false)
			if MT.mt.__index ~= MT.index then MT.mt.__index = MT.index end
			if MT.mt.__namecall ~= MT.namecall then MT.mt.__namecall = MT.namecall end
		end
	end)
end))

task.spawn(function()
	while Nullify.installed do
		pcall(applyLocks)
		task.wait(CONFIG.lockInterval)
	end
end)

for _, pattern in ipairs(CONFIG.watchPatterns) do
	pcall(Nullify.watchScript, pattern)
end

function Nullify.uninstall()
	Nullify.installed = false
	for tbl, fields in pairs(guard) do
		pcall(setreadonly, tbl, false)
		for field, rec in pairs(fields) do
			if rec.prev then pcall(function() tbl[field] = rec.prev end) end
		end
	end
	for conn in pairs(Nullify.connections) do
		pcall(function() conn:Disconnect() end)
	end
	Nullify.connections = {}
	for original, restorer in pairs(Nullify.restore) do
		pcall(hookfn, original, restorer)
	end
	log("uninstalled")
end

log("armed v%s profile=%s", NUL_VERSION, CONFIG.profile)
return Nullify

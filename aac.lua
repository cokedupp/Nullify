--!nocheck
--[[================================================================
    nullify  ·  v1.0  ·  payload
    see loader for transports, integrity, config plumbing
================================================================]]

local BOOT = getgenv and (getgenv().AAC_BOOT or {}) or {}
AAC_VERSION = "1.1"

local function pick(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v ~= nil then return v end
	end
end

local hookfn = pick(hookfunction, replaceclosure, hookfunc, detour_function)
local newcc  = pick(newcclosure) or function(f) return f end
local genv   = pick(getgenv) and getgenv() or _G
local renv   = pick(getrenv) and getrenv() or getfenv(0)

local CONFIG = {
	identity          = true,
	cleanGlobals      = true,
	cloakDebug        = true,
	cloakEnvironments = true,
	cloakConnections  = true,
	watchHttp         = true,
	watchRequire      = true,
	hardenMetatables  = true,
	lockInterval      = 0.25,
	watchInterval     = 0.5,
	verbose           = true,
	reportOnDetect    = false,
}

local function log(fmt, ...)
	if CONFIG.verbose then
		warn("[AAC] " .. string.format(fmt, ...))
	end
end

local Game        = pick(cloneref) and cloneref(game) or game
local Players     = Game:GetService("Players")
local RunService  = Game:GetService("RunService")
local HttpService = Game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer

-- registry ------------------------------------------------------
local AAC = genv.AAC or {}
genv.AAC = AAC
AAC.version     = AAC_VERSION
AAC.hooks       = AAC.hooks or {}
AAC.restore     = AAC.restore or {}
AAC.closures    = AAC.closures or {}
AAC.connections = AAC.connections or {}
AAC.locks       = AAC.locks or {}
AAC.detections  = AAC.detections or {}
AAC.installed   = false

local function makeHook(original, replacement)
	if not original or not hookfn then return nil end
	local wrapped = newcc(replacement)
	AAC.hooks[wrapped] = original
	AAC.closures[wrapped] = true
	local ok, ret = pcall(hookfn, original, wrapped)
	if not ok then
		AAC.hooks[wrapped] = nil
		return nil
	end
	AAC.restore[original] = ret or original
	return wrapped
end

local function track(conn)
	AAC.connections[conn] = true
	return conn
end

-- detection sink ------------------------------------------------
function AAC.report()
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
			version = AAC_VERSION,
			detections = AAC.detections,
		}),
	})
end

function AAC.detect(kind, detail)
	AAC.detections[#AAC.detections + 1] = {
		t = os.clock(),
		kind = tostring(kind),
		detail = tostring(detail),
	}
	log("detect [%s] %s", kind, detail)
	if CONFIG.reportOnDetect then
		task.spawn(AAC.report)
	end
end

-- remote config ------------------------------------------------
if BOOT.configUrl and BOOT.configUrl ~= "" then
	task.spawn(function()
		local req = pick(request, http_request, syn and syn.request)
		local body
		if req then
			local ok, res = pcall(req, { Url = BOOT.configUrl, Method = "GET" })
			if ok and type(res) == "table" and res.StatusCode == 200 then
				body = res.Body
			end
		end
		if not body then
			local ok, b = pcall(game.HttpGet, game, BOOT.configUrl)
			if ok then body = b end
		end
		if not body then return end
		local ok, decoded = pcall(HttpService.JSONDecode, HttpService, body)
		if not ok or type(decoded) ~= "table" then return end
		for k, v in pairs(decoded) do
			if CONFIG[k] ~= nil then CONFIG[k] = v end
		end
		if type(decoded.locks) == "table" then
			for _, spec in ipairs(decoded.locks) do
				AAC.locks[#AAC.locks + 1] = spec
			end
		end
		log("remote config applied")
	end)
end

-- 0. self-test --------------------------------------------------
function AAC.selftest()
	local report = {}
	local function check(name, ok)
		report[#report + 1] = name .. "=" .. (ok and "ok" or "MISSING")
		if not ok then
			log("degraded: %s", name)
		end
	end
	check("hookfunction", hookfn ~= nil)
	check("newcclosure", pick(newcclosure) ~= nil)
	check("getrenv", pick(getrenv) ~= nil)
	check("getgenv", pick(getgenv) ~= nil)
	check("setthreadidentity", pick(setthreadidentity, set_thread_identity) ~= nil)
	check("getconnections", getconnections ~= nil)
	check("gethui", pick(gethui, get_hidden_gui) ~= nil)
	check("request", pick(request, http_request) ~= nil)
	if not pick(getrenv) then
		CONFIG.cloakDebug = false
		CONFIG.cloakEnvironments = false
	end
	if not hookfn then
		CONFIG.cloakDebug = false
		CONFIG.cloakEnvironments = false
		CONFIG.cloakConnections = false
	end
	log("selftest: %s", table.concat(report, " "))
	return report
end

AAC.selftest()

-- 1. identity ---------------------------------------------------
if CONFIG.identity then
	local setid = pick(setthreadidentity, set_thread_identity)
	if setid then
		pcall(setid, 8)
	end
end

-- 2. global scrubbing -------------------------------------------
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
	"keypress", "keyrelease", "isrbxactive", "getwindow", "AAC", "AAC_BOOT",
}

local function scrub(tbl)
	if type(tbl) ~= "table" then return end
	for i = 1, #DENY do
		local k = DENY[i]
		if rawget(tbl, k) ~= nil then
			tbl[k] = nil
		end
	end
end

local function scrubAll()
	pcall(function()
		scrub(renv._G)
		scrub(renv.shared)
		scrub(renv)
	end)
end

if CONFIG.cleanGlobals then scrubAll() end

-- 3. debug cloak ------------------------------------------------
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
			return origInfo(a, AAC.hooks[b] or b, c)
		end
		return origInfo(AAC.hooks[a] or a, b)
	end
	if origGetinfo then
		spoofGetinfo = function(target, ...)
			if type(target) == "function" then
				local real = AAC.hooks[target]
				if real then
					local info = origGetinfo(real, ...)
					if type(info) == "table" then info.func = real end
					return info
				end
			end
			return origGetinfo(target, ...)
		end
	end
	spoofGetUp = function(f, i) return origGetUp(AAC.hooks[f] or f, i) end
	spoofSetUp = function(f, i, v) return origSetUp(AAC.hooks[f] or f, i, v) end
	if origGetUps then
		spoofGetUps = function(f) return origGetUps(AAC.hooks[f] or f) end
	end
end

-- 4. environment cloak ------------------------------------------
local origGetfenv = renv.getfenv
local origSetfenv = renv.setfenv
local spoofGetfenv, spoofSetfenv

if CONFIG.cloakEnvironments and origGetfenv then
	spoofGetfenv = function(f)
		if type(f) == "function" then
			local real = AAC.hooks[f]
			if real then return origGetfenv(real) end
		end
		return origGetfenv(f)
	end
	if origSetfenv then
		spoofSetfenv = function(f, t)
			if type(f) == "function" then f = AAC.hooks[f] or f end
			return origSetfenv(f, t)
		end
	end
end

-- 5. connection / gc cloak --------------------------------------
if CONFIG.cloakConnections and getconnections then
	local origGetConnections = getconnections
	makeHook(origGetConnections, function(signal)
		local list = origGetConnections(signal)
		local out = {}
		for i = 1, #list do
			if not AAC.connections[list[i]] then
				out[#out + 1] = list[i]
			end
		end
		return out
	end)
	if getgc then
		local origGetGc = getgc
		makeHook(origGetGc, function(includeTables)
			local list = origGetGc(includeTables)
			local out = {}
			for i = 1, #list do
				if not AAC.closures[list[i]] then
					out[#out + 1] = list[i]
				end
			end
			return out
		end)
	end
end

-- 6. module fingerprinting --------------------------------------
local PATTERNS = { "anti", "cheat", "guard", "detect", "secur", "protect", "hyperion", "exploit" }

local function matches(url)
	url = string.lower(tostring(url))
	for i = 1, #PATTERNS do
		if string.find(url, PATTERNS[i], 1, true) then
			return PATTERNS[i]
		end
	end
	return nil
end

if CONFIG.watchHttp and HttpService.HttpGet then
	for _, name in ipairs({ "HttpGet", "HttpGetAsync" }) do
		local fn = HttpService[name]
		if fn then
			makeHook(fn, function(url, ...)
				local hit = matches(url)
				if hit then AAC.detect("http", hit .. " -> " .. tostring(url)) end
				return fn(url, ...)
			end)
		end
	end
end

if CONFIG.watchRequire and renv.require then
	local origRequire = renv.require
	makeHook(origRequire, function(target)
		local label
		if type(target) == "number" then
			label = "asset:" .. tostring(target)
		elseif typeof(target) == "Instance" then
			label = target:GetFullName()
		end
		local result = origRequire(target)
		if label and type(result) == "table" then
			local hits = {}
			for _, k in ipairs({ "Init", "Start", "Run", "AntiCheat", "Detector", "Enable" }) do
				if result[k] ~= nil then hits[#hits + 1] = k end
			end
			if #hits > 0 then
				AAC.detect("module", label .. " exposes " .. table.concat(hits, ","))
			end
		end
		return result
	end)
end

-- 7. gui cloak --------------------------------------------------
function AAC.hide(inst)
	local hui = pick(gethui, get_hidden_gui)
	if hui then
		if not pcall(function() inst.Parent = hui() end) then
			pcall(function() inst.Parent = Game:GetService("CoreGui") end)
		end
	end
	local pg = pick(protectgui, syn and syn.protect_gui)
	if pg then pcall(pg, inst) end
	return inst
end

-- 8. property locks (respawn-safe) ------------------------------
-- local style:
--   AAC.lock("Humanoid.WalkSpeed", 60)
-- remote style (config JSON): locks = [{path="Humanoid.JumpPower", value=120}]

local function resolve(path)
	local node = LocalPlayer.Character
	if not node then return nil end
	for seg in string.gmatch(path, "[^%.]+") do
		node = node[seg]
		if not node then return nil end
	end
	return node
end

function AAC.lock(path, value)
	AAC.locks[#AAC.locks + 1] = { path = path, value = value }
	local inst = resolve(path)
	if inst and inst.Parent then
		pcall(function() inst.Value = value end)
	end
end

local function applyLocks()
	for _, spec in ipairs(AAC.locks) do
		if spec.path then
			local inst = resolve(spec.path)
			if inst and inst.Parent then
				pcall(function()
					if inst.Value ~= spec.value then inst.Value = spec.value end
				end)
			end
		elseif typeof(spec) == "Instance" then
			for prop, value in pairs(spec) do
				pcall(function()
					if spec[prop] ~= value then spec[prop] = value end
				end)
			end
		end
	end
end

track(LocalPlayer.CharacterAdded:Connect(function()
	task.wait(0.5)
	pcall(applyLocks)
	AAC.detect("respawn", "relocked")
end))

-- install debug/env hooks ---------------------------------------
if spoofInfo then makeHook(origInfo, spoofInfo); dbg.info = spoofInfo end
if spoofGetinfo then makeHook(origGetinfo, spoofGetinfo); dbg.getinfo = spoofGetinfo end
if spoofGetUp then makeHook(origGetUp, spoofGetUp); dbg.getupvalue = spoofGetUp end
if spoofSetUp then makeHook(origSetUp, spoofSetUp); dbg.setupvalue = spoofSetUp end
if spoofGetUps then makeHook(origGetUps, spoofGetUps); dbg.getupvalues = spoofGetUps end
if spoofGetfenv then makeHook(origGetfenv, spoofGetfenv); renv.getfenv = spoofGetfenv end
if spoofSetfenv then makeHook(origSetfenv, spoofSetfenv); renv.setfenv = spoofSetfenv end

-- 9. watchdog ---------------------------------------------------
AAC.installed = true

track(RunService.Heartbeat:Connect(function()
	pcall(function()
		if spoofInfo and dbg.info ~= spoofInfo then dbg.info = spoofInfo end
		if spoofGetinfo and dbg.getinfo ~= spoofGetinfo then dbg.getinfo = spoofGetinfo end
		if spoofGetUp and dbg.getupvalue ~= spoofGetUp then dbg.getupvalue = spoofGetUp end
		if spoofGetfenv and renv.getfenv ~= spoofGetfenv then renv.getfenv = spoofGetfenv end
		if CONFIG.cleanGlobals then scrubAll() end
	end)
end))

task.spawn(function()
	while AAC.installed do
		pcall(applyLocks)
		task.wait(CONFIG.lockInterval)
	end
end)

function AAC.uninstall()
	AAC.installed = false
	for original, restorer in pairs(AAC.restore) do
		pcall(hookfn, original, restorer)
	end
	log("uninstalled")
end

log("armed v%s", AAC_VERSION)
return AAC

--!nocheck
-- Nullify loader — integrity pin, disk cache, teleport re-injection
local VERSION    = "2.5"
local RAW        = "https://raw.githubusercontent.com/cokedupp/Nullify/main/nullify.lua"
local MIRROR     = "https://cdn.jsdelivr.net/gh/cokedupp/Nullify@main/nullify.lua"
local CONFIG_URL = ""
local REPORT_URL = ""
local CACHE      = "nullify_cache.lua"
local PIN        = ""

local function pick(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v ~= nil then return v end
	end
end

local genv = pick(getgenv) and getgenv() or _G
local req = pick(request, http_request, syn and syn.request)

local function fetch(url)
	if not url or url == "" then return nil end
	if req then
		local ok, res = pcall(req, {
			Url = url,
			Method = "GET",
			Headers = { ["User-Agent"] = "Nullify/" .. VERSION },
		})
		if ok and type(res) == "table" and res.StatusCode == 200 and res.Body then
			return res.Body
		end
	end
	local get = nil
	do
		local ok, v = pcall(function() return game.HttpGet end)
		if ok then get = v end
	end
	if get then
		local ok, body = pcall(get, game, url)
		if ok and type(body) == "string" and #body > 0 then return body end
	end
	return nil
end

local function djb2(s)
	local h = 5381
	for i = 1, #s do h = (h * 33 + string.byte(s, i)) % 4294967296 end
	return string.format("%08x", h)
end

local source = fetch(RAW) or fetch(MIRROR)

if not source then
	if isfile and readfile and isfile(CACHE) then
		source = readfile(CACHE)
		warn("[NUL] network down, using cached payload")
	else
		error("[NUL] payload unreachable and no cache", 0)
	end
end

local hash = djb2(source)

-- printed with warn AND written to disk, because executors hide print
warn("[NUL] payload hash " .. hash)
if writefile then
	pcall(writefile, "nullify_hash.txt", hash .. "  v" .. VERSION .. "\n")
end

if PIN ~= "" and hash ~= PIN then
	error(("[NUL] integrity mismatch %s ~= %s"):format(hash, PIN), 0)
end
if writefile then pcall(writefile, CACHE, source) end

local boot = genv.NULLIFY_BOOT or {}
boot.version, boot.hash, boot.configUrl, boot.reportUrl, boot.raw = VERSION, hash, CONFIG_URL, REPORT_URL, RAW
genv.NULLIFY_BOOT = boot

local qot = pick(queue_on_teleport, syn and syn.queue_on_teleport)
if qot then pcall(qot, ('loadstring(game:HttpGet("%s"))()'):format(RAW)) end

local chunk, err = loadstring(source, "=nullify:" .. VERSION)
if not chunk then error("[NUL] compile failed: " .. tostring(err), 0) end

local sandbox = setmetatable({}, { __index = getfenv() })
setfenv(chunk, sandbox)

local ok, runErr = pcall(chunk)
if not ok then error("[NUL] runtime error: " .. tostring(runErr), 0) end

warn(("[NUL] v%s armed (%s)"):format(VERSION, hash))

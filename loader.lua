--===============================================================
--  Nullify loader - mirror chain, hash, pin
--===============================================================

local REPO   = "cokedupp/Nullify"
local BRANCH = "main"
local FILE   = "nullify.lua"
local PIN    = ""            -- "" = just print the hash, paste 8 chars to enforce
local TRIES  = 3
local MINLEN = 4000

local BOOTCFG = getgenv().NULLIFY_BOOT
if type(BOOTCFG) ~= "table" then BOOTCFG = {} end

-- ---------- mirrors ----------------------------------------------
local DEFAULT = {
  "https://raw.githubusercontent.com/%s/%s/" .. FILE,
  "https://cdn.jsdelivr.net/gh/%s@%s/" .. FILE,
  "https://cdn.statically.io/gh/%s/%s/" .. FILE,
  "https://raw.githack.com/%s/%s/raw/" .. FILE,
  "https://gitcdn.link/repo/%s/%s/raw/" .. FILE,
  "https://raw.gitmirror.com/%s/%s/" .. FILE,
  "https://ghproxy.net/https://raw.githubusercontent.com/%s/%s/" .. FILE,
}

local function hostOf(u)
  local h = u:match("^https?://([^/]+)")
  return h or u
end

local MIRRORS = {}
local forced = BOOTCFG.mirrors or getgenv().NULLIFY_MIRROR
if type(forced) == "string" and #forced > 8 then
  MIRRORS[1] = forced
elseif type(forced) == "table" then
  for i, u in next, forced do
    if type(u) == "string" then MIRRORS[#MIRRORS + 1] = u end
  end
else
  for _, tpl in next, DEFAULT do
    MIRRORS[#MIRRORS + 1] = tpl:format(REPO, BRANCH)
  end
end

-- ---------- hash -------------------------------------------------
local function djb2(s)
  local h = 5381
  for i = 1, #s do
    h = (h * 33 + s:byte(i)) % 4294967296
  end
  return string.format("%08x", h)
end

-- ---------- http -------------------------------------------------
local METHODS = {
  function(u) return game:HttpGet(u, true) end,
  function(u) return game.HttpGet(game, u, true) end,
  function(u) return game:GetService("HttpService"):HttpGet(u) end,
}

local function valid(s)
  if type(s) ~= "string" or #s < MINLEN then return false end
  if s:find("<!DOCTYPE", 1, true) or s:find("<html", 1, true) then return false end
  return (s:find("Nullify v", 1, true) ~= nil) or (s:find("local VERSION", 1, true) ~= nil)
end

local function pull(url)
  for attempt = 1, TRIES do
    for _, m in next, METHODS do
      local ok, r = pcall(m, url)
      if ok and valid(r) then return r end
    end
    if attempt < TRIES then task.wait(0.35) end
  end
  return nil
end

-- ---------- banner -----------------------------------------------
print("==============================================")
print("  Nullify loader")
print("  hash of payload below - copy 8 chars into PIN")
print("  mirrors: " .. #MIRRORS)
print("==============================================")

-- ---------- race -------------------------------------------------
local src, used
local report = {}

for _, url in next, MIRRORS do
  local t = os.clock()
  local body = pull(url)
  local ms = math.floor((os.clock() - t) * 1000)
  if body then
    src = body
    used = url
    report[#report + 1] = ("  ok    %-28s %6dms %7db"):format(hostOf(url), ms, #body)
    break
  else
    report[#report + 1] = ("  fail  %-28s %6dms"):format(hostOf(url), ms)
  end
end

print("[NUL] mirror results:")
for _, line in next, report do print(line) end

if not src then
  print("[NUL] ALL MIRRORS FAILED - check the repo name or your connection")
  print("[NUL] loader returns: FETCH_FAILED")
  return "FETCH_FAILED"
end

print("[NUL] source: " .. hostOf(used))
getgenv().NULLIFY_MIRROR = used

-- ---------- hash -------------------------------------------------
local hash = djb2(src)

print("[NUL] HASH = " .. hash)
pcall(function() warn("[NUL] HASH = " .. hash) end)
pcall(function() getgenv().NULLIFY_HASH = hash end)
pcall(function() writefile("nullify_hash.txt", hash) end)
pcall(function()
  if not isfolder("Nullify") then makefolder("Nullify") end
  writefile("Nullify/hash.txt", hash)
end)

if PIN ~= "" and PIN ~= "00000000" and hash ~= PIN then
  print("[NUL] PIN MISMATCH  expected=" .. PIN .. "  got=" .. hash)
  print("[NUL] loader returns: " .. hash)
  return hash
end

-- ---------- run --------------------------------------------------
local chunk, cerr = loadstring(src, "=nullify")
if not chunk then
  print("[NUL] COMPILE FAILED: " .. tostring(cerr))
  print("[NUL] loader returns: " .. hash)
  return hash
end

local ok, err = pcall(chunk)
if not ok then
  print("[NUL] PAYLOAD ERROR: " .. tostring(err))
end

print("[NUL] loader returns: " .. hash)
return hash

--===============================================================
--  Nullify loader
--===============================================================

local REPO  = "https://raw.githubusercontent.com/cokedupp/Nullify/main"
local PIN   = ""            -- leave "" to just print the hash, paste the 8 chars to enforce
local PAY   = REPO .. "/nullify.lua"

-- ---------- hash -------------------------------------------------
local function djb2(s)
  local h = 5381
  for i = 1, #s do
    h = (h * 33 + s:byte(i)) % 4294967296
  end
  return string.format("%08x", h)
end

local function fetch(url)
  local tries = {
    function() return game:HttpGet(url, true) end,
    function() return game.HttpGet(game, url, true) end,
    function() return game:GetService("HttpService"):HttpGet(url) end,
  }
  for _, fn in next, tries do
    local ok, r = pcall(fn)
    if ok and type(r) == "string" and #r > 0 then return r end
  end
  return nil
end

-- ---------- banner -----------------------------------------------
print("==============================================")
print("  Nullify loader")
print("  hash of payload below - copy 8 chars into PIN")
print("==============================================")

local src = fetch(PAY)
if not src or #src < 200 then
  print("[NUL] FETCH FAILED - repo unreachable or 404")
  print("[NUL] loader returns: FETCH_FAILED")
  return "FETCH_FAILED"
end

local hash = djb2(src)

-- emission path 1..5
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

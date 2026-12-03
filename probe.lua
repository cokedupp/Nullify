--!nocheck
-- Nullify probe — read-only recon. Hooks nothing.
local PATTERNS = { "anti", "cheat", "guard", "detect", "secur", "protect", "hyperion", "monitor", "sanity" }
local SIGNALS = { "Heartbeat", "Stepped", "RenderStepped", "PreRender", "CharacterAdded", "DescendantAdded", "ChildAdded", "PlayerAdded" }
local LIMIT = 40

local function member(inst, name)
	if not inst then return nil end
	local ok, v = pcall(function() return inst[name] end)
	if ok then return v end
	return nil
end

local function suspect(name)
	if type(name) ~= "string" or name == "" then return nil end
	local n = string.lower(name)
	for i = 1, #PATTERNS do
		if string.find(n, PATTERNS[i], 1, true) then return PATTERNS[i] end
	end
	return nil
end

local out = {}
local function line(s) out[#out + 1] = s end

line("Nullify probe")
line("executor: " .. tostring(identifyexecutor and identifyexecutor() or "?"))
line("identity: " .. tostring(getthreadidentity and getthreadidentity() or "?"))
line("place: " .. tostring(game.PlaceId) .. " job: " .. tostring(game.JobId))
line("")

local pool = {}
if getinstances then
	local ok, all = pcall(getinstances)
	if ok then for i = 1, #all do pool[#pool + 1] = all[i] end end
end
if getnilinstances then
	local ok, nilly = pcall(getnilinstances)
	if ok then for i = 1, #nilly do pool[#pool + 1] = nilly[i] end end
end

line("scripts: " .. #pool .. " total")
local hits = 0
for i = 1, #pool do
	local inst = pool[i]
	if typeof(inst) == "Instance" and inst:IsA("LuaSourceContainer") then
		local hit = suspect(inst.Name) or (inst.Parent and suspect(inst.Parent.Name))
		if hit then
			hits = hits + 1
			if hits <= LIMIT then
				local okp, path = pcall(function() return inst:GetFullName() end)
				line("  [" .. hit .. "] " .. (okp and path or inst.Name) .. (inst.Parent and "" or "  (nil parent)"))
			end
		end
	end
end
line("  " .. hits .. " suspect" .. (hits >= LIMIT and " (capped)" or ""))
line("")

if getconnections then
	line("suspect connections:")
	local RunService, Players = game:GetService("RunService"), game:GetService("Players")
	local LocalPlayer = Players.LocalPlayer
	local total = 0
	for _, name in ipairs(SIGNALS) do
		local sig = member(RunService, name)
			or member(LocalPlayer, name)
			or member(Players, name)
			or member(game, name)
		if sig then
			local ok, conns = pcall(getconnections, sig)
			if ok then
				for i = 1, #conns do
					local c = conns[i]
					local owner
					pcall(function() owner = c.Script end)
					if owner and (suspect(owner.Name) or (owner.Parent and suspect(owner.Parent.Name))) then
						total = total + 1
						if total <= LIMIT then
							local okp, path = pcall(function() return owner:GetFullName() end)
							line("  " .. name .. " <- " .. (okp and path or owner.Name))
						end
					end
				end
			end
		end
	end
	line("  " .. total .. " total")
	line("")
end

local polluted = {}
for k in pairs(_G) do
	if k == "getgenv" or k == "getrenv" or k == "hookfunction" or k == "syn" or k == "getrawmetatable" or k == "checkcaller" then
		polluted[#polluted + 1] = "_G." .. tostring(k)
	end
end
if shared then
	for k in pairs(shared) do
		if k == "getgenv" or k == "hookfunction" or k == "syn" then
			polluted[#polluted + 1] = "shared." .. tostring(k)
		end
	end
end
line("executor globals visible to the game: " .. #polluted)
for _, p in ipairs(polluted) do line("  " .. p) end
line("")

local cg = game:GetService("CoreGui")
line("CoreGui children: " .. #cg:GetChildren())
for _, child in ipairs(cg:GetChildren()) do line("  " .. child.ClassName .. " " .. child.Name) end

local text = table.concat(out, "\n")
print(text)
if setclipboard then pcall(setclipboard, text) end
return text

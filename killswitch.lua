--!nocheck
-- Nullify killswitch — find detector scripts and cut them. No cloak.
local PATTERNS = { "anti", "cheat", "guard", "detect", "hyperion", "sanity" }
local SIGNALS = { "Heartbeat", "Stepped", "RenderStepped", "CharacterAdded", "DescendantAdded", "ChildAdded" }

local function member(inst, name)
	if not inst then return nil end
	local ok, v = pcall(function() return inst[name] end)
	if ok then return v end
	return nil
end

local function suspect(name)
	if type(name) ~= "string" or name == "" then return false end
	local n = string.lower(name)
	for i = 1, #PATTERNS do
		if string.find(n, PATTERNS[i], 1, true) then return true end
	end
	return false
end

local RunService, Players = game:GetService("RunService"), game:GetService("Players")
local LocalPlayer = Players.LocalPlayer
local killed, muted = 0, 0

local pool = {}
if getinstances then
	local ok, all = pcall(getinstances)
	if ok then for i = 1, #all do pool[#pool + 1] = all[i] end end
end
if getnilinstances then
	local ok, nilly = pcall(getnilinstances)
	if ok then for i = 1, #nilly do pool[#pool + 1] = nilly[i] end end
end

local targets = {}
for i = 1, #pool do
	local inst = pool[i]
	if typeof(inst) == "Instance" and inst:IsA("LuaSourceContainer") then
		if suspect(inst.Name) or (inst.Parent and suspect(inst.Parent.Name)) then
			targets[#targets + 1] = inst
		end
	end
end

if getconnections then
	for _, name in ipairs(SIGNALS) do
		local sig = member(RunService, name) or member(LocalPlayer, name) or member(game, name)
		if sig then
			local ok, conns = pcall(getconnections, sig)
			if ok then
				for i = 1, #conns do
					local c = conns[i]
					local owner
					pcall(function() owner = c.Script end)
					if owner and suspect(owner.Name) then
						pcall(function() c:Disconnect() end)
						muted = muted + 1
					end
				end
			end
		end
	end
end

for i = 1, #targets do
	local inst = targets[i]
	local okp, path = pcall(function() return inst:GetFullName() end)
	pcall(function() inst.Disabled = true end)
	pcall(function() inst:Destroy() end)
	killed = killed + 1
	print("[KS] " .. (okp and path or inst.Name))
end

print(("[KS] killed %d, muted %d connections"):format(killed, muted))

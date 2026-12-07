-- Engine script: every kitchen is dressed, nothing in the dressing gets in the way, and
-- a blackout puts the lamps out.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local LevelBuilder = require(Server.World.LevelBuilder)
local Twists = require(Server.World.Twists)

local out = { failures = {}, steps = {}, counts = {} }
local function check(label, ok, detail)
	if not ok then
		table.insert(
			out.failures,
			label .. (if detail ~= nil then " (" .. tostring(detail) .. ")" else "")
		)
	end
end

for _, level in Levels.list do
	local built = LevelBuilder.build(level, Workspace)
	local decor = built.model:FindFirstChild("Decor")
	check(level.id .. ": it is dressed", decor ~= nil)
	if decor then
		local parts, lamps, kinds = 0, 0, {}
		local parsed = built.parsed
		for _, instance in decor:GetDescendants() do
			if instance:IsA("BasePart") then
				parts += 1
				kinds[instance.Name] = (kinds[instance.Name] or 0) + 1
				check(level.id .. ": nothing to bump into", not instance.CanCollide, instance.Name)
				check(level.id .. ": nothing to click", not instance.CanQuery, instance.Name)
				-- anything standing over a floor cell must be flat on it, or up out of the way
				local at = instance.Position
				local x = math.floor(at.X / Config.CELL + (parsed.width - 1) / 2 + 0.5)
				local z = math.floor(at.Z / Config.CELL + (parsed.height - 1) / 2 + 0.5)
				if Grid.isFloor(parsed, x, z) and instance.Transparency < 1 then
					local top = at.Y + instance.Size.Y / 2
					check(
						level.id .. ": the floor stays clear",
						top < 0.5 or at.Y > Config.COUNTER_HEIGHT,
						instance.Name .. " " .. string.format("%.2f", top)
					)
				end
			elseif instance:IsA("Light") then
				lamps += 1
			end
		end
		out.counts[level.id] = { parts = parts, lamps = lamps, kinds = kinds }
		check(level.id .. ": dressed with something", parts >= 20, parts)
		check(level.id .. ": not with too much", parts <= 700, parts)
		check(level.id .. ": it has lamps", lamps >= 2 and lamps <= 24, lamps)
	end

	local lit = Palette.lit(Palette.theme(level.theme))
	check(
		level.id .. ": the sun is what the theme comes to",
		math.abs(Lighting.Brightness - lit.brightness) < 0.01,
		Lighting.Brightness
	)

	if level.twist and level.twist.kind == "blackout" then
		local lampsOn = 0
		for lamp in built.twists.lamps do
			lampsOn += 1
			check(level.id .. ": lamps start lit", lamp.Brightness > 0)
		end
		check(level.id .. ": the blackout knows the lamps", lampsOn >= 2, lampsOn)
		local state = table.clone(built.twists.state or {
			tilt = 0,
			dark = false,
			bridgeOpen = true,
			reversed = false,
			openGroup = 0,
			openCrates = 0,
			water = true,
			heat = 1,
			lids = false,
			openGate = 0,
			warning = false,
		})
		state.dark = true
		Twists.apply(built.twists, state, true)
		for lamp in built.twists.lamps do
			check(level.id .. ": lamps go out in the dark", lamp.Brightness == 0)
		end
		check(level.id .. ": and so does the sun", Lighting.Brightness < 0.1, Lighting.Brightness)
		state = table.clone(state)
		state.dark = false
		Twists.apply(built.twists, state, true)
		for lamp, brightness in built.twists.lamps do
			check(level.id .. ": lamps come back", lamp.Brightness == brightness)
		end
		check(
			level.id .. ": the sun comes back as it was",
			math.abs(Lighting.Brightness - lit.brightness) < 0.01,
			Lighting.Brightness
		)
		table.insert(out.steps, level.id .. " blackout")
	end
	built.model:Destroy()
	task.wait()
	table.insert(out.steps, level.id)
end

return out

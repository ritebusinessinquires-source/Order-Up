-- Engine script: every kitchen has a setting of its own, and the things in it move.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local StarterPlayer = game:GetService("StarterPlayer")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Client = StarterPlayer.StarterPlayerScripts.Client
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Backdrops = require(Server.World.Backdrops)
local LevelBuilder = require(Server.World.LevelBuilder)
local Backdrop = require(Client.Controllers.Backdrop)

local out = { failures = {}, steps = {}, counts = {} }
local function check(label, ok, detail)
	if not ok then
		table.insert(
			out.failures,
			label .. (if detail ~= nil then " (" .. tostring(detail) .. ")" else "")
		)
	end
end

local settings = {}
for _, name in Backdrops.themes() do
	settings[name] = true
end

Backdrop.init()
for _, level in Levels.list do
	check(level.id .. ": its theme has a setting", settings[level.theme], level.theme)
	local built = LevelBuilder.build(level, Workspace)
	local scenery = built.model:FindFirstChild("Scenery")
	local backdrop = scenery and scenery:FindFirstChild("Backdrop")
	check(level.id .. ": a backdrop was built", backdrop ~= nil)
	local movers = {}
	for _, instance in CollectionService:GetTagged(Config.TAG_DRIFT) do
		if instance:IsDescendantOf(built.model) then
			table.insert(movers, instance)
		end
	end
	out.counts[level.id] = #movers
	check(level.id .. ": things move in it", #movers >= 4, #movers)
	check(level.id .. ": not so many that it costs frames", #movers <= 90, #movers)
	check(
		level.id .. ": the client is moving them all",
		Backdrop.count() == #movers,
		Backdrop.count()
	)
	local parts = 0
	for _, instance in built.model:GetDescendants() do
		if instance:IsA("BasePart") then
			parts += 1
			if backdrop and instance:IsDescendantOf(backdrop) then
				check(
					level.id .. ": scenery cannot be bumped into",
					not instance.CanCollide,
					instance.Name
				)
			end
		end
	end
	out.counts[level.id .. "_parts"] = parts
	local before = {}
	Backdrop.step(10)
	for _, model in movers do
		before[model] = model:GetPivot().Position
	end
	Backdrop.step(11.37)
	local moved = 0
	for _, model in movers do
		local now = model:GetPivot().Position
		check(
			level.id .. ": stays somewhere sensible",
			now.Magnitude < 600 and now == now,
			model.Name
		)
		if (now - before[model]).Magnitude > 0.01 then
			moved += 1
		end
	end
	check(level.id .. ": most of them have moved a second later", moved >= #movers * 0.5, moved)
	-- nothing that moves comes inside the kitchen above floor level
	local hx, hz = built.parsed.width * Config.CELL / 2, built.parsed.height * Config.CELL / 2
	for _, time in { 0, 3.1, 7.7, 12.9, 21.3, 33.3 } do
		Backdrop.step(time)
		for _, model in movers do
			local at = model:GetPivot().Position
			local inside = math.abs(at.X) < hx - 1 and math.abs(at.Z) < hz - 1 and at.Y > 0.5
			local cell = inside
				and not require(Shared.Util.Grid).isVoid(
					built.parsed,
					math.floor(at.X / Config.CELL + (built.parsed.width - 1) / 2 + 0.5),
					math.floor(at.Z / Config.CELL + (built.parsed.height - 1) / 2 + 0.5)
				)
			check(level.id .. ": nothing drifts over the worktops", not cell, model.Name)
		end
	end
	built.model:Destroy()
	task.wait()
	check(
		level.id .. ": and they are forgotten with the kitchen",
		Backdrop.count() == 0,
		Backdrop.count()
	)
	table.insert(out.steps, level.id)
end

return out

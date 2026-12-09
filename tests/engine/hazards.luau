-- Engine check (python3 tools/oc.py run tests/engine/hazards.luau): builds every kitchen
-- of the two hard streets in a real session and checks the hazard floor: grates over
-- every vent, a drain on every spill spot, walkway belts that carry (a surface speed the
-- way their arrows point), and the round's hazard clock published when a round starts.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Levels = require(Shared.Levels)
local Grid = require(Shared.Util.Grid)
local Hazards = require(Shared.Hazards)
local Backdrops = require(Server.World.Backdrops)
local LevelBuilder = require(Server.World.LevelBuilder)
local Kitchen = require(Server.Systems.Kitchen)
local Net = require(Shared.Net)
Net.setup()

local failures = {}
local steps = {}
local function check(label, ok, detail)
	table.insert(steps, { label = label, ok = ok == true })
	if not ok then
		table.insert(failures, label .. (if detail then ": " .. tostring(detail) else ""))
	end
end

local themes = {}
for _, name in Backdrops.themes() do
	themes[name] = true
end

for _, level in Levels.list do
	if level.group ~= 4 and level.group ~= 5 then
		continue
	end
	local ok, built = pcall(LevelBuilder.build, level, Workspace)
	check(level.id .. " builds", ok, built)
	if not ok then
		continue
	end
	check(level.id .. ": its theme has a backdrop", themes[level.theme] == true, level.theme)
	local parsed = Grid.parse(level)
	local floor = built.model:FindFirstChild("HazardFloor")
	local vents, spills, belts, carry = 0, 0, 0, true
	if floor then
		for _, child in floor:GetChildren() do
			if child.Name == "Vent" then
				vents += 1
			elseif child.Name == "Spill" then
				spills += 1
			elseif child.Name == "Walkway" then
				belts += 1
				local belt = child:FindFirstChild("Belt")
				local dir = child:GetAttribute("Dir")
				carry = carry
					and belt ~= nil
					and belt.CanCollide
					and belt.Anchored
					and math.abs(belt.AssemblyLinearVelocity.X - dir * Hazards.WALKWAY_SPEED) < 0.01
					and #child.Chevrons:GetChildren() > 0
			end
		end
	end
	check(
		level.id .. ": a grate on every vent",
		vents == #parsed.vents,
		`{vents} / {#parsed.vents}`
	)
	check(
		level.id .. ": a drain on every spill spot",
		spills == #parsed.spills,
		`{spills} / {#parsed.spills}`
	)
	check(
		level.id .. ": walkway belts carry",
		carry and (belts > 0) == (#parsed.walkways > 0),
		belts
	)
	check(
		level.id .. ": a backdrop",
		built.model:FindFirstChild("Backdrop", true) ~= nil,
		"no Backdrop model"
	)
	built.model:Destroy()
end

-- the round's clock for the hazards: published once the kitchen goes live, kept across
-- a pause, and gone with the kitchen
local level = Levels.get("jungle_ruins")
Kitchen.load(level)
local loaded = Kitchen._current()
check("loads", loaded ~= nil)
if loaded then
	local model = loaded.built.model
	check("no clock before the round", model:GetAttribute("HazardStart") == nil)
	Kitchen.setActive(true)
	local start = model:GetAttribute("HazardStart")
	check("a clock when it starts", typeof(start) == "number")
	check(
		"the clock reads from now",
		math.abs((Kitchen.hazardTime() or -1)) < 1,
		Kitchen.hazardTime()
	)
	Kitchen._debug().stepHazards(loaded) -- nobody in the kitchen: nothing to do, no error
	Kitchen.setActive(false)
	Kitchen.setActive(true)
	check("the same clock after a pause", model:GetAttribute("HazardStart") == start)
	Kitchen.setActive(false)
	Kitchen.unload()
	check("no clock without a kitchen", Kitchen.hazardTime() == nil)
end
-- a kitchen without hazards keeps no clock
Kitchen.load(Levels.get("diner"))
Kitchen.setActive(true)
local plain = Kitchen._current()
check(
	"a plain kitchen keeps no clock",
	plain ~= nil and plain.built.model:GetAttribute("HazardStart") == nil
)
Kitchen.setActive(false)
Kitchen.unload()

-- being caught: a stand-in chef on a vent as it blows is dazed and stops; on a flooded
-- spill spot it wades at half speed; and it walks normally again afterwards
local function standIn(): (Model, Humanoid)
	-- (a plain body: a root part and a humanoid is all the rules look at)
	local body = Instance.new("Model")
	body.Name = "Tester"
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 2, 1)
	root.Anchored = true
	root.Parent = body
	body.PrimaryPart = root
	local humanoid = Instance.new("Humanoid")
	humanoid.WalkSpeed = 16
	humanoid.Parent = body
	body.Parent = Workspace
	return body, humanoid
end

local function stand(body: Model, parsed, cell)
	local at = Grid.cellToWorld(parsed, cell.x, cell.z)
	body:PivotTo(CFrame.new(at + Vector3.new(0, 3, 0)))
end

do
	local vents = Levels.get("foundry_works")
	Kitchen.load(vents)
	Kitchen.setActive(true)
	local live = Kitchen._current()
	local parsed = live.built.parsed
	local def = vents.hazards[1]
	local t = Hazards.offset(def) + def.warn + 0.2
	local active = Hazards.at(vents, parsed, t)[1]
	local body, humanoid = standIn()
	Kitchen.setBody(-7, body)
	stand(body, parsed, active.cells[1])
	local debug = Kitchen._debug()
	debug.setHazardTime(def.warn * 0.5 + Hazards.offset(def))
	debug.stepHazards(live)
	check("a warning does nothing", not Kitchen.stunned(-7) and humanoid.WalkSpeed == 16)
	debug.setHazardTime(t)
	debug.stepHazards(live)
	check("caught in the blast: dazed", Kitchen.stunned(-7))
	check("and stood still", humanoid.WalkSpeed == 0, humanoid.WalkSpeed)
	task.wait(Hazards.STUN + 0.1)
	debug.setHazardTime(1)
	debug.stepHazards(live)
	check(
		"then walks again",
		not Kitchen.stunned(-7) and humanoid.WalkSpeed == 16,
		humanoid.WalkSpeed
	)
	Kitchen.setActive(false)
	Kitchen.setBody(-7, nil)
	body:Destroy()
	Kitchen.unload()
end

do
	local spills = Levels.get("subway_line")
	Kitchen.load(spills)
	Kitchen.setActive(true)
	local live = Kitchen._current()
	local parsed = live.built.parsed
	local def = spills.hazards[1]
	local t = Hazards.offset(def) + def.warn + 0.5
	local active = Hazards.at(spills, parsed, t)[1]
	local body, humanoid = standIn()
	Kitchen.setBody(-8, body)
	stand(body, parsed, active.cells[1])
	local debug = Kitchen._debug()
	debug.setHazardTime(t)
	debug.stepHazards(live)
	check("a flood never dazes", not Kitchen.stunned(-8))
	check("it slows to half", humanoid.WalkSpeed == 8, humanoid.WalkSpeed)
	Kitchen.setActive(false)
	check("the round ending gives the speed back", humanoid.WalkSpeed == 16, humanoid.WalkSpeed)
	Kitchen.setBody(-8, nil)
	body:Destroy()
	Kitchen.unload()
end

return { failures = failures, steps = steps }

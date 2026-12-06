-- Engine check (python3 tools/oc.py run tests/engine/carry.luau --timeout 120)
--
-- Carrying is the one part of the kitchen view that needs a body, and the other engine
-- tests run without one. This gives chef 1 a stand-in R6 rig and checks, in the canyon
-- kitchen (the one with belts):
--   * the body really is R6 (Roblox's and the hand-built spare), stands 3 studs up, and
--     the carry / work poses point its arms forward and inward and come back to rest,
--   * a picked-up item is welded in front of the chef,
--   * an item grabbed while it slides along a belt stays in the chef's hands (a slide
--     left running would drag item and chef back onto the belt),
--   * losing the body stows the item out of sight, and a new body gets it back,
--   * an item whose model the engine destroyed (fell out of the world) is rebuilt.
-- Returns { failures = {...}, notes = {...} }; an empty failures list is a pass.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Levels = require(Shared.Levels)
local Sim = require(Server.Kitchen.Sim)
local View = require(Server.Kitchen.View)
local LevelBuilder = require(Server.World.LevelBuilder)
local Rig = require(Server.World.Rig)
local Chefs = require(Server.Systems.Chefs)

local CARRY = CFrame.new(0, 0.3, -1.75) -- must match CARRY_OFFSET in Kitchen/View
local CLOSE = 0.05

local failures, notes = {}, {}
local function check(label: string, ok: boolean, detail: any?)
	if not ok then
		table.insert(
			failures,
			label .. (if detail ~= nil then " (" .. tostring(detail) .. ")" else "")
		)
	end
end

local level = assert(Levels.get("canyon"), "canyon kitchen is missing")
local built = LevelBuilder.build(level, Workspace)

local rig = Players:CreateHumanoidModelFromDescription(
	Instance.new("HumanoidDescription"),
	Enum.HumanoidRigType.R6
)
local hrp = rig:WaitForChild("HumanoidRootPart") :: BasePart
hrp.Anchored = true
rig.PrimaryPart = hrp -- older R6 models pivot on the head
rig.Parent = Workspace
rig:PivotTo(built.spawns[1])
local home = hrp.CFrame

-- 0. The body -----------------------------------------------------------------------------
check("stand-in is R6", Rig.isR6(rig))
do
	local humanoid = rig:FindFirstChildOfClass("Humanoid")
	local leg = rig:FindFirstChild("Left Leg")
	check("R6 has no upper torso", rig:FindFirstChild("UpperTorso") == nil)
	check("root part is 2 x 2 x 1", (hrp.Size - Vector3.new(2, 2, 1)).Magnitude < CLOSE, hrp.Size)
	if humanoid and leg and leg:IsA("BasePart") then
		-- the engine's own formula for where an R6 root rides above the floor
		local height = leg.Size.Y + hrp.Size.Y / 2 + humanoid.HipHeight
		check("R6 root rides 3 studs up", math.abs(height - 3) < CLOSE, height)
	else
		check("R6 has a humanoid and a left leg", false)
	end
end

-- Which way an arm points, in the torso's axes (+X right, +Y up, -Z ahead), worked out
-- from the joint alone: nothing here steps physics or animation.
local function armDirection(body: Model, side: string): (Vector3?, Vector3?)
	local torso = body:FindFirstChild("Torso")
	local joint = torso and torso:FindFirstChild(side .. " Shoulder")
	if not joint or not joint:IsA("Motor6D") then
		return nil, nil
	end
	local arm = joint.C0 * joint.C1:Inverse()
	return arm:VectorToWorldSpace(Vector3.new(0, -1, 0)), joint.C0.Position
end

for _, entry in
	{ { name = "roblox rig", body = rig }, { name = "hand-built rig", body = Rig.plain() } }
do
	local body, name = entry.body, entry.name
	check(name .. " is R6", Rig.isR6(body))
	for _, side in { "Right", "Left" } do
		local label = name .. " " .. string.lower(side) .. " arm"
		local rest, pivot = armDirection(body, side)
		if not rest or not pivot then
			-- newer avatars may join limbs with AnimationConstraints instead
			table.insert(notes, label .. ": no Motor6D shoulder, pose not checked")
			continue
		end
		check(
			label .. " hangs down at rest",
			(rest - Vector3.new(0, -1, 0)).Magnitude < CLOSE,
			rest
		)
		local inward = if side == "Right" then -1 else 1
		for _, pose in { "carry", "work" } do
			Chefs.poseBody(body, pose :: any)
			local aimed, moved = armDirection(body, side)
			assert(aimed and moved)
			check(`{label} points ahead for {pose}`, aimed.Z < -0.8, aimed)
			check(`{label} slopes a little down for {pose}`, aimed.Y < 0 and aimed.Y > -0.4, aimed)
			check(`{label} leans inward for {pose}`, aimed.X * inward > 0.1, aimed)
			check(`{label} keeps its shoulder for {pose}`, (moved - pivot).Magnitude < CLOSE, moved)
		end
		Chefs.poseBody(body, "idle")
		local back = armDirection(body, side)
		check(label .. " returns to rest", back ~= nil and (back - rest).Magnitude < CLOSE, back)
	end
	if body ~= rig then
		body:Destroy()
	end
end

local hasBody = true
local view = View.new(built, level, {
	getCharacter = function(playerId)
		return if playerId == 1 and hasBody then rig else nil
	end,
	setPlayerState = function() end,
	fx = function() end,
	served = function() end,
	twist = function() end,
})
local sim = Sim.new(level, built.parsed, view:listener())
view:bind(sim)
sim:addPlayer(1)

local function find(kind: string, test: ((any) -> boolean)?)
	for _, station in sim.stations do
		if station.kind == kind and (not test or test(station)) then
			return station
		end
	end
	error("no " .. kind .. " station matches")
end

local function held()
	local player = sim:getPlayer(1)
	return player and player.held
end

local function rootOf(item): BasePart?
	local model = view.models[item.id]
	return model and model.PrimaryPart
end

local function socketOf(stationId: number): Vector3
	return built.stations[stationId]:GetAttribute("Pos")
end

local function inHands(label: string, item)
	local root = rootOf(item)
	if not root then
		check(label .. ": item has a model", false)
		return
	end
	local want = (hrp.CFrame * CARRY).Position
	check(
		label .. ": item sits at the carry point",
		(root.Position - want).Magnitude < CLOSE,
		root.Position
	)
	check(label .. ": carry weld present", root:FindFirstChild("Carry") ~= nil)
	check(label .. ": item is not anchored", not root.Anchored)
	check(
		label .. ": chef did not move",
		(hrp.Position - home.Position).Magnitude < CLOSE,
		hrp.Position
	)
end

local function stowed(label: string, item)
	local root = rootOf(item)
	if not root then
		check(label .. ": item has a model", false)
		return
	end
	check(label .. ": carry weld removed", root:FindFirstChild("Carry") == nil)
	check(label .. ": item is anchored", root.Anchored)
	check(label .. ": item is out of sight", root.Position.Y < -100, root.Position)
end

local crate = find("crate", function(station)
	return station.reachable
end)
local counter = find("counter", function(station)
	return station.reachable and station.item == nil
end)

-- 1. Plain pick-up ---------------------------------------------------------------------
check("take from crate", sim:grab(1, crate.id))
local first = assert(held(), "nothing in hand after taking from the crate")
inHands("pick-up", first)

-- 2. Grab during a belt slide --------------------------------------------------------------
local beltStart = find("belt", function(station)
	return station.reachable and station.nextBelt ~= nil and station.item == nil
end)
check("put on belt", sim:grab(1, beltStart.id))

-- control: an untouched hop really does slide the item to the next belt
local hops = 0
local function waitForHop(from: number): number
	local waited = 0
	while first.holder.kind == "station" and first.holder.id == from and waited < 10 do
		sim:step(0.05)
		waited += 0.05
	end
	return first.holder.id
end
local second = waitForHop(beltStart.id)
hops += 1
check("item hopped to the next belt", second ~= beltStart.id, second)
task.wait(0.6)
local resting = rootOf(first)
check(
	"an untouched slide ends on the next belt",
	resting ~= nil and (resting.Position - socketOf(second)).Magnitude < CLOSE,
	resting and resting.Position
)

-- now grab the instant the following hop starts, while its slide is still running
local third = waitForHop(second)
hops += 1
check("item hopped again", third ~= second, third)
check("a slide is running at grab time", view.slides[first.id] ~= nil)
check("grab mid-slide", sim:grab(1, third))
check("slide cancelled by the grab", view.slides[first.id] == nil)
task.wait(0.6)
if held() == first then
	inHands("mid-slide grab", first)
else
	check("item is in hand after the mid-slide grab", false)
end
table.insert(notes, "belt hops watched: " .. hops)

-- 3. Body lost and regained --------------------------------------------------------------
view:detach(1)
stowed("detach", first)
view:reattach(1)
inHands("reattach", first)

-- picking something up with no body at all
check("put down on a counter", sim:grab(1, counter.id))
hasBody = false
check("take from crate with no body", sim:grab(1, crate.id))
local ghost = assert(held(), "nothing in hand after the bodiless grab")
stowed("bodiless grab", ghost)
hasBody = true
view:reattach(1)
inHands("body back", ghost)

-- 4. Model destroyed by the engine ---------------------------------------------------------
local lostRoot = assert(rootOf(ghost), "held item has no root")
lostRoot:Destroy()
local spare = find("counter", function(station)
	return station.reachable and station.item == nil
end)
check("put down after losing the model", sim:grab(1, spare.id))
local rebuilt = rootOf(ghost)
check("model rebuilt", rebuilt ~= nil and rebuilt.Parent ~= nil)
if rebuilt then
	check(
		"rebuilt model sits on the counter",
		(rebuilt.Position - socketOf(spare.id)).Magnitude < CLOSE,
		rebuilt.Position
	)
end

-- whole model gone while held
check("pick it up again", sim:grab(1, spare.id))
local model = view.models[ghost.id]
if model then
	model:Destroy()
end
view:reattach(1)
inHands("rebuilt in hand", ghost)

view:destroy()
built.model:Destroy()
rig:Destroy()

return { failures = failures, notes = notes }

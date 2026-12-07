-- Engine check (python3 tools/oc.py run tests/engine/bots.luau): the test experience's
-- stand-in chefs. Makes them, has them stroll the plaza, then plays a round of the first
-- kitchen in which nobody but the bots cooks. A headless session has no physics, so the
-- walking is swapped for stepping straight to where a bot was sent.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)

local failures = {}
local steps = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER =
	{ "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Party", "Round", "Hub", "Boards", "Bots" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
systems.Wallet._debug().useMemory()
for _, name in { "Chefs", "Data", "Kitchen", "Party" } do
	task.spawn(systems[name].start)
end
local Round, Hub, Bots, Kitchen = systems.Round, systems.Hub, systems.Bots, systems.Kitchen
local debug = Bots._debug()

-- Only the test experience
debug.force(false)
check("the public game refuses bots", Bots.set(3) == false)
task.wait(0.3)
check("and makes none", Bots.count() == 0, Bots.count())
debug.force(true)

Round._debug().setDone(false)
Round._debug().setAllowEmpty(true)
Round._debug().toHub()
Hub._debug().open()

debug.deps.walk = function(bot, point)
	local at = bot.root.Position
	local flat = Vector3.new(point.X, at.Y, point.Z)
	local away = (flat - at).Magnitude
	if away > 0.05 then
		bot.model:PivotTo(CFrame.new(at + (flat - at).Unit * math.min(away, 1.9)))
	end
end

debug.fill(3)
check("three bots", Bots.count() == 3, Bots.count())
local seen = {}
for _, bot in debug.bots do
	local model = bot.model
	check(bot.look.name .. " has a body in the world", model.Parent == workspace)
	check(
		bot.look.name .. " is tagged for the clients",
		CollectionService:HasTag(model, "OrderUpBot")
	)
	check(bot.look.name .. " wears the chef's outfit", model:FindFirstChild("ChefOutfit") ~= nil)
	check(bot.look.name .. " has a name of its own", not seen[bot.look.name])
	seen[bot.look.name] = true
	check(bot.look.name .. " can never be a real chef", bot.id < 0)
end
table.insert(
	steps,
	"rig: " .. (if debug.bots[1].model:FindFirstChild("Torso") then "r6" else "other")
)
local shirt = debug.bots[1].model:FindFirstChildOfClass("Shirt")
table.insert(steps, "clothes: " .. (if shirt then shirt.ShirtTemplate else "none"))
local hair = debug.bots[1].model:FindFirstChildOfClass("Accessory")
table.insert(steps, "hair: " .. (if hair then hair.Name else "none"))

-- The plaza: they stroll, and wear tags
local before = debug.bots[1].root.Position
for _ = 1, 80 do
	debug.tick(0.1)
end
local moved = (debug.bots[1].root.Position - before).Magnitude
check("a bot strolls about the plaza", moved > 2, moved)
local tag = debug.bots[1].model.Head:FindFirstChild("ChefTag")
check(
	"with a name tag",
	tag ~= nil
		and tag.Name == "ChefTag"
		and tag:FindFirstChild("Name").Text == debug.bots[1].look.name
)

-- A kitchen: the bots cook a whole round by themselves
Hub._debug().close()
local level = Levels.get("diner")
Round._debug().beginRound(level)
debug.tick(0.1)
local loaded = Kitchen._current()
check("the kitchen is up", loaded ~= nil)
for _, bot in debug.bots do
	check(bot.look.name .. " joined the kitchen", loaded.sim.players[bot.id] ~= nil)
	check(bot.look.name .. " took its tag off", bot.model.Head:FindFirstChild("ChefTag") == nil)
end
Round._debug().startService()
local book = Round._debug().book
local state = ReplicatedStorage.RoundState
check("the round is tuned for the three of them", loaded.sim.plateCount == Levels.plates(level, 3))
local carried = false
for _ = 1, 1500 do
	loaded.sim:step(0.1)
	Round._debug().step(0.1)
	debug.tick(0.1)
	for _, bot in debug.bots do
		local held = loaded.sim.players[bot.id] and loaded.sim.players[bot.id].held
		if held and not carried then
			carried = true
			local model = loaded.view.models[held.id]
			local weld = model and model.PrimaryPart and model.PrimaryPart:FindFirstChild("Carry")
			check("what a bot carries rides in its hands", weld ~= nil and weld.Part0 == bot.root)
			check(
				"and its arms are held out",
				bot.model:GetAttribute("Pose") == "carry",
				bot.model:GetAttribute("Pose")
			)
		end
	end
	if state:GetAttribute("Phase") ~= "playing" then
		break
	end
end
local score = state:GetAttribute("Score") or 0
table.insert(steps, "score after the round: " .. tostring(score))
check("a bot picked something up", carried)
check("the bots served dishes", score >= 100, score)

-- Sending them away
debug.fill(0)
check("none left", Bots.count() == 0)
check("and none left behind in the kitchen", next(CollectionService:GetTagged("OrderUpBot")) == nil)
local stray = false
for id in loaded.sim.players do
	stray = stray or id < 0
end
check("nor in the round", not stray)

return { failures = failures, steps = steps }

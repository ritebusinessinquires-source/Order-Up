--!strict
-- Stand-in chefs for the TEST experience only (for trying things out and for recording
-- footage with a full kitchen). They are dressed like ordinary Roblox players, wander the
-- plaza, and in a kitchen they really cook: they walk the floor and work the stations
-- through the same Sim as everyone else, with the head from Kitchen/BotBrain.
--
-- Nothing here runs in the public game: the admin remote is refused and no bot can be made
-- unless this server belongs to the test experience (or is Studio).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Palette = require(Shared.Palette)
local Grid = require(Shared.Util.Grid)

local Server = ServerScriptService:WaitForChild("Server")
local BotBrain = require(Server.Kitchen.BotBrain)
local PlazaBuilder = require(Server.World.PlazaBuilder)
local Rig = require(Server.World.Rig)
local Boards = require(script.Parent.Boards)
local Chefs = require(script.Parent.Chefs)
local Kitchen = require(script.Parent.Kitchen)
local Round = require(script.Parent.Round)

local Bots = {}

local TEST_UNIVERSE = 10782085193
local MAX_BOTS = 8 -- in the plaza; a kitchen takes as many as there are free places
local TAG = "OrderUpBot"
local STEP = 0.1
local THINK = 0.4 -- seconds a bot takes over each action, give or take
local PACE = 0.92 -- of a chef's walking speed
local WALK_ANIMATION = "rbxassetid://180426354" -- Roblox's own R6 walk and idle
local IDLE_ANIMATION = "rbxassetid://180435571"
local PARKED = CFrame.new(0, -300, 0)

type Look = {
	name: string,
	skin: Color3,
	hair: number,
	shirt: number,
	pants: number,
	stars: number,
	wins: number,
}

-- Made-up players. Everything they wear is a free item made by Roblox itself (ids checked
-- against the catalogue), so no real person's avatar is copied.
local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end
local LOOKS: { Look } = {
	{
		name = "PixelPanda42",
		skin = rgb(234, 184, 146),
		hair = 63690008,
		shirt = 144076358,
		pants = 144076760,
		stars = 31,
		wins = 18,
	},
	{
		name = "Lunar_Fox",
		skin = rgb(204, 142, 105),
		hair = 2956239660,
		shirt = 398634295,
		pants = 398634487,
		stars = 47,
		wins = 29,
	},
	{
		name = "SirWaffles",
		skin = rgb(255, 204, 153),
		hair = 376548738,
		shirt = 398633584,
		pants = 398633812,
		stars = 12,
		wins = 7,
	},
	{
		name = "mintyfresh09",
		skin = rgb(124, 92, 70),
		hair = 451221329,
		shirt = 382537702,
		pants = 382537806,
		stars = 58,
		wins = 40,
	},
	{
		name = "CookieCrumb",
		skin = rgb(240, 213, 190),
		hair = 376526888,
		shirt = 382537085,
		pants = 398635338,
		stars = 9,
		wins = 5,
	},
	{
		name = "BlockBuilderBen",
		skin = rgb(175, 148, 131),
		hair = 376524487,
		shirt = 607785314,
		pants = 382537569,
		stars = 23,
		wins = 14,
	},
	{
		name = "StarryKate",
		skin = rgb(215, 197, 154),
		hair = 376527350,
		shirt = 4047886060,
		pants = 382537950,
		stars = 66,
		wins = 51,
	},
	{
		name = "noodle_ray",
		skin = rgb(86, 66, 54),
		hair = 1103003368,
		shirt = 382538059,
		pants = 382538503,
		stars = 4,
		wins = 2,
	},
}

type Bot = {
	id: number, -- negative, so it can never be a real chef's user id
	index: number,
	look: Look,
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	chef: any, -- the state Kitchen/BotBrain keeps for it
	sim: any, -- the kitchen it has joined
	wait: number,
	key: string,
	parked: boolean,
	inPlaza: boolean,
	goal: Vector3?, -- where it is wandering to
	rest: number,
	lastPosition: Vector3,
	still: number,
}

local bots: { Bot } = {}
local wanted = 0
local making = false
local forced: boolean? = nil
local brain: any = nil
local brainSim: any = nil
local brainChefs: { [number]: any } = {}
local seed = 12345

local deps = {
	-- Sends a body walking to a point. (A headless session has no physics: tests swap this.)
	walk = function(bot: Bot, point: Vector3)
		bot.humanoid:MoveTo(point)
	end,
}

local function random(): number
	seed = (seed * 48271) % 2147483647
	return seed / 2147483647
end

-- Only the test experience (and Studio) may have bots at all.
function Bots.enabled(): boolean
	if forced ~= nil then
		return forced
	end
	return game.GameId == TEST_UNIVERSE or RunService:IsStudio()
end

function Bots.count(): number
	return #bots
end

local function describe(look: Look): HumanoidDescription
	local description = Instance.new("HumanoidDescription")
	description.HeadColor = look.skin
	description.TorsoColor = look.skin
	description.LeftArmColor = look.skin
	description.RightArmColor = look.skin
	description.LeftLegColor = look.skin
	description.RightLegColor = look.skin
	description.HairAccessory = tostring(look.hair)
	description.Shirt = look.shirt
	description.Pants = look.pants
	return description
end

local function animate(humanoid: Humanoid)
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	local function load(id: string): AnimationTrack?
		local animation = Instance.new("Animation")
		animation.AnimationId = id
		local ok, track = pcall(function()
			return (animator :: Animator):LoadAnimation(animation)
		end)
		return if ok then track else nil
	end
	local walk, idle = load(WALK_ANIMATION), load(IDLE_ANIMATION)
	if walk then
		walk.Looped = true
	end
	if idle then
		idle.Looped = true
		idle:Play()
	end
	humanoid.Running:Connect(function(speed)
		if not walk then
			return
		end
		if speed > 1 then
			if not walk.IsPlaying then
				walk:Play(0.15)
			end
		elseif walk.IsPlaying then
			walk:Stop(0.15)
		end
	end)
end

local function plazaPoint(): Vector3
	local halfWidth = PlazaBuilder.WIDTH / 2 - 8
	local back = -PlazaBuilder.DEPTH / 2 + 22 -- clear of the tables
	local front = PlazaBuilder.DEPTH / 2 - 6
	return Vector3.new((random() * 2 - 1) * halfWidth, 3, back + random() * (front - back))
end

local function put(bot: Bot, cf: CFrame)
	bot.root.Anchored = false
	bot.root.AssemblyLinearVelocity = Vector3.zero
	bot.model:PivotTo(cf)
	bot.parked = false
end

local function park(bot: Bot)
	if not bot.parked then
		bot.parked = true
		bot.root.Anchored = true
		bot.model:PivotTo(PARKED)
	end
end

-- Builds one bot's body. Yields.
local function make(index: number): Bot?
	local look = LOOKS[(index - 1) % #LOOKS + 1]
	local model = Rig.build(describe(look), 2)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or not root:IsA("BasePart") then
		model:Destroy()
		return nil
	end
	model.Name = look.name
	model.PrimaryPart = root
	humanoid.DisplayName = look.name
	humanoid.WalkSpeed = Config.WALK_SPEED * PACE
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.BreakJointsOnDeath = false
	model:PivotTo(CFrame.new(plazaPoint()))
	model.Parent = Workspace
	pcall(function()
		root:SetNetworkOwner(nil) -- the server walks it
	end)
	local colors = Palette.chefs
	Chefs.dressBody(model, colors[(Chefs.count() + index - 1) % #colors + 1], nil)
	animate(humanoid)
	CollectionService:AddTag(model, TAG)
	local bot: Bot = {
		id = -index,
		index = index,
		look = look,
		model = model,
		humanoid = humanoid,
		root = root,
		chef = { id = -index, x = 0, z = 0 },
		sim = nil,
		wait = 0,
		key = "",
		parked = false,
		inPlaza = false,
		goal = nil,
		rest = 0,
		lastPosition = root.Position,
		still = 0,
	}
	return bot
end

local function leaveKitchen(bot: Bot)
	local sim = bot.sim
	if sim then
		bot.sim = nil
		if sim.players[bot.id] then
			sim:removePlayer(bot.id)
		end
		Kitchen.setBody(bot.id, nil)
		brainChefs[bot.id] = nil
	end
end

local function remove(bot: Bot)
	leaveKitchen(bot)
	bot.model:Destroy()
end

-- Brings the number of bots to what was asked for. Yields while bodies are built.
local function reconcile()
	if making then
		return
	end
	making = true
	while #bots > wanted do
		remove(table.remove(bots) :: Bot)
	end
	while #bots < wanted and Bots.enabled() do
		local bot = make(#bots + 1)
		if not bot then
			break
		end
		table.insert(bots, bot)
	end
	making = false
end

-- How many bots there should be (0 sends them all away). Refused outside the test
-- experience.
function Bots.set(count: number): boolean
	if not Bots.enabled() or count ~= count then
		return false
	end
	wanted = math.clamp(math.floor(count), 0, MAX_BOTS)
	task.spawn(reconcile)
	return true
end

-- The plaza --------------------------------------------------------------------------------

local function wander(bot: Bot, dt: number)
	if not bot.inPlaza or bot.parked then
		bot.inPlaza = true
		bot.goal = nil
		bot.rest = random() * 2
		put(bot, CFrame.new(plazaPoint()))
	end
	Boards.tagBody(bot.model, bot.look.name, bot.look.stars, bot.look.wins)
	if bot.rest > 0 then
		bot.rest -= dt
		return
	end
	local goal = bot.goal
	if not goal then
		goal = plazaPoint()
		bot.goal = goal
		bot.still = 0
	end
	deps.walk(bot, goal)
	local flat = (bot.root.Position - goal) * Vector3.new(1, 0, 1)
	bot.still += dt
	if flat.Magnitude < 2.5 or bot.still > 9 then
		bot.goal = nil
		bot.rest = 1 + random() * 4
	end
end

-- The kitchen ------------------------------------------------------------------------------

local function cellOf(parsed: Grid.Parsed, position: Vector3): (number, number)
	local cell = Config.CELL
	local x = math.floor(position.X / cell + (parsed.width - 1) / 2 + 0.5)
	local z = math.floor(position.Z / cell + (parsed.height - 1) / 2 + 0.5)
	return x, z
end

-- Chop first where the boards are a long walk from the stoves (see BotBrain).
local function cookFirst(sim: any): boolean
	local nearest = math.huge
	for _, board in sim.stations do
		if board.kind == "board" and board.reachable then
			for _, stove in sim.stations do
				if (stove.kind == "grill" or stove.kind == "pot") and stove.reachable then
					local away = math.abs(board.x - stove.x) + math.abs(board.z - stove.z)
					nearest = math.min(nearest, away)
				end
			end
		end
	end
	return nearest <= 7
end

local function joinKitchen(bot: Bot, loaded: any, seat: number)
	local sim = loaded.sim
	if brainSim ~= sim then
		brainSim = sim
		table.clear(brainChefs)
		brain = BotBrain.new(sim, loaded.built.parsed, Round.openOrders, brainChefs, cookFirst(sim))
	end
	bot.sim = sim
	bot.inPlaza = false
	bot.wait = 0.5 + random()
	bot.key = ""
	bot.still = 0
	bot.chef = { id = bot.id, x = 0, z = 0 }
	brainChefs[bot.id] = bot.chef
	sim:addPlayer(bot.id)
	local spawns = loaded.built.spawns
	if #spawns > 0 then
		put(bot, spawns[(seat - 1) % #spawns + 1])
	end
	Kitchen.setBody(bot.id, bot.model)
	Boards.tagBody(bot.model, bot.look.name, bot.look.stars, bot.look.wins) -- (takes it off)
end

local function face(bot: Bot, point: Vector3)
	local at = bot.root.Position
	local flat = Vector3.new(point.X, at.Y, point.Z)
	if (flat - at).Magnitude > 0.2 then
		bot.model:PivotTo(CFrame.lookAt(at, flat))
	end
end

local function cook(bot: Bot, loaded: any, dt: number)
	local sim, parsed = loaded.sim, loaded.built.parsed :: Grid.Parsed
	local chef = bot.chef
	local position = bot.root.Position
	if position.Y < -30 then
		-- fell off the kitchen (a drawbridge shut underneath): back to its place
		local spawns = loaded.built.spawns
		put(bot, spawns[(bot.index - 1) % #spawns + 1])
		return
	end
	local x, z = cellOf(parsed, position)
	if brain.walkable(x, z) or (chef.x == 0 and chef.z == 0) then
		chef.x, chef.z = x, z
	end
	local player = sim.players[bot.id]
	if not player then
		return
	end
	if bot.wait > 0 then
		bot.wait -= dt
		return
	end
	if player.using then
		return
	end
	local intent = brain.decide(chef)
	if not intent then
		bot.key = ""
		bot.wait = 0.3
		deps.walk(bot, position)
		return
	end
	local station = intent.station
	local stationAt = Grid.cellToWorld(parsed, station.x, station.z)
	if not brain.beside(chef, station) then
		bot.key = ""
		local path = brain.route(chef, station)
		local step = path and path[1]
		if not step then
			deps.walk(bot, position)
			return
		end
		local target = Grid.cellToWorld(parsed, step.x, step.z)
		if math.abs(step.x - chef.x) + math.abs(step.z - chef.z) ~= 1 then
			-- the way leads through a portal: step onto its pad and come out the other end
			for _, portal in parsed.portals do
				local beside = math.abs(portal.x - chef.x) + math.abs(portal.z - chef.z) == 1
				if beside and portal.toX == step.x and portal.toZ == step.z then
					local pad = Grid.cellToWorld(parsed, portal.x, portal.z)
					if ((position - pad) * Vector3.new(1, 0, 1)).Magnitude < 1.6 then
						put(bot, CFrame.new(target.X, position.Y, target.Z))
					else
						target = pad
					end
					break
				end
			end
		end
		deps.walk(bot, Vector3.new(target.X, position.Y, target.Z))
		-- a bot that is going nowhere (wedged against a chef or a corner) is put right
		local moved = ((position - bot.lastPosition) * Vector3.new(1, 0, 1)).Magnitude
		bot.lastPosition = position
		bot.still = if moved < 0.05 then bot.still + dt else 0
		if bot.still > 1.5 then
			bot.still = 0
			put(bot, CFrame.new(target.X, position.Y, target.Z))
		end
		return
	end
	bot.still = 0
	deps.walk(bot, position)
	face(bot, stationAt)
	if intent.act == "wait" then
		return
	end
	local key = station.id .. intent.act
	if bot.key ~= key then
		bot.key = key
		bot.wait = THINK * (0.6 + 0.8 * random())
		return
	end
	bot.key = ""
	local ok
	if intent.act == "use" then
		ok = sim:use(bot.id, station.id)
	else
		ok = sim:grab(bot.id, station.id)
	end
	if not ok then
		bot.wait = 0.5
	elseif intent.took and player.held then
		intent.took(player.held)
	elseif intent.serve then
		chef.job = nil
	end
end

local function tick(dt: number)
	if #bots == 0 then
		Round.setExtraChefs(0)
		return
	end
	local loaded = Kitchen._current()
	local plaza = Workspace:FindFirstChild("Plaza")
	if not loaded or plaza then
		Round.setExtraChefs(0)
		for _, bot in bots do
			leaveKitchen(bot)
			if plaza then
				wander(bot, dt)
			else
				park(bot)
			end
		end
		return
	end
	local room = math.max(0, Config.MAX_PLAYERS - Chefs.count())
	Round.setExtraChefs(math.min(room, #bots))
	for index, bot in bots do
		if index > room then
			leaveKitchen(bot)
			park(bot)
		else
			if bot.sim ~= loaded.sim or not loaded.sim.players[bot.id] then
				leaveKitchen(bot)
				joinKitchen(bot, loaded, Chefs.count() + index)
			end
			if Round.playing() then
				cook(bot, loaded, dt)
			end
		end
	end
end

function Bots.init()
	if Bots.enabled() then
		-- clients show the admin menu only where the server says there is one
		Workspace:SetAttribute("OrderUpAdmin", true)
	end
	Net.handle("AdminBots", 2, 3, function(_player, count)
		if typeof(count) ~= "number" then
			return
		end
		Bots.set(count)
	end)
end

function Bots.start()
	local clock = 0
	RunService.Heartbeat:Connect(function(dt)
		clock += dt
		if clock >= STEP then
			local elapsed = math.min(clock, 0.3)
			clock = 0
			tick(elapsed)
		end
	end)
end

-- For tests and tooling.
function Bots._debug()
	return {
		deps = deps,
		bots = bots,
		tick = tick,
		looks = LOOKS,
		force = function(value: boolean?)
			forced = value
		end,
		-- builds the bodies now rather than in the background
		fill = function(count: number)
			wanted = math.clamp(math.floor(count), 0, MAX_BOTS)
			reconcile()
		end,
	}
end

return Bots

--!strict
-- Owns the kitchen that is currently loaded: builds the world, runs the simulation,
-- and turns validated player requests into kitchen actions.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Grid = require(Shared.Util.Grid)
local Hazards = require(Shared.Hazards)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local Types = require(Shared.Types)

local Server = script.Parent.Parent
local Sim = require(Server.Kitchen.Sim)
local View = require(Server.Kitchen.View)
local LevelBuilder = require(Server.World.LevelBuilder)
local Chefs = require(script.Parent.Chefs)

local Kitchen = {}

-- Fired when a chef presses a button at a gadget: the chef, the station, which gadget.
Kitchen.GadgetPressed = Signal.new() :: Signal.Signal<Player, number, string>

-- Fired when a plated dish is handed over at the pass.
Kitchen.Served = Signal.new() :: Signal.Signal<number, number, { string }>

type Loaded = {
	level: Types.LevelDef,
	built: LevelBuilder.Built,
	sim: Sim.Sim,
	view: View.View,
	pads: { SpawnLocation },
}

local current: Loaded? = nil
local active = false
local paces: { [number]: number } = {} -- user id -> that chef's own prep speed, when not 1
local rates: { [number]: Sim.Rates } = {} -- user id -> what that chef's equipped perks do

-- Bodies of chefs who are not players (the test experience's stand-ins), by their id.
local bodies: { [number]: Model } = {}

local PORTAL_RADIUS = 1.5 -- studs from the middle of a pad
-- Chefs who have just come out of a portal must step off the pad before any portal
-- takes them again, or a two-way pair would bounce them back and forth.
local spent: { [number]: boolean } = {}

-- Hazards: the round's clock they run by (server time the kitchen first went active),
-- who is dazed until when, and the walking speed each slowed chef had before.
local hazardStart: number? = nil
local stunnedUntil: { [number]: number } = {}
local immuneUntil: { [number]: number } = {}
type Slowed = { humanoid: Humanoid, base: number, multiplier: number }
local slowed: { [number]: Slowed } = {}

-- Fx names that are only useful server-side or too chatty to broadcast.
local QUIET_FX: { [string]: boolean } = { belt = true }

local function rootOf(player: Player): BasePart?
	local character = player.Character
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	return if hrp and hrp:IsA("BasePart") then hrp else nil
end

local function distanceTo(player: Player, loaded: Loaded, stationId: number): number
	local hrp = rootOf(player)
	local model = loaded.built.stations[stationId]
	local hit = model and model.PrimaryPart
	if not hrp or not hit then
		return math.huge
	end
	local delta = hrp.Position - hit.Position
	return Vector3.new(delta.X, 0, delta.Z).Magnitude
end

-- Twists that move chefs -----------------------------------------------------------------

local function near(parsed: Grid.Parsed, pos: Vector3, x: number, z: number): boolean
	local centre = Grid.cellToWorld(parsed, x, z)
	local dx, dz = pos.X - centre.X, pos.Z - centre.Z
	return dx * dx + dz * dz <= PORTAL_RADIUS * PORTAL_RADIUS
end

-- Moves a body to the middle of a cell, keeping its height and the way it faces.
local function moveTo(root: BasePart, parsed: Grid.Parsed, x: number, z: number)
	local centre = Grid.cellToWorld(parsed, x, z)
	local cf = root.CFrame
	local target = CFrame.new(centre.X, cf.Position.Y, centre.Z) * cf.Rotation
	root.AssemblyLinearVelocity = Vector3.zero
	local body = root.Parent
	if body and body:IsA("Model") then
		body:PivotTo(target)
	else
		root.CFrame = target
	end
end

-- Portals: stand on a pad and come out of its partner. Returns true if the chef moved.
local function usePortals(loaded: Loaded, userId: number, root: BasePart): boolean
	local parsed = loaded.built.parsed
	local pos = root.Position
	local onPad = false
	local entry: Grid.Portal? = nil
	for _, portal in parsed.portals do
		if near(parsed, pos, portal.x, portal.z) then
			onPad = true
			entry = portal
		end
	end
	for _, landing in parsed.landings do
		onPad = onPad or near(parsed, pos, landing.x, landing.z)
	end
	if not onPad then
		spent[userId] = nil
		return false
	end
	if not entry or spent[userId] then
		return false
	end
	spent[userId] = true
	moveTo(root, parsed, entry.toX, entry.toZ)
	Net.sendAll("Fx", "portal", 0, userId)
	return true
end

-- The floor marked `mark` on the map is about to stop being floor (the drawbridge is
-- going up, a door is swinging shut): anyone standing on it is set down on the nearest
-- ordinary floor beside it.
local function clearCells(
	loaded: Loaded,
	root: BasePart,
	mark: string,
	cells: { Grid.Cell }
): boolean
	local parsed = loaded.built.parsed
	local pos = root.Position
	local cell = Config.CELL
	local x = math.floor(pos.X / cell + (parsed.width - 1) / 2 + 0.5)
	local z = math.floor(pos.Z / cell + (parsed.height - 1) / 2 + 0.5)
	if Grid.charAt(parsed, x, z) ~= mark then
		return false
	end
	local best: Grid.Cell? = nil
	local bestDistance = math.huge
	for _, from in cells do
		for _, o in Grid.OFFSET do
			local nx, nz = from.x + o.x, from.z + o.z
			if Grid.isFloor(parsed, nx, nz) and Grid.charAt(parsed, nx, nz) ~= mark then
				local distance = (Grid.cellToWorld(parsed, nx, nz) - pos).Magnitude
				if distance < bestDistance then
					best, bestDistance = { x = nx, z = nz }, distance
				end
			end
		end
	end
	if not best then
		return false
	end
	moveTo(root, parsed, best.x, best.z)
	return true
end

local function clearBridge(loaded: Loaded, root: BasePart): boolean
	return clearCells(loaded, root, "=", loaded.built.parsed.bridge)
end

local GATE_MARK = { "[", "]" }

-- Whatever the twist just shut, nobody is left standing in it.
local function clearShut(loaded: Loaded, root: BasePart, state: Types.TwistState)
	local parsed = loaded.built.parsed
	if not state.bridgeOpen then
		clearBridge(loaded, root)
	end
	if state.openGate ~= 0 then
		for _, gate in parsed.gates do
			if gate.group ~= state.openGate then
				clearCells(loaded, root, GATE_MARK[gate.group], { { x = gate.x, z = gate.z } })
			end
		end
	end
end

-- A little light of their own, for kitchens where the lights go out.
local function setGlow(player: Player, on: boolean)
	local root = rootOf(player)
	if not root then
		return
	end
	local glow = root:FindFirstChild("ChefGlow")
	if on and not glow then
		local light = Instance.new("PointLight")
		light.Name = "ChefGlow"
		light.Color = Color3.fromRGB(255, 226, 170)
		light.Brightness = 1.3
		light.Range = 13
		light.Shadows = false
		light.Parent = root
	elseif not on and glow then
		glow:Destroy()
	end
end

local function hasBlackouts(level: Types.LevelDef): boolean
	return level.twist ~= nil and level.twist.kind == "blackout"
end

-- Hazards ---------------------------------------------------------------------------------

-- Walk at `multiplier` times the speed the chef had before any hazard touched them.
local function setPace(userId: number, humanoid: Humanoid?, multiplier: number)
	local was = slowed[userId]
	if was and (humanoid == nil or was.humanoid ~= humanoid or multiplier == 1) then
		if was.humanoid.Parent then
			was.humanoid.WalkSpeed = was.base
		end
		slowed[userId] = nil
		was = nil
	end
	if multiplier == 1 or humanoid == nil then
		return
	end
	if not was then
		was = { humanoid = humanoid, base = humanoid.WalkSpeed, multiplier = 1 }
		slowed[userId] = was
	end
	if was.multiplier ~= multiplier then
		was.multiplier = multiplier
		humanoid.WalkSpeed = was.base * multiplier
	end
end

local function clearHazards()
	for userId in slowed do
		setPace(userId, nil, 1)
	end
	table.clear(stunnedUntil)
	table.clear(immuneUntil)
end

function Kitchen.stunned(userId: number): boolean
	local untilTime = stunnedUntil[userId]
	return untilTime ~= nil and os.clock() < untilTime
end

-- Seconds into the round, by the clock the hazards run on (nil: not started).
function Kitchen.hazardTime(): number?
	return if hazardStart then Workspace:GetServerTimeNow() - hazardStart else nil
end

-- Everyone a hazard can catch: the chefs, and the test experience's stand-ins.
local function caught(): { { id: number, body: Model? } }
	local out = {}
	for _, player in Chefs.list() do
		table.insert(out, { id = player.UserId, body = player.Character })
	end
	for id, body in bodies do
		table.insert(out, { id = id, body = body })
	end
	return out
end

local function stepHazards(loaded: Loaded)
	local t = Kitchen.hazardTime()
	if not t then
		return
	end
	local parsed = loaded.built.parsed
	local actives = Hazards.at(loaded.level, parsed, t)
	local now = os.clock()
	for _, chef in caught() do
		local userId = chef.id
		local body = chef.body
		local hrp = body and body:FindFirstChild("HumanoidRootPart")
		local root = if hrp and hrp:IsA("BasePart") then hrp else nil
		local humanoid = body and body:FindFirstChildOfClass("Humanoid")
		local stun, slow = false, false
		if root then
			local x, z = Hazards.cellOf(parsed, root.Position, Config.CELL)
			for _, hazard in actives do
				if Hazards.covers(hazard, x, z) then
					stun = stun or Hazards.stuns(hazard)
					slow = slow or Hazards.slows(hazard)
				end
			end
		end
		if stun and now >= (immuneUntil[userId] or 0) and now >= (stunnedUntil[userId] or 0) then
			stunnedUntil[userId] = now + Hazards.STUN
			immuneUntil[userId] = now + Hazards.STUN + Hazards.IMMUNE
			loaded.sim:stopUse(userId)
			Net.sendAll("Fx", "stunned", 0, userId)
		end
		local multiplier = if Kitchen.stunned(userId) then 0 elseif slow then Hazards.SLOW else 1
		setPace(userId, humanoid, multiplier)
	end
end

-- One invisible spawn pad per seat, so the engine itself puts a new body in the right
-- spot. Kitchen.place() still runs afterwards; this covers the frame before it.
local function buildPads(built: LevelBuilder.Built): { SpawnLocation }
	local pads: { SpawnLocation } = {}
	for index, spawn in built.spawns do
		local pad = Instance.new("SpawnLocation")
		pad.Name = "Seat" .. index
		pad.Anchored = true
		pad.CanCollide = false
		pad.CanQuery = false
		pad.CanTouch = false
		pad.Transparency = 1
		pad.Neutral = true
		pad.Duration = 0 -- no spawn force field
		pad.Size = Vector3.new(3, 0.2, 3)
		pad.CFrame = CFrame.new(spawn.Position.X, 0.1, spawn.Position.Z) * spawn.Rotation
		pad.Parent = built.model
		pads[index] = pad
	end
	return pads
end

-- Which spawn point a chef takes. Normally their seat's; in a team kitchen (split in two,
-- odd spawns on one side and even ones on the other) their place among the chefs who are
-- here, so that two chefs are always on opposite sides whatever seats they hold.
local function slotOf(player: Player, loaded: Loaded): number
	if Levels.minChefs(loaded.level) > 1 then
		local place = table.find(Chefs.list(), player)
		if place then
			return place
		end
	end
	return Chefs.seatOf(player)
end

local function assignPad(player: Player, loaded: Loaded)
	local pads = loaded.pads
	if #pads > 0 then
		player.RespawnLocation = pads[(slotOf(player, loaded) - 1) % #pads + 1]
	end
end

function Kitchen.spawnFor(player: Player): CFrame?
	local loaded = current
	if not loaded or #loaded.built.spawns == 0 then
		return nil
	end
	local spawns = loaded.built.spawns
	return spawns[(slotOf(player, loaded) - 1) % #spawns + 1]
end

function Kitchen.place(player: Player)
	local character = player.Character
	local spawn = Kitchen.spawnFor(player)
	local hrp = rootOf(player)
	if character and spawn and hrp then
		hrp.AssemblyLinearVelocity = Vector3.zero
		character:PivotTo(spawn)
	end
end

-- A stand-in chef's body, so what it carries rides in its hands (nil: it has gone).
function Kitchen.setBody(id: number, body: Model?)
	bodies[id] = body :: Model
	local loaded = current
	if loaded and body then
		loaded.view:reattach(id)
	end
end

function Kitchen.level(): Types.LevelDef?
	return if current then current.level else nil
end

function Kitchen.setActive(value: boolean)
	active = value
	local loaded = current
	if loaded then
		loaded.built.model:SetAttribute("Active", value)
		if value then
			loaded.view:resume()
			if not hazardStart and loaded.level.hazards then
				hazardStart = Workspace:GetServerTimeNow()
				loaded.built.model:SetAttribute("HazardStart", hazardStart)
			end
		end
		if not value then
			clearHazards()
			for _, player in Chefs.list() do
				loaded.sim:stopUse(player.UserId)
			end
		end
	end
end

-- Everyone in the kitchen chops and washes `multiplier` times as fast (a party boost).
-- Lasts as long as the kitchen that is loaded now.
function Kitchen.setPrepSpeed(multiplier: number)
	local loaded = current
	if loaded then
		loaded.sim:setPrepSpeed(multiplier)
	end
end

-- One chef's own pace (a game pass). Follows them from kitchen to kitchen.
function Kitchen.setChefSpeed(userId: number, multiplier: number)
	paces[userId] = if multiplier ~= 1 then multiplier else nil
	local loaded = current
	if loaded then
		loaded.sim:setPlayerSpeed(userId, multiplier)
	end
end

-- What one chef's equipped perks do for their chopping, washing and fire fighting (nil:
-- nothing). Follows them from kitchen to kitchen, on top of the pass and the party boost.
function Kitchen.setChefRates(userId: number, value: Sim.Rates?)
	rates[userId] = value
	local loaded = current
	if loaded then
		loaded.sim:setPlayerRates(userId, value)
	end
end

-- Cooked food lasts `multiplier` times as long before it burns (a party perk). Lasts as
-- long as the kitchen that is loaded now.
function Kitchen.setBurnTime(multiplier: number)
	local loaded = current
	if loaded then
		loaded.sim:setBurnTime(multiplier)
	end
end

-- How many plates the kitchen has in all (a full party gets one more).
function Kitchen.setPlates(count: number)
	local loaded = current
	if loaded then
		loaded.sim:setPlates(count)
	end
end

-- Gadgets: what the Sparkle Spray would clean, and cleaning it.
function Kitchen.dirtyPlates(): number
	local loaded = current
	return if loaded then loaded.sim:dirtyPlates() else 0
end

function Kitchen.cleanPlates(): number
	local loaded = current
	return if loaded and active then loaded.sim:cleanPlates() else 0
end

-- The model of a station in the kitchen that is loaded, for whoever decorates it.
function Kitchen.stationModel(stationId: number): Model?
	local loaded = current
	return if loaded then loaded.built.stations[stationId] else nil
end

function Kitchen.unload()
	local loaded = current
	if not loaded then
		return
	end
	current = nil
	hazardStart = nil
	clearHazards()
	loaded.view:destroy()
	loaded.built.model:Destroy()
	table.clear(spent)
	for _, player in Players:GetPlayers() do
		setGlow(player, false)
		player.RespawnLocation = nil -- the seat pads went with the kitchen
		player:SetAttribute("Held", "")
		player:SetAttribute("Using", 0)
		Chefs.setPose(player, "idle")
	end
end

function Kitchen.load(level: Types.LevelDef)
	Kitchen.unload()

	local built = LevelBuilder.build(level, Workspace)
	local view = View.new(built, level, {
		getCharacter = function(playerId)
			local player = Players:GetPlayerByUserId(playerId)
			return if player then player.Character else bodies[playerId]
		end,
		setPlayerState = function(playerId, held, using)
			local player = Players:GetPlayerByUserId(playerId)
			if player then
				player:SetAttribute("Held", held)
				player:SetAttribute("Using", using)
				Chefs.setPose(
					player,
					if held ~= "" then "carry" elseif using ~= 0 then "work" else "idle"
				)
			elseif bodies[playerId] then
				local pose = if held ~= "" then "carry" elseif using ~= 0 then "work" else "idle"
				Chefs.poseBody(bodies[playerId], pose :: any)
			end
		end,
		fx = function(name, stationId, playerId)
			if not QUIET_FX[name] then
				Net.sendAll("Fx", name, stationId, playerId)
			end
		end,
		served = function(playerId, stationId, contents)
			Kitchen.Served:Fire(playerId, stationId, contents)
		end,
		twist = function(state)
			local loaded = current
			if loaded and (not state.bridgeOpen or state.openGate ~= 0) then
				for _, player in Chefs.list() do
					local root = rootOf(player)
					if root then
						clearShut(loaded, root, state)
					end
				end
			end
		end,
	})
	local sim = Sim.new(level, built.parsed, view:listener())
	view:bind(sim)
	local loaded: Loaded =
		{ level = level, built = built, sim = sim, view = view, pads = buildPads(built) }
	current = loaded
	built.model:SetAttribute("Active", active)
	for userId, multiplier in paces do
		sim:setPlayerSpeed(userId, multiplier)
	end
	for userId, value in rates do
		sim:setPlayerRates(userId, value)
	end

	for _, player in Chefs.list() do
		sim:addPlayer(player.UserId)
		assignPad(player, loaded)
		Kitchen.place(player)
		setGlow(player, hasBlackouts(level))
	end
end

local function validStation(player: Player, stationId: unknown): (Loaded?, number)
	local loaded = current
	if not active or not loaded then
		return nil, 0
	end
	if not Net.isInteger(stationId, 1, #loaded.sim.stations) then
		return nil, 0
	end
	local id = stationId :: number
	local station = loaded.sim:getStation(id)
	if not station or not station.reachable then
		return nil, 0
	end
	if distanceTo(player, loaded, id) > Config.SERVER_REACH then
		return nil, 0
	end
	if Kitchen.stunned(player.UserId) then
		return nil, 0 -- seeing stars: hands are not working for a moment
	end
	return loaded, id
end

function Kitchen.init()
	-- Either button works a gadget; what it does is up to whoever listens (Gadgets).
	local function press(player: Player, loaded: Loaded, id: number): boolean
		local station = loaded.sim:getStation(id)
		if station and station.kind == "gadget" then
			loaded.sim:stopUse(player.UserId)
			Kitchen.GadgetPressed:Fire(player, id, station.ingredient)
			return true
		end
		return false
	end

	Net.handle("Grab", 10, 6, function(player, stationId)
		local loaded, id = validStation(player, stationId)
		if loaded and not press(player, loaded, id) then
			loaded.sim:grab(player.UserId, id)
		end
	end)

	Net.handle("Use", 10, 6, function(player, stationId)
		local loaded, id = validStation(player, stationId)
		if loaded and not press(player, loaded, id) then
			loaded.sim:use(player.UserId, id)
		end
	end)

	Net.handle("StopUse", 10, 6, function(player)
		local loaded = current
		if loaded then
			loaded.sim:stopUse(player.UserId)
		end
	end)

	-- Quick chat: one of a few fixed calls, shown over the chef's head for everyone.
	Net.handle("Shout", 1, 2, function(player, call)
		if typeof(call) ~= "string" or not table.find(Config.SHOUTS, call) then
			return
		end
		if current and rootOf(player) then
			Net.sendAll("Fx", "shout_" .. call, 0, player.UserId)
		end
	end)

	Chefs.Joined:Connect(function(player)
		local loaded = current
		if loaded then
			loaded.sim:addPlayer(player.UserId)
			assignPad(player, loaded)
		end
	end)

	-- Whatever a chef holds must come off their body before the body goes, or it falls
	-- out of the world with it. The simulation still counts it as held: it is put back
	-- in their hands when the new body arrives (CharacterReady below).
	Chefs.CharacterGone:Connect(function(player)
		local loaded = current
		if loaded then
			loaded.sim:stopUse(player.UserId)
			loaded.view:detach(player.UserId)
		end
	end)

	Chefs.Left:Connect(function(player)
		spent[player.UserId] = nil
		setPace(player.UserId, nil, 1)
		stunnedUntil[player.UserId] = nil
		immuneUntil[player.UserId] = nil
		local loaded = current
		if loaded then
			loaded.sim:removePlayer(player.UserId)
		end
	end)

	Chefs.CharacterReady:Connect(function(player, character)
		-- wait a beat so the character is fully assembled before moving it
		task.wait()
		if player.Parent ~= Players or player.Character ~= character then
			return -- left, or already on another body
		end
		Kitchen.place(player)
		local loaded = current
		if loaded then
			loaded.sim:addPlayer(player.UserId)
			loaded.view:reattach(player.UserId)
			setGlow(player, hasBlackouts(loaded.level))
		end
	end)
end

function Kitchen.start()
	RunService.Heartbeat:Connect(function(dt)
		local loaded = current
		if not loaded then
			return
		end
		if #loaded.built.parsed.portals > 0 then
			for _, player in Chefs.list() do
				local root = rootOf(player)
				if root then
					usePortals(loaded, player.UserId, root)
				end
			end
		end
		if not active then
			return
		end
		-- Chefs who wander off stop chopping / washing.
		for _, player in Players:GetPlayers() do
			local state = loaded.sim:getPlayer(player.UserId)
			if state and state.using then
				if distanceTo(player, loaded, state.using) > Config.USE_LEASH then
					loaded.sim:stopUse(player.UserId)
				end
			end
		end
		if hazardStart then
			stepHazards(loaded)
		end
		loaded.sim:step(math.min(dt, 0.1))
	end)
end

-- For tests and tooling.
function Kitchen._current(): Loaded?
	return current
end

function Kitchen._debug()
	return {
		usePortals = usePortals,
		clearBridge = clearBridge,
		stepHazards = stepHazards,
		-- put the hazards' clock `t` seconds into the round
		setHazardTime = function(t: number)
			hazardStart = Workspace:GetServerTimeNow() - t
		end,
	}
end

return Kitchen

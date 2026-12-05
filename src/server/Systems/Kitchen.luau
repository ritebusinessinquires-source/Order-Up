--!strict
-- Owns the kitchen that is currently loaded: builds the world, runs the simulation,
-- and turns validated player requests into kitchen actions.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local Types = require(Shared.Types)

local Server = script.Parent.Parent
local Sim = require(Server.Kitchen.Sim)
local View = require(Server.Kitchen.View)
local LevelBuilder = require(Server.World.LevelBuilder)
local Chefs = require(script.Parent.Chefs)

local Kitchen = {}

-- Fired when a plated dish is handed over at the pass.
Kitchen.Served = Signal.new() :: Signal.Signal<Player?, number, { string }>

type Loaded = {
	level: Types.LevelDef,
	built: LevelBuilder.Built,
	sim: Sim.Sim,
	view: View.View,
	pads: { SpawnLocation },
}

local current: Loaded? = nil
local active = false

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

local function assignPad(player: Player, loaded: Loaded)
	local pads = loaded.pads
	if #pads > 0 then
		player.RespawnLocation = pads[(Chefs.seatOf(player) - 1) % #pads + 1]
	end
end

function Kitchen.spawnFor(player: Player): CFrame?
	local loaded = current
	if not loaded or #loaded.built.spawns == 0 then
		return nil
	end
	local spawns = loaded.built.spawns
	return spawns[(Chefs.seatOf(player) - 1) % #spawns + 1]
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

function Kitchen.level(): Types.LevelDef?
	return if current then current.level else nil
end

function Kitchen.setActive(value: boolean)
	active = value
	local loaded = current
	if loaded then
		loaded.built.model:SetAttribute("Active", value)
		if not value then
			for _, player in Chefs.list() do
				loaded.sim:stopUse(player.UserId)
			end
		end
	end
end

function Kitchen.unload()
	local loaded = current
	if not loaded then
		return
	end
	current = nil
	loaded.view:destroy()
	loaded.built.model:Destroy()
	for _, player in Players:GetPlayers() do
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
			return if player then player.Character else nil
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
			end
		end,
		fx = function(name, stationId, playerId)
			if not QUIET_FX[name] then
				Net.sendAll("Fx", name, stationId, playerId)
			end
		end,
		served = function(playerId, stationId, contents)
			Kitchen.Served:Fire(Players:GetPlayerByUserId(playerId), stationId, contents)
		end,
	})
	local sim = Sim.new(level, built.parsed, view:listener())
	view:bind(sim)
	local loaded: Loaded =
		{ level = level, built = built, sim = sim, view = view, pads = buildPads(built) }
	current = loaded
	built.model:SetAttribute("Active", active)

	for _, player in Chefs.list() do
		sim:addPlayer(player.UserId)
		assignPad(player, loaded)
		Kitchen.place(player)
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
	return loaded, id
end

function Kitchen.init()
	Net.handle("Grab", 10, 6, function(player, stationId)
		local loaded, id = validStation(player, stationId)
		if loaded then
			loaded.sim:grab(player.UserId, id)
		end
	end)

	Net.handle("Use", 10, 6, function(player, stationId)
		local loaded, id = validStation(player, stationId)
		if loaded then
			loaded.sim:use(player.UserId, id)
		end
	end)

	Net.handle("StopUse", 10, 6, function(player)
		local loaded = current
		if loaded then
			loaded.sim:stopUse(player.UserId)
		end
	end)

	-- Dashing is simulated by the owning client; the server only relays the puff of dust.
	Net.handle("Dash", 2, 2, function(player)
		Net.sendAll("Fx", "dash", 0, player.UserId)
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
		end
	end)
end

function Kitchen.start()
	RunService.Heartbeat:Connect(function(dt)
		local loaded = current
		if not loaded or not active then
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
		loaded.sim:step(math.min(dt, 0.1))
	end)
end

-- For tests and tooling.
function Kitchen._current(): Loaded?
	return current
end

return Kitchen

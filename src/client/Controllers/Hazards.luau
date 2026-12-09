--!strict
-- Draws a kitchen's hazards (see Shared.Hazards): every warning is told three ways at
-- once, by shape, motion and sound, and lasts long enough to step away from.
--
--   vent   a red ring glows and pulses over the grate, wisps rise, a hiss builds;
--          then a column of steam bursts up with a blast.
--   drop   a shadow grows on the floor under a whistle, then the thing falls into it
--          and lands with a thud and a puff of dust.
--   spill  drips fall and a small puddle spreads; then the spot floods, shiny and wide,
--          and drains away again.
--
-- Also slides the chevrons on moving walkways, and spins stars round a dazed chef.
-- The server decides who is caught; nothing here changes the game.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local HazardRules = require(Shared.Hazards)
local Net = require(Shared.Net)
local Types = require(Shared.Types)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local Audio = require(script.Parent.Audio)
local Camera = require(script.Parent.Camera)
local World = require(script.Parent.World)

local Hazards = {}

local CELL = Config.CELL
local V3 = Vector3.new
local rgb = Color3.fromRGB

local RED = rgb(255, 70, 50)
local STEAM = rgb(240, 244, 250)
local WATER = rgb(92, 170, 235)
local SHADOW = rgb(10, 10, 16)

-- What falls, by the drop's `look`.
local FALLING: { [string]: { color: Color3, size: number, shape: string } } = {
	icicle = { color = rgb(190, 232, 255), size = 1.6, shape = "spike" },
	coconut = { color = rgb(122, 82, 50), size = 1.3, shape = "ball" },
	rock = { color = rgb(120, 112, 104), size = 1.5, shape = "ball" },
	crate = { color = rgb(176, 124, 70), size = 1.6, shape = "box" },
	hail = { color = rgb(226, 240, 255), size = 1.0, shape = "ball" },
	spark = { color = rgb(255, 170, 60), size = 1.0, shape = "ball" },
	pot = { color = rgb(150, 154, 162), size = 1.4, shape = "box" },
}
local FALL_TIME = 0.55 -- the last part of a drop's warning, while the thing falls
local FALL_FROM = 26 -- studs above the floor it starts falling from

type Shown = {
	key: string,
	kind: Types.HazardKind,
	parts: { BasePart },
	cells: { Vector3 },
	emitters: { ParticleEmitter },
	landed: boolean,
	blown: boolean,
}

local folder: Folder? = nil
local shown: { [string]: Shown } = {}
local parsedFor: { [string]: Grid.Parsed } = {}

local function part(size: Vector3, cf: CFrame, color: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.Parent = folder
	return p
end

-- A flat disc lying on the floor (a cylinder on its side, turned to face up).
local function disc(centre: Vector3, diameter: number, color: Color3, lift: number): Part
	local p = part(
		V3(0.04, diameter, diameter),
		CFrame.new(centre + V3(0, lift, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		color,
		Enum.PartType.Cylinder
	)
	return p
end

local function setDisc(p: BasePart, centre: Vector3, diameter: number, lift: number)
	p.Size = V3(p.Size.X, diameter, diameter)
	p.CFrame = CFrame.new(centre + V3(0, lift, 0)) * CFrame.Angles(0, 0, math.rad(90))
end

local function smoke(
	host: BasePart,
	color: Color3,
	rate: number,
	speed: number,
	size: number
): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = "rbxasset://textures/particles/smoke_main.dds"
	e.Color = ColorSequence.new(color)
	e.LightEmission = 0.2
	e.Rate = rate
	e.Lifetime = NumberRange.new(0.6, 1.1)
	e.Speed = NumberRange.new(speed * 0.7, speed)
	e.SpreadAngle = Vector2.new(12, 12)
	e.EmissionDirection = Enum.NormalId.Top
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, size * 0.4),
		NumberSequenceKeypoint.new(1, size),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Parent = host
	return e
end

local function parsedOf(level: Types.LevelDef): Grid.Parsed
	local parsed = parsedFor[level.id]
	if not parsed then
		parsed = Grid.parse(level)
		parsedFor[level.id] = parsed
	end
	return parsed
end

local function clear(entry: Shown)
	for _, p in entry.parts do
		p:Destroy()
	end
	shown[entry.key] = nil
end

local function clearAll()
	for _, entry in shown do
		clear(entry)
	end
end

-- Building each hazard's pieces when it starts warning ---------------------------------

local function newVent(entry: Shown)
	for _, centre in entry.cells do
		local ring = disc(centre, CELL * 0.5, RED, 0.2)
		ring.Material = Enum.Material.Neon
		ring.Transparency = 0.5
		ring.Name = "Ring"
		table.insert(entry.parts, ring)
		local column =
			part(V3(CELL * 0.7, 0.1, CELL * 0.7), CFrame.new(centre), STEAM, Enum.PartType.Block)
		column.Transparency = 1
		column.Material = Enum.Material.Neon
		column.Name = "Column"
		table.insert(entry.parts, column)
		local light = Instance.new("PointLight")
		light.Color = RED
		light.Range = 9
		light.Brightness = 0
		light.Shadows = false
		light.Parent = ring
		table.insert(entry.emitters, smoke(ring, STEAM, 2, 3, 1.2))
	end
end

local function newDrop(entry: Shown, look: string?)
	local what = FALLING[look or "rock"] or FALLING.rock
	for _, centre in entry.cells do
		local shadow = disc(centre, 0.6, SHADOW, 0.12)
		shadow.Transparency = 0.8
		shadow.Name = "Shadow"
		table.insert(entry.parts, shadow)
		local target = disc(centre, CELL * 0.9, RED, 0.1)
		target.Transparency = 0.85
		target.Material = Enum.Material.Neon
		target.Name = "Target"
		table.insert(entry.parts, target)
		local falling: Part
		if what.shape == "box" then
			falling = part(
				V3(what.size, what.size, what.size),
				CFrame.new(centre + V3(0, FALL_FROM, 0)),
				what.color
			)
		elseif what.shape == "spike" then
			falling = part(
				V3(what.size * 0.55, what.size * 1.8, what.size * 0.55),
				CFrame.new(centre + V3(0, FALL_FROM, 0)),
				what.color
			)
			falling.Material = Enum.Material.Ice
		else
			falling = part(
				V3(what.size, what.size, what.size),
				CFrame.new(centre + V3(0, FALL_FROM, 0)),
				what.color,
				Enum.PartType.Ball
			)
		end
		falling.Transparency = 1
		falling.Name = "Falling"
		falling:SetAttribute("Half", falling.Size.Y / 2)
		table.insert(entry.parts, falling)
	end
end

local function newSpill(entry: Shown)
	for _, centre in entry.cells do
		local puddle = disc(centre, 0.4, WATER, 0.09)
		puddle.Material = Enum.Material.Glass
		puddle.Reflectance = 0.25
		puddle.Transparency = 0.35
		puddle.Name = "Puddle"
		table.insert(entry.parts, puddle)
		local drip =
			part(V3(0.3, 0.3, 0.3), CFrame.new(centre + V3(0, 6, 0)), WATER, Enum.PartType.Ball)
		drip.Material = Enum.Material.Glass
		drip.Transparency = 0.2
		drip.Name = "Drip"
		table.insert(entry.parts, drip)
	end
end

-- Moving them along with the timetable ----------------------------------------------------

local function eachNamed(entry: Shown, name: string, fn: (BasePart, Vector3) -> ())
	local i = 0
	for _, p in entry.parts do
		if p.Name == name then
			i += 1
			fn(p, entry.cells[i])
		end
	end
end

local function updateVent(entry: Shown, hazard: HazardRules.Active, clock: number)
	if hazard.phase == "warn" then
		-- glow builds and pulses faster as the blast comes
		local pulse = 0.5 + 0.5 * math.sin(clock * (6 + 14 * hazard.progress))
		eachNamed(entry, "Ring", function(ring, centre)
			setDisc(ring, centre, CELL * (0.45 + 0.45 * hazard.progress), 0.2)
			ring.Transparency = 0.65 - 0.45 * hazard.progress * pulse
			local light = ring:FindFirstChildOfClass("PointLight")
			if light then
				light.Brightness = 2.5 * hazard.progress * pulse
			end
		end)
		for _, e in entry.emitters do
			e.Rate = 2 + 28 * hazard.progress
		end
	else
		if not entry.blown then
			entry.blown = true
			Audio.play("vent_blast", 0.06)
			for _, e in entry.emitters do
				e.Rate = 70
				e.Speed = NumberRange.new(16, 22)
				e.Size = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1.6),
					NumberSequenceKeypoint.new(1, 4),
				})
			end
		end
		local height = 8 * math.min(1, hazard.since / 0.2)
		local fade = math.clamp((hazard.left - 0.0) / 0.4, 0, 1)
		eachNamed(entry, "Column", function(column, centre)
			column.Size = V3(CELL * 0.7, height, CELL * 0.7)
			column.CFrame = CFrame.new(centre + V3(0, height / 2, 0))
			column.Transparency = 1 - 0.55 * fade
		end)
		eachNamed(entry, "Ring", function(ring)
			ring.Transparency = 0.2
			local light = ring:FindFirstChildOfClass("PointLight")
			if light then
				light.Color = STEAM
				light.Brightness = 3 * fade
			end
		end)
	end
end

local function updateDrop(entry: Shown, hazard: HazardRules.Active)
	local warnLength = hazard.def.warn
	if hazard.phase == "warn" then
		local p = hazard.progress
		eachNamed(entry, "Shadow", function(shadow, centre)
			setDisc(shadow, centre, CELL * (0.15 + 0.75 * p), 0.12)
			shadow.Transparency = 0.8 - 0.45 * p
		end)
		eachNamed(entry, "Target", function(target)
			target.Transparency = 0.9 - 0.35 * (0.5 + 0.5 * math.sin(hazard.since * 12))
		end)
		local falling = math.clamp((hazard.since - (warnLength - FALL_TIME)) / FALL_TIME, 0, 1)
		eachNamed(entry, "Falling", function(thing, centre)
			local half = thing:GetAttribute("Half") :: number
			thing.Transparency = if falling > 0 then 0 else 1
			local height = half + FALL_FROM * (1 - falling * falling)
			thing.CFrame = CFrame.new(centre + V3(0, height, 0))
				* CFrame.Angles(falling * 4, falling * 3, 0)
		end)
	else
		if not entry.landed then
			entry.landed = true
			Audio.play("drop_thud", 0.08)
			eachNamed(entry, "Shadow", function(shadow)
				local dust = smoke(shadow, rgb(200, 190, 175), 0, 8, 2.4)
				dust.SpreadAngle = Vector2.new(80, 80)
				dust:Emit(14)
				table.insert(entry.emitters, dust)
			end)
			-- a nudge of the camera when it lands near this chef
			local root = Local.root()
			if root then
				for _, centre in entry.cells do
					if (root.Position - centre).Magnitude < CELL * 2.5 then
						Camera.shake()
						break
					end
				end
			end
		end
		local fade = math.clamp(hazard.left / 0.5, 0, 1)
		eachNamed(entry, "Falling", function(thing, centre)
			local half = thing:GetAttribute("Half") :: number
			thing.CFrame = CFrame.new(centre + V3(0, half - (1 - fade) * half * 2, 0))
			thing.Transparency = 1 - fade
		end)
		eachNamed(entry, "Target", function(target)
			target.Transparency = 1
		end)
		eachNamed(entry, "Shadow", function(shadow)
			shadow.Transparency = 0.6 + 0.4 * (1 - fade)
		end)
	end
end

local function updateSpill(entry: Shown, hazard: HazardRules.Active, clock: number)
	if hazard.phase == "warn" then
		local p = hazard.progress
		eachNamed(entry, "Puddle", function(puddle, centre)
			setDisc(puddle, centre, CELL * (0.15 + 0.35 * p), 0.09)
		end)
		local fall = (clock * 1.6) % 1
		eachNamed(entry, "Drip", function(drip, centre)
			drip.CFrame = CFrame.new(centre + V3(0, 6 * (1 - fall * fall) + 0.2, 0))
			drip.Transparency = 0.2
		end)
	else
		if not entry.blown then
			entry.blown = true
			Audio.play("splash", 0.06)
		end
		local grow = math.min(1, hazard.since / 0.4)
		local drain = math.clamp(hazard.left / 1.2, 0, 1)
		eachNamed(entry, "Puddle", function(puddle, centre)
			setDisc(puddle, centre, CELL * (0.5 + 0.55 * grow) * (0.35 + 0.65 * drain), 0.09)
			puddle.Transparency = 0.35 + 0.5 * (1 - drain)
		end)
		eachNamed(entry, "Drip", function(drip)
			drip.Transparency = 1
		end)
	end
end

local WARN_SOUND: { [Types.HazardKind]: string } = {
	vent = "vent_hiss",
	drop = "drop_whistle",
	spill = "drip",
}

local function step()
	local kitchen = World.kitchen()
	local level = State.level()
	local start = if kitchen then kitchen:GetAttribute("HazardStart") else nil
	if
		not kitchen
		or not level.hazards
		or kitchen:GetAttribute("LevelId") ~= level.id
		or typeof(start) ~= "number"
		or not World.active()
	then
		if next(shown) then
			clearAll()
		end
		return
	end
	local parsed = parsedOf(level)
	local t = State.now() - start
	local clock = os.clock()
	local seen: { [string]: boolean } = {}
	for _, hazard in HazardRules.at(level, parsed, t) do
		local key = `{hazard.index}/{hazard.cycle}`
		seen[key] = true
		local entry = shown[key]
		if not entry then
			local cells: { Vector3 } = {}
			for _, c in hazard.cells do
				table.insert(cells, Grid.cellToWorld(parsed, c.x, c.z))
			end
			entry = {
				key = key,
				kind = hazard.def.kind,
				parts = {},
				cells = cells,
				emitters = {},
				landed = false,
				blown = false,
			}
			shown[key] = entry
			if hazard.def.kind == "vent" then
				newVent(entry)
			elseif hazard.def.kind == "drop" then
				newDrop(entry, hazard.def.look)
			else
				newSpill(entry)
			end
			if hazard.phase == "warn" then
				Audio.play(WARN_SOUND[hazard.def.kind], 0.05)
			end
		end
		if hazard.def.kind == "vent" then
			updateVent(entry, hazard, clock)
		elseif hazard.def.kind == "drop" then
			updateDrop(entry, hazard)
		else
			updateSpill(entry, hazard, clock)
		end
	end
	for key, entry in shown do
		if not seen[key] then
			clear(entry)
		end
	end
end

-- Walkways: chevrons that run the way the belt goes.
local function stepWalkways()
	local kitchen = World.kitchen()
	local floor = kitchen and kitchen:FindFirstChild("HazardFloor")
	if not floor then
		return
	end
	local t = State.now()
	for _, belt in floor:GetChildren() do
		if belt.Name == "Walkway" then
			local length = belt:GetAttribute("Length")
			local dir = belt:GetAttribute("Dir")
			local chevrons = belt:FindFirstChild("Chevrons")
			local surface = belt:FindFirstChild("Belt")
			if
				typeof(length) == "number"
				and typeof(dir) == "number"
				and chevrons
				and surface
				and surface:IsA("BasePart")
			then
				local left = surface.Position.X - length / 2
				local shift = (t * HazardRules.WALKWAY_SPEED * dir) % length
				for _, arm in chevrons:GetChildren() do
					local home = arm:GetAttribute("Home")
					if arm:IsA("BasePart") and typeof(home) == "CFrame" then
						local x = left + ((home.Position.X - left + shift) % length)
						arm.CFrame = home.Rotation + V3(x, home.Position.Y, home.Position.Z)
					end
				end
			end
		end
	end
end

-- Stars round a dazed chef's head for as long as they are dazed.
local function stars(userId: number)
	local character: Model? = if userId == Local.userId()
		then Local.character()
		else (function()
			local player = Players:GetPlayerByUserId(userId)
			return if player then player.Character else nil
		end)()
	local head = character and character:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end
	Audio.play("stunned", 0.08)
	local balls: { Part } = {}
	for i = 1, 3 do
		local ball = part(V3(0.45, 0.45, 0.45), head.CFrame, rgb(255, 222, 70), Enum.PartType.Ball)
		ball.Material = Enum.Material.Neon
		balls[i] = ball
	end
	local started = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.Heartbeat:Connect(function()
		local age = os.clock() - started
		if age > HazardRules.STUN or not head.Parent then
			connection:Disconnect()
			for _, ball in balls do
				ball:Destroy()
			end
			return
		end
		for i, ball in balls do
			local angle = age * 7 + i * math.pi * 2 / 3
			ball.CFrame =
				CFrame.new(head.Position + V3(math.cos(angle) * 1.1, 1.1, math.sin(angle) * 1.1))
		end
	end)
end

function Hazards.init()
	local created = Instance.new("Folder")
	created.Name = "HazardFx"
	created.Parent = Workspace
	folder = created
end

function Hazards.start()
	Net.on("Fx", function(name, _stationId, playerId)
		if name == "stunned" and typeof(playerId) == "number" then
			stars(playerId)
		end
	end)
	World.KitchenChanged:Connect(clearAll)
	Local.Frame:Connect(function()
		step()
		stepWalkways()
	end)
end

export type Status = { name: string, line: string, left: number? }

-- What to tell the chef about the hazards right now, for the chip under the clock: the one
-- that is warning or going off, or (with `quiet`) the next one due. Nil in a kitchen
-- without hazards, or outside a round.
function Hazards.status(quiet: boolean?): Status?
	local kitchen = World.kitchen()
	local level = State.level()
	local start = if kitchen then kitchen:GetAttribute("HazardStart") else nil
	if
		not kitchen
		or not level.hazards
		or kitchen:GetAttribute("LevelId") ~= level.id
		or typeof(start) ~= "number"
		or not World.active()
	then
		return nil
	end
	local t = State.now() - start
	for _, hazard in HazardRules.at(level, parsedOf(level), t) do
		if hazard.phase == "warn" then
			return { name = hazard.def.name, line = "Incoming!", left = hazard.left }
		end
	end
	for _, hazard in HazardRules.at(level, parsedOf(level), t) do
		return { name = hazard.def.name, line = "Look out!", left = nil }
	end
	if not quiet then
		return nil
	end
	local best: Status? = nil
	local soonest = math.huge
	for _, def in level.hazards do
		local since = t - HazardRules.offset(def)
		local wait = if since < 0 then -since else def.every - since % def.every
		if wait < soonest then
			soonest = wait
			best = { name = def.name, line = "Next in", left = wait }
		end
	end
	return best
end

-- For tests.
function Hazards._shown(): { [string]: Shown }
	return shown
end

function Hazards._step()
	step()
end

return Hazards

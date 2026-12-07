--!strict
-- The moving parts of a kitchen's twist: the drawbridge, portal pads, the shutters, lamps
-- and glass cases over stations that shut, swing doors, stove flares, belt arrows, the
-- lights, and whatever turns up to warn of a haunting or a raid. `build` adds them to a
-- kitchen; `apply` puts them in the state the rules say they are in (see
-- Levels.twistState).

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local Types = require(Shared.Types)
local Kit = require(script.Parent.Kit)
local Props = require(script.Parent.Props)

local Twists = {}

export type Rig = {
	level: Types.LevelDef,
	theme: Palette.Theme,
	deck: { BasePart }, -- drawbridge parts that are there while it is open
	deckWalk: { BasePart }, -- ... and what you stand on
	gates: { BasePart }, -- walls across the bridge ends while it is closed
	gateBars: { BasePart }, -- ... and what you see of them
	covers: { Cover }, -- stations that shut: serving windows, pantries, counters, the sink
	doors: { Door }, -- doorways that take turns
	flares: { BasePart }, -- rings of flame round the stoves while they run hot
	flareLights: { PointLight },
	omens: { [BasePart]: number }, -- what shows up as a warning, and how solid it gets
	arrows: { [BasePart]: CFrame }, -- belt arrows and the way they point going forwards
	lamps: { [Light]: number }, -- the kitchen's own lamps and how bright they burn
	tweens: { Tween },
	state: Types.TwistState?,
}

-- Something over a station that shuts it. The client reads the station's "Open"
-- attribute to say so before a chef tries.
type Cover = {
	station: Model,
	of: "pass" | "crate" | "counter" | "sink",
	group: number,
	lamp: BasePart?,
	parts: { [BasePart]: number }, -- what is in the way while it is shut, and how solid
	water: BasePart?, -- sinks: what drains away
}

type Door = {
	group: number,
	wall: BasePart, -- stops chefs while it is shut
	leaves: { BasePart }, -- what you see of it
	lamp: BasePart,
}

local CELL = Config.CELL
local H = Config.COUNTER_HEIGHT
local V3 = Vector3.new
local rgb = Color3.fromRGB
local FADE = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local DIM = TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

local OPEN_LAMP = rgb(96, 226, 132)
local SHUT_LAMP = rgb(238, 82, 72)
local PORTAL_A = rgb(170, 110, 255)
local PORTAL_B = rgb(72, 214, 220)
local PORTAL_IN = rgb(255, 150, 60)
local PORTAL_OUT = rgb(120, 150, 190)

local SIDES: { { dir: Grid.Dir, offset: Vector3, along: Vector3 } } = {
	{ dir = "N", offset = V3(0, 0, -CELL / 2), along = V3(1, 0, 0) },
	{ dir = "S", offset = V3(0, 0, CELL / 2), along = V3(1, 0, 0) },
	{ dir = "E", offset = V3(CELL / 2, 0, 0), along = V3(0, 0, 1) },
	{ dir = "W", offset = V3(-CELL / 2, 0, 0), along = V3(0, 0, 1) },
}

local function isBridge(parsed: Grid.Parsed, x: number, z: number): boolean
	return Grid.charAt(parsed, x, z) == "="
end

-- Drawbridge ---------------------------------------------------------------------------

local function buildBridge(rig: Rig, model: Model, parsed: Grid.Parsed)
	if #parsed.bridge == 0 then
		return
	end
	local bridge = Instance.new("Model")
	bridge.Name = "Bridge"
	local food = Palette.food

	for _, cell in parsed.bridge do
		local pos = Grid.cellToWorld(parsed, cell.x, cell.z)
		local walk =
			Props.solid(bridge, V3(CELL, 1, CELL), CFrame.new(pos + V3(0, -0.5, 0)), "Walk")
		table.insert(rig.deckWalk, walk)
		table.insert(
			rig.deck,
			Kit.mesh(
				bridge,
				"RoundSlab",
				V3(3.94, 0.5, 3.94),
				CFrame.new(pos + V3(0, -0.25, 0)),
				if (cell.x + cell.z) % 2 == 0 then food.wood else food.woodLight,
				{ shadow = false }
			)
		)
		table.insert(
			rig.deck,
			Kit.block(bridge, V3(CELL, 0.6, 0.8), CFrame.new(pos + V3(0, -0.8, 0)), food.woodDark)
		)

		for _, side in SIDES do
			local o = Grid.OFFSET[side.dir]
			local nx, nz = cell.x + o.x, cell.z + o.z
			local mid = pos + side.offset
			local facing = CFrame.lookAt(mid, mid + side.along)
			if isBridge(parsed, nx, nz) then
				continue
			elseif Grid.isFloor(parsed, nx, nz) then
				-- an end of the bridge: a gate that shuts while the bridge is up
				local gate = Props.solid(
					bridge,
					V3(0.8, 18, CELL + 0.6),
					facing * CFrame.new(0, 8, 0),
					"Gate"
				)
				gate.CanCollide = false
				table.insert(rig.gates, gate)
				local bar = Kit.mesh(
					bridge,
					"Pill",
					V3(0.5, CELL - 0.4, 0.5),
					facing * CFrame.new(0, 2.0, 0) * CFrame.Angles(math.rad(90), 0, 0),
					Palette.ui.tomato,
					{ shadow = false }
				)
				bar.Transparency = 1
				table.insert(rig.gateBars, bar)
			else
				-- an open side: a rail that comes and goes with the deck
				local wall = Props.solid(
					bridge,
					V3(0.8, 18, CELL + 0.6),
					facing * CFrame.new(0, 8, 0),
					"Wall"
				)
				table.insert(rig.deckWalk, wall)
				table.insert(
					rig.deck,
					Kit.mesh(
						bridge,
						"Pill",
						V3(0.34, CELL, 0.34),
						facing * CFrame.new(0, 1.7, 0) * CFrame.Angles(math.rad(90), 0, 0),
						rig.theme.rail
					)
				)
				for _, along in { -1, 1 } do
					table.insert(
						rig.deck,
						Kit.mesh(
							bridge,
							"SoftCyl",
							V3(0.5, 2.0, 0.5),
							facing * CFrame.new(0, 1.0, along * CELL / 2),
							rig.theme.rail
						)
					)
				end
			end
		end
	end

	bridge.Parent = model
end

-- Portals ------------------------------------------------------------------------------

local function pad(parent: Instance, pos: Vector3, color: Color3, glow: boolean)
	Kit.cyl(parent, 3.3, 0.16, CFrame.new(pos + V3(0, 0.08, 0)), Palette.ui.ink, { shadow = false })
	local disc = Kit.cyl(parent, 2.8, 0.2, CFrame.new(pos + V3(0, 0.12, 0)), color, {
		material = Enum.Material.Neon,
		shadow = false,
		name = "PortalDisc",
	})
	if glow then
		Kit.mesh(parent, "Torus", V3(3.4, 0.4, 3.4), CFrame.new(pos + V3(0, 0.5, 0)), color, {
			material = Enum.Material.Neon,
			shadow = false,
		})
		local beam = Kit.cyl(parent, 2.4, 5, CFrame.new(pos + V3(0, 2.7, 0)), color, {
			material = Enum.Material.Neon,
			shadow = false,
			name = "PortalBeam",
		})
		beam.Transparency = 0.82
		Kit.light(disc, color, 1.4, 12)
	end
end

local function buildPortals(model: Model, parsed: Grid.Parsed)
	if #parsed.portals == 0 then
		return
	end
	local portals = Instance.new("Model")
	portals.Name = "Portals"
	for index, portal in parsed.portals do
		local pos = Grid.cellToWorld(parsed, portal.x, portal.z)
		local color = if portal.oneWay
			then PORTAL_IN
			elseif index % 2 == 1 then PORTAL_A
			else PORTAL_B
		pad(portals, pos, color, true)
	end
	for _, landing in parsed.landings do
		pad(portals, Grid.cellToWorld(parsed, landing.x, landing.z), PORTAL_OUT, false)
	end
	portals.Parent = model
end

-- Stations that shut --------------------------------------------------------------------

local SHUTTER = rgb(70, 62, 92)
local SLAT = rgb(104, 96, 130)
local GLASS = rgb(196, 232, 255)

local function lampOn(station: Model, at: CFrame, pole: number): BasePart
	local lamp = Kit.ball(station, 0.9, at, OPEN_LAMP, {
		material = Enum.Material.Neon,
		shadow = false,
		name = "WindowLamp",
	})
	Kit.cyl(station, 0.3, pole, at * CFrame.new(0, -pole / 2 - 0.3, 0), Palette.ui.ink)
	return lamp
end

-- A roller shutter lying over the station at height `y`.
local function shutterOn(cover: Cover, origin: CFrame, y: number)
	local station = cover.station
	local shutter = Kit.block(
		station,
		V3(3.7, 0.22, 3.7),
		origin * CFrame.new(0, y, 0),
		SHUTTER,
		{ name = "Shutter", shadow = false }
	)
	shutter.Transparency = 1
	cover.parts[shutter] = 0
	for _, x in { -1.1, 0, 1.1 } do
		local slat = Kit.block(
			station,
			V3(0.14, 0.26, 3.7),
			origin * CFrame.new(x, y + 0.01, 0),
			SLAT,
			{ name = "ShutterSlat", shadow = false }
		)
		slat.Transparency = 1
		cover.parts[slat] = 0
	end
end

local function buildCovers(
	rig: Rig,
	parsed: Grid.Parsed,
	stations: { [number]: Model },
	of: "pass" | "crate" | "counter" | "sink"
)
	for _, cell in parsed.stations do
		local station = stations[cell.id]
		local hit = station and station.PrimaryPart
		if cell.kind ~= of or not cell.reachable or not station or not hit then
			continue
		end
		local origin = hit.CFrame * CFrame.new(0, -H / 2, 0)
		local cover: Cover =
			{ station = station, of = of, group = cell.group, lamp = nil, parts = {}, water = nil }
		if of == "pass" then
			cover.lamp = lampOn(station, origin * CFrame.new(-1.2, H + 1.5, -1.3), 1.2)
			shutterOn(cover, origin, H + 0.16)
		elseif of == "crate" then
			-- (above the crate and what is piled in it)
			cover.lamp = lampOn(station, origin * CFrame.new(-1.3, H + 2.4, -1.3), 1.9)
			shutterOn(cover, origin, H + 1.5)
		elseif of == "sink" then
			cover.lamp = lampOn(station, origin * CFrame.new(1.3, H + 1.5, -1.3), 1.2)
			local water = station:FindFirstChild("Water")
			if water and water:IsA("BasePart") then
				cover.water = water
			end
		else
			-- a glass case: what is under it can be seen, and not touched
			local case = Kit.block(
				station,
				V3(3.6, 2.5, 3.6),
				origin * CFrame.new(0, H + 1.25, 0),
				GLASS,
				{ name = "Case", shadow = false }
			)
			case.Transparency = 1
			cover.parts[case] = 0.55
			local lid = Kit.block(
				station,
				V3(3.74, 0.22, 3.74),
				origin * CFrame.new(0, H + 2.6, 0),
				SHUTTER,
				{ name = "CaseLid", shadow = false }
			)
			lid.Transparency = 1
			cover.parts[lid] = 0
		end
		table.insert(rig.covers, cover)
	end
end

local function isOpen(cover: Cover, state: Types.TwistState): boolean
	if cover.of == "pass" then
		return state.openGroup == 0 or state.openGroup == cover.group
	elseif cover.of == "crate" then
		return state.openCrates == 0 or state.openCrates == cover.group
	elseif cover.of == "sink" then
		return state.water
	end
	return not state.lids
end

-- Swing doors ------------------------------------------------------------------------------

local function buildDoors(rig: Rig, model: Model, parsed: Grid.Parsed)
	if #parsed.gates == 0 then
		return
	end
	local doors = Instance.new("Model")
	doors.Name = "Doors"
	for _, gate in parsed.gates do
		local pos = Grid.cellToWorld(parsed, gate.x, gate.z)
		-- the door stands across the way through
		local through = if Grid.isFloor(parsed, gate.x - 1, gate.z)
				or Grid.isFloor(parsed, gate.x + 1, gate.z)
			then V3(1, 0, 0)
			else V3(0, 0, 1)
		local frame = CFrame.lookAt(pos, pos + through)
		local wall = Props.solid(doors, V3(CELL, 18, 1.2), frame * CFrame.new(0, 8, 0), "Door")
		local leaves: { BasePart } = {}
		for _, side in { -1, 1 } do
			local leaf = Kit.mesh(
				doors,
				"RoundBox",
				V3(CELL / 2 - 0.12, 2.5, 0.4),
				frame * CFrame.new(side * CELL / 4, 1.9, 0),
				rig.theme.accent,
				{ name = "Leaf", shadow = false }
			)
			table.insert(leaves, leaf)
			-- the posts and the beam stay put
			Kit.mesh(
				doors,
				"SoftCyl",
				V3(0.5, H + 1.7, 0.5),
				frame * CFrame.new(side * (CELL / 2 - 0.1), (H + 1.7) / 2, 0),
				rig.theme.rail
			)
		end
		Kit.mesh(
			doors,
			"RoundBox",
			V3(CELL + 0.5, 0.5, 0.6),
			frame * CFrame.new(0, H + 1.8, 0),
			rig.theme.rail
		)
		local lamp = Kit.ball(doors, 0.9, frame * CFrame.new(0, H + 2.4, 0), OPEN_LAMP, {
			material = Enum.Material.Neon,
			shadow = false,
			name = "DoorLamp",
		})
		table.insert(rig.doors, { group = gate.group, wall = wall, leaves = leaves, lamp = lamp })
	end
	doors.Parent = model
end

-- Flares, ghosts and raccoons ----------------------------------------------------------------

local function buildFlares(rig: Rig, parsed: Grid.Parsed, stations: { [number]: Model })
	for _, cell in parsed.stations do
		local station = stations[cell.id]
		local hit = station and station.PrimaryPart
		if hit and station and (cell.kind == "grill" or cell.kind == "pot") then
			local origin = hit.CFrame * CFrame.new(0, -H / 2, 0)
			local ring = Kit.mesh(
				station,
				"Torus",
				V3(3.7, 0.4, 3.7),
				origin * CFrame.new(0, H + 0.12, 0),
				Palette.food.ember,
				{ material = Enum.Material.Neon, shadow = false, name = "Flare" }
			)
			ring.Transparency = 1
			table.insert(rig.flares, ring)
			local light = Kit.light(hit, rgb(255, 120, 50), 0, 12)
			light.Name = "FlareGlow"
			table.insert(rig.flareLights, light)
		end
	end
end

-- Something that fades in as a warning and out again afterwards.
local function omen(rig: Rig, part: BasePart, solidity: number)
	part.Transparency = 1
	rig.omens[part] = solidity
end

-- Little ghosts hanging over the counters while the poltergeist winds up.
local function buildGhosts(rig: Rig, model: Model, parsed: Grid.Parsed)
	local ghosts = Instance.new("Model")
	ghosts.Name = "Ghosts"
	local counters: { Grid.StationCell } = {}
	for _, cell in parsed.stations do
		local inside = cell.z > 0 and cell.z < parsed.height - 1
		if cell.kind == "counter" and cell.reachable and inside then
			table.insert(counters, cell)
		end
	end
	local want = math.min(5, #counters)
	local pale = rgb(196, 255, 214)
	local glow: Kit.Options = { material = Enum.Material.Neon, shadow = false, name = "Ghost" }
	for index = 1, want do
		local cell = counters[math.floor((index - 0.5) * #counters / want) + 1]
		local at = CFrame.new(Grid.cellToWorld(parsed, cell.x, cell.z) + V3(0, H + 4.2, 0))
		omen(rig, Kit.ball(ghosts, 1.7, at, pale, glow), 0.3)
		local tail = at * CFrame.new(0, -1.0, 0) * CFrame.Angles(math.rad(180), 0, 0)
		omen(rig, Kit.mesh(ghosts, "Cone", V3(1.5, 1.6, 1.5), tail, pale, glow), 0.45)
		for _, side in { -1, 1 } do
			-- (eyes on the camera's side)
			local eye = at * CFrame.new(side * 0.34, 0.12, 0.74)
			omen(rig, Kit.ball(ghosts, 0.3, eye, Palette.ui.ink, { shadow = false }), 0)
		end
	end
	ghosts.Parent = model
end

-- Raccoons peering over the far worktop while a raid is on its way.
local function buildRaccoons(rig: Rig, model: Model, parsed: Grid.Parsed)
	local raccoons = Instance.new("Model")
	raccoons.Name = "Raccoons"
	local spots: { number } = {}
	for x = 1, parsed.width - 2 do
		local clear = true
		for dx = -1, 1 do
			local near = Grid.stationAt(parsed, x + dx, 0)
			clear = clear and near ~= nil and near.kind ~= "pass"
		end
		if clear then
			table.insert(spots, x)
		end
	end
	local want = math.min(4, #spots)
	local fur, mask = rgb(126, 124, 138), rgb(52, 48, 62)
	local plain: Kit.Options = { shadow = false, name = "Raccoon" }
	local bright: Kit.Options =
		{ material = Enum.Material.Neon, shadow = false, name = "RaccoonEye" }
	for index = 1, want do
		local x = spots[math.floor((index - 0.5) * #spots / want) + 1]
		local at = CFrame.new(Grid.cellToWorld(parsed, x, 0) + V3(0, H + 0.9, -CELL / 2 - 1.2))
		omen(rig, Kit.ball(raccoons, 2.1, at, fur, plain), 0)
		omen(rig, Kit.ball(raccoons, 2.6, at * CFrame.new(0, -2.1, -0.3), fur, plain), 0)
		local band = at * CFrame.new(0, 0.2, 0.9)
		omen(rig, Kit.block(raccoons, V3(1.9, 0.5, 0.3), band, mask, plain), 0)
		for _, side in { -1, 1 } do
			omen(rig, Kit.ball(raccoons, 0.7, at * CFrame.new(side * 0.75, 1.0, 0), fur, plain), 0)
			local eye = at * CFrame.new(side * 0.45, 0.22, 1.02)
			omen(rig, Kit.ball(raccoons, 0.34, eye, rgb(255, 226, 96), bright), 0)
		end
	end
	raccoons.Parent = model
end

-- Public -------------------------------------------------------------------------------

function Twists.build(
	model: Model,
	parsed: Grid.Parsed,
	level: Types.LevelDef,
	theme: Palette.Theme,
	stations: { [number]: Model }
): Rig
	local rig: Rig = {
		level = level,
		theme = theme,
		deck = {},
		deckWalk = {},
		gates = {},
		gateBars = {},
		covers = {},
		doors = {},
		flares = {},
		flareLights = {},
		omens = {},
		arrows = {},
		lamps = {},
		tweens = {},
		state = nil,
	}
	for _, lamp in model:GetDescendants() do
		if lamp:IsA("Light") and lamp.Name == "DecorLamp" then
			rig.lamps[lamp] = lamp.Brightness
		end
	end
	buildBridge(rig, model, parsed)
	buildPortals(model, parsed)
	buildDoors(rig, model, parsed)

	local kind = if level.twist then level.twist.kind else nil
	if kind == "windows" then
		buildCovers(rig, parsed, stations, "pass")
	elseif kind == "pantry" then
		buildCovers(rig, parsed, stations, "crate")
	elseif kind == "pressure" then
		buildCovers(rig, parsed, stations, "sink")
	elseif kind == "lids" then
		buildCovers(rig, parsed, stations, "counter")
	elseif kind == "flare" then
		buildFlares(rig, parsed, stations)
	elseif kind == "haunt" then
		buildGhosts(rig, model, parsed)
	elseif kind == "raid" then
		buildRaccoons(rig, model, parsed)
	elseif kind == "reverse" then
		for _, cell in parsed.stations do
			local station = stations[cell.id]
			if cell.kind == "belt" and station then
				for _, part in station:GetChildren() do
					if part:IsA("BasePart") and part.Name == "Arrow" then
						rig.arrows[part] = part.CFrame
					end
				end
			end
		end
	elseif kind == "blackout" then
		-- something to steer by when the lights are out
		for _, cell in parsed.stations do
			local station = stations[cell.id]
			local hit = station and station.PrimaryPart
			if hit and (cell.kind == "grill" or cell.kind == "pot") then
				Kit.light(hit, rgb(255, 150, 80), 1.1, 11)
			elseif hit and cell.kind == "pass" then
				Kit.light(hit, rgb(255, 214, 120), 1.2, 12)
			end
		end
	end

	model:SetAttribute("Twist", kind or "")
	Twists.apply(rig, Levels.twistState(level, 1), true)
	return rig
end

local function fade(rig: Rig, part: BasePart, transparency: number, instant: boolean)
	if instant then
		part.Transparency = transparency
	else
		local tween = TweenService:Create(part, FADE, { Transparency = transparency })
		table.insert(rig.tweens, tween)
		tween:Play()
	end
end

-- Puts the moving parts where `state` says they are. `instant` skips the animation.
function Twists.apply(rig: Rig, state: Types.TwistState, instant: boolean)
	local before = rig.state
	rig.state = state
	for _, tween in rig.tweens do
		tween:Cancel()
	end
	table.clear(rig.tweens)

	-- drawbridge
	local open = state.bridgeOpen
	for _, part in rig.deck do
		fade(rig, part, if open then 0 else 1, instant)
	end
	for _, part in rig.deckWalk do
		part.CanCollide = open
	end
	for _, part in rig.gates do
		part.CanCollide = not open
	end
	for _, part in rig.gateBars do
		fade(rig, part, if open then 1 else 0, instant)
	end

	-- serving windows, pantries, covered counters and the sink
	for _, cover in rig.covers do
		local serving = isOpen(cover, state)
		if cover.lamp then
			cover.lamp.Color = if serving then OPEN_LAMP else SHUT_LAMP
		end
		for part, solidity in cover.parts do
			fade(rig, part, if serving then 1 else solidity, instant)
		end
		if cover.water then
			fade(rig, cover.water, if serving then 0.2 else 1, instant)
		end
		-- the client reads this to say "Closed" before a chef tries
		cover.station:SetAttribute("Open", serving)
	end

	-- swing doors
	for _, door in rig.doors do
		local swung = state.openGate == 0 or state.openGate == door.group
		door.wall.CanCollide = not swung
		door.lamp.Color = if swung then OPEN_LAMP else SHUT_LAMP
		for _, leaf in door.leaves do
			fade(rig, leaf, if swung then 1 else 0, instant)
		end
	end

	-- stoves running hot
	local hot = state.heat > 1
	for _, ring in rig.flares do
		fade(rig, ring, if hot then 0.1 else 1, instant)
	end
	for _, light in rig.flareLights do
		light.Brightness = if hot then 1.8 else 0
	end

	-- ghosts and raccoons show themselves while they are on their way
	for part, solidity in rig.omens do
		fade(rig, part, if state.warning then solidity else 1, instant)
	end

	-- belts
	if not before or before.reversed ~= state.reversed then
		local turn = CFrame.Angles(0, if state.reversed then math.pi else 0, 0)
		for arrow, forward in rig.arrows do
			arrow.CFrame = forward * turn
		end
	end

	-- lights
	if rig.level.twist and rig.level.twist.kind == "blackout" then
		local look = rig.theme.lighting
		local lit = Palette.lit(rig.theme)
		for lamp, brightness in rig.lamps do
			lamp.Brightness = if state.dark then 0 else brightness
		end
		local goal = if state.dark
			then {
				Brightness = 0.02,
				Ambient = rgb(16, 16, 30),
				OutdoorAmbient = rgb(18, 18, 34),
				ExposureCompensation = -0.9,
			}
			else {
				Brightness = lit.brightness,
				Ambient = lit.ambient,
				OutdoorAmbient = lit.outdoorAmbient,
				ExposureCompensation = look.exposure,
			}
		if instant then
			for property, value in goal :: { [string]: any } do
				(Lighting :: any)[property] = value
			end
		else
			local tween = TweenService:Create(Lighting, DIM, goal :: { [string]: any })
			table.insert(rig.tweens, tween)
			tween:Play()
		end
	end
end

function Twists.destroy(rig: Rig)
	for _, tween in rig.tweens do
		tween:Cancel()
	end
	table.clear(rig.tweens)
end

return Twists

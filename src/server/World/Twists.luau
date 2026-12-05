--!strict
-- The moving parts of a kitchen's twist: the drawbridge, portal pads, serving-window
-- shutters, belt arrows and the lights. `build` adds them to a kitchen; `apply` puts them
-- in the state the rules say they are in (see Levels.twistState).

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
	lamps: { [number]: { BasePart } }, -- serving-window lamps, by window group
	shutters: { [number]: { BasePart } },
	passes: { [number]: { Model } }, -- the pass stations behind each window
	arrows: { [BasePart]: CFrame }, -- belt arrows and the way they point going forwards
	tweens: { Tween },
	state: Types.TwistState?,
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

-- Serving windows ------------------------------------------------------------------------

local function buildWindows(rig: Rig, parsed: Grid.Parsed, stations: { [number]: Model })
	for _, cell in parsed.stations do
		local station = stations[cell.id]
		local hit = station and station.PrimaryPart
		if cell.kind ~= "pass" or not station or not hit then
			continue
		end
		local origin = hit.CFrame * CFrame.new(0, -H / 2, 0)
		local group = cell.group
		rig.lamps[group] = rig.lamps[group] or {}
		rig.shutters[group] = rig.shutters[group] or {}
		rig.passes[group] = rig.passes[group] or {}
		table.insert(rig.passes[group], station)

		local lamp = Kit.ball(station, 0.9, origin * CFrame.new(-1.2, H + 1.5, -1.3), OPEN_LAMP, {
			material = Enum.Material.Neon,
			shadow = false,
			name = "WindowLamp",
		})
		Kit.cyl(station, 0.3, 1.2, origin * CFrame.new(-1.2, H + 0.6, -1.3), Palette.ui.ink)
		table.insert(rig.lamps[group], lamp)

		local shutter = Kit.block(
			station,
			V3(3.7, 0.22, 3.7),
			origin * CFrame.new(0, H + 0.16, 0),
			rgb(70, 62, 92),
			{ name = "Shutter", shadow = false }
		)
		shutter.Transparency = 1
		table.insert(rig.shutters[group], shutter)
		for _, x in { -1.1, 0, 1.1 } do
			local slat = Kit.block(
				station,
				V3(0.14, 0.26, 3.7),
				origin * CFrame.new(x, H + 0.17, 0),
				rgb(104, 96, 130),
				{ name = "ShutterSlat", shadow = false }
			)
			slat.Transparency = 1
			table.insert(rig.shutters[group], slat)
		end
	end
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
		lamps = {},
		shutters = {},
		passes = {},
		arrows = {},
		tweens = {},
		state = nil,
	}
	buildBridge(rig, model, parsed)
	buildPortals(model, parsed)

	local kind = if level.twist then level.twist.kind else nil
	if kind == "windows" then
		buildWindows(rig, parsed, stations)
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

	-- serving windows
	for group, lamps in rig.lamps do
		local serving = state.openGroup == 0 or state.openGroup == group
		for _, lamp in lamps do
			lamp.Color = if serving then OPEN_LAMP else SHUT_LAMP
		end
		for _, part in rig.shutters[group] do
			fade(rig, part, if serving then 1 else 0, instant)
		end
		-- the client reads this to say "Closed" before a chef tries
		for _, station in rig.passes[group] do
			station:SetAttribute("Open", serving)
		end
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
		local goal = if state.dark
			then {
				Brightness = 0.02,
				Ambient = rgb(16, 16, 30),
				OutdoorAmbient = rgb(18, 18, 34),
				ExposureCompensation = -0.9,
			}
			else {
				Brightness = look.brightness,
				Ambient = look.ambient,
				OutdoorAmbient = look.outdoorAmbient,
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

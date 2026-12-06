--!strict
-- Builds the kitchen furniture: one model per station cell. Geometry is authored in the
-- station's own frame (origin on the floor at the cell centre, front = -Z, toward the chef).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Palette = require(Shared.Palette)
local Types = require(Shared.Types)
local Food = require(script.Parent.Food)
local Gadgets = require(Shared.Gadgets)
local Kit = require(script.Parent.Kit)

local Stations = {}

local C = Palette.food
local H = Config.COUNTER_HEIGHT
local V3 = Vector3.new
local rgb = Color3.fromRGB

local EMBER_OFF = rgb(120, 56, 48)

local function yaw(degrees: number): CFrame
	return CFrame.Angles(0, math.rad(degrees), 0)
end

local shade = Palette.shade
local WOOD = { material = Enum.Material.Wood }
local METAL = { material = Enum.Material.Metal, reflectance = 0.12 }
local STONE = { material = Enum.Material.Slate }
local FRONT = -1.9 -- z of a cabinet's front face, in its own frame

-- What each kind of cabinet is made of: { body, worktop }.
local MATERIALS: { [Palette.Cabinet]: { Kit.Options? } } = {
	drawers = { WOOD, { material = Enum.Material.Marble } },
	doors = { nil, { reflectance = 0.08 } },
	steel = { METAL, METAL },
	stone = { STONE, { material = Enum.Material.Slate } },
	planks = { { material = Enum.Material.WoodPlanks }, WOOD },
	bamboo = { WOOD, WOOD },
	pod = { { reflectance = 0.15 }, { reflectance = 0.2 } },
	ice = { { material = Enum.Material.Ice }, { material = Enum.Material.Glacier } },
}

-- A panel, handle or trim piece on the front of a cabinet: `x`, `y` centre, `w` x `h`.
local function front(
	model: Model,
	origin: CFrame,
	x: number,
	y: number,
	w: number,
	h: number,
	color: Color3,
	proud: number,
	options: Kit.Options?
): BasePart
	local options2: Kit.Options = if options then table.clone(options) else {}
	options2.shadow = false
	return Kit.block(
		model,
		V3(w, h, proud),
		origin * CFrame.new(x, y, FRONT - proud / 2),
		color,
		options2
	)
end

-- One cabinet with its worktop, fitted out the way the kitchen's theme says: a kick
-- board, a carcass, fronts (drawers, doors, slats...) with handles, and the top.
local function counter(
	model: Model,
	origin: CFrame,
	theme: Palette.Theme,
	body: Color3,
	top: Color3
)
	local style = Palette.style(theme)
	local kind = style.cabinet
	local made = MATERIALS[kind]
	local low, high = 0.4, H - 0.42 -- the carcass runs between the kick board and the top
	local tall = high - low
	local mid = (low + high) / 2

	Kit.block(model, V3(4, low, 3.6), origin * CFrame.new(0, low / 2, 0.2), shade(body, -0.55))
	Kit.block(model, V3(4, tall, 3.9), origin * CFrame.new(0, mid, 0.05), body, made[1])
	Kit.block(model, V3(4, 0.42, 4.06), origin * CFrame.new(0, H - 0.21, -0.03), top, made[2])

	local light, dark = shade(body, 0.14), shade(body, -0.22)
	local handle = style.handle
	if kind == "drawers" then
		-- a drawer over a door, each with its own pull
		front(model, origin, 0, high - 0.42, 3.5, 0.6, light, 0.1, WOOD)
		front(model, origin, 0, low + (tall - 0.9) / 2 + 0.06, 3.5, tall - 1.02, light, 0.1, WOOD)
		front(model, origin, 0, high - 0.42, 1.1, 0.14, handle, 0.26, METAL)
		front(model, origin, 1.25, high - 1.15, 0.16, 0.62, handle, 0.26, METAL)
	elseif kind == "doors" then
		for _, side in { -1, 1 } do
			front(model, origin, side * 0.93, mid, 1.7, tall - 0.3, light, 0.1)
			front(model, origin, side * 0.28, mid + 0.35, 0.14, 0.9, handle, 0.26, METAL)
		end
		front(model, origin, 0, high - 0.08, 4, 0.12, handle, 0.06, METAL)
	elseif kind == "steel" then
		front(model, origin, 0, mid + 0.2, 3.6, tall - 0.75, light, 0.08, METAL)
		front(model, origin, 0, high - 0.5, 3.0, 0.14, handle, 0.3, METAL)
		for i = 0, 2 do
			front(model, origin, 0, low + 0.14 + i * 0.16, 2.2, 0.06, dark, 0.04)
		end
	elseif kind == "stone" then
		-- dressed blocks in two courses, under a darker lintel
		front(model, origin, 0, high - 0.2, 4, 0.4, dark, 0.14, STONE)
		front(model, origin, -1.0, mid + 0.25, 1.86, 0.9, light, 0.1, STONE)
		front(model, origin, 1.0, mid + 0.25, 1.86, 0.9, shade(body, 0.05), 0.1, STONE)
		front(model, origin, 0, low + 0.5, 2.6, 0.84, shade(body, 0.08), 0.1, STONE)
		front(
			model,
			origin,
			0,
			mid + 0.25,
			0.3,
			0.3,
			handle,
			0.2,
			{ material = Enum.Material.Neon }
		)
	elseif kind == "planks" then
		for i = 0, 3 do
			local tone = if i % 2 == 0 then light else shade(body, 0.04)
			front(model, origin, -1.47 + i * 0.98, mid, 0.92, tall - 0.12, tone, 0.1, WOOD)
		end
		front(model, origin, 0, high - 0.5, 3.9, 0.26, dark, 0.18, WOOD)
		front(model, origin, 0, low + 0.42, 3.9, 0.26, dark, 0.18, WOOD)
		for _, x in { -1.6, 1.6 } do
			front(model, origin, x, high - 0.5, 0.14, 0.14, handle, 0.24, METAL)
			front(model, origin, x, low + 0.42, 0.14, 0.14, handle, 0.24, METAL)
		end
	elseif kind == "bamboo" then
		for i = 0, 5 do
			local tone = if i % 2 == 0 then light else shade(body, 0.02)
			Kit.mesh(
				model,
				"SoftCyl",
				V3(0.6, tall - 0.06, 0.6),
				origin * CFrame.new(-1.65 + i * 0.66, mid, FRONT - 0.12),
				tone,
				{ shadow = false }
			)
		end
		front(model, origin, 0, high - 0.55, 4, 0.16, handle, 0.5)
		front(model, origin, 0, low + 0.5, 4, 0.16, handle, 0.5)
	elseif kind == "pod" then
		front(model, origin, 0, mid, 3.6, tall - 0.4, dark, 0.08, { reflectance = 0.2 })
		local glow = { material = Enum.Material.Neon }
		front(model, origin, 0, high - 0.5, 3.1, 0.12, handle, 0.14, glow)
		front(model, origin, -1.3, low + 0.45, 0.3, 0.3, handle, 0.14, glow)
		front(model, origin, 0.35, low + 0.45, 2.0, 0.1, shade(body, 0.3), 0.12)
	else -- ice: cut facets
		local ice = { material = Enum.Material.Ice, transparency = 0.15 }
		front(model, origin, -0.95, mid + 0.15, 1.7, tall - 0.6, light, 0.12, ice)
		front(model, origin, 0.95, mid - 0.1, 1.7, tall - 0.5, shade(body, 0.28), 0.16, ice)
		front(model, origin, 0, high - 0.12, 4, 0.2, shade(body, 0.4), 0.2, ice)
	end
end

local function emitter(parent: Instance, name: string): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Enabled = false
	e.EmissionDirection = Enum.NormalId.Top
	e.LightEmission = 0.2
	e.Parent = parent
	return e
end

local function addCookFx(hit: BasePart, height: number, boil: boolean)
	local point = Kit.attachment(hit, "FxPoint", V3(0, height - H / 2, 0))

	local steam = emitter(point, "Steam")
	steam.Rate = if boil then 9 else 6
	steam.Lifetime = NumberRange.new(0.9, 1.5)
	steam.Speed = NumberRange.new(2, 3.5)
	steam.SpreadAngle = Vector2.new(22, 22)
	steam.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 1.5),
	})
	steam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	steam.Color = ColorSequence.new(rgb(255, 255, 255))

	local smoke = emitter(point, "Smoke")
	smoke.Rate = 12
	smoke.Lifetime = NumberRange.new(1.2, 2)
	smoke.Speed = NumberRange.new(2.5, 4)
	smoke.SpreadAngle = Vector2.new(25, 25)
	smoke.LightEmission = 0
	smoke.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.6),
		NumberSequenceKeypoint.new(1, 2.4),
	})
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Color = ColorSequence.new(rgb(64, 56, 68))

	local glow = Kit.light(point, C.ember, 0, 9)
	glow.Name = "Glow"
end

local function burner(model: Model, origin: CFrame)
	Kit.mesh(
		model,
		"Torus",
		V3(2.5, 0.3, 2.5),
		origin * CFrame.new(0, H + 0.08, 0),
		EMBER_OFF,
		{ name = "Burner" }
	)
end

type Builder = (
	model: Model,
	hit: BasePart,
	origin: CFrame,
	cell: Grid.StationCell,
	theme: Palette.Theme,
	level: Types.LevelDef
) -> number?

-- Each builder returns the height (above the floor) at which a placed item rests.
local BUILD: { [Types.StationKind]: Builder } = {
	counter = function(model, _hit, origin, _cell, theme)
		counter(model, origin, theme, theme.counter, theme.top)
		return H
	end,

	crate = function(model, _hit, origin, cell, theme)
		counter(model, origin, theme, theme.counter, theme.top)
		Kit.mesh(model, "Crate", V3(3.5, 1.15, 3.5), origin * CFrame.new(0, H + 0.575, 0), C.wood)
		local pile = Instance.new("Model")
		pile.Name = "Pile"
		Food.pile(pile, origin * CFrame.new(0, H + 0.3, 0), cell.ingredient)
		pile.Parent = model
		return H
	end,

	board = function(model, _hit, origin, _cell, theme)
		counter(model, origin, theme, theme.counter, theme.top)
		Kit.mesh(
			model,
			"Board",
			V3(2.8, 0.3, 2.0),
			origin * CFrame.new(-0.3, H + 0.15, 0),
			C.woodLight
		)
		local flat = CFrame.Angles(0, 0, math.rad(90))
		-- Grouped so clients can swing the knife while someone is chopping here.
		local knife = Instance.new("Model")
		knife.Name = "Knife"
		Kit.mesh(
			knife,
			"KnifeBlade",
			V3(0.12, 0.7, 1.6),
			origin * CFrame.new(1.55, H + 0.07, -0.3) * flat,
			C.steel,
			{ reflectance = 0.15 }
		)
		local handle = Kit.mesh(
			knife,
			"KnifeHandle",
			V3(0.25, 0.35, 0.9),
			origin * CFrame.new(1.55, H + 0.14, 0.92) * flat,
			theme.accent
		)
		knife.PrimaryPart = handle
		knife.Parent = model
		return H + 0.3
	end,

	grill = function(model, hit, origin, _cell, theme)
		counter(model, origin, theme, theme.counterDark, C.steelDark)
		burner(model, origin)
		Kit.mesh(
			model,
			"Pan",
			V3(2.6, 0.6, 2.6),
			origin * CFrame.new(0, H + 0.48, 0),
			rgb(98, 96, 116)
		)
		Kit.mesh(
			model,
			"PanHandle",
			V3(0.4, 0.3, 1.8),
			origin * CFrame.new(1.05, H + 0.62, -1.75) * yaw(-32),
			theme.accent
		)
		addCookFx(hit, H + 0.9, false)
		return H + 0.36
	end,

	pot = function(model, hit, origin, _cell, theme)
		counter(model, origin, theme, theme.counterDark, C.steelDark)
		burner(model, origin)
		Kit.mesh(model, "Pot", V3(3.3, 1.8, 2.6), origin * CFrame.new(0, H + 1.05, 0), C.steel)
		Kit.cyl(
			model,
			2.2,
			0.12,
			origin * CFrame.new(0, H + 1.58, 0),
			C.water,
			{ name = "Water", transparency = 0.15 }
		)
		addCookFx(hit, H + 1.9, true)
		return H + 1.5
	end,

	sink = function(model, _hit, origin, _cell, theme)
		counter(model, origin, theme, theme.counter, C.steel)
		Kit.mesh(
			model,
			"RectRing",
			V3(2.5, 0.55, 3.5),
			origin * CFrame.new(-0.72, H + 0.2, 0),
			C.steel
		)
		Kit.block(
			model,
			V3(1.9, 0.2, 2.9),
			origin * CFrame.new(-0.72, H + 0.24, 0),
			C.water,
			{ name = "Water", transparency = 0.2 }
		)
		Kit.mesh(
			model,
			"Faucet",
			V3(0.5, 1.6, 1.3),
			origin * CFrame.new(-0.72, H + 1.15, 1.15),
			C.steel,
			{
				reflectance = 0.2,
			}
		)
		Kit.mesh(
			model,
			"RoundSlab",
			V3(1.45, 0.2, 3.4),
			origin * CFrame.new(1.24, H + 0.08, 0),
			theme.accent2
		)
		return H
	end,

	rack = function(model, _hit, origin, _cell, theme)
		counter(model, origin, theme, theme.counter, theme.top)
		Kit.mesh(
			model,
			"RoundSlab",
			V3(3.1, 0.16, 3.1),
			origin * CFrame.new(0, H + 0.06, 0),
			theme.accent2
		)
		return H
	end,

	["return"] = function(model, _hit, origin, _cell, theme)
		counter(model, origin, theme, theme.counter, theme.top)
		Kit.mesh(
			model,
			"RectRing",
			V3(3.5, 0.4, 3.5),
			origin * CFrame.new(0, H + 0.18, 0),
			theme.accent
		)
		Kit.block(model, V3(3.0, 0.1, 3.0), origin * CFrame.new(0, H + 0.04, 0), C.rubber)
		return H
	end,

	pass = function(model, _hit, origin, _cell, theme)
		counter(model, origin, theme, theme.accent, theme.top)
		for _, z in { -0.75, 0.75 } do
			Kit.mesh(
				model,
				"Chevron",
				V3(1.7, 0.16, 1.2),
				origin * CFrame.new(-0.35, H + 0.05, z) * yaw(180),
				theme.accent
			)
		end
		Kit.mesh(
			model,
			"Bell",
			V3(1.0, 0.68, 1.0),
			origin * CFrame.new(1.25, H + 0.34, -1.2),
			C.gold,
			{
				reflectance = 0.2,
			}
		)
		Kit.ball(model, 0.3, origin * CFrame.new(1.25, H + 0.72, -1.2), Palette.ui.tomato)
		return H
	end,

	trash = function(model, _hit, origin, _cell, theme)
		Kit.mesh(
			model,
			"Bin",
			V3(2.9, 3.1, 2.9),
			origin * CFrame.new(0, 1.55, 0),
			rgb(96, 104, 132)
		)
		Kit.cyl(model, 2.35, 0.1, origin * CFrame.new(0, 2.85, 0), rgb(34, 28, 44))
		Kit.mesh(model, "Torus", V3(3.0, 0.34, 3.0), origin * CFrame.new(0, 3.0, 0), theme.accent)
		return H
	end,

	-- A gadget on its own counter (Shared.Gadgets): the prop is the whole point.
	gadget = function(model, _hit, origin, cell, theme)
		counter(model, origin, theme, theme.counterDark, theme.top)
		local gadget = Gadgets.get(cell.ingredient)
		local base = H + 0.12
		Kit.mesh(
			model,
			"RoundSlab",
			V3(3.2, 0.24, 3.2),
			origin * CFrame.new(0, H + 0.06, 0),
			if gadget then gadget.color else theme.accent
		)
		local function at(x: number, y: number, z: number): CFrame
			return origin * CFrame.new(x, base + y, z)
		end
		local ink, cream = rgb(40, 34, 52), rgb(255, 244, 222)
		local red, orange = rgb(238, 82, 72), rgb(255, 150, 60)
		if cell.ingredient == "cat" then
			local gold = { reflectance = 0.12 }
			Kit.ball(model, 1.55, at(0, 0.8, 0.1), C.gold, gold)
			Kit.ball(model, 0.95, at(0, 0.7, -0.38), cream)
			Kit.ball(model, 1.2, at(0, 1.9, 0), C.gold, gold)
			for _, x in { -0.4, 0.4 } do
				Kit.block(
					model,
					V3(0.36, 0.36, 0.3),
					at(x, 2.42, 0) * CFrame.Angles(0, 0, math.rad(45)),
					C.gold
				)
				Kit.ball(model, 0.13, at(x * 0.6, 2.0, -0.56), ink)
			end
			Kit.ball(model, 0.12, at(0, 1.84, -0.6), rgb(255, 143, 177))
			Kit.cyl(model, 1.0, 0.16, at(0, 1.36, 0), red)
			Kit.cyl(model, 0.34, 0.1, at(0, 1.2, -0.56) * CFrame.Angles(math.rad(90), 0, 0), C.gold)
			Kit.ball(model, 0.5, at(0.78, 1.95, -0.15), C.gold, { name = "Paw" })
			Kit.ball(model, 0.42, at(-0.5, 0.3, -0.6), C.gold)
		elseif cell.ingredient == "bell" then
			Kit.mesh(
				model,
				"Bell",
				V3(2.0, 1.36, 2.0),
				at(0, 0.68, 0),
				C.gold,
				{ reflectance = 0.25 }
			)
			Kit.cyl(model, 0.3, 0.9, at(0, 1.75, 0), C.wood)
			Kit.ball(model, 0.5, at(0, 2.3, 0), red)
		elseif cell.ingredient == "spray" then
			Kit.cyl(model, 1.1, 1.4, at(0, 0.7, 0), rgb(111, 214, 242))
			Kit.cyl(model, 1.14, 0.5, at(0, 0.7, 0), cream)
			Kit.cyl(model, 0.5, 0.4, at(0, 1.6, 0), cream)
			Kit.block(model, V3(0.6, 0.5, 1.1), at(0, 2.0, -0.2), red)
			Kit.block(model, V3(0.22, 0.22, 0.25), at(0, 2.05, -0.85), ink)
			Kit.block(model, V3(0.18, 0.55, 0.2), at(0, 1.6, -0.5), C.gold)
			Kit.ball(model, 0.3, at(0.2, 2.3, -1.3), rgb(255, 255, 255), { transparency = 0.25 })
			Kit.ball(model, 0.2, at(-0.25, 2.0, -1.5), rgb(255, 255, 255), { transparency = 0.25 })
		elseif cell.ingredient == "chicken" then
			local yellow = rgb(255, 214, 74)
			local side = CFrame.Angles(0, 0, math.rad(90))
			Kit.ball(model, 1.15, at(-0.55, 0.58, 0), yellow)
			Kit.ball(model, 0.95, at(0.1, 0.55, 0), yellow)
			Kit.cyl(model, 0.46, 1.1, at(0.85, 0.72, 0) * CFrame.Angles(0, 0, math.rad(70)), yellow)
			Kit.ball(model, 0.72, at(1.4, 0.98, 0), yellow)
			Kit.block(model, V3(0.42, 0.2, 0.3), at(1.85, 0.92, 0), orange)
			Kit.ball(model, 0.3, at(1.38, 1.4, 0), red)
			Kit.ball(model, 0.24, at(1.6, 0.62, 0), red)
			Kit.ball(model, 0.15, at(1.52, 1.08, -0.3), ink)
			for _, z in { -0.25, 0.25 } do
				Kit.cyl(model, 0.2, 0.75, at(-1.3, 0.35, z) * side, orange)
			end
		end
		return H + 0.24
	end,

	belt = function(model, _hit, origin, _cell, theme)
		Kit.mesh(
			model,
			"RoundBox",
			V3(3.92, 2.9, 3.92),
			origin * CFrame.new(0, 1.45, 0),
			theme.counterDark
		)
		Kit.block(model, V3(3.0, 0.5, 4.0), origin * CFrame.new(0, H - 0.25, 0), C.rubber)
		for _, x in { -1.72, 1.72 } do
			Kit.mesh(
				model,
				"RoundBox",
				V3(0.5, 0.8, 4.0),
				origin * CFrame.new(x, H - 0.2, 0),
				theme.accent
			)
		end
		for _, z in { -1, 1 } do
			Kit.mesh(
				model,
				"Chevron",
				V3(1.4, 0.1, 1.05),
				origin * CFrame.new(0, H + 0.02, z),
				rgb(116, 110, 136),
				{ name = "Arrow" }
			)
		end
		return H + 0.06
	end,
}

local FACING: { [Grid.Dir]: Vector3 } = {
	N = V3(0, 0, -1),
	S = V3(0, 0, 1),
	E = V3(1, 0, 0),
	W = V3(-1, 0, 0),
}

function Stations.build(
	parent: Instance,
	cell: Grid.StationCell,
	position: Vector3,
	theme: Palette.Theme,
	level: Types.LevelDef
): Model
	local origin = CFrame.lookAt(position, position + FACING[cell.dir])

	local model = Instance.new("Model")
	model.Name = "Station_" .. cell.id

	local hit = Instance.new("Part")
	hit.Name = "Hit"
	hit.Size = V3(Config.CELL, H, Config.CELL)
	hit.CFrame = origin * CFrame.new(0, H / 2, 0)
	hit.Transparency = 1
	hit.Anchored = true
	hit.CanCollide = true
	hit.CanTouch = false
	hit.CastShadow = false
	hit.Parent = model
	model.PrimaryPart = hit

	local socketY = BUILD[cell.kind](model, hit, origin, cell, theme, level) or H

	model:SetAttribute("StationId", cell.id)
	model:SetAttribute("Kind", cell.kind)
	model:SetAttribute("Ingredient", cell.ingredient)
	model:SetAttribute("Reachable", cell.reachable)
	model:SetAttribute("SocketY", socketY)
	model:SetAttribute("Pos", (origin * CFrame.new(0, socketY, 0)).Position)
	model:SetAttribute("Face", FACING[cell.dir])
	model:SetAttribute("Mode", "idle")
	model:SetAttribute("Prog", 0)
	model:SetAttribute("Rate", 0)
	model:SetAttribute("Stamp", 0)
	model:SetAttribute("Clean", 0)
	model:SetAttribute("Dirty", 0)
	model:SetAttribute("User", 0)
	model:SetAttribute("Item", "")
	model:SetAttribute("Burning", false)
	if cell.kind == "gadget" then
		model:SetAttribute("ReadyAt", 0) -- server time it can next be used
		model:SetAttribute("ActiveUntil", 0) -- server time its effect wears off
	end

	model:AddTag(Config.TAG_STATION)
	model.Parent = parent
	return model
end

function Stations.origin(model: Model): CFrame
	local hit = model.PrimaryPart :: BasePart
	return hit.CFrame * CFrame.new(0, -H / 2, 0)
end

-- Where an item placed on this station rests.
function Stations.socket(model: Model): CFrame
	local socketY = model:GetAttribute("SocketY")
	return Stations.origin(model)
		* CFrame.new(0, if typeof(socketY) == "number" then socketY else H, 0)
end

-- A crate now holds something else: swap what is piled in it.
function Stations.setCrate(model: Model, ingredient: string)
	local old = model:FindFirstChild("Pile")
	if old then
		old:Destroy()
	end
	local pile = Instance.new("Model")
	pile.Name = "Pile"
	Food.pile(pile, Stations.origin(model) * CFrame.new(0, H + 0.3, 0), ingredient)
	pile.Parent = model
	model:SetAttribute("Ingredient", ingredient)
end

-- Plate stacks on racks, returns and sinks.
function Stations.setStacks(model: Model, clean: number, dirty: number, dish: Food.Dish)
	local old = model:FindFirstChild("Stacks")
	if old then
		old:Destroy()
	end
	local kind = model:GetAttribute("Kind")
	local origin = Stations.origin(model)
	local stacks = Instance.new("Model")
	stacks.Name = "Stacks"
	if kind == "rack" then
		Food.stack(stacks, origin * CFrame.new(0, H + 0.14, 0), clean, false, dish)
	elseif kind == "return" then
		Food.stack(stacks, origin * CFrame.new(0, H + 0.1, 0), dirty, true, dish)
	elseif kind == "sink" then
		Food.stack(stacks, origin * CFrame.new(-0.72, H + 0.3, 0), dirty, true, dish, 0.72)
		Food.stack(stacks, origin * CFrame.new(1.24, H + 0.18, 0), clean, false, dish, 0.56)
	end
	stacks.Parent = model
	model:SetAttribute("Clean", clean)
	model:SetAttribute("Dirty", dirty)
end

-- Burner glow, steam and smoke for grills and pots.
function Stations.setHeat(model: Model, mode: string)
	local hit = model.PrimaryPart
	local point = hit and hit:FindFirstChild("FxPoint")
	if not point then
		return
	end
	local hot = mode == "cook" or mode == "ready"
	local burnerPart = model:FindFirstChild("Burner")
	if burnerPart and burnerPart:IsA("BasePart") then
		burnerPart.Color = if hot or mode == "burnt" or mode == "fire" then C.ember else EMBER_OFF
		burnerPart.Material = if hot then Enum.Material.Neon else Enum.Material.SmoothPlastic
	end
	local steam = point:FindFirstChild("Steam")
	if steam and steam:IsA("ParticleEmitter") then
		steam.Enabled = hot
	end
	local smoke = point:FindFirstChild("Smoke")
	if smoke and smoke:IsA("ParticleEmitter") then
		smoke.Enabled = mode == "burnt" or mode == "fire"
	end
	local glow = point:FindFirstChild("Glow")
	if glow and glow:IsA("PointLight") then
		glow.Brightness = if hot then 1.4 else 0
	end
end

local function buildFire(model: Model, hit: BasePart): Attachment
	local socketY = model:GetAttribute("SocketY")
	local height = if typeof(socketY) == "number" then socketY else H
	local point = Kit.attachment(hit, "FirePoint", V3(0, height - H / 2 + 0.2, 0))

	local flames = emitter(point, "Flames")
	flames.Texture = "rbxasset://textures/particles/fire_main.dds"
	flames.Rate = 34
	flames.Lifetime = NumberRange.new(0.45, 0.85)
	flames.Speed = NumberRange.new(4, 7.5)
	flames.SpreadAngle = Vector2.new(16, 16)
	flames.Rotation = NumberRange.new(0, 360)
	flames.RotSpeed = NumberRange.new(-80, 80)
	flames.LightEmission = 0.85
	flames.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 2.1),
		NumberSequenceKeypoint.new(0.5, 1.5),
		NumberSequenceKeypoint.new(1, 0.3),
	})
	flames.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(0.7, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	flames.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, rgb(255, 226, 120)),
		ColorSequenceKeypoint.new(0.45, rgb(255, 138, 40)),
		ColorSequenceKeypoint.new(1, rgb(214, 54, 34)),
	})

	local soot = emitter(point, "Soot")
	soot.Texture = "rbxasset://textures/particles/smoke_main.dds"
	soot.Rate = 9
	soot.Lifetime = NumberRange.new(1.3, 2.1)
	soot.Speed = NumberRange.new(4, 6)
	soot.SpreadAngle = Vector2.new(20, 20)
	soot.LightEmission = 0
	soot.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.1),
		NumberSequenceKeypoint.new(1, 3.2),
	})
	soot.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	soot.Color = ColorSequence.new(rgb(58, 50, 60))

	local glow = Kit.light(point, rgb(255, 150, 60), 0, 14)
	glow.Name = "FireGlow"
	return point
end

-- Flames on a worktop that has caught fire (built the first time it does).
function Stations.setFire(model: Model, burning: boolean)
	local hit = model.PrimaryPart
	if not hit then
		return
	end
	local existing = hit:FindFirstChild("FirePoint")
	if not existing and not burning then
		return
	end
	local point: Instance = existing or buildFire(model, hit)
	for _, child in point:GetChildren() do
		if child:IsA("ParticleEmitter") then
			child.Enabled = burning
		elseif child:IsA("PointLight") then
			child.Brightness = if burning then 2.2 else 0
		end
	end
end

return Stations

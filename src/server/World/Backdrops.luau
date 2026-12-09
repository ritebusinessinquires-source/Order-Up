--!strict
-- What goes on around a kitchen: the sea breaking against a boat, saucers circling a
-- space bar, cars on the road past a diner. Each theme has a setting of its own here.
--
-- Everything that moves is a small Model tagged Backdrops.TAG whose attributes say how it
-- moves (round a loop, along a line, bobbing on the spot). The server only builds them
-- where they start; each client moves its own copies (see client Controllers/Backdrop),
-- so none of it costs the network anything and none of it can be collided with.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Palette = require(Shared.Palette)
local Types = require(Shared.Types)
local Kit = require(script.Parent.Kit)
local Props = require(script.Parent.Props)

local Backdrops = {}

local CELL = Config.CELL

Backdrops.TAG = Config.TAG_DRIFT

local V3 = Vector3.new
local rgb = Color3.fromRGB
local C = Palette.food
local TAU = math.pi * 2

local GROUND = -0.5 -- top of an island
local SEA = -6 -- top of the water a kitchen sits in

-- Kitchens whose ground hugs the floor plan, so that whatever is underneath (sea, lava,
-- open space) shows round every corner and through every gap.
local TIGHT: { [string]: boolean } = {
	harbor = true,
	beach = true,
	castle = true,
	space = true,
	alien_saucer = true,
	alien_mothership = true,
	volcano = true,
	glacier = true,
	pipes = true,
	market = true,
	zombie_crypt = true,
	bamboo = true,
	airship = true,
	jungle = true,
}

-- Kitchens that keep the far edge of their island clear (a road or a railway runs there).
local CLEAR_FAR: { [string]: boolean } = {
	diner = true,
	drivein = true,
	saloon = true,
	grocer = true,
	alien_moon = true,
	subway = true,
}

-- Kitchens that sit in something other than plain water.
local POOLS: { [string]: { color: Color3, glow: boolean } } = {
	volcano = { color = rgb(206, 78, 30), glow = false },
	zombie_crypt = { color = rgb(58, 120, 70), glow = false },
	bamboo = { color = rgb(84, 176, 190), glow = false },
	pipes = { color = rgb(86, 170, 160), glow = false },
	market = { color = rgb(40, 60, 110), glow = false },
	glacier = { color = rgb(70, 130, 190), glow = false },
	foundry = { color = rgb(196, 84, 34), glow = false },
}

function Backdrops.tight(themeName: string): boolean
	return TIGHT[themeName] == true
end

function Backdrops.clearFar(themeName: string): boolean
	return CLEAR_FAR[themeName] == true
end

-- Is there a surface just under this kitchen (so nothing should drift below it)?
function Backdrops.pooled(themeName: string, theme: Palette.Theme): boolean
	return theme.water ~= nil or POOLS[themeName] ~= nil
end

type Ctx = {
	root: Model,
	parsed: Grid.Parsed,
	theme: Palette.Theme,
	rng: Random,
	hx: number,
	hz: number,
}

type Maker = (model: Model, at: CFrame) -> ()

local quiet: Kit.Options = { shadow = false }
local glow: Kit.Options = { material = Enum.Material.Neon, shadow = false }

-- Cosine and sine squared off, so that a loop drawn with them hugs a rectangle instead
-- of cutting across its corners the way an ellipse does.
local function squared(value: number): number
	return math.sign(value) * math.abs(value) ^ (1 / 3)
end
local function sx(angle: number): number
	return squared(math.cos(angle))
end
local function sz(angle: number): number
	return squared(math.sin(angle))
end

-- Movers ----------------------------------------------------------------------------

local function mover(ctx: Ctx, name: string, at: CFrame, make: Maker): Model
	local model = Instance.new("Model")
	model.Name = name
	make(model, at)
	model.WorldPivot = at
	model.Parent = ctx.root
	return model
end

local function tag(model: Model, motion: string, period: number, phase: number)
	model:SetAttribute("Motion", motion)
	model:SetAttribute("Period", period)
	model:SetAttribute("Phase", phase % 1)
	CollectionService:AddTag(model, Backdrops.TAG)
end

-- Round and round an ellipse about `centre`, nose first.
local function orbit(
	ctx: Ctx,
	name: string,
	make: Maker,
	centre: Vector3,
	rx: number,
	rz: number,
	period: number,
	phase: number,
	bobbing: number?,
	square: boolean?
): Model
	local angle = phase * TAU
	local function where(a: number): Vector3
		if square then
			return centre + V3(sx(a) * rx, 0, sz(a) * rz)
		end
		return centre + V3(math.cos(a) * rx, 0, math.sin(a) * rz)
	end
	local pos = where(angle)
	local ahead = where(angle + (if period < 0 then -0.02 else 0.02)) - pos
	local model = mover(ctx, name, CFrame.lookAt(pos, pos + ahead), make)
	tag(model, "orbit", period, phase)
	model:SetAttribute("Centre", centre)
	model:SetAttribute("RadiusX", rx)
	model:SetAttribute("RadiusZ", rz)
	model:SetAttribute("Bob", bobbing or 0)
	model:SetAttribute("Square", square == true)
	return model
end

type SlideOptions =
	{ arc: number?, fade: boolean?, duty: number?, roll: number?, upright: boolean? }

-- From one point to another, over and over.
local function slide(
	ctx: Ctx,
	name: string,
	make: Maker,
	from: Vector3,
	to: Vector3,
	period: number,
	phase: number,
	options: SlideOptions?
): Model
	local flat = V3(to.X - from.X, 0, to.Z - from.Z)
	local start = from:Lerp(to, phase % 1)
	local at = if flat.Magnitude > 0.1 and not (options and options.upright)
		then CFrame.lookAt(start, start + flat)
		else CFrame.new(start)
	local model = mover(ctx, name, at, make)
	tag(model, "slide", period, phase)
	model:SetAttribute("From", from)
	model:SetAttribute("To", to)
	if options then
		model:SetAttribute("Arc", options.arc or 0)
		model:SetAttribute("Fade", options.fade == true)
		model:SetAttribute("Duty", options.duty or 1)
		model:SetAttribute("Roll", options.roll or 0)
		model:SetAttribute("Upright", options.upright == true)
	end
	return model
end

-- Up and down on the spot (and, with `turn`, slowly round).
local function bob(
	ctx: Ctx,
	name: string,
	make: Maker,
	at: CFrame,
	amp: number,
	period: number,
	phase: number,
	turn: number?
): Model
	local model = mover(ctx, name, at, make)
	tag(model, "bob", period, phase)
	model:SetAttribute("Amp", amp)
	model:SetAttribute("Turn", turn or 0)
	return model
end

-- Things that move ----------------------------------------------------------------------
-- (all built facing -Z, which is the way they travel)

local function saucer(hull: Color3, light: Color3, beam: boolean): Maker
	return function(model, at)
		Kit.mesh(model, "SoftDisc", V3(7, 1.3, 7), at, hull, { shadow = false, reflectance = 0.2 })
		Kit.mesh(
			model,
			"SoftDisc",
			V3(4.4, 0.7, 4.4),
			at * CFrame.new(0, -0.8, 0),
			rgb(70, 76, 96),
			quiet
		)
		local dome =
			Kit.mesh(model, "Dome", V3(3.4, 2.2, 3.4), at * CFrame.new(0, 1.2, 0), light, glow)
		dome.Transparency = 0.25
		for i = 1, 6 do
			local a = i / 6 * TAU
			Kit.ball(
				model,
				0.7,
				at * CFrame.new(math.cos(a) * 2.9, -0.2, math.sin(a) * 2.9),
				light,
				glow
			)
		end
		if beam then
			local cone =
				Kit.mesh(model, "Cone", V3(5, 9, 5), at * CFrame.new(0, -5.4, 0), light, glow)
			cone.Transparency = 0.7
		end
	end
end

local function bird(body: Color3, wing: Color3): Maker
	return function(model, at)
		Kit.mesh(model, "Blob", V3(0.9, 0.8, 1.8), at, body, quiet)
		for _, side in { -1, 1 } do
			Kit.block(
				model,
				V3(2.2, 0.16, 0.9),
				at * CFrame.new(side * 1.2, 0.3, 0) * CFrame.Angles(0, 0, math.rad(side * 22)),
				wing,
				quiet
			)
		end
		Kit.ball(model, 0.3, at * CFrame.new(0, 0, -1), rgb(255, 176, 60), quiet)
	end
end

local function ghost(sheet: Color3): Maker
	return function(model, at)
		local body = Kit.mesh(model, "Dome", V3(2.6, 3.4, 2.6), at, sheet, glow)
		body.Transparency = 0.3
		local hem =
			Kit.mesh(model, "SoftCyl", V3(2.6, 1.4, 2.6), at * CFrame.new(0, -1.6, 0), sheet, glow)
		hem.Transparency = 0.45
		for _, side in { -1, 1 } do
			Kit.ball(model, 0.42, at * CFrame.new(side * 0.5, 0.5, -1.15), rgb(40, 30, 60), quiet)
		end
	end
end

local function car(paint: Color3, tall: boolean): Maker
	return function(model, at)
		local height = if tall then 2.6 else 1.5
		Kit.mesh(model, "RoundBox", V3(3, 1.3, 6), at * CFrame.new(0, 1.1, 0), paint, quiet)
		Kit.mesh(
			model,
			"RoundBox",
			V3(2.7, height, if tall then 3.6 else 3),
			at * CFrame.new(0, 1.6 + height / 2, if tall then 1 else 0.4),
			if tall then paint else rgb(196, 226, 240),
			quiet
		)
		for _, side in { -1, 1 } do
			for _, along in { -1.8, 1.8 } do
				Kit.cyl(
					model,
					1.3,
					0.6,
					at * CFrame.new(side * 1.4, 0.65, along) * CFrame.Angles(0, 0, math.rad(90)),
					rgb(40, 40, 52),
					quiet
				)
			end
			Kit.ball(model, 0.5, at * CFrame.new(side * 0.9, 1.2, -3), rgb(255, 240, 180), glow)
		end
	end
end

local function sailboat(hull: Color3, sail: Color3): Maker
	return function(model, at)
		Kit.mesh(model, "RoundBox", V3(2.6, 1.4, 6.5), at * CFrame.new(0, 0.5, 0), hull, quiet)
		Kit.cyl(model, 0.3, 7, at * CFrame.new(0, 4.4, 0), C.woodDark, quiet)
		Kit.mesh(model, "Cone", V3(0.3, 6, 3.6), at * CFrame.new(0, 4.6, 1.2), sail, quiet)
	end
end

local function puff(color: Color3, scale: number): Maker
	return function(model, at)
		Props.cloud(model, at.Position, scale, color)
	end
end

local function ball(size: number, color: Color3, bright: boolean): Maker
	return function(model, at)
		Kit.ball(model, size, at, color, if bright then glow else quiet)
	end
end

local function tumbleweed(model: Model, at: CFrame)
	Kit.mesh(model, "Blob", V3(2.2, 2.2, 2.2), at, rgb(196, 160, 100), quiet)
	Kit.mesh(
		model,
		"Torus",
		V3(2.5, 0.4, 2.5),
		at * CFrame.Angles(0.6, 0, 0.9),
		rgb(160, 122, 70),
		quiet
	)
end

local function train(model: Model, at: CFrame)
	local colors = { rgb(60, 60, 74), rgb(186, 60, 56), rgb(232, 180, 70), rgb(92, 140, 96) }
	for index, color in colors do
		local wagon = at * CFrame.new(0, 0, (index - 1) * 8.4)
		Kit.mesh(model, "RoundBox", V3(4, 3.6, 7.6), wagon * CFrame.new(0, 2.6, 0), color, quiet)
		for _, side in { -1, 1 } do
			for _, along in { -2.2, 2.2 } do
				Kit.cyl(
					model,
					1.6,
					0.5,
					wagon * CFrame.new(side * 1.9, 0.8, along) * CFrame.Angles(0, 0, math.rad(90)),
					rgb(40, 40, 52),
					quiet
				)
			end
		end
	end
	Kit.cyl(model, 1.4, 2.6, at * CFrame.new(0, 5.6, -2), rgb(40, 40, 52), quiet)
	Kit.mesh(
		model,
		"Blob",
		V3(3.4, 2.6, 3.4),
		at * CFrame.new(0, 8.2, -1.2),
		rgb(236, 236, 240),
		quiet
	)
end

local function fin(color: Color3): Maker
	return function(model, at)
		Kit.mesh(model, "Cone", V3(0.5, 3, 2.4), at * CFrame.new(0, 1.2, 0), color, quiet)
	end
end

local function koi(color: Color3): Maker
	return function(model, at)
		Kit.mesh(model, "Blob", V3(1, 0.5, 2.6), at, color, quiet)
		Kit.mesh(
			model,
			"Cone",
			V3(1.3, 0.3, 1.1),
			at * CFrame.new(0, 0, 1.6) * CFrame.Angles(math.rad(90), 0, 0),
			rgb(255, 255, 255),
			quiet
		)
	end
end

local function floe(size: number): Maker
	return function(model, at)
		Kit.mesh(model, "RoundSlab", V3(size, 1.4, size * 0.8), at, rgb(236, 248, 255), quiet)
		Kit.mesh(
			model,
			"RoundSlab",
			V3(size * 0.6, 1.2, size * 0.5),
			at * CFrame.new(size * 0.1, 0.9, 0),
			rgb(255, 255, 255),
			quiet
		)
	end
end

local function penguin(model: Model, at: CFrame)
	Kit.mesh(model, "Blob", V3(1.5, 2.2, 1.4), at * CFrame.new(0, 1.1, 0), rgb(44, 48, 66), quiet)
	Kit.mesh(
		model,
		"Blob",
		V3(1.05, 1.6, 0.6),
		at * CFrame.new(0, 1, -0.5),
		rgb(255, 255, 255),
		quiet
	)
	Kit.mesh(
		model,
		"Cone",
		V3(0.4, 0.6, 0.4),
		at * CFrame.new(0, 1.7, -0.9) * CFrame.Angles(math.rad(-90), 0, 0),
		rgb(255, 160, 50),
		quiet
	)
end

local function skyLantern(color: Color3): Maker
	return function(model, at)
		local lamp = Kit.mesh(model, "Lantern", V3(1.8, 2.3, 1.8), at, color, glow)
		lamp.Transparency = 0.05
	end
end

local function lanternBoat(model: Model, at: CFrame)
	Kit.mesh(model, "RoundBox", V3(2.2, 0.8, 5), at * CFrame.new(0, 0.3, 0), C.woodDark, quiet)
	Kit.mesh(
		model,
		"Lantern",
		V3(1.3, 1.7, 1.3),
		at * CFrame.new(0, 1.6, 0),
		rgb(255, 176, 84),
		glow
	)
end

local function rocket(model: Model, at: CFrame)
	local lying = at * CFrame.Angles(math.rad(-90), 0, 0)
	Kit.mesh(model, "SoftCyl", V3(1.8, 4.4, 1.8), lying, rgb(240, 240, 246), quiet)
	Kit.mesh(
		model,
		"Cone",
		V3(1.8, 1.8, 1.8),
		lying * CFrame.new(0, 3.1, 0),
		rgb(238, 82, 72),
		quiet
	)
	Kit.mesh(
		model,
		"Cone",
		V3(1.3, 2.4, 1.3),
		lying * CFrame.new(0, -3.3, 0) * CFrame.Angles(math.rad(180), 0, 0),
		rgb(255, 190, 70),
		glow
	)
	for _, side in { -1, 1 } do
		Kit.block(
			model,
			V3(0.2, 1.6, 1.4),
			lying * CFrame.new(side * 1.1, -1.6, 0),
			rgb(238, 82, 72),
			quiet
		)
	end
end

local function asteroid(color: Color3, scale: number): Maker
	return function(model, at)
		Props.rock(model, at.Position - V3(0, scale, 0), scale, color, 0)
	end
end

local function streak(color: Color3): Maker
	return function(model, at)
		local tail = Kit.mesh(
			model,
			"Pill",
			V3(0.5, 7, 0.5),
			at * CFrame.Angles(math.rad(90), 0, 0),
			color,
			glow
		)
		tail.Transparency = 0.2
		Kit.ball(model, 1, at * CFrame.new(0, 0, -3.5), rgb(255, 255, 255), glow)
	end
end

local function rover(model: Model, at: CFrame)
	Kit.mesh(
		model,
		"RoundBox",
		V3(2.6, 1.1, 3.8),
		at * CFrame.new(0, 1.3, 0),
		rgb(226, 226, 234),
		quiet
	)
	for _, side in { -1, 1 } do
		for _, along in { -1.4, 0, 1.4 } do
			Kit.cyl(
				model,
				1.1,
				0.5,
				at * CFrame.new(side * 1.5, 0.55, along) * CFrame.Angles(0, 0, math.rad(90)),
				rgb(60, 60, 74),
				quiet
			)
		end
	end
	Kit.cyl(model, 0.2, 1.8, at * CFrame.new(0.6, 2.6, 0.8), rgb(160, 160, 176), quiet)
	Kit.mesh(
		model,
		"Dome",
		V3(1.5, 0.7, 1.5),
		at * CFrame.new(0.6, 3.6, 0.8),
		rgb(255, 198, 56),
		quiet
	)
end

local function hand(model: Model, at: CFrame)
	local skin = rgb(126, 190, 120)
	Kit.mesh(model, "Pill", V3(0.7, 2.6, 0.7), at * CFrame.new(0, 1.1, 0), skin, quiet)
	Kit.ball(model, 1.1, at * CFrame.new(0, 2.5, 0), skin, quiet)
	for i = -1, 1 do
		Kit.mesh(model, "Pill", V3(0.26, 0.9, 0.26), at * CFrame.new(i * 0.36, 3.2, 0), skin, quiet)
	end
end

local function blimp(model: Model, at: CFrame)
	Kit.mesh(model, "Blob", V3(5, 5, 13), at, rgb(238, 82, 72), quiet)
	Kit.mesh(
		model,
		"RoundBox",
		V3(1.8, 1.3, 4),
		at * CFrame.new(0, -3, 0),
		rgb(255, 248, 232),
		quiet
	)
	Kit.block(model, V3(0.3, 3.4, 2.4), at * CFrame.new(0, 1.2, 6), rgb(255, 198, 56), quiet)
end

local function balloon(color: Color3): Maker
	return function(model, at)
		Kit.mesh(model, "Blob", V3(6, 7, 6), at * CFrame.new(0, 4.4, 0), color, quiet)
		Kit.mesh(
			model,
			"Torus",
			V3(6.1, 0.6, 6.1),
			at * CFrame.new(0, 4.4, 0),
			rgb(255, 248, 232),
			quiet
		)
		Kit.mesh(model, "RoundBox", V3(1.6, 1.4, 1.6), at * CFrame.new(0, -0.4, 0), C.wood, quiet)
	end
end

local function paperPlane(model: Model, at: CFrame)
	Kit.block(model, V3(0.14, 0.7, 2.6), at, rgb(255, 255, 255), quiet)
	for _, side in { -1, 1 } do
		Kit.block(
			model,
			V3(1.5, 0.12, 2.6),
			at * CFrame.new(side * 0.7, 0.35, 0) * CFrame.Angles(0, 0, math.rad(side * 14)),
			rgb(244, 244, 250),
			quiet
		)
	end
end

local function duck(model: Model, at: CFrame)
	local yellow = rgb(255, 214, 64)
	Kit.mesh(model, "Blob", V3(1.6, 1.2, 2), at * CFrame.new(0, 0.5, 0), yellow, quiet)
	Kit.ball(model, 1, at * CFrame.new(0, 1.4, -0.6), yellow, quiet)
	Kit.mesh(
		model,
		"Cone",
		V3(0.5, 0.6, 0.5),
		at * CFrame.new(0, 1.3, -1.25) * CFrame.Angles(math.rad(-90), 0, 0),
		rgb(255, 140, 50),
		quiet
	)
end

local function humps(color: Color3): Maker
	return function(model, at)
		for index, size in { 2.6, 3.2, 2.4, 1.6 } do
			Kit.ball(model, size, at * CFrame.new(0, -0.2, (index - 1) * 2.7), color, quiet)
		end
		Kit.mesh(model, "Blob", V3(1.8, 1.8, 2.6), at * CFrame.new(0, 1.6, -1.8), color, quiet)
		for _, side in { -1, 1 } do
			Kit.ball(model, 0.4, at * CFrame.new(side * 0.5, 2.1, -2.8), rgb(255, 240, 120), glow)
		end
	end
end

local function candle(model: Model, at: CFrame)
	Kit.cyl(model, 0.6, 1.8, at, rgb(246, 240, 220), quiet)
	Kit.mesh(model, "Cone", V3(0.5, 0.9, 0.5), at * CFrame.new(0, 1.4, 0), rgb(255, 190, 80), glow)
end

local function cow(model: Model, at: CFrame)
	local white, patch = rgb(250, 250, 250), rgb(50, 46, 60)
	Kit.mesh(model, "RoundBox", V3(1.6, 1.5, 2.8), at, white, quiet)
	Kit.mesh(model, "RoundBox", V3(1.1, 1.1, 1.1), at * CFrame.new(0, 0.7, -1.7), white, quiet)
	Kit.ball(model, 0.9, at * CFrame.new(0.5, 0.5, 0.4), patch, quiet)
	Kit.ball(model, 0.7, at * CFrame.new(-0.6, 0.4, -0.5), patch, quiet)
	Kit.mesh(
		model,
		"RoundBox",
		V3(0.8, 0.5, 0.4),
		at * CFrame.new(0, 0.5, -2.3),
		rgb(255, 170, 180),
		quiet
	)
	for _, side in { -1, 1 } do
		for _, along in { -0.9, 0.9 } do
			Kit.cyl(model, 0.35, 1, at * CFrame.new(side * 0.5, -1.2, along), white, quiet)
		end
	end
end

-- Set pieces ---------------------------------------------------------------------------

local function worldX(ctx: Ctx, x: number): number
	return Grid.cellToWorld(ctx.parsed, x, 0).X
end

local function worldZ(ctx: Ctx, z: number): number
	return Grid.cellToWorld(ctx.parsed, 0, z).Z
end

local function built(ctx: Ctx, x: number, z: number): boolean
	return not Grid.isVoid(ctx.parsed, x, z)
end

-- A flat surface under the whole scene.
local function pool(ctx: Ctx, color: Color3, bright: boolean)
	Kit.block(ctx.root, V3(4000, 1, 4000), CFrame.new(0, SEA - 0.5, 0), color, {
		name = "Water",
		shadow = false,
		reflectance = if bright then 0 else 0.08,
		material = if bright then Enum.Material.Neon else nil,
	})
end

-- Breaks up a flat pool: dark crust drifting on it and bright streaks showing through.
local function mottle(ctx: Ctx, crust: Color3, bright: Color3)
	for i = 1, 46 do
		local pos = V3(
			ctx.rng:NextNumber(-ctx.hx - 60, ctx.hx + 60),
			SEA + 0.05,
			ctx.rng:NextNumber(-ctx.hz - 50, ctx.hz + 40)
		)
		local turn = Props.yaw(ctx.rng:NextNumber(0, 180))
		if i % 2 == 0 then
			Kit.mesh(
				ctx.root,
				"RoundSlab",
				V3(ctx.rng:NextNumber(5, 12), 0.5, ctx.rng:NextNumber(3, 7)),
				CFrame.new(pos) * turn,
				crust,
				quiet
			)
		else
			Kit.mesh(
				ctx.root,
				"Pill",
				V3(0.7, ctx.rng:NextNumber(5, 11), 0.7),
				CFrame.new(pos) * turn * CFrame.Angles(0, 0, math.rad(90)),
				bright,
				glow
			)
		end
	end
end

-- Crests that roll in from every side and break against the edge of the kitchen.
local function waves(ctx: Ctx, foam: Color3, reach: number)
	local parsed = ctx.parsed
	local function crest(from: Vector3, to: Vector3, width: number)
		local period = ctx.rng:NextNumber(2.8, 3.8)
		local phase = ctx.rng:NextNumber()
		slide(ctx, "Wave", function(model, at)
			Kit.mesh(
				model,
				"Pill",
				V3(0.9, width, 0.9),
				at * CFrame.Angles(0, 0, math.rad(90)),
				foam,
				quiet
			)
		end, from, to, period, phase, { fade = true })
		slide(
			ctx,
			"Splash",
			function(model, at)
				for i = -1, 1 do
					Kit.ball(
						model,
						ctx.rng:NextNumber(0.6, 1.1),
						at * CFrame.new(i * width * 0.3, math.abs(i) * -0.5, 0),
						rgb(255, 255, 255),
						quiet
					)
				end
			end,
			to + V3(0, 0.2, 0),
			to + V3(0, 0.4, 0),
			period,
			phase,
			{ arc = 3.4, fade = true, duty = 0.3, upright = true }
		)
	end
	local y = SEA + 0.25
	for z = 0, parsed.height - 1 do
		local first, last
		for x = 0, parsed.width - 1 do
			if built(ctx, x, z) then
				first = first or x
				last = x
			end
		end
		if first and last then
			local wz = worldZ(ctx, z)
			local west = worldX(ctx, first) - CELL / 2 - 2.2
			local east = worldX(ctx, last) + CELL / 2 + 2.2
			crest(V3(west - reach, y, wz), V3(west, y, wz), 3.2)
			crest(V3(east + reach, y, wz), V3(east, y, wz), 3.2)
		end
	end
	for x = 0, parsed.width - 1, 2 do
		local first, last
		for z = 0, parsed.height - 1 do
			if built(ctx, x, z) then
				first = first or z
				last = z
			end
		end
		if first and last then
			local wx = worldX(ctx, x)
			local north = worldZ(ctx, first) - CELL / 2 - 2.2
			local south = worldZ(ctx, last) + CELL / 2 + 2.2
			crest(V3(wx, y, north - reach), V3(wx, y, north), 5)
			crest(V3(wx, y, south + reach), V3(wx, y, south), 5)
		end
	end
end

-- Long swells that cross the whole sea.
local function swell(ctx: Ctx, color: Color3, count: number)
	for i = 1, count do
		local z = -ctx.hz - 60 + i * (2 * ctx.hz + 120) / (count + 1)
		local length = ctx.rng:NextNumber(14, 26)
		local x = ctx.rng:NextNumber(-ctx.hx - 50, ctx.hx + 50)
		slide(
			ctx,
			"Swell",
			function(model, at)
				Kit.mesh(
					model,
					"Pill",
					V3(0.7, length, 0.7),
					at * CFrame.Angles(0, 0, math.rad(90)),
					color,
					quiet
				)
			end,
			V3(x, SEA + 0.1, z - 9),
			V3(x, SEA + 0.1, z + 9),
			ctx.rng:NextNumber(5, 8),
			ctx.rng:NextNumber(),
			{ fade = true }
		)
	end
end

-- Things that circle the kitchen, out past its edge.
local function ring(
	ctx: Ctx,
	name: string,
	makers: { Maker },
	count: number,
	y0: number,
	y1: number,
	out0: number,
	out1: number,
	period: number,
	bobbing: number
)
	for i = 1, count do
		local out = ctx.rng:NextNumber(out0, out1)
		local way = if i % 2 == 0 then 1 else -1
		orbit(
			ctx,
			name,
			makers[(i - 1) % #makers + 1],
			V3(0, ctx.rng:NextNumber(y0, y1), 0),
			ctx.hx + out,
			ctx.hz + out,
			period * ctx.rng:NextNumber(0.8, 1.25) * way,
			(i + ctx.rng:NextNumber(-0.3, 0.3)) / count,
			bobbing,
			true
		)
	end
end

-- Things that circle well beyond the far side, where they can fly high and hide nothing.
local function flock(
	ctx: Ctx,
	name: string,
	make: Maker,
	count: number,
	height: number,
	period: number
)
	for i = 1, count do
		orbit(
			ctx,
			name,
			make,
			V3(
				ctx.rng:NextNumber(-ctx.hx, ctx.hx),
				height + ctx.rng:NextNumber(-2, 2),
				-ctx.hz - 22
			),
			ctx.rng:NextNumber(8, 16),
			ctx.rng:NextNumber(5, 9),
			period * ctx.rng:NextNumber(0.8, 1.25) * (if i % 2 == 0 then 1 else -1),
			ctx.rng:NextNumber(),
			0.8
		)
	end
end

-- A strip along the far edge of the island with traffic on it.
local function road(ctx: Ctx, surface: Color3, makers: { Maker }, period: number, lines: boolean)
	local z = -ctx.hz - 5.5
	local reach = ctx.hx + 9
	Kit.block(ctx.root, V3(reach * 2, 0.2, 6.4), CFrame.new(0, GROUND + 0.1, z), surface, quiet)
	if lines then
		for x = -reach + 3, reach - 3, 6 do
			Kit.block(
				ctx.root,
				V3(2.6, 0.22, 0.4),
				CFrame.new(x, GROUND + 0.12, z),
				rgb(255, 240, 200),
				quiet
			)
		end
	end
	for index, make in makers do
		local eastward = index % 2 == 1
		local lane = z + (if eastward then 1.5 else -1.5)
		local from, to = V3(-reach, GROUND + 0.2, lane), V3(reach, GROUND + 0.2, lane)
		if not eastward then
			from, to = to, from
		end
		slide(
			ctx,
			"Traffic",
			make,
			from,
			to,
			period * ctx.rng:NextNumber(0.85, 1.2),
			index / #makers,
			{ fade = true }
		)
	end
end

local function skyline(ctx: Ctx, wall: Color3, lit: Color3)
	local x = -ctx.hx - 14
	while x < ctx.hx + 14 do
		local width = ctx.rng:NextNumber(7, 11)
		local height = ctx.rng:NextNumber(14, 30)
		local at = V3(x + width / 2, -18 + height / 2, -ctx.hz - 26 - ctx.rng:NextNumber(0, 6))
		Kit.block(ctx.root, V3(width, height, 8), CFrame.new(at), wall, quiet)
		for row = 1, math.floor(height / 4) - 1 do
			for column = 1, 2 do
				if ctx.rng:NextNumber() < 0.7 then
					Kit.block(
						ctx.root,
						V3(1.6, 1.8, 0.3),
						CFrame.new(
							at.X + (column - 1.5) * 3.4,
							at.Y + height / 2 - row * 4,
							at.Z + 4.1
						),
						lit,
						glow
					)
				end
			end
		end
		x += width + 1.5
	end
end

local function mountain(
	ctx: Ctx,
	at: Vector3,
	width: number,
	height: number,
	rock: Color3,
	cap: Color3?
)
	Kit.mesh(
		ctx.root,
		"Cone",
		V3(width, height, width),
		CFrame.new(at + V3(0, height / 2, 0)),
		rock,
		quiet
	)
	if cap then
		Kit.mesh(
			ctx.root,
			"Cone",
			V3(width * 0.34, height * 0.34, width * 0.34),
			CFrame.new(at + V3(0, height * 0.84, 0)),
			cap,
			quiet
		)
	end
end

local function planet(ctx: Ctx, at: Vector3, size: number, color: Color3, band: Color3?)
	Kit.ball(ctx.root, size, CFrame.new(at), color, quiet)
	if band then
		Kit.mesh(
			ctx.root,
			"Torus",
			V3(size * 1.9, size * 0.12, size * 1.9),
			CFrame.new(at) * CFrame.Angles(0.5, 0, 0.3),
			band,
			quiet
		)
	end
end

local function tombstone(ctx: Ctx, pos: Vector3, turn: number)
	local at = CFrame.new(pos) * Props.yaw(turn)
	Kit.mesh(
		ctx.root,
		"RoundBox",
		V3(1.8, 2.6, 0.6),
		at * CFrame.new(0, 1.3, 0),
		rgb(150, 150, 166)
	)
	Kit.block(ctx.root, V3(2.2, 0.4, 1), at * CFrame.new(0, 0.2, 0), rgb(110, 110, 128), quiet)
end

local function pine(ctx: Ctx, pos: Vector3, scale: number, leaf: Color3)
	Kit.cyl(ctx.root, 0.9 * scale, 2 * scale, CFrame.new(pos + V3(0, scale, 0)), C.woodDark)
	for tier = 0, 2 do
		local width = (4.4 - tier * 1.1) * scale
		Kit.mesh(
			ctx.root,
			"Cone",
			V3(width, 3 * scale, width),
			CFrame.new(pos + V3(0, (3 + tier * 1.7) * scale, 0)),
			leaf
		)
	end
end

local function palm(ctx: Ctx, pos: Vector3)
	Kit.cyl(
		ctx.root,
		0.7,
		7,
		CFrame.new(pos + V3(0, 3.5, 0)) * CFrame.Angles(0, 0, 0.12),
		rgb(170, 130, 84)
	)
	for i = 1, 5 do
		local a = i / 5 * TAU
		Kit.mesh(
			ctx.root,
			"Blob",
			V3(1.4, 0.5, 4.6),
			CFrame.new(pos + V3(-0.4, 7.2, 0))
				* CFrame.Angles(0, a, 0)
				* CFrame.new(0, -0.3, -2.1)
				* CFrame.Angles(-0.3, 0, 0),
			rgb(84, 180, 110)
		)
	end
end

-- The open cells inside a kitchen's outline: where the backdrop shows through.
local function gaps(ctx: Ctx): { Vector3 }
	local parsed = ctx.parsed
	local list: { Vector3 } = {}
	for z = 0, parsed.height - 1 do
		for x = 0, parsed.width - 1 do
			if not built(ctx, x, z) and not Grid.isChasmColumn(parsed, x) then
				table.insert(list, Grid.cellToWorld(parsed, x, z))
			end
		end
	end
	return list
end

-- The settings ----------------------------------------------------------------------------

local SETTINGS: { [string]: (ctx: Ctx) -> () } = {}

function SETTINGS.diner(ctx)
	road(ctx, rgb(74, 76, 92), {
		car(rgb(238, 82, 72), false),
		car(rgb(92, 172, 255), false),
		car(rgb(255, 198, 56), true),
		car(rgb(84, 204, 164), false),
	}, 9, true)
	flock(ctx, "Bird", bird(rgb(250, 250, 250), rgb(220, 226, 236)), 3, 12, 11)
end

function SETTINGS.drivein(ctx)
	-- the big screen, and cars queueing down both sides for the two windows
	local z = -ctx.hz - 8
	for _, side in { -1, 1 } do
		Kit.cyl(ctx.root, 0.8, 12, CFrame.new(side * 9, 5.5, z), rgb(60, 60, 74))
	end
	Kit.block(ctx.root, V3(24, 10, 0.8), CFrame.new(0, 11, z), rgb(40, 40, 52))
	Kit.block(ctx.root, V3(22.6, 8.8, 0.3), CFrame.new(0, 11, z + 0.5), rgb(236, 240, 255), glow)
	Kit.mesh(
		ctx.root,
		"Star",
		V3(4.4, 4.4, 0.4),
		CFrame.new(0, 11, z + 0.8),
		ctx.theme.accent,
		quiet
	)
	local paints = { rgb(238, 82, 72), rgb(92, 172, 255), rgb(255, 198, 56), rgb(150, 110, 232) }
	for index, side in { -1, 1, -1, 1 } do
		local x = side * (ctx.hx + 5.5)
		Kit.block(
			ctx.root,
			V3(5.6, 0.2, ctx.hz * 2 + 18),
			CFrame.new(x, GROUND + 0.1, 0),
			rgb(74, 76, 92),
			quiet
		)
		slide(
			ctx,
			"Traffic",
			car(paints[index], index == 3),
			V3(x, GROUND + 0.2, -ctx.hz - 9),
			V3(x, GROUND + 0.2, ctx.hz + 9),
			14,
			index * 0.25 + (if side > 0 then 0.1 else 0),
			{ fade = true }
		)
	end
end

function SETTINGS.bistro(ctx)
	skyline(ctx, rgb(44, 40, 70), rgb(255, 214, 120))
	flock(ctx, "Pigeon", bird(rgb(150, 150, 170), rgb(120, 120, 144)), 4, 11, 8)
	-- fireworks over the rooftops
	local sparks =
		{ rgb(255, 110, 130), rgb(255, 214, 120), rgb(120, 220, 255), rgb(190, 140, 255) }
	for i = 1, 4 do
		local x = -ctx.hx + (i - 0.5) * ctx.hx / 2
		local from = V3(x, 6, -ctx.hz - 24)
		slide(
			ctx,
			"Firework",
			function(model, at)
				Kit.ball(model, 1.4, at, sparks[i], glow)
				for spoke = 1, 6 do
					local a = spoke / 6 * TAU
					Kit.ball(
						model,
						0.7,
						at * CFrame.new(math.cos(a) * 2.2, math.sin(a) * 2.2, 0),
						sparks[i],
						glow
					)
				end
			end,
			from,
			from + V3(0, 16, 0),
			5 + i * 0.7,
			i / 4,
			{ fade = true, duty = 0.5, upright = true }
		)
	end
	orbit(ctx, "Blimp", blimp, V3(0, 14, -ctx.hz - 34), ctx.hx + 10, 5, 60, 0.2, 1)
end

function SETTINGS.bamboo(ctx)
	pool(ctx, POOLS.bamboo.color, false)
	local koiColors = { rgb(255, 140, 60), rgb(255, 255, 255), rgb(240, 80, 70), rgb(255, 200, 80) }
	local makers: { Maker } = {}
	for _, color in koiColors do
		table.insert(makers, koi(color))
	end
	ring(ctx, "Koi", makers, 8, SEA + 0.15, SEA + 0.15, 4, 12, 22, 0)
	-- ...and round the pond the belt runs about
	local open = gaps(ctx)
	if #open > 0 then
		local sum = V3(0, 0, 0)
		for _, pos in open do
			sum += pos
		end
		local centre = sum / #open
		for i = 1, 4 do
			orbit(
				ctx,
				"Koi",
				makers[i],
				V3(centre.X, SEA + 0.15, centre.Z),
				7 - i,
				1.6,
				9 + i * 2,
				i / 4
			)
		end
	end
	for i = 1, 14 do
		local a = i / 14 * TAU
		local pos = V3(
			sx(a) * (ctx.hx + ctx.rng:NextNumber(5, 16)),
			SEA + 0.1,
			sz(a) * (ctx.hz + ctx.rng:NextNumber(5, 14))
		)
		Kit.mesh(
			ctx.root,
			"SoftDisc",
			V3(2.6, 0.2, 2.6),
			CFrame.new(pos),
			rgb(110, 190, 110),
			quiet
		)
		if i % 3 == 0 then
			Kit.ball(ctx.root, 0.9, CFrame.new(pos + V3(0, 0.4, 0)), rgb(255, 170, 200), quiet)
		end
	end
	for i = 0, 12 do
		local x = -ctx.hx - 4 + i * (ctx.hx * 2 + 8) / 12
		local height = ctx.rng:NextNumber(10, 17)
		Kit.cyl(
			ctx.root,
			0.7,
			height,
			CFrame.new(x, SEA + height / 2, -ctx.hz - ctx.rng:NextNumber(5, 9)),
			rgb(120, 190, 100)
		)
	end
end

function SETTINGS.canteen(ctx)
	ring(ctx, "PaperPlane", { paperPlane }, 5, -8, -2, 5, 12, 16, 1)
	for i = 1, 5 do
		local x = ctx.rng:NextNumber(-ctx.hx - 10, ctx.hx + 10)
		local z = -ctx.hz - ctx.rng:NextNumber(12, 24)
		local colors = {
			rgb(238, 82, 72),
			rgb(92, 172, 255),
			rgb(255, 198, 56),
			rgb(84, 204, 164),
			rgb(150, 110, 232),
		}
		slide(
			ctx,
			"Balloon",
			function(model, at)
				Kit.mesh(model, "Blob", V3(2, 2.5, 2), at, colors[i], quiet)
				Kit.cyl(model, 0.08, 2.6, at * CFrame.new(0, -2.5, 0), rgb(255, 255, 255), quiet)
			end,
			V3(x, -12, z),
			V3(x, 30, z),
			ctx.rng:NextNumber(14, 20),
			i / 5,
			{ fade = true, upright = true }
		)
	end
end

function SETTINGS.saloon(ctx)
	-- the railway past the back of town
	local z = -ctx.hz - 5.5
	local reach = ctx.hx + 9
	for _, side in { -1, 1 } do
		Kit.block(
			ctx.root,
			V3(reach * 2, 0.3, 0.4),
			CFrame.new(0, GROUND + 0.2, z + side * 1.6),
			rgb(90, 90, 104),
			quiet
		)
	end
	for x = -reach + 1, reach - 1, 3 do
		Kit.block(ctx.root, V3(0.9, 0.2, 4.6), CFrame.new(x, GROUND + 0.1, z), C.woodDark, quiet)
	end
	slide(
		ctx,
		"Train",
		train,
		V3(reach + 30, GROUND + 0.3, z),
		V3(-reach - 4, GROUND + 0.3, z),
		16,
		0.3,
		{ fade = true }
	)
	for i = 1, 3 do
		local lane = ctx.hz + 4 + i * 1.6
		slide(
			ctx,
			"Tumbleweed",
			tumbleweed,
			V3(-ctx.hx - 8, GROUND + 1.1, lane),
			V3(ctx.hx + 8, GROUND + 1.1, lane),
			9 + i * 2,
			i / 3,
			{ fade = true, roll = 5, arc = 0 }
		)
	end
	flock(ctx, "Vulture", bird(rgb(70, 56, 60), rgb(50, 40, 46)), 3, 14, 14)
end

function SETTINGS.grocer(ctx)
	road(ctx, rgb(74, 76, 92), {
		car(rgb(255, 255, 255), true),
		car(rgb(84, 204, 164), true),
		car(rgb(255, 198, 56), false),
	}, 11, true)
	orbit(
		ctx,
		"Balloon",
		balloon(rgb(238, 82, 72)),
		V3(0, 10, -ctx.hz - 30),
		ctx.hx + 6,
		6,
		70,
		0.15,
		1.5
	)
	orbit(
		ctx,
		"Balloon",
		balloon(rgb(92, 172, 255)),
		V3(0, 16, -ctx.hz - 36),
		ctx.hx + 2,
		4,
		-90,
		0.6,
		1.5
	)
end

function SETTINGS.pipes(ctx)
	pool(ctx, POOLS.pipes.color, false)
	ring(ctx, "Duck", { duck }, 7, SEA, SEA, 3, 10, 30, 0)
	local metal = { rgb(120, 170, 160), rgb(214, 130, 70), rgb(150, 156, 176) }
	for i = 1, 5 do
		local x = -ctx.hx - 6 + (i - 1) * (ctx.hx * 2 + 12) / 4
		local z = -ctx.hz - ctx.rng:NextNumber(6, 10)
		local height = ctx.rng:NextNumber(8, 15)
		local color = metal[(i - 1) % #metal + 1]
		Kit.cyl(ctx.root, 2.6, height, CFrame.new(x, SEA + height / 2, z), color)
		Kit.cyl(
			ctx.root,
			3.2,
			0.8,
			CFrame.new(x, SEA + height - 1, z),
			color:Lerp(rgb(0, 0, 0), 0.25)
		)
		Kit.cyl(
			ctx.root,
			2.6,
			5,
			CFrame.new(x, SEA + height - 1.3, z + 2.5) * CFrame.Angles(math.rad(90), 0, 0),
			color
		)
		local mouth = V3(x, SEA + height - 1.3, z + 5.2)
		for drop = 1, 3 do
			slide(
				ctx,
				"Drip",
				ball(0.8, rgb(150, 220, 240), false),
				mouth,
				V3(mouth.X, SEA, mouth.Z),
				1.6,
				drop / 3 + i * 0.17,
				{ fade = true, upright = true }
			)
		end
		slide(
			ctx,
			"Steam",
			puff(rgb(255, 255, 255), 0.3),
			V3(x, SEA + height, z),
			V3(x, SEA + height + 9, z),
			4,
			i * 0.21,
			{ fade = true, upright = true }
		)
	end
end

function SETTINGS.space(ctx)
	planet(ctx, V3(-ctx.hx - 26, -46, -ctx.hz - 20), 44, rgb(232, 150, 96), rgb(250, 220, 170))
	ring(
		ctx,
		"Asteroid",
		{ asteroid(ctx.theme.groundEdge, 1.2), asteroid(ctx.theme.groundEdge, 0.7) },
		9,
		-16,
		-5,
		5,
		16,
		46,
		1.2
	)
	ring(ctx, "Rocket", { rocket }, 2, -8, -3, 8, 12, 20, 0.6)
	for i = 1, 5 do
		local z = ctx.rng:NextNumber(-ctx.hz - 30, ctx.hz + 20)
		slide(
			ctx,
			"ShootingStar",
			streak(rgb(255, 240, 180)),
			V3(-ctx.hx - 70, -40, z),
			V3(ctx.hx + 70, -52, z + 26),
			ctx.rng:NextNumber(3, 5),
			i / 5,
			{ fade = true, duty = 0.45 }
		)
	end
end

function SETTINGS.manor(ctx)
	ring(ctx, "Ghost", { ghost(rgb(226, 240, 255)) }, 5, 0.5, 2, 4, 9, 26, 0.9)
	flock(ctx, "Bat", bird(rgb(50, 40, 70), rgb(70, 56, 96)), 5, 12, 7)
	for i = 1, 4 do
		local x = -ctx.hx - 4 + (i - 1) * (ctx.hx * 2 + 8) / 3
		Kit.cyl(
			ctx.root,
			0.9,
			9,
			CFrame.new(x, GROUND + 4.5, -ctx.hz - 7) * CFrame.Angles(0, 0, 0.1),
			rgb(60, 50, 60)
		)
		Kit.cyl(
			ctx.root,
			0.5,
			4.5,
			CFrame.new(x + 1.4, GROUND + 8, -ctx.hz - 7) * CFrame.Angles(0, 0, -0.9),
			rgb(60, 50, 60)
		)
		Kit.cyl(
			ctx.root,
			0.4,
			3.6,
			CFrame.new(x - 1.2, GROUND + 7, -ctx.hz - 7) * CFrame.Angles(0, 0, 0.9),
			rgb(60, 50, 60)
		)
	end
end

function SETTINGS.castle(ctx)
	-- something lives in the moat
	local parsed = ctx.parsed
	local first, last
	for x = 0, parsed.width - 1 do
		if Grid.isChasmColumn(parsed, x) then
			first = first or x
			last = x
		end
	end
	if first and last then
		local mid = (worldX(ctx, first) + worldX(ctx, last)) / 2
		orbit(
			ctx,
			"MoatMonster",
			humps(rgb(96, 170, 110)),
			V3(mid, SEA + 0.2, 0),
			2.4,
			ctx.hz + 10,
			26,
			0.1
		)
	end
	orbit(
		ctx,
		"MoatMonster",
		humps(rgb(120, 150, 190)),
		V3(0, SEA + 0.2, 0),
		ctx.hx + 12,
		ctx.hz + 10,
		-60,
		0.6
	)
	swell(ctx, rgb(170, 220, 236), 8)
	-- banners on the corners
	for _, corner in { V3(-ctx.hx, 0, -ctx.hz), V3(ctx.hx, 0, -ctx.hz) } do
		local at = corner + V3(math.sign(corner.X) * -1.5, 0, -1.8)
		Kit.cyl(ctx.root, 0.4, 13, CFrame.new(at + V3(0, 6.5, 0)), rgb(90, 90, 104))
		Kit.block(
			ctx.root,
			V3(4, 2.6, 0.2),
			CFrame.new(at + V3(2.2, 11.4, 0)),
			ctx.theme.accent,
			quiet
		)
		Kit.mesh(
			ctx.root,
			"Star",
			V3(1.4, 1.4, 0.3),
			CFrame.new(at + V3(2.2, 11.4, 0.2)),
			rgb(255, 248, 232),
			quiet
		)
	end
end

function SETTINGS.canyon(ctx)
	flock(ctx, "Vulture", bird(rgb(70, 56, 60), rgb(50, 40, 46)), 4, 14, 13)
	for i = 1, 2 do
		local lane = ctx.hz + 5 + i * 1.8
		slide(
			ctx,
			"Tumbleweed",
			tumbleweed,
			V3(ctx.hx + 8, GROUND + 1.1, lane),
			V3(-ctx.hx - 8, GROUND + 1.1, lane),
			12 + i * 3,
			i / 2,
			{ fade = true, roll = 5 }
		)
	end
	-- a raft drifting down the river far below
	slide(ctx, "Raft", function(model, at)
		Kit.mesh(model, "RoundBox", V3(7, 1.2, 10), at, C.wood, quiet)
		Kit.mesh(model, "RoundBox", V3(3, 3, 3), at * CFrame.new(0, 2, 0), rgb(238, 82, 72), quiet)
	end, V3(0, -86, -150), V3(0, -86, 150), 30, 0.5, { fade = true })
end

function SETTINGS.beach(ctx)
	waves(ctx, rgb(255, 255, 255), 12)
	swell(ctx, rgb(190, 236, 250), 10)
	flock(ctx, "Gull", bird(rgb(255, 255, 255), rgb(226, 232, 240)), 4, 11, 10)
	-- the beach itself, off the end of the pier
	local shore = V3(0, SEA + 0.6, -ctx.hz - 22)
	Kit.mesh(
		ctx.root,
		"RoundSlab",
		V3(ctx.hx * 2 + 60, 3, 26),
		CFrame.new(shore),
		rgb(250, 226, 160),
		quiet
	)
	for i = 1, 5 do
		local x = -ctx.hx - 12 + (i - 1) * (ctx.hx * 2 + 24) / 4
		palm(ctx, V3(x, SEA + 2, shore.Z + ctx.rng:NextNumber(-4, 4)))
		local shade = { rgb(238, 82, 72), rgb(92, 172, 255), rgb(255, 198, 56) }
		local spot = V3(x + 6, SEA + 2, shore.Z + 5)
		Kit.cyl(ctx.root, 0.3, 4, CFrame.new(spot + V3(0, 2, 0)), rgb(255, 255, 255))
		Kit.mesh(
			ctx.root,
			"Dome",
			V3(5, 1.6, 5),
			CFrame.new(spot + V3(0, 4.4, 0)),
			shade[(i - 1) % 3 + 1]
		)
	end
	for i = 1, 2 do
		local z = ctx.hz + 16 + i * 9
		slide(
			ctx,
			"Sailboat",
			sailboat(rgb(255, 255, 255), if i == 1 then rgb(238, 82, 72) else rgb(255, 198, 56)),
			V3(-ctx.hx - 40, SEA, z),
			V3(ctx.hx + 40, SEA, z),
			40 + i * 8,
			i * 0.4,
			{ fade = true }
		)
	end
end

function SETTINGS.market(ctx)
	pool(ctx, POOLS.market.color, false)
	local glows = { rgb(255, 176, 84), rgb(255, 110, 130), rgb(255, 220, 120) }
	for i = 1, 16 do
		local a = i / 16 * TAU + ctx.rng:NextNumber(-0.15, 0.15)
		local out = ctx.rng:NextNumber(5, 22)
		local x, z = sx(a) * (ctx.hx + out), sz(a) * (ctx.hz + out) - 4
		slide(
			ctx,
			"SkyLantern",
			skyLantern(glows[(i - 1) % 3 + 1]),
			V3(x, SEA + 1, z),
			V3(x + 3, 26, z - 2),
			ctx.rng:NextNumber(14, 22),
			ctx.rng:NextNumber(),
			{ fade = true, upright = true }
		)
	end
	for i = 1, 4 do
		local z = if i % 2 == 0 then ctx.hz + 5 + i else -ctx.hz - 5 - i
		local from, to = V3(-ctx.hx - 26, SEA, z), V3(ctx.hx + 26, SEA, z)
		if i > 2 then
			from, to = to, from
		end
		slide(ctx, "LanternBoat", lanternBoat, from, to, 26 + i * 3, i / 4, { fade = true })
	end
end

function SETTINGS.glacier(ctx)
	pool(ctx, POOLS.glacier.color, false)
	for i = 1, 12 do
		local a = i / 12 * TAU + ctx.rng:NextNumber(-0.2, 0.2)
		local out = ctx.rng:NextNumber(7, 24)
		local at = CFrame.new(sx(a) * (ctx.hx + out), SEA + 0.2, sz(a) * (ctx.hz + out))
			* Props.yaw(ctx.rng:NextNumber(0, 360))
		bob(
			ctx,
			"Floe",
			floe(ctx.rng:NextNumber(5, 9)),
			at,
			0.35,
			ctx.rng:NextNumber(3, 5),
			ctx.rng:NextNumber()
		)
	end
	-- floes drifting through the gaps between the three rafts of ice
	for _, pos in gaps(ctx) do
		if ctx.rng:NextNumber() < 0.5 then
			bob(
				ctx,
				"Floe",
				floe(2.6),
				CFrame.new(pos.X, SEA + 0.2, pos.Z),
				0.3,
				ctx.rng:NextNumber(2, 4),
				ctx.rng:NextNumber()
			)
		end
	end
	-- an iceberg with penguins tobogganing down it
	local berg = V3(0, SEA, -ctx.hz - 20)
	Kit.mesh(
		ctx.root,
		"RoundSlab",
		V3(44, 4, 16),
		CFrame.new(berg + V3(0, 1.2, 0)),
		rgb(236, 248, 255),
		quiet
	)
	mountain(ctx, berg + V3(-13, 2, -2), 14, 16, rgb(214, 236, 250), rgb(255, 255, 255))
	for i = 1, 4 do
		slide(
			ctx,
			"Penguin",
			penguin,
			V3(-8, SEA + 3.2, berg.Z + 3),
			V3(19, SEA + 3.2, berg.Z + 3),
			7,
			i / 4,
			{ fade = true, arc = 1.4 }
		)
	end
	local snow = Kit.block(
		ctx.root,
		V3(ctx.hx * 2 + 40, 1, ctx.hz * 2 + 40),
		CFrame.new(0, 34, 0),
		rgb(255, 255, 255),
		{ transparency = 1, shadow = false, name = "Snow" }
	)
	local flakes = Instance.new("ParticleEmitter")
	flakes.Rate = 26
	flakes.Lifetime = NumberRange.new(7, 9)
	flakes.Speed = NumberRange.new(5, 7)
	flakes.EmissionDirection = Enum.NormalId.Bottom
	flakes.SpreadAngle = Vector2.new(8, 8)
	flakes.Size = NumberSequence.new(0.35)
	flakes.Transparency = NumberSequence.new(0.2)
	flakes.LightEmission = 0.6
	flakes.Parent = snow
end

function SETTINGS.volcano(ctx)
	pool(ctx, POOLS.volcano.color, false)
	mottle(ctx, rgb(74, 44, 44), rgb(255, 176, 60))
	local peak = V3(0, SEA, -ctx.hz - 30)
	mountain(ctx, peak, 46, 34, rgb(70, 50, 56), rgb(255, 140, 50))
	local rim = peak + V3(0, 33, 0)
	for i = 1, 6 do
		local side = if i % 2 == 0 then 1 else -1
		local land = if i <= 2
			then V3(side * ctx.rng:NextNumber(0, ctx.hx), SEA, -ctx.hz - ctx.rng:NextNumber(8, 14))
			else V3(
				side * (ctx.hx + ctx.rng:NextNumber(10, 22)),
				SEA,
				-ctx.hz - ctx.rng:NextNumber(0, 8)
			)
		slide(
			ctx,
			"LavaBomb",
			ball(ctx.rng:NextNumber(1.4, 2.4), rgb(255, 170, 60), true),
			rim,
			land,
			ctx.rng:NextNumber(3.5, 5),
			i / 6,
			{ arc = 22, fade = true, upright = true }
		)
	end
	for i = 1, 3 do
		slide(
			ctx,
			"Smoke",
			puff(rgb(90, 80, 90), 1.2),
			rim,
			rim + V3(8, 26, 0),
			9,
			i / 3,
			{ fade = true, upright = true }
		)
	end
	local spots = gaps(ctx)
	for i = 1, 16 do
		local a = i / 16 * TAU
		table.insert(
			spots,
			V3(
				sx(a) * (ctx.hx + ctx.rng:NextNumber(4, 18)),
				0,
				sz(a) * (ctx.hz + ctx.rng:NextNumber(4, 14))
			)
		)
	end
	for _, pos in spots do
		bob(
			ctx,
			"Bubble",
			ball(ctx.rng:NextNumber(1.2, 2.6), rgb(255, 214, 110), true),
			CFrame.new(pos.X + ctx.rng:NextNumber(-1, 1), SEA - 0.9, pos.Z),
			0.9,
			ctx.rng:NextNumber(1.6, 3),
			ctx.rng:NextNumber()
		)
	end
	for i = 1, 7 do
		local a = i / 7 * TAU + 0.3
		Props.rock(
			ctx.root,
			V3(sx(a) * (ctx.hx + 12), SEA - 0.6, sz(a) * (ctx.hz + 10)),
			ctx.rng:NextNumber(1.2, 2.2),
			rgb(60, 44, 50),
			ctx.rng:NextNumber(0, 360)
		)
	end
end

function SETTINGS.harbor(ctx)
	waves(ctx, rgb(255, 255, 255), 14)
	swell(ctx, rgb(150, 206, 236), 12)
	flock(ctx, "Gull", bird(rgb(255, 255, 255), rgb(226, 232, 240)), 5, 12, 9)
	orbit(
		ctx,
		"Fin",
		fin(rgb(110, 120, 140)),
		V3(0, SEA - 0.4, 0),
		ctx.hx + 12,
		ctx.hz + 11,
		34,
		0.1
	)
	orbit(
		ctx,
		"Fin",
		fin(rgb(110, 120, 140)),
		V3(0, SEA - 0.4, 0),
		ctx.hx + 19,
		ctx.hz + 16,
		-44,
		0.55
	)
	for i = 1, 5 do
		local a = i / 5 * TAU + 0.5
		local at = CFrame.new(sx(a) * (ctx.hx + 15), SEA + 0.6, sz(a) * (ctx.hz + 12))
		bob(ctx, "Buoy", function(model, cf)
			Kit.mesh(model, "SoftCyl", V3(2, 1.6, 2), cf, rgb(238, 82, 72), quiet)
			Kit.cyl(model, 0.3, 2.4, cf * CFrame.new(0, 1.8, 0), rgb(255, 255, 255), quiet)
			Kit.ball(model, 0.7, cf * CFrame.new(0, 3.2, 0), rgb(255, 220, 120), glow)
		end, at, 0.5, ctx.rng:NextNumber(2, 3), i / 5)
	end
	-- the mast and the wheelhouse, astern where they hide nothing
	local stern = V3(-ctx.hx + 6, 0, -ctx.hz - 2.4)
	Kit.cyl(ctx.root, 0.8, 22, CFrame.new(stern + V3(0, 11, 0)), C.woodDark)
	Kit.block(ctx.root, V3(13, 0.5, 0.5), CFrame.new(stern + V3(0, 17, 0)), C.woodDark)
	Kit.block(
		ctx.root,
		V3(12, 8, 0.3),
		CFrame.new(stern + V3(0, 12.6, 0.3)),
		rgb(255, 248, 232),
		quiet
	)
	Kit.ball(ctx.root, 1, CFrame.new(stern + V3(0, 22.4, 0)), ctx.theme.accent)
	-- a lighthouse on a rock
	local rock = V3(ctx.hx + 26, SEA, -ctx.hz - 26)
	Props.rock(ctx.root, rock - V3(0, 1, 0), 5, rgb(110, 110, 128), 30)
	for band = 0, 3 do
		Kit.cyl(
			ctx.root,
			5 - band * 0.5,
			5,
			CFrame.new(rock + V3(0, 8 + band * 5, 0)),
			if band % 2 == 0 then rgb(255, 255, 255) else rgb(238, 82, 72)
		)
	end
	Kit.ball(ctx.root, 3.4, CFrame.new(rock + V3(0, 27.5, 0)), rgb(255, 236, 150), glow)
end

function SETTINGS.camp(ctx)
	-- the campfire in the middle of the horseshoe
	local open = gaps(ctx)
	if #open > 0 then
		local sum = V3(0, 0, 0)
		for _, pos in open do
			sum += pos
		end
		local fire = sum / #open + V3(0, GROUND, 0)
		for i = 1, 3 do
			Kit.cyl(
				ctx.root,
				0.7,
				3.4,
				CFrame.new(fire + V3(0, 0.4, 0)) * CFrame.Angles(0, i * 1.05, math.rad(90)),
				C.woodDark
			)
		end
		for i = 1, 8 do
			local a = i / 8 * TAU
			Kit.ball(
				ctx.root,
				0.9,
				CFrame.new(fire + V3(math.cos(a) * 2.2, 0.3, math.sin(a) * 2.2)),
				rgb(150, 150, 166)
			)
		end
		for i = 1, 3 do
			bob(
				ctx,
				"Flame",
				function(model, at)
					Kit.mesh(
						model,
						"Cone",
						V3(1.6 - i * 0.3, 2.4 + i * 0.5, 1.6 - i * 0.3),
						at,
						if i == 1 then rgb(255, 120, 50) else rgb(255, 200, 80),
						glow
					)
				end,
				CFrame.new(fire + V3((i - 2) * 0.5, 1.6, (i % 2) * 0.4)),
				0.35,
				0.5 + i * 0.13,
				i / 3
			)
		end
		local ember = Kit.block(
			ctx.root,
			V3(1, 1, 1),
			CFrame.new(fire + V3(0, 1.5, 0)),
			rgb(255, 160, 60),
			{ transparency = 1, shadow = false }
		)
		Kit.light(ember, rgb(255, 170, 80), 2.2, 30)
	end
	for i = 0, 7 do
		local x = -ctx.hx - 5 + i * (ctx.hx * 2 + 10) / 7
		pine(
			ctx,
			V3(x, GROUND, -ctx.hz - ctx.rng:NextNumber(5.5, 8)),
			ctx.rng:NextNumber(1, 1.5),
			ctx.theme.foliage
		)
	end
	for i = 1, 12 do
		local a = i / 12 * TAU
		local centre = V3(sx(a) * (ctx.hx + 4), ctx.rng:NextNumber(0, 3), sz(a) * (ctx.hz + 4))
		orbit(
			ctx,
			"Firefly",
			ball(0.45, rgb(220, 255, 120), true),
			centre,
			ctx.rng:NextNumber(1.5, 3),
			ctx.rng:NextNumber(1.5, 3),
			ctx.rng:NextNumber(4, 7),
			ctx.rng:NextNumber(),
			1
		)
	end
end

function SETTINGS.alien_saucer(ctx)
	planet(ctx, V3(ctx.hx + 30, -50, -ctx.hz - 24), 50, rgb(150, 110, 232), rgb(190, 236, 120))
	local green, pink = rgb(150, 236, 84), rgb(255, 130, 200)
	ring(
		ctx,
		"Saucer",
		{ saucer(rgb(190, 196, 214), green, false), saucer(rgb(214, 190, 214), pink, false) },
		5,
		-12,
		-4,
		7,
		15,
		18,
		1
	)
	-- somebody is being collected
	local islet = V3(-ctx.hx - 9, -9, -ctx.hz - 6)
	Kit.mesh(ctx.root, "RoundSlab", V3(9, 3, 8), CFrame.new(islet), rgb(110, 190, 110))
	Kit.mesh(
		ctx.root,
		"Cone",
		V3(7, 8, 7),
		CFrame.new(islet - V3(0, 5, 0)) * CFrame.Angles(math.rad(180), 0, 0),
		ctx.theme.groundEdge,
		quiet
	)
	bob(
		ctx,
		"Saucer",
		saucer(rgb(190, 196, 214), green, true),
		CFrame.new(islet + V3(0, 13, 0)),
		0.5,
		3,
		0,
		20
	)
	bob(ctx, "Cow", cow, CFrame.new(islet + V3(0, 5.6, 0)) * Props.yaw(40), 2.2, 4, 0.2, 9)
end

function SETTINGS.alien_moon(ctx)
	planet(ctx, V3(-ctx.hx - 20, -40, -ctx.hz - 30), 40, rgb(92, 172, 255), nil)
	Kit.ball(ctx.root, 16, CFrame.new(-ctx.hx - 12, -30, -ctx.hz - 20), rgb(110, 200, 130), quiet)
	ring(
		ctx,
		"Saucer",
		{ saucer(rgb(190, 196, 214), rgb(150, 236, 84), false) },
		3,
		-14,
		-8,
		16,
		22,
		24,
		1
	)
	-- craters and a rover doing its rounds along the far edge
	local z = -ctx.hz - 5.5
	for i = 1, 6 do
		local x = -ctx.hx - 4 + (i - 1) * (ctx.hx * 2 + 8) / 5
		Kit.mesh(
			ctx.root,
			"Torus",
			V3(4.6, 0.7, 4.6),
			CFrame.new(x, GROUND + 0.1, z + ctx.rng:NextNumber(-2, 2)),
			ctx.theme.groundEdge,
			quiet
		)
	end
	slide(
		ctx,
		"Rover",
		rover,
		V3(-ctx.hx - 7, GROUND, z),
		V3(ctx.hx + 7, GROUND, z),
		22,
		0.3,
		{ fade = true }
	)
	slide(
		ctx,
		"Rover",
		rover,
		V3(ctx.hx + 7, GROUND, z + 2.6),
		V3(-ctx.hx - 7, GROUND, z + 2.6),
		30,
		0.8,
		{ fade = true }
	)
	for i = 1, 4 do
		local z2 = ctx.rng:NextNumber(-ctx.hz - 30, ctx.hz + 20)
		slide(
			ctx,
			"ShootingStar",
			streak(rgb(190, 236, 255)),
			V3(ctx.hx + 70, -44, z2),
			V3(-ctx.hx - 70, -56, z2 + 20),
			ctx.rng:NextNumber(3, 5),
			i / 4,
			{ fade = true, duty = 0.45 }
		)
	end
end

function SETTINGS.alien_mothership(ctx)
	planet(ctx, V3(0, -70, -ctx.hz - 10), 80, rgb(238, 120, 90), rgb(255, 214, 150))
	-- an escort flying in formation, and the odd stray shot
	local escort = saucer(rgb(120, 126, 150), rgb(255, 90, 90), false)
	for i = 1, 8 do
		orbit(ctx, "Escort", escort, V3(0, -7, 0), ctx.hx + 11, ctx.hz + 10, 20, i / 8, 0.6, true)
	end
	for i = 1, 4 do
		orbit(
			ctx,
			"Escort",
			saucer(rgb(190, 196, 214), rgb(150, 236, 84), false),
			V3(0, -13, 0),
			ctx.hx + 20,
			ctx.hz + 18,
			-32,
			i / 4,
			0.6
		)
	end
	for i = 1, 6 do
		local z = ctx.rng:NextNumber(-ctx.hz - 16, ctx.hz + 16)
		local from, to =
			V3(-ctx.hx - 50, -12, z), V3(ctx.hx + 50, -12, z + ctx.rng:NextNumber(-8, 8))
		if i % 2 == 0 then
			from, to = to, from
		end
		slide(
			ctx,
			"Laser",
			streak(if i % 2 == 0 then rgb(255, 80, 90) else rgb(120, 255, 140)),
			from,
			to,
			ctx.rng:NextNumber(1.6, 2.6),
			i / 6,
			{ fade = true, duty = 0.5 }
		)
	end
end

local function graves(ctx: Ctx, hands: number)
	local spots = gaps(ctx)
	for i = 0, 9 do
		table.insert(
			spots,
			V3(-ctx.hx - 5 + i * (ctx.hx * 2 + 10) / 9, 0, -ctx.hz - ctx.rng:NextNumber(4.5, 8))
		)
	end
	for i = 1, 3 do
		for _, side in { -1, 1 } do
			table.insert(
				spots,
				V3(side * (ctx.hx + ctx.rng:NextNumber(4, 7)), 0, -ctx.hz + i * ctx.hz / 2)
			)
		end
	end
	local placed = 0
	for index, pos in spots do
		local at =
			V3(pos.X + ctx.rng:NextNumber(-0.6, 0.6), GROUND, pos.Z + ctx.rng:NextNumber(-0.6, 0.6))
		if index % 3 == 1 and placed < hands then
			placed += 1
			bob(
				ctx,
				"Hand",
				hand,
				CFrame.new(at - V3(0, 1.8, 0)),
				1.5,
				ctx.rng:NextNumber(2.4, 4),
				ctx.rng:NextNumber(),
				6
			)
			Kit.mesh(
				ctx.root,
				"SoftDisc",
				V3(2.4, 0.3, 2.4),
				CFrame.new(at + V3(0, 0.1, 0)),
				rgb(80, 60, 60),
				quiet
			)
		elseif index % 2 == 0 then
			tombstone(ctx, at, ctx.rng:NextNumber(-14, 14))
		end
	end
end

function SETTINGS.zombie_graveyard(ctx)
	graves(ctx, 7)
	ring(ctx, "Ghost", { ghost(rgb(200, 255, 210)) }, 3, 0.5, 2, 8, 12, 30, 0.9)
	flock(ctx, "Crow", bird(rgb(40, 36, 52), rgb(60, 54, 76)), 4, 12, 9)
end

function SETTINGS.zombie_crypt(ctx)
	pool(ctx, POOLS.zombie_crypt.color, false)
	mottle(ctx, rgb(40, 84, 56), rgb(170, 240, 120))
	for i = 1, 18 do
		local a = i / 18 * TAU
		local at = CFrame.new(
			sx(a) * (ctx.hx + ctx.rng:NextNumber(3, 16)),
			SEA - 0.8,
			sz(a) * (ctx.hz + ctx.rng:NextNumber(3, 12))
		)
		bob(
			ctx,
			"Bubble",
			ball(ctx.rng:NextNumber(1, 2.2), rgb(190, 255, 150), true),
			at,
			0.8,
			ctx.rng:NextNumber(1.6, 3),
			ctx.rng:NextNumber()
		)
	end
	for i = 1, 14 do
		local a = i / 14 * TAU + 0.2
		local at = CFrame.new(
			sx(a) * (ctx.hx + ctx.rng:NextNumber(2, 7)),
			ctx.rng:NextNumber(-3, 1),
			sz(a) * (ctx.hz + ctx.rng:NextNumber(2, 6))
		)
		bob(ctx, "Candle", candle, at, 0.5, ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber())
	end
	flock(ctx, "Bat", bird(rgb(50, 40, 70), rgb(70, 56, 96)), 6, 10, 6)
	-- coffins bobbing in the ooze
	for i = 1, 4 do
		local a = i / 4 * TAU + 0.7
		local at = CFrame.new(sx(a) * (ctx.hx + 12), SEA + 0.1, sz(a) * (ctx.hz + 10))
			* Props.yaw(i * 70)
		bob(ctx, "Coffin", function(model, cf)
			Kit.mesh(model, "RoundBox", V3(2.6, 1.4, 6), cf, rgb(90, 64, 60), quiet)
			Kit.block(
				model,
				V3(1.4, 0.2, 0.5),
				cf * CFrame.new(0, 0.75, -1),
				rgb(214, 190, 120),
				quiet
			)
			Kit.block(
				model,
				V3(0.5, 0.2, 2.2),
				cf * CFrame.new(0, 0.75, -0.6),
				rgb(214, 190, 120),
				quiet
			)
		end, at, 0.3, 3.5, i / 4)
	end
end

function SETTINGS.zombie_manor(ctx)
	-- the other guests, waltzing round the outside in pairs
	for pair = 1, 5 do
		for partner = 0, 1 do
			orbit(
				ctx,
				"Dancer",
				ghost(if partner == 0 then rgb(226, 240, 255) else rgb(255, 214, 240)),
				V3(0, 1.2, 0),
				ctx.hx + 6 + partner * 2.6,
				ctx.hz + 5.5 + partner * 2.6,
				36,
				pair / 5 + partner * 0.012,
				0.6,
				true
			)
		end
	end
	flock(ctx, "Bat", bird(rgb(50, 40, 70), rgb(70, 56, 96)), 4, 13, 7)
	local colors = { rgb(255, 110, 200), rgb(120, 220, 255), rgb(190, 140, 255), rgb(150, 236, 84) }
	for i = 1, 8 do
		local a = i / 8 * TAU
		local at =
			CFrame.new(sx(a) * (ctx.hx + 3), ctx.rng:NextNumber(5, 8), sz(a) * (ctx.hz + 3) - 2)
		bob(ctx, "Candle", function(model, cf)
			candle(model, cf)
			Kit.ball(model, 0.8, cf * CFrame.new(0, 1.5, 0), colors[(i - 1) % 4 + 1], glow)
		end, at, 0.6, ctx.rng:NextNumber(2.5, 4), ctx.rng:NextNumber())
	end
end

-- Builds the setting of `level` into `scenery`.
-- Steam, rain and snow falling from a sheet high over the kitchen.
local function weather(
	ctx: Ctx,
	color: Color3,
	rate: number,
	speed: number,
	size: number,
	streaky: boolean
)
	local sheet = Kit.block(
		ctx.root,
		V3(ctx.hx * 2 + 40, 1, ctx.hz * 2 + 40),
		CFrame.new(0, 34, 0),
		color,
		{ transparency = 1, shadow = false, name = "Weather" }
	)
	local drops = Instance.new("ParticleEmitter")
	drops.Rate = rate
	drops.Lifetime = NumberRange.new(34 / speed, 40 / speed)
	drops.Speed = NumberRange.new(speed * 0.9, speed)
	drops.EmissionDirection = Enum.NormalId.Bottom
	drops.SpreadAngle = Vector2.new(4, 4)
	drops.Color = ColorSequence.new(color)
	drops.Size = NumberSequence.new(size)
	drops.Transparency = NumberSequence.new(0.3)
	drops.LightEmission = 0.4
	if streaky then
		drops.Orientation = Enum.ParticleOrientation.FacingCameraWorldUp
		drops.Squash = NumberSequence.new(-2.5)
	end
	drops.Parent = sheet
end

-- A tall chimney with smoke coming out of the top.
local function chimney(ctx: Ctx, at: Vector3, height: number, brick: Color3, smokeColor: Color3)
	Kit.cyl(ctx.root, 3.2, height, CFrame.new(at + V3(0, height / 2, 0)), brick, quiet)
	Kit.cyl(
		ctx.root,
		3.8,
		0.8,
		CFrame.new(at + V3(0, height, 0)),
		Palette.shade(brick, -0.3),
		quiet
	)
	local top = Kit.block(ctx.root, V3(2, 0.2, 2), CFrame.new(at + V3(0, height + 0.6, 0)), brick, {
		transparency = 1,
		shadow = false,
		name = "Smoke",
	})
	local smoke = Instance.new("ParticleEmitter")
	smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
	smoke.Rate = 6
	smoke.Lifetime = NumberRange.new(4, 6)
	smoke.Speed = NumberRange.new(3, 4)
	smoke.SpreadAngle = Vector2.new(10, 10)
	smoke.Acceleration = V3(2, 0, 0)
	smoke.Color = ColorSequence.new(smokeColor)
	smoke.Size =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 7) })
	smoke.Transparency =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1) })
	smoke.Parent = top
end

function SETTINGS.foundry(ctx)
	-- a works by a river of molten iron: chimneys, a dark skyline and sparks
	pool(ctx, POOLS.foundry.color, false)
	mottle(ctx, rgb(60, 44, 40), rgb(255, 190, 80))
	skyline(ctx, rgb(58, 44, 44), rgb(255, 170, 70))
	for i = -2, 2 do
		chimney(
			ctx,
			V3(i * 16 + ctx.rng:NextNumber(-3, 3), -18, -ctx.hz - 34),
			ctx.rng:NextNumber(24, 32),
			rgb(120, 60, 48),
			rgb(90, 84, 84)
		)
	end
	ring(ctx, "Ember", { ball(0.5, rgb(255, 170, 60), true) }, 10, 2, 9, 3, 12, 14, 2.4)
end

function SETTINGS.subway(ctx)
	-- the platform edge, and trains through both ways
	local z = -ctx.hz - 5.5
	local reach = ctx.hx + 9
	Kit.block(
		ctx.root,
		V3(reach * 2, 0.2, 6.4),
		CFrame.new(0, GROUND + 0.1, z),
		rgb(56, 58, 66),
		quiet
	)
	for _, side in { -1, 1 } do
		Kit.block(
			ctx.root,
			V3(reach * 2, 0.3, 0.4),
			CFrame.new(0, GROUND + 0.25, z + side * 1.6),
			rgb(170, 174, 186),
			quiet
		)
	end
	Kit.block(
		ctx.root,
		V3(reach * 2, 0.3, 0.6),
		CFrame.new(0, GROUND + 0.2, -ctx.hz - 1.6),
		rgb(255, 206, 60),
		quiet
	)
	for _, way in { 1, -1 } do
		slide(
			ctx,
			"Train",
			train,
			V3(way * (reach + 30), GROUND + 0.3, z),
			V3(-way * (reach + 4), GROUND + 0.3, z),
			11,
			if way > 0 then 0.1 else 0.6,
			{ fade = true }
		)
	end
	-- the tunnel wall behind, tiled, with lamps
	Kit.block(
		ctx.root,
		V3(reach * 2 + 20, 18, 1),
		CFrame.new(0, 8, -ctx.hz - 10),
		rgb(214, 214, 200),
		quiet
	)
	for x = -reach, reach, 10 do
		Kit.block(
			ctx.root,
			V3(3, 0.6, 0.4),
			CFrame.new(x, 13, -ctx.hz - 9.4),
			rgb(255, 240, 200),
			glow
		)
		Kit.block(
			ctx.root,
			V3(6, 1.6, 0.3),
			CFrame.new(x + 5, 6, -ctx.hz - 9.4),
			rgb(58, 140, 110),
			quiet
		)
	end
	flock(ctx, "Pigeon", bird(rgb(150, 150, 170), rgb(120, 120, 144)), 3, 9, 8)
end

function SETTINGS.rooftop(ctx)
	-- up on the roofs in a storm: towers all round, rain, and a blimp riding it out
	skyline(ctx, rgb(52, 58, 80), rgb(255, 226, 140))
	for _, side in { -1, 1 } do
		for i = 0, 3 do
			local h = ctx.rng:NextNumber(10, 22)
			Kit.block(
				ctx.root,
				V3(9, h, 9),
				CFrame.new(side * (ctx.hx + 12), -18 + h / 2, -ctx.hz + i * 11),
				rgb(64, 70, 92),
				quiet
			)
		end
	end
	flock(ctx, "Blimp", blimp, 1, 16, 30)
	weather(ctx, rgb(200, 220, 255), 90, 46, 0.18, true)
	ring(ctx, "Cloud", { puff(rgb(90, 98, 120), 1.4) }, 5, 16, 22, 10, 26, 70, 0.8)
end

function SETTINGS.jungle(ctx)
	-- a temple in the trees, on a lagoon
	pool(ctx, ctx.theme.water or rgb(70, 150, 140), false)
	for i = 1, 14 do
		local a = i / 14 * TAU + ctx.rng:NextNumber(-0.15, 0.15)
		local out = ctx.rng:NextNumber(6, 14)
		local at = V3(sx(a) * (ctx.hx + out), SEA, sz(a) * (ctx.hz + out))
		if at.Z < ctx.hz - 4 then
			Kit.mesh(
				ctx.root,
				"RoundSlab",
				V3(6, 6, 6),
				CFrame.new(at + V3(0, 0.5, 0)),
				rgb(110, 150, 90),
				quiet
			)
			palm(ctx, at + V3(0, 3, 0))
		end
	end
	local temple = V3(0, SEA, -ctx.hz - 22)
	for step = 0, 4 do
		local w = 30 - step * 5
		Kit.block(
			ctx.root,
			V3(w, 3, w * 0.6),
			CFrame.new(temple + V3(0, 1.5 + step * 3, 0)),
			rgb(150, 150, 120):Lerp(rgb(110, 130, 90), step / 5),
			quiet
		)
	end
	flock(ctx, "Parrot", bird(rgb(238, 82, 72), rgb(92, 172, 255)), 4, 14, 9)
	swell(ctx, rgb(150, 210, 200), 6)
end

function SETTINGS.airship(ctx)
	-- the deck of a ship in the sky: clouds below and about, balloons and a blimp
	ring(
		ctx,
		"Cloud",
		{ puff(rgb(255, 255, 255), 1.6), puff(rgb(240, 246, 255), 1.1) },
		14,
		-22,
		-8,
		6,
		30,
		60,
		1
	)
	ring(ctx, "Cloud", { puff(rgb(255, 255, 255), 1.2) }, 6, 6, 12, 14, 30, 80, 1.5)
	ring(
		ctx,
		"Balloon",
		{ balloon(rgb(238, 82, 72)), balloon(rgb(255, 198, 56)), balloon(rgb(92, 172, 255)) },
		4,
		2,
		10,
		14,
		22,
		50,
		2
	)
	flock(ctx, "Blimp", blimp, 1, 18, 34)
	flock(ctx, "Gull", bird(rgb(250, 250, 250), rgb(220, 226, 236)), 4, 10, 10)
end

function SETTINGS.summit(ctx)
	-- a lodge high in the mountains: peaks, pines and snow
	for i = -3, 3 do
		mountain(
			ctx,
			V3(
				i * 22 + ctx.rng:NextNumber(-4, 4),
				GROUND - 2,
				-ctx.hz - 30 - ctx.rng:NextNumber(0, 10)
			),
			ctx.rng:NextNumber(26, 38),
			ctx.rng:NextNumber(26, 44),
			rgb(120, 128, 150),
			rgb(250, 252, 255)
		)
	end
	for i = 1, 16 do
		local a = i / 16 * TAU
		local out = ctx.rng:NextNumber(5, 12)
		local at = V3(sx(a) * (ctx.hx + out), GROUND, sz(a) * (ctx.hz + out))
		if at.Z < ctx.hz - 2 then
			pine(ctx, at, ctx.rng:NextNumber(0.9, 1.4), rgb(60, 100, 84))
		end
	end
	flock(ctx, "Eagle", bird(rgb(110, 84, 60), rgb(80, 60, 44)), 2, 18, 16)
	weather(ctx, rgb(255, 255, 255), 30, 6, 0.35, false)
	ring(ctx, "Cloud", { puff(rgb(255, 255, 255), 1.2) }, 4, 14, 20, 12, 28, 80, 1)
end

function Backdrops.build(
	scenery: Model,
	parsed: Grid.Parsed,
	level: Types.LevelDef,
	theme: Palette.Theme
)
	local setting = SETTINGS[level.theme]
	if not setting then
		return
	end
	local root = Instance.new("Model")
	root.Name = "Backdrop"
	setting({
		root = root,
		parsed = parsed,
		theme = theme,
		rng = Random.new(level.index * 4513 + 7),
		hx = parsed.width * CELL / 2,
		hz = parsed.height * CELL / 2,
	})
	root.Parent = scenery
end

-- Every theme with a setting of its own (tests check that none was forgotten).
function Backdrops.themes(): { string }
	local names = {}
	for name in SETTINGS do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

return Backdrops

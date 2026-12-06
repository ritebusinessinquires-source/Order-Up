--!strict
-- Builds the look of every carryable thing: ingredients in each state, plates, bowls
-- and assembled dishes. Pure construction: given item data, produce parts.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Items = require(Shared.Items)
local Palette = require(Shared.Palette)
local Types = require(Shared.Types)
local Kit = require(script.Parent.Kit)

local Food = {}

local C = Palette.food
local V3 = Vector3.new

export type Dish = "plate" | "bowl"

-- Drawing context: parts are placed relative to `origin` (the item's base centre).
type Ctx = { parent: Instance, origin: CFrame, scale: number }

local function yaw(degrees: number): CFrame
	return CFrame.Angles(0, math.rad(degrees), 0)
end

local function mesh(
	ctx: Ctx,
	name: string,
	size: Vector3,
	pos: Vector3,
	color: Color3,
	rot: CFrame?
): BasePart
	local cf = ctx.origin * CFrame.new(pos * ctx.scale) * (rot or CFrame.identity)
	return Kit.mesh(ctx.parent, name, size * ctx.scale, cf, color)
end

local function sub(ctx: Ctx, offset: Vector3, scale: number, rot: CFrame?): Ctx
	return {
		parent = ctx.parent,
		origin = ctx.origin * CFrame.new(offset * ctx.scale) * (rot or CFrame.identity),
		scale = ctx.scale * scale,
	}
end

-- Ingredients -------------------------------------------------------------------

local function steakStrips(ctx: Ctx, color: Color3)
	mesh(ctx, "RoundBox", V3(0.42, 0.34, 1.15), V3(-0.5, 0.17, 0.05), color, yaw(8))
	mesh(ctx, "RoundBox", V3(0.42, 0.34, 1.2), V3(0, 0.17, -0.05), color, yaw(-6))
	mesh(ctx, "RoundBox", V3(0.42, 0.34, 1.1), V3(0.5, 0.17, 0.08), color, yaw(12))
end

local function eggHalves(ctx: Ctx)
	for _, x in { -0.46, 0.46 } do
		mesh(ctx, "EggHalf", V3(0.8, 0.4, 1.02), V3(x, 0.2, 0), C.eggWhite, yaw(x * 30))
		mesh(ctx, "SoftDisc", V3(0.44, 0.1, 0.44), V3(x, 0.41, 0.08), C.yolk)
	end
end

local function scallionRings(ctx: Ctx, count: number, spread: number)
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + 0.4
		local radius = if i == count and count > 3 then 0 else spread
		local color = if i % 2 == 0 then C.scallionWhite else C.scallion
		mesh(
			ctx,
			"Torus",
			V3(0.42, 0.16, 0.42),
			V3(math.cos(angle) * radius, 0.08 + (i % 3) * 0.04, math.sin(angle) * radius),
			color
		)
	end
end

local DRAW: { [string]: (ctx: Ctx, state: Types.ItemState) -> () } = {
	bun = function(ctx)
		mesh(ctx, "SoftDisc", V3(1.7, 0.42, 1.7), V3(0, 0.21, 0), C.bunLight)
		mesh(ctx, "BunTop", V3(1.78, 0.82, 1.78), V3(0, 0.85, 0), C.bun)
	end,
	tortilla = function(ctx)
		mesh(ctx, "Tortilla", V3(2.0, 0.12, 2.0), V3(0, 0.06, 0), C.tortilla)
		mesh(ctx, "Tortilla", V3(1.9, 0.12, 1.9), V3(0.06, 0.17, -0.04), C.tortilla, yaw(35))
	end,
	noodles = function(ctx, state)
		if state == "cooked" then
			mesh(ctx, "NoodleNest", V3(1.7, 0.72, 1.7), V3(0, 0.36, 0), C.noodle)
		else
			mesh(ctx, "NoodleNest", V3(1.6, 0.5, 1.6), V3(0, 0.25, 0), C.noodleDry)
		end
	end,
	patty = function(ctx, state)
		local color = if state == "cooked" then C.patty else C.pattyRaw
		mesh(ctx, "Patty", V3(1.6, 0.38, 1.6), V3(0, 0.19, 0), color)
	end,
	steak = function(ctx, state)
		if state == "raw" then
			mesh(ctx, "Steak", V3(1.7, 0.44, 1.25), V3(0, 0.22, 0), C.steakRaw)
		else
			steakStrips(ctx, if state == "cooked" then C.steak else C.steakRaw)
		end
	end,
	cheese = function(ctx, state)
		if state == "raw" then
			mesh(ctx, "CheeseWedge", V3(1.35, 0.85, 1.15), V3(0, 0.425, 0), C.cheese)
		else
			mesh(ctx, "CheeseSlice", V3(1.5, 0.14, 1.5), V3(0, 0.07, 0), C.cheese)
			mesh(ctx, "CheeseSlice", V3(1.4, 0.14, 1.4), V3(0.05, 0.17, 0), C.cheese, yaw(32))
		end
	end,
	egg = function(ctx, state)
		if state == "cooked" then
			eggHalves(ctx)
		else
			mesh(ctx, "Egg", V3(0.95, 1.2, 0.95), V3(0, 0.6, 0), C.eggShell)
		end
	end,
	lettuce = function(ctx, state)
		if state == "raw" then
			mesh(ctx, "Lettuce", V3(1.5, 1.3, 1.5), V3(0, 0.65, 0), C.lettuce)
		else
			mesh(ctx, "LettuceLeaf", V3(1.7, 0.25, 1.7), V3(0, 0.125, 0), C.lettuceLight)
			mesh(ctx, "LettuceLeaf", V3(1.4, 0.22, 1.4), V3(0.05, 0.3, 0), C.lettuce, yaw(40))
		end
	end,
	mushroom = function(ctx, state)
		if state == "raw" then
			mesh(ctx, "SoftCyl", V3(0.55, 0.62, 0.55), V3(0, 0.31, 0), C.mushroomStem)
			mesh(ctx, "MushroomCap", V3(1.3, 0.75, 1.3), V3(0, 0.88, 0), C.mushroomCap)
		else
			mesh(
				ctx,
				"MushroomSlice",
				V3(0.85, 0.15, 0.95),
				V3(-0.45, 0.08, 0),
				C.mushroomStem,
				yaw(-22)
			)
			mesh(ctx, "MushroomSlice", V3(0.85, 0.15, 0.95), V3(0, 0.13, 0.05), C.mushroomStem)
			mesh(
				ctx,
				"MushroomSlice",
				V3(0.85, 0.15, 0.95),
				V3(0.45, 0.18, 0),
				C.mushroomStem,
				yaw(22)
			)
		end
	end,
	pepper = function(ctx, state)
		if state == "raw" then
			mesh(ctx, "Pepper", V3(1.2, 1.3, 1.2), V3(0, 0.65, 0), C.pepper)
			mesh(ctx, "SoftCyl", V3(0.22, 0.32, 0.22), V3(0, 1.36, 0), C.stem)
		else
			mesh(ctx, "PepperRing", V3(1.0, 0.2, 1.0), V3(-0.36, 0.1, -0.2), C.pepper)
			mesh(ctx, "PepperRing", V3(1.0, 0.2, 1.0), V3(0.38, 0.15, -0.1), C.pepper, yaw(30))
			mesh(ctx, "PepperRing", V3(0.95, 0.2, 0.95), V3(0, 0.22, 0.36), C.pepper, yaw(60))
		end
	end,
	tomato = function(ctx, state)
		if state == "raw" then
			mesh(ctx, "Tomato", V3(1.3, 1.1, 1.3), V3(0, 0.55, 0), C.tomato)
			mesh(ctx, "TomatoCap", V3(0.72, 0.16, 0.72), V3(0, 1.08, 0), C.stem)
		else
			mesh(ctx, "SoftDisc", V3(1.05, 0.2, 1.05), V3(-0.4, 0.1, 0.12), C.tomato)
			mesh(ctx, "SoftDisc", V3(1.05, 0.2, 1.05), V3(0.4, 0.15, 0.12), C.tomato)
			mesh(ctx, "SoftDisc", V3(1.05, 0.2, 1.05), V3(0, 0.22, -0.36), C.tomatoLight)
		end
	end,
	scallion = function(ctx, state)
		if state == "raw" then
			local lying = CFrame.Angles(math.rad(90), 0, 0)
			for _, x in { -0.2, 0.2 } do
				mesh(ctx, "Pill", V3(0.3, 1.5, 0.3), V3(x, 0.16, -0.25), C.scallion, lying)
				mesh(ctx, "Pill", V3(0.36, 0.7, 0.36), V3(x, 0.18, 0.7), C.scallionWhite, lying)
			end
		else
			scallionRings(ctx, 5, 0.42)
		end
	end,
}

local function drawBurnt(ctx: Ctx)
	mesh(ctx, "Blob", V3(1.35, 0.8, 1.35), V3(0, 0.4, 0), C.burnt)
end

local function drawIngredient(ctx: Ctx, ingredient: string, state: Types.ItemState)
	if state == "burnt" then
		drawBurnt(ctx)
		return
	end
	local draw = DRAW[ingredient]
	if draw then
		draw(ctx, state)
	else
		mesh(ctx, "RoundBox", V3(1, 1, 1), V3(0, 0.5, 0), C.wood)
	end
end

-- Dishes --------------------------------------------------------------------------

-- A small heap of one plated ingredient, for dishes that are not stacked.
local function drawTopping(ctx: Ctx, ingredient: string)
	if ingredient == "patty" then
		mesh(ctx, "Patty", V3(1.3, 0.32, 1.3), V3(0, 0.16, 0), C.patty)
	elseif ingredient == "steak" then
		steakStrips(sub(ctx, V3(0, 0, 0), 0.72), C.steak)
	elseif ingredient == "cheese" then
		mesh(ctx, "CheeseSlice", V3(0.95, 0.12, 0.95), V3(0, 0.07, 0), C.cheese, yaw(20))
	elseif ingredient == "lettuce" then
		mesh(ctx, "LettuceLeaf", V3(1.25, 0.22, 1.25), V3(0, 0.11, 0), C.lettuceLight)
	elseif ingredient == "tomato" then
		mesh(ctx, "SoftDisc", V3(0.72, 0.16, 0.72), V3(-0.2, 0.08, 0), C.tomato)
		mesh(ctx, "SoftDisc", V3(0.72, 0.16, 0.72), V3(0.22, 0.14, 0.05), C.tomatoLight)
	elseif ingredient == "mushroom" then
		mesh(ctx, "MushroomSlice", V3(0.62, 0.13, 0.7), V3(-0.2, 0.07, 0), C.mushroomStem, yaw(-20))
		mesh(ctx, "MushroomSlice", V3(0.62, 0.13, 0.7), V3(0.22, 0.12, 0), C.mushroomStem, yaw(25))
	elseif ingredient == "pepper" then
		mesh(ctx, "PepperRing", V3(0.72, 0.16, 0.72), V3(-0.18, 0.08, 0), C.pepper)
		mesh(ctx, "PepperRing", V3(0.72, 0.16, 0.72), V3(0.2, 0.14, 0.06), C.pepper, yaw(40))
	elseif ingredient == "scallion" then
		scallionRings(sub(ctx, V3(0, 0, 0), 0.8), 4, 0.3)
	elseif ingredient == "egg" then
		mesh(ctx, "EggHalf", V3(0.72, 0.36, 0.92), V3(0, 0.18, 0), C.eggWhite, yaw(25))
		mesh(ctx, "SoftDisc", V3(0.4, 0.1, 0.4), V3(0.02, 0.37, 0.06), C.yolk)
	else
		drawIngredient(sub(ctx, V3(0, 0, 0), 0.7), ingredient, "raw")
	end
end

local function scatter(ctx: Ctx, toppings: { string }, y: number, radius: number)
	local n = #toppings
	for i, ingredient in toppings do
		local angle = (i - 1) / math.max(n, 1) * math.pi * 2 + math.rad(35)
		local r = if n == 1 then 0 else radius
		drawTopping(
			sub(ctx, V3(math.cos(angle) * r, y, math.sin(angle) * r), 1, yaw(i * 47)),
			ingredient
		)
	end
end

local STACK: { [string]: { mesh: string, size: Vector3, rise: number, color: Color3 } } = {
	patty = { mesh = "Patty", size = V3(1.62, 0.36, 1.62), rise = 0.32, color = C.patty },
	cheese = { mesh = "CheeseSlice", size = V3(1.78, 0.14, 1.78), rise = 0.08, color = C.cheese },
	lettuce = {
		mesh = "LettuceLeaf",
		size = V3(1.9, 0.26, 1.9),
		rise = 0.14,
		color = C.lettuceLight,
	},
	tomato = { mesh = "SoftDisc", size = V3(1.4, 0.2, 1.4), rise = 0.18, color = C.tomato },
}

local function drawContents(ctx: Ctx, contents: { string }, dish: Dish)
	local sorted = table.clone(contents)
	table.sort(sorted, function(a, b)
		local da, db = Items.get(a), Items.get(b)
		local la, lb = if da then da.layer else 9, if db then db.layer else 9
		if la == lb then
			return a < b
		end
		return la < lb
	end)

	local function without(skip: string): { string }
		local out: { string } = {}
		for _, id in sorted do
			if id ~= skip then
				table.insert(out, id)
			end
		end
		return out
	end

	local rim = if dish == "bowl" then 0.5 else 0.16

	if table.find(sorted, "bun") then
		-- A proper stacked burger.
		local y = rim
		mesh(ctx, "SoftDisc", V3(1.7, 0.4, 1.7), V3(0, y + 0.2, 0), C.bunLight)
		y += 0.36
		for _, id in without("bun") do
			local layer = STACK[id]
			if layer then
				mesh(ctx, layer.mesh, layer.size, V3(0, y + layer.size.Y / 2, 0), layer.color)
				y += layer.rise
			end
		end
		mesh(ctx, "BunTop", V3(1.78, 0.82, 1.78), V3(0, y + 0.43, 0), C.bun)
	elseif table.find(sorted, "noodles") then
		Kit.cyl(
			ctx.parent,
			1.85 * ctx.scale,
			0.1 * ctx.scale,
			ctx.origin * CFrame.new(V3(0, 0.66, 0) * ctx.scale),
			C.broth
		)
		mesh(ctx, "NoodleNest", V3(1.6, 0.6, 1.6), V3(0, 0.82, 0), C.noodle)
		scatter(ctx, without("noodles"), 1.0, 0.46)
	elseif table.find(sorted, "tortilla") then
		mesh(ctx, "Tortilla", V3(2.15, 0.13, 2.15), V3(0, rim + 0.08, 0), C.tortilla)
		scatter(ctx, without("tortilla"), rim + 0.14, 0.48)
	else
		scatter(ctx, sorted, rim + 0.02, 0.5)
	end
end

-- The kitchen's one tool. Its nozzle points the way the chef carrying it faces.
local function drawExtinguisher(ctx: Ctx)
	mesh(ctx, "SoftCyl", V3(1.05, 1.7, 1.05), V3(0, 0.85, 0), C.tomato)
	mesh(ctx, "SoftCyl", V3(1.1, 0.46, 1.1), V3(0, 1.0, 0), C.plate)
	mesh(ctx, "SoftCyl", V3(0.5, 0.4, 0.5), V3(0, 1.88, 0), C.burnt)
	mesh(ctx, "RoundBox", V3(0.3, 0.16, 1.0), V3(0, 2.14, -0.15), C.burnt)
	mesh(
		ctx,
		"SoftCyl",
		V3(0.26, 0.8, 0.26),
		V3(0, 1.86, -0.55),
		C.burnt,
		CFrame.Angles(math.rad(90), 0, 0)
	)
end

local function drawDish(ctx: Ctx, dish: Dish, dirty: boolean)
	if dish == "bowl" then
		mesh(ctx, "Bowl", V3(2.4, 1.1, 2.4), V3(0, 0.55, 0), C.bowl)
		if dirty then
			mesh(ctx, "SoftDisc", V3(1.3, 0.08, 1.3), V3(0.05, 0.42, 0), C.grime)
			mesh(ctx, "SoftDisc", V3(0.5, 0.1, 0.5), V3(-0.3, 0.5, 0.25), C.broth)
		end
	else
		mesh(ctx, "Plate", V3(2.4, 0.3, 2.4), V3(0, 0.15, 0), C.plate)
		if dirty then
			mesh(ctx, "SoftDisc", V3(0.8, 0.06, 0.8), V3(-0.25, 0.2, 0.1), C.grime)
			mesh(ctx, "SoftDisc", V3(0.5, 0.06, 0.5), V3(0.4, 0.2, -0.25), C.grime)
			mesh(ctx, "SoftDisc", V3(0.34, 0.07, 0.34), V3(0.15, 0.21, 0.45), C.tomato)
		end
	end
end

-- Public --------------------------------------------------------------------------

export type ItemData = {
	id: number,
	kind: "ingredient" | "plate" | "tool",
	ingredient: string,
	state: Types.ItemState,
	dirty: boolean,
	contents: { string },
	count: number,
}

local function addSmoke(root: BasePart)
	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "Smoke"
	smoke.Rate = 5
	smoke.Lifetime = NumberRange.new(1, 1.6)
	smoke.Speed = NumberRange.new(1.5, 2.5)
	smoke.SpreadAngle = Vector2.new(18, 18)
	smoke.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(1, 1.6),
	})
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Color = ColorSequence.new(Color3.fromRGB(70, 62, 72))
	smoke.LightEmission = 0
	smoke.EmissionDirection = Enum.NormalId.Top
	smoke.Parent = root
end

-- (Re)builds the visible parts of an item model to match its data.
function Food.refresh(model: Model, item: ItemData, dish: Dish)
	local root = model.PrimaryPart
	if not root then
		return
	end
	local old = model:FindFirstChild("Visual")
	if old then
		old:Destroy()
	end
	local smoke = root:FindFirstChild("Smoke")
	if smoke then
		smoke:Destroy()
	end

	local visual = Instance.new("Model")
	visual.Name = "Visual"
	local ctx: Ctx = { parent = visual, origin = root.CFrame, scale = 1 }

	if item.kind == "plate" and item.dirty and item.count > 1 then
		-- dirty plates are carried and put down as one stack
		Food.stack(visual, root.CFrame, item.count, true, dish)
	elseif item.kind == "plate" then
		drawDish(ctx, dish, item.dirty)
		if #item.contents > 0 then
			drawContents(ctx, item.contents, dish)
		end
	elseif item.kind == "tool" then
		drawExtinguisher(ctx)
	else
		drawIngredient(ctx, item.ingredient, item.state)
		if item.state == "burnt" then
			addSmoke(root)
		end
	end

	Kit.weld(root, visual)
	visual.Parent = model

	model:SetAttribute("Kind", item.kind)
	model:SetAttribute("Ingredient", item.ingredient)
	model:SetAttribute("State", item.state)
	model:SetAttribute("Dirty", item.dirty)
	model:SetAttribute("Contents", table.concat(item.contents, ","))
	model:SetAttribute("Count", item.count)
end

function Food.create(item: ItemData, dish: Dish): Model
	local model = Instance.new("Model")
	model.Name = "Item_" .. item.id
	model:SetAttribute("ItemId", item.id)

	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 0.2, 1)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Massless = true
	root.Parent = model
	model.PrimaryPart = root

	Food.refresh(model, item, dish)
	model:AddTag(Config.TAG_ITEM)
	return model
end

-- Static decoration: a few raw ingredients heaped in a crate.
function Food.pile(parent: Instance, origin: CFrame, ingredient: string)
	local spots = {
		{ V3(-0.72, 0, -0.7), 20 },
		{ V3(0.74, 0, -0.66), 110 },
		{ V3(-0.7, 0, 0.72), 200 },
		{ V3(0.72, 0, 0.74), 290 },
	}
	for _, spot in spots do
		local ctx: Ctx = {
			parent = parent,
			origin = origin * CFrame.new(spot[1] :: Vector3) * yaw(spot[2] :: number),
			scale = 0.82,
		}
		drawIngredient(ctx, ingredient, "raw")
	end
end

-- Static decoration: a stack of plates or bowls. Returns the height of the stack.
function Food.stack(
	parent: Instance,
	origin: CFrame,
	count: number,
	dirty: boolean,
	dish: Dish,
	scale: number?
): number
	local step = if dish == "bowl" then 0.36 else 0.2
	local s = scale or 1
	local shown = math.min(count, 6)
	for i = 1, shown do
		local ctx: Ctx = {
			parent = parent,
			origin = origin * CFrame.new(0, (i - 1) * step * s, 0) * yaw(i * 23),
			scale = s,
		}
		-- only the top dish of a dirty stack shows its leftovers; the rest are hidden anyway
		drawDish(ctx, dish, dirty and i == shown)
	end
	return shown * step * s
end

return Food

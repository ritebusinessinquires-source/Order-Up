--!strict
-- The small things that make a kitchen look lived in: drains and rugs on the floor, a
-- soft shadow at the foot of every counter, shelves and pans along the back wall, a
-- string of bulbs over it, clutter on the corners nobody can reach, and warm lamps.
-- Nothing here can be walked into, picked up or clicked: it is all for looking at.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Palette = require(Shared.Palette)
local Kit = require(script.Parent.Kit)

local Decor = {}

-- Lamps carry this name so a blackout can find them and put them out.
Decor.LAMP = "DecorLamp"

local C = Palette.food
local CELL = Config.CELL
local H = Config.COUNTER_HEIGHT
local V3 = Vector3.new
local rgb = Color3.fromRGB
local shade = Palette.shade

local STEEL = rgb(150, 154, 160)
local IRON = rgb(62, 64, 70)
local WARM = rgb(255, 222, 176)
local COOL = rgb(196, 226, 255)
local JARS = { rgb(206, 84, 60), rgb(232, 186, 84), rgb(120, 168, 92), rgb(226, 214, 190) }

local function yaw(turns: number): CFrame
	return CFrame.Angles(0, turns * math.pi * 2, 0)
end

local function isNight(theme: Palette.Theme): boolean
	return theme.scene == "night" or theme.scene == "space"
end

-- Floor cells with nothing special about them: no spawn pad, portal, gate or bridge.
local function plainFloor(parsed: Grid.Parsed): { Grid.Cell }
	local taken: { [number]: boolean } = {}
	local function take(x: number, z: number)
		taken[z * parsed.width + x] = true
	end
	for _, cell in parsed.spawns do
		take(cell.x, cell.z)
	end
	for _, cell in parsed.bridge do
		take(cell.x, cell.z)
	end
	for _, cell in parsed.landings do
		take(cell.x, cell.z)
	end
	for _, gate in parsed.gates do
		take(gate.x, gate.z)
	end
	for _, portal in parsed.portals do
		take(portal.x, portal.z)
		take(portal.toX, portal.toZ)
	end
	local plain: { Grid.Cell } = {}
	for _, cell in parsed.floor do
		if
			not taken[cell.z * parsed.width + cell.x]
			and not Grid.isChasmColumn(parsed, cell.x)
			and Grid.charAt(parsed, cell.x, cell.z) ~= "="
		then
			table.insert(plain, cell)
		end
	end
	table.sort(plain, function(a, b)
		if a.z ~= b.z then
			return a.z < b.z
		end
		return a.x < b.x
	end)
	return plain
end

-- Floor ---------------------------------------------------------------------------

local function drain(parent: Instance, pos: Vector3)
	Kit.block(parent, V3(1.5, 0.05, 1.5), CFrame.new(pos + V3(0, 0.035, 0)), STEEL, {
		material = Enum.Material.Metal,
		shadow = false,
		name = "Drain",
	})
	for i = -2, 2 do
		Kit.block(
			parent,
			V3(1.1, 0.05, 0.12),
			CFrame.new(pos + V3(0, 0.045, i * 0.26)),
			rgb(34, 36, 40),
			{ shadow = false, name = "Slot" }
		)
	end
end

local function rug(parent: Instance, pos: Vector3, wide: number, color: Color3, trim: Color3)
	Kit.block(parent, V3(wide, 0.06, 2.6), CFrame.new(pos + V3(0, 0.04, 0)), trim, {
		material = Enum.Material.Fabric,
		shadow = false,
		name = "Rug",
	})
	Kit.block(parent, V3(wide - 0.6, 0.06, 2), CFrame.new(pos + V3(0, 0.055, 0)), color, {
		material = Enum.Material.Fabric,
		shadow = false,
		name = "Rug",
	})
	Kit.block(
		parent,
		V3(wide - 1.6, 0.06, 0.3),
		CFrame.new(pos + V3(0, 0.07, 0)),
		trim,
		{ material = Enum.Material.Fabric, shadow = false, name = "Rug" }
	)
end

local function pebbles(parent: Instance, pos: Vector3, rng: Random, color: Color3)
	for _ = 1, rng:NextInteger(2, 4) do
		local size = rng:NextNumber(0.25, 0.5)
		local at = pos + V3(rng:NextNumber(-1.4, 1.4), 0.02, rng:NextNumber(-1.4, 1.4))
		Kit.mesh(
			parent,
			"Rock",
			V3(size, size * 0.4, size * 0.8),
			CFrame.new(at) * yaw(rng:NextNumber()),
			shade(color, rng:NextNumber(-0.25, 0.15)),
			{ shadow = false, name = "Pebble" }
		)
	end
end

local function drift(parent: Instance, pos: Vector3, rng: Random)
	for _ = 1, 2 do
		local size = rng:NextNumber(1.2, 2.2)
		local at = pos + V3(rng:NextNumber(-0.8, 0.8), 0.03, rng:NextNumber(-0.8, 0.8))
		Kit.mesh(
			parent,
			"SoftDisc",
			V3(size, 0.06, size * rng:NextNumber(0.6, 0.9)),
			CFrame.new(at) * yaw(rng:NextNumber()),
			rgb(250, 252, 255),
			{ shadow = false, transparency = 0.25, name = "Snow" }
		)
	end
end

local function buildFloor(
	decor: Model,
	parsed: Grid.Parsed,
	theme: Palette.Theme,
	plain: { Grid.Cell },
	rng: Random
)
	local style = Palette.style(theme)
	local kind = style.floor
	local open: { [number]: boolean } = {}
	for _, cell in plain do
		open[cell.z * parsed.width + cell.x] = true
	end

	-- a soft shadow where every counter meets the floor
	local dark = rgb(0, 0, 0)
	for _, cell in parsed.stations do
		if cell.kind ~= "belt" then
			local pos = Grid.cellToWorld(parsed, cell.x, cell.z)
			for _, step in { { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } } do
				if Grid.isFloor(parsed, cell.x + step[1], cell.z + step[2]) then
					local along = if step[1] == 0 then V3(CELL, 0.04, 0.5) else V3(0.5, 0.04, CELL)
					local out = V3(step[1], 0, step[2]) * (CELL / 2 + 0.25)
					Kit.block(decor, along, CFrame.new(pos + out + V3(0, 0.03, 0)), dark, {
						transparency = 0.8,
						shadow = false,
						name = "Contact",
					})
				end
			end
		end
	end

	if #plain == 0 then
		return
	end

	if kind == "tile" or kind == "plate" or kind == "stone" then
		-- a drain every dozen cells or so, never two side by side
		local want = math.clamp(math.floor(#plain / 12), 1, 5)
		local placed: { Grid.Cell } = {}
		for _ = 1, want * 6 do
			if #placed >= want then
				break
			end
			local cell = plain[rng:NextInteger(1, #plain)]
			local clear = true
			for _, other in placed do
				if math.abs(other.x - cell.x) + math.abs(other.z - cell.z) < 4 then
					clear = false
				end
			end
			if clear then
				table.insert(placed, cell)
				drain(decor, Grid.cellToWorld(parsed, cell.x, cell.z))
			end
		end
	elseif kind == "wood" then
		-- a rug or two across a pair of cells
		local want = math.clamp(math.floor(#plain / 18), 1, 3)
		local placed = 0
		local last: Grid.Cell? = nil
		for _ = 1, want * 8 do
			if placed >= want then
				break
			end
			local cell = plain[rng:NextInteger(1, #plain)]
			local far = not last or math.abs(last.x - cell.x) + math.abs(last.z - cell.z) >= 5
			if far and open[cell.z * parsed.width + cell.x + 1] and cell.x + 1 < parsed.width then
				local a = Grid.cellToWorld(parsed, cell.x, cell.z)
				local b = Grid.cellToWorld(parsed, cell.x + 1, cell.z)
				rug(decor, (a + b) / 2, CELL * 2 - 1.2, theme.accent, shade(theme.accent, -0.3))
				placed += 1
				last = cell
			end
		end
	elseif kind == "dirt" then
		for _, cell in plain do
			if rng:NextNumber() < 0.3 then
				pebbles(decor, Grid.cellToWorld(parsed, cell.x, cell.z), rng, theme.floorB)
			end
		end
	elseif kind == "ice" then
		for _, cell in plain do
			if rng:NextNumber() < 0.22 then
				drift(decor, Grid.cellToWorld(parsed, cell.x, cell.z), rng)
			end
		end
	end
end

-- Corners nobody can reach ----------------------------------------------------------

local function plant(parent: Instance, base: Vector3, rng: Random, theme: Palette.Theme)
	Kit.mesh(
		parent,
		"SoftCyl",
		V3(1.1, 0.9, 1.1),
		CFrame.new(base + V3(0, 0.45, 0)),
		rgb(190, 110, 78),
		{ name = "Pot" }
	)
	local leaf = if isNight(theme) then rgb(70, 130, 96) else rgb(92, 170, 84)
	for i = 1, 3 do
		local size = rng:NextNumber(0.9, 1.3)
		Kit.mesh(
			parent,
			"Blob",
			V3(size, size * 0.9, size),
			CFrame.new(base + V3(rng:NextNumber(-0.3, 0.3), 1 + i * 0.3, rng:NextNumber(-0.3, 0.3))),
			shade(leaf, rng:NextNumber(-0.12, 0.12)),
			{ name = "Leaf" }
		)
	end
end

local function jar(parent: Instance, base: Vector3, tall: number, color: Color3)
	Kit.cyl(parent, 0.55, tall, CFrame.new(base + V3(0, tall / 2, 0)), color, {
		transparency = 0.15,
		reflectance = 0.1,
		name = "Jar",
	})
	Kit.cyl(
		parent,
		0.6,
		0.14,
		CFrame.new(base + V3(0, tall + 0.07, 0)),
		rgb(120, 86, 60),
		{ name = "Lid", shadow = false }
	)
end

local function jars(parent: Instance, base: Vector3, rng: Random)
	local spots = { V3(-0.7, 0, -0.4), V3(0.2, 0, -0.7), V3(0.6, 0, 0.3), V3(-0.4, 0, 0.6) }
	for i = 1, rng:NextInteger(2, 4) do
		jar(parent, base + spots[i], rng:NextNumber(0.7, 1.3), JARS[rng:NextInteger(1, #JARS)])
	end
end

local function crock(parent: Instance, base: Vector3, rng: Random)
	Kit.mesh(
		parent,
		"SoftCyl",
		V3(1, 1.1, 1),
		CFrame.new(base + V3(0, 0.55, 0)),
		rgb(226, 220, 208),
		{ name = "Crock" }
	)
	for i = 1, 3 do
		local lean = CFrame.Angles(math.rad(rng:NextNumber(-14, 14)), 0, math.rad(i * 14 - 28))
		Kit.block(
			parent,
			V3(0.12, 1.5, 0.12),
			CFrame.new(base + V3(0, 1.3, 0)) * lean,
			C.woodDark,
			{ name = "Handle", shadow = false }
		)
		Kit.mesh(
			parent,
			"SoftDisc",
			V3(0.4, 0.12, 0.5),
			CFrame.new(base + V3(0, 1.3, 0))
				* lean
				* CFrame.new(0, 0.85, 0)
				* CFrame.Angles(math.pi / 2, 0, 0),
			if i == 2 then C.wood else STEEL,
			{ name = "Spoon", shadow = false }
		)
	end
end

local function fruit(parent: Instance, base: Vector3, rng: Random)
	Kit.mesh(
		parent,
		"SoftDisc",
		V3(1.8, 0.4, 1.8),
		CFrame.new(base + V3(0, 0.2, 0)),
		C.woodLight,
		{ name = "Bowl" }
	)
	local colors = { rgb(226, 70, 58), rgb(244, 190, 64), rgb(134, 190, 80), rgb(240, 140, 60) }
	for i = 1, 4 do
		local turn = (i / 4 + rng:NextNumber(0, 0.1)) * math.pi * 2
		Kit.ball(
			parent,
			0.62,
			CFrame.new(base + V3(math.cos(turn) * 0.42, 0.6, math.sin(turn) * 0.42)),
			colors[i],
			{ name = "Fruit", shadow = false }
		)
	end
end

local function buildClutter(decor: Model, parsed: Grid.Parsed, theme: Palette.Theme, rng: Random)
	for _, cell in parsed.stations do
		if cell.kind == "counter" and not cell.reachable then
			local base = Grid.cellToWorld(parsed, cell.x, cell.z) + V3(0, H, 0)
			local roll = rng:NextInteger(1, 4)
			if roll == 1 then
				plant(decor, base, rng, theme)
			elseif roll == 2 then
				jars(decor, base, rng)
			elseif roll == 3 then
				crock(decor, base, rng)
			else
				fruit(decor, base, rng)
			end
		end
	end
end

-- The back wall -----------------------------------------------------------------------

local function shelf(parent: Instance, face: CFrame, rng: Random, theme: Palette.Theme)
	local at = face * CFrame.new(0, H + 1.55, 0.4)
	Kit.block(parent, V3(CELL - 0.8, 0.14, 0.8), at, C.wood, { name = "Shelf" })
	for _, side in { -1, 1 } do
		Kit.block(
			parent,
			V3(0.14, 0.4, 0.6),
			at * CFrame.new(side * (CELL / 2 - 0.8), -0.27, -0.05),
			theme.counterDark,
			{ name = "Bracket", shadow = false }
		)
	end
	local x = -CELL / 2 + 0.9
	while x < CELL / 2 - 0.8 do
		local tall = rng:NextNumber(0.45, 0.8)
		local wide = rng:NextNumber(0.4, 0.55)
		Kit.cyl(
			parent,
			wide,
			tall,
			at * CFrame.new(x, 0.07 + tall / 2, 0),
			JARS[rng:NextInteger(1, #JARS)],
			{ name = "Jar", shadow = false, reflectance = 0.08 }
		)
		x += wide + rng:NextNumber(0.15, 0.4)
	end
end

local function rail(parent: Instance, face: CFrame, rng: Random)
	local at = face * CFrame.new(0, H + 1.9, 0.18)
	Kit.block(parent, V3(CELL - 0.9, 0.1, 0.1), at, IRON, {
		material = Enum.Material.Metal,
		name = "Rail",
		shadow = false,
	})
	for i = -1, 1 do
		local hang = at * CFrame.new(i * 1.05, 0, 0.02)
		local pick = rng:NextInteger(1, 3)
		if pick == 1 then
			-- a pan, bottom out
			Kit.block(
				parent,
				V3(0.12, 0.5, 0.08),
				hang * CFrame.new(0, -0.25, 0),
				IRON,
				{ name = "Handle", shadow = false }
			)
			Kit.cyl(
				parent,
				0.8,
				0.14,
				hang * CFrame.new(0, -0.85, 0) * CFrame.Angles(math.pi / 2, 0, 0),
				rgb(52, 54, 60),
				{ material = Enum.Material.Metal, name = "Pan", shadow = false }
			)
		elseif pick == 2 then
			-- a ladle
			Kit.block(
				parent,
				V3(0.1, 0.9, 0.08),
				hang * CFrame.new(0, -0.45, 0),
				STEEL,
				{ material = Enum.Material.Metal, name = "Ladle", shadow = false }
			)
			Kit.ball(
				parent,
				0.36,
				hang * CFrame.new(0, -0.95, 0.04),
				STEEL,
				{ material = Enum.Material.Metal, name = "Ladle", shadow = false }
			)
		else
			-- a spatula
			Kit.block(
				parent,
				V3(0.1, 0.7, 0.08),
				hang * CFrame.new(0, -0.35, 0),
				C.woodDark,
				{ name = "Spatula", shadow = false }
			)
			Kit.block(
				parent,
				V3(0.4, 0.5, 0.06),
				hang * CFrame.new(0, -0.9, 0),
				STEEL,
				{ material = Enum.Material.Metal, name = "Spatula", shadow = false }
			)
		end
	end
end

local function board(parent: Instance, face: CFrame, rng: Random, theme: Palette.Theme)
	local at = face
		* CFrame.new(0, H + 1.65, 0.08)
		* CFrame.Angles(0, 0, math.rad(rng:NextNumber(-3, 3)))
	Kit.block(parent, V3(2.4, 1.3, 0.12), at, C.woodDark, { name = "Frame", shadow = false })
	Kit.block(
		parent,
		V3(2.1, 1, 0.14),
		at,
		if rng:NextNumber() < 0.5 then rgb(44, 54, 50) else rgb(244, 236, 216),
		{ name = "Board", shadow = false }
	)
	-- a few chalk strokes
	for i = 1, 3 do
		Kit.block(
			parent,
			V3(rng:NextNumber(0.7, 1.5), 0.08, 0.16),
			at * CFrame.new(rng:NextNumber(-0.2, 0.2), 0.5 - i * 0.26, 0),
			if i == 1 then theme.accent else rgb(150, 150, 146),
			{ name = "Stroke", shadow = false }
		)
	end
end

local function buildWall(decor: Model, parsed: Grid.Parsed, theme: Palette.Theme, rng: Random)
	local tall = H + 2.4
	local bulbs = { theme.accent, WARM, shade(theme.accent, 0.45), WARM }
	local lit = 0
	-- the same cells the splashback stands behind, left to right
	local backed: { Grid.StationCell } = {}
	for _, cell in parsed.stations do
		local behind = cell.z == 0 or Grid.isVoid(parsed, cell.x, cell.z - 1)
		if cell.dir == "S" and behind and cell.kind ~= "pass" and cell.kind ~= "belt" then
			table.insert(backed, cell)
		end
	end
	table.sort(backed, function(a, b)
		if a.z ~= b.z then
			return a.z < b.z
		end
		return a.x < b.x
	end)

	for index, cell in backed do
		local pos = Grid.cellToWorld(parsed, cell.x, cell.z)
		-- the wall's face, looking into the kitchen
		local face = CFrame.new(pos + V3(0, 0, -CELL / 2))

		-- only plain worktops get something hung over them: nothing may hide a station
		if cell.kind == "counter" then
			local roll = rng:NextNumber()
			if roll < 0.3 then
				shelf(decor, face, rng, theme)
			elseif roll < 0.55 then
				rail(decor, face, rng)
			elseif roll < 0.7 then
				board(decor, face, rng, theme)
			end
		end

		-- bulbs on a wire, sagging between the cells
		local wire = face * CFrame.new(0, tall + 0.75, 0.15)
		for i = 0, 2 do
			local t = (i + 0.5) / 3
			local sag = math.sin(t * math.pi) * 0.3
			local at = wire * CFrame.new((t - 0.5) * CELL, -sag, 0)
			Kit.block(decor, V3(CELL / 3 + 0.05, 0.05, 0.05), at, rgb(40, 40, 44), {
				name = "Wire",
				shadow = false,
			})
			local bulb = Kit.ball(
				decor,
				0.34,
				at * CFrame.new(0, -0.2, 0),
				bulbs[(index * 3 + i) % #bulbs + 1],
				{ material = Enum.Material.Neon, name = "Bulb", shadow = false }
			)
			if i == 1 and index % 2 == 1 then
				local glow = Kit.light(bulb, WARM, 0.55, 13)
				glow.Name = Decor.LAMP
				lit += 1
			end
		end
		-- a post at each end of a run
		local left = index == 1
			or backed[index - 1].z ~= cell.z
			or backed[index - 1].x ~= cell.x - 1
		local right = index == #backed
			or backed[index + 1].z ~= cell.z
			or backed[index + 1].x ~= cell.x + 1
		for side, ends in { [-1] = left, [1] = right } do
			if ends then
				Kit.block(
					decor,
					V3(0.16, 1, 0.16),
					face * CFrame.new(side * (CELL / 2 - 0.1), tall + 0.5, -0.3),
					theme.counterDark,
					{ name = "Post", shadow = false }
				)
			end
		end
	end
	return lit
end

-- Lamps ---------------------------------------------------------------------------------

-- Light with no fitting, hung over the floor a few cells apart, so the kitchen has
-- pools of warmth rather than one flat wash.
local function buildLamps(decor: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	local color = if theme.scene == "space" then COOL else WARM
	local night = isNight(theme)
	local STEP = 5
	for bz = 0, parsed.height - 1, STEP do
		for bx = 0, parsed.width - 1, STEP do
			local sum, count = V3(0, 0, 0), 0
			for z = bz, math.min(bz + STEP, parsed.height) - 1 do
				for x = bx, math.min(bx + STEP, parsed.width) - 1 do
					if not Grid.isVoid(parsed, x, z) then
						sum += Grid.cellToWorld(parsed, x, z)
						count += 1
					end
				end
			end
			if count >= 6 then
				local holder = Kit.block(
					decor,
					V3(0.2, 0.2, 0.2),
					CFrame.new(sum / count + V3(0, 9, 0)),
					color,
					{ transparency = 1, shadow = false, name = "Lamp" }
				)
				local glow = Kit.light(holder, color, if night then 0.9 else 0.45, 20)
				glow.Name = Decor.LAMP
			end
		end
	end
end

function Decor.build(model: Model, parsed: Grid.Parsed, theme: Palette.Theme): Model
	local decor = Instance.new("Model")
	decor.Name = "Decor"
	local rng = Random.new(parsed.width * 977 + parsed.height * 131 + #parsed.stations * 7)

	buildFloor(decor, parsed, theme, plainFloor(parsed), rng)
	buildClutter(decor, parsed, theme, rng)
	buildWall(decor, parsed, theme, rng)
	buildLamps(decor, parsed, theme)

	decor.Parent = model
	return decor
end

return Decor

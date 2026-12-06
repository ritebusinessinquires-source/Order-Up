--!strict
-- Assembles a whole kitchen diorama from a level definition: floor, floating island,
-- stations, safety rails, scenery and lighting.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Grid = require(Shared.Util.Grid)
local Palette = require(Shared.Palette)
local Types = require(Shared.Types)
local Kit = require(script.Parent.Kit)
local Props = require(script.Parent.Props)
local Stations = require(script.Parent.Stations)
local Twists = require(script.Parent.Twists)

local LevelBuilder = {}

export type Built = {
	model: Model,
	stations: { [number]: Model },
	items: Folder,
	spawns: { CFrame },
	parsed: Grid.Parsed,
	twists: Twists.Rig,
}

local C = Palette.food
local CELL = Config.CELL
local MARGIN = 10 -- studs of island around the kitchen
local V3 = Vector3.new
local rgb = Color3.fromRGB

local yaw = Props.yaw
local solid = Props.solid
local tree, bush, stool = Props.tree, Props.bush, Props.stool
local diningTable, lanternPost = Props.diningTable, Props.lanternPost
local cactus, rock, cloud = Props.cactus, Props.rock, Props.cloud

-- Floor, ground and rails -----------------------------------------------------------

local function buildFloor(model: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	local floor = Instance.new("Model")
	floor.Name = "Floor"
	local style = Palette.style(theme)

	for z = 0, parsed.height - 1 do
		-- one flat collider per run of cells, so chefs never catch on tile seams
		local runStart: number? = nil
		for x = 0, parsed.width do
			-- (drawbridge deck is built separately: it comes and goes)
			local filled = x < parsed.width
				and not Grid.isVoid(parsed, x, z)
				and Grid.charAt(parsed, x, z) ~= "="
			if filled and not runStart then
				runStart = x
			elseif not filled and runStart then
				local a = Grid.cellToWorld(parsed, runStart, z)
				local b = Grid.cellToWorld(parsed, x - 1, z)
				solid(
					floor,
					V3(b.X - a.X + CELL, 1, CELL),
					CFrame.new((a + b) / 2 + V3(0, -0.5, 0)),
					"Walk"
				)
				-- what shows between the tiles
				Kit.block(
					floor,
					V3(b.X - a.X + CELL, 0.44, CELL),
					CFrame.new((a + b) / 2 + V3(0, -0.3, 0)),
					style.grout,
					{ shadow = false, name = "Grout" }
				)
				runStart = nil
			end
		end

		for x = 0, parsed.width - 1 do
			if not Grid.isVoid(parsed, x, z) and Grid.charAt(parsed, x, z) ~= "=" then
				local pos = Grid.cellToWorld(parsed, x, z)
				local bridge = Grid.isChasmColumn(parsed, x)
				local even = (x + z) % 2 == 0
				local kind: string = if bridge then "plank" else style.floor
				local a, b = theme.floorA, theme.floorB
				if bridge then
					a, b = C.wood, C.woodLight
				end
				local at = CFrame.new(pos + V3(0, -0.25, 0))
				if kind == "plank" then
					-- two boards to a cell, running across the kitchen, in mixed tones
					for half = 0, 1 do
						local tone = (x * 7 + z * 13 + half * 5) % 4
						Kit.block(
							floor,
							V3(3.97, 0.5, 1.94),
							at * CFrame.new(0, 0, -1 + half * 2),
							a:Lerp(b, tone / 4),
							{ shadow = false, material = Enum.Material.WoodPlanks, name = "Board" }
						)
					end
				else
					local color: Color3, options: Kit.Options
					if kind == "check" then
						color = if even then a else b
						options = { shadow = false, reflectance = 0.06 }
					elseif kind == "tile" then
						-- one colour of tile with a little variation, like a real floor
						color = a:Lerp(b, if even then 0.06 else 0.2)
						options = { shadow = false, reflectance = 0.05 }
					elseif kind == "plate" then
						color = if even then a else b
						options =
							{ shadow = false, material = Enum.Material.Metal, reflectance = 0.1 }
					elseif kind == "ice" then
						color = if even then a else b
						options =
							{ shadow = false, material = Enum.Material.Ice, reflectance = 0.1 }
					else -- stone flags
						color = a:Lerp(b, ((x * 5 + z * 11) % 5) / 4)
						options = { shadow = false, material = Enum.Material.Slate }
					end
					options.name = "Tile"
					Kit.block(floor, V3(3.86, 0.5, 3.86), at, color, options)
				end
				if bridge then
					Kit.block(
						floor,
						V3(CELL, 0.6, 0.8),
						CFrame.new(pos + V3(0, -0.8, 0)),
						C.woodDark
					)
				end
			end
		end
	end

	floor.Parent = model
end

local function buildGround(model: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	local ground = Instance.new("Model")
	ground.Name = "Ground"

	local first = Grid.cellToWorld(parsed, 0, 0)
	local last = Grid.cellToWorld(parsed, parsed.width - 1, parsed.height - 1)
	local zMin, zMax = first.Z - CELL / 2 - MARGIN, last.Z + CELL / 2 + MARGIN

	local runStart: number? = nil
	for x = 0, parsed.width do
		local land = x < parsed.width and not Grid.isChasmColumn(parsed, x)
		if land and not runStart then
			runStart = x
		elseif not land and runStart then
			local xMin = Grid.cellToWorld(parsed, runStart, 0).X - CELL / 2
			local xMax = Grid.cellToWorld(parsed, x - 1, 0).X + CELL / 2
			if runStart == 0 then
				xMin -= MARGIN
			end
			if x == parsed.width then
				xMax += MARGIN
			end
			local size = V3(xMax - xMin, 7, zMax - zMin)
			local centre = V3((xMin + xMax) / 2, 0, (zMin + zMax) / 2)
			Kit.mesh(ground, "RoundSlab", size, CFrame.new(centre + V3(0, -4, 0)), theme.ground)
			Kit.mesh(
				ground,
				"RoundSlab",
				V3(size.X - 3, 16, size.Z - 3),
				CFrame.new(centre + V3(0, -13, 0)),
				theme.groundEdge
			)
			Kit.mesh(
				ground,
				"Cone",
				V3(math.min(size.X, size.Z) * 0.8, 30, math.min(size.X, size.Z) * 0.8),
				CFrame.new(centre + V3(0, -33, 0)) * CFrame.Angles(math.rad(180), 0, 0),
				theme.groundEdge,
				{ shadow = false }
			)
			runStart = nil
		end
	end

	Kit.block(
		ground,
		V3(4000, 2, 4000),
		CFrame.new(0, -90, 0),
		theme.backdrop,
		{ name = "Backdrop", shadow = false }
	)
	ground.Parent = model
end

local EDGE: { [Grid.Dir]: { offset: Vector3, along: Vector3 } } = {
	N = { offset = V3(0, 0, -CELL / 2), along = V3(1, 0, 0) },
	S = { offset = V3(0, 0, CELL / 2), along = V3(1, 0, 0) },
	E = { offset = V3(CELL / 2, 0, 0), along = V3(0, 0, 1) },
	W = { offset = V3(-CELL / 2, 0, 0), along = V3(0, 0, 1) },
}

local function buildRails(model: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	local rails = Instance.new("Model")
	rails.Name = "Rails"

	for _, cell in parsed.floor do
		local pos = Grid.cellToWorld(parsed, cell.x, cell.z)
		local deck = Grid.charAt(parsed, cell.x, cell.z) == "=" -- has rails of its own
		for dir, edge in EDGE do
			local o = Grid.OFFSET[dir]
			if not deck and Grid.isVoid(parsed, cell.x + o.x, cell.z + o.z) then
				local mid = pos + edge.offset
				local facing = CFrame.lookAt(mid, mid + edge.along)
				-- invisible wall: tall enough that nothing gets over it
				solid(rails, V3(0.8, 18, CELL + 0.6), facing * CFrame.new(0, 8, 0), "Wall")
				-- low visible rail
				Kit.mesh(
					rails,
					"Pill",
					V3(0.34, CELL, 0.34),
					facing * CFrame.new(0, 1.7, 0) * CFrame.Angles(math.rad(90), 0, 0),
					theme.rail
				)
				for _, side in { -1, 1 } do
					Kit.mesh(
						rails,
						"SoftCyl",
						V3(0.5, 2.0, 0.5),
						facing * CFrame.new(0, 1.0, side * CELL / 2),
						theme.rail
					)
				end
			end
		end
	end

	rails.Parent = model
end

-- Scenery --------------------------------------------------------------------------

local function buildScenery(
	model: Model,
	parsed: Grid.Parsed,
	level: Types.LevelDef,
	theme: Palette.Theme
)
	local scenery = Instance.new("Model")
	scenery.Name = "Scenery"
	local rng = Random.new(level.index * 977)
	local scene = theme.scene

	local hx = parsed.width * CELL / 2
	local hz = parsed.height * CELL / 2
	local outX, outZ = hx + MARGIN * 0.55, hz + MARGIN * 0.55

	local function onLand(pos: Vector3): boolean
		local column = math.floor(pos.X / CELL + (parsed.width - 1) / 2 + 0.5)
		for dx = -1, 1 do
			if Grid.isChasmColumn(parsed, column + dx) then
				return false
			end
		end
		return true
	end

	-- evenly spaced spots along the rim of the island
	local rim: { Vector3 } = {}
	for i = 0, 5 do
		local t = i / 5
		table.insert(rim, V3(-outX + t * outX * 2, 0, -outZ))
		table.insert(rim, V3(-outX + t * outX * 2, 0, outZ))
	end
	for i = 1, 2 do
		local t = i / 3
		table.insert(rim, V3(-outX, 0, -outZ + t * outZ * 2))
		table.insert(rim, V3(outX, 0, -outZ + t * outZ * 2))
	end

	for index, spot in rim do
		if onLand(spot) then
			local jitter = V3(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1))
			local pos = spot + jitter
			local far = spot.Z < 0 -- the far side can hold tall things without hiding the kitchen
			if scene == "garden" then
				if far and index % 4 == 1 and theme.tables then
					diningTable(scenery, pos + V3(0, 0, -0.5), theme, 3)
				elseif far or math.abs(spot.X) > hx then
					tree(scenery, pos, rng:NextNumber(0.85, 1.15), theme.foliage)
				else
					bush(
						scenery,
						pos,
						rng:NextNumber(0.8, 1.1),
						theme.foliage:Lerp(rgb(255, 255, 255), 0.12)
					)
				end
			elseif scene == "deck" then
				-- a working boat: cargo along the far rail, barrels at the sides and
				-- mooring posts along the near one
				if far and index % 4 == 1 then
					Kit.mesh(
						scenery,
						"RoundBox",
						V3(2.8, 2.8, 2.8),
						CFrame.new(pos + V3(0, 1.4, 0)) * yaw(rng:NextNumber(0, 40)),
						C.wood
					)
					Kit.mesh(
						scenery,
						"RoundBox",
						V3(2.1, 2.1, 2.1),
						CFrame.new(pos + V3(0.3, 3.8, 0.2)) * yaw(rng:NextNumber(0, 60)),
						theme.accent
					)
				elseif far or math.abs(spot.X) > hx then
					local at = CFrame.new(pos)
					Kit.mesh(
						scenery,
						"SoftCyl",
						V3(2.5, 3.2, 2.5),
						at * CFrame.new(0, 1.6, 0),
						C.wood
					)
					for _, height in { 0.8, 2.4 } do
						Kit.mesh(
							scenery,
							"SoftCyl",
							V3(2.66, 0.3, 2.66),
							at * CFrame.new(0, height, 0),
							theme.counterDark,
							{ shadow = false }
						)
					end
				else
					local at = CFrame.new(pos)
					Kit.mesh(
						scenery,
						"SoftCyl",
						V3(1.1, 1.7, 1.1),
						at * CFrame.new(0, 0.85, 0),
						theme.rail
					)
					Kit.ball(scenery, 1.5, at * CFrame.new(0, 1.9, 0), theme.accent)
				end
			elseif scene == "space" then
				if index % 3 == 0 then
					local crystal = Kit.mesh(
						scenery,
						"Cone",
						V3(1.6, rng:NextNumber(3, 5.5), 1.6),
						CFrame.new(pos + V3(0, 1.8, 0)) * yaw(rng:NextNumber(0, 90)),
						theme.accent2,
						{ material = Enum.Material.Neon, shadow = false }
					)
					crystal.Transparency = 0.15
				else
					rock(
						scenery,
						pos,
						rng:NextNumber(0.8, 1.4),
						theme.groundEdge,
						rng:NextNumber(0, 360)
					)
				end
			elseif scene == "night" then
				if index % 3 == 0 then
					lanternPost(
						scenery,
						pos,
						if index % 2 == 0 then rgb(255, 176, 84) else rgb(255, 110, 130)
					)
				elseif far then
					Kit.mesh(
						scenery,
						"RoundBox",
						V3(2.6, 2.6, 2.6),
						CFrame.new(pos + V3(0, 1.3, 0)) * yaw(rng:NextNumber(0, 40)),
						C.wood
					)
					Kit.mesh(
						scenery,
						"RoundBox",
						V3(2, 2, 2),
						CFrame.new(pos + V3(0.3, 3.6, 0.2)) * yaw(rng:NextNumber(0, 60)),
						C.woodLight
					)
				else
					stool(scenery, pos, theme.accent)
				end
			else
				if index % 3 == 0 then
					rock(
						scenery,
						pos,
						rng:NextNumber(0.9, 1.5),
						theme.groundEdge,
						rng:NextNumber(0, 360)
					)
				else
					cactus(scenery, pos, rng:NextNumber(0.95, 1.5), rng:NextNumber(-25, 25))
				end
			end
		end
	end

	-- things drifting in the open air around the island
	-- (nothing drifts under a kitchen that sits in water)
	for i = 1, if theme.water then 0 else 14 do
		local angle = (i / 14) * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local radius = rng:NextNumber(hx + 34, hx + 110)
		local pos =
			V3(math.cos(angle) * radius, rng:NextNumber(-55, -18), math.sin(angle) * radius * 0.8)
		if scene == "garden" then
			cloud(scenery, pos, rng:NextNumber(1.2, 2.6), rgb(255, 255, 255))
		elseif scene == "space" then
			rock(scenery, pos, rng:NextNumber(2.5, 6), theme.groundEdge, rng:NextNumber(0, 360))
		elseif scene == "night" then
			local glow = if i % 2 == 0 then rgb(255, 196, 110) else rgb(255, 120, 150)
			local orb = Kit.mesh(scenery, "Lantern", V3(5, 6.2, 5), CFrame.new(pos), glow, {
				material = Enum.Material.Neon,
				shadow = false,
			})
			orb.Transparency = 0.1
		else
			Kit.mesh(
				scenery,
				"Cone",
				V3(rng:NextNumber(18, 34), rng:NextNumber(50, 80), rng:NextNumber(18, 34)),
				CFrame.new(pos.X, -62, pos.Z),
				theme.groundEdge,
				{ shadow = false }
			)
			cloud(scenery, pos + V3(0, 6, 0), rng:NextNumber(1, 1.8), rgb(255, 232, 214))
		end
	end

	if scene == "night" or scene == "space" then
		for _ = 1, 70 do
			local pos = V3(rng:NextNumber(-260, 260), -86, rng:NextNumber(-220, 220))
			Kit.ball(scenery, rng:NextNumber(0.8, 2), CFrame.new(pos), rgb(255, 244, 200), {
				material = Enum.Material.Neon,
				shadow = false,
			})
		end
	elseif level.theme == "canyon" then
		-- a river far below the bridge
		Kit.block(
			scenery,
			V3(26, 1, 4000),
			CFrame.new(0, -88.4, 0),
			rgb(96, 196, 226),
			{ shadow = false }
		)
	end

	-- kitchens that sit in water (a beach, a boat, a castle in its moat)
	local water = theme.water
	if water then
		Kit.block(scenery, V3(4000, 1, 4000), CFrame.new(0, -6.5, 0), water, {
			name = "Water",
			shadow = false,
			reflectance = 0.08,
		})
	end

	scenery.Parent = model
end

-- "ORDER UP!" hatch above the pass, facing the kitchen.
local function buildPassSign(model: Model, parsed: Grid.Parsed, theme: Palette.Theme, group: number)
	local sum, count = V3(0, 0, 0), 0
	local dir: Grid.Dir = "S"
	for _, station in parsed.stations do
		if station.kind == "pass" and station.group == group then
			sum += Grid.cellToWorld(parsed, station.x, station.z)
			count += 1
			dir = station.dir
		end
	end
	if count == 0 then
		return
	end
	local o = Grid.OFFSET[dir]
	local inward = V3(o.x, 0, o.z)
	local centre = sum / count - inward * (CELL / 2 + 0.9)
	local frame = CFrame.lookAt(centre, centre + inward)
	local width = count * CELL + 1.2

	local sign = Instance.new("Model")
	sign.Name = "PassSign" .. group
	for _, side in { -1, 1 } do
		Kit.mesh(
			sign,
			"SoftCyl",
			V3(0.7, 8.4, 0.7),
			frame * CFrame.new(side * width / 2, 4.2, 0),
			theme.top
		)
	end
	local tilt = CFrame.Angles(math.rad(-24), 0, 0)
	Kit.mesh(
		sign,
		"RoundBox",
		V3(width + 1.4, 2.7, 0.8),
		frame * CFrame.new(0, 8.3, 0) * tilt,
		theme.accent
	)
	-- striped awning
	local stripes = math.max(4, math.floor(width / 1.6))
	for i = 1, stripes do
		local x = -width / 2 + (i - 0.5) * (width / stripes)
		Kit.mesh(
			sign,
			"RoundBox",
			V3(width / stripes + 0.05, 0.5, 3.4),
			frame * CFrame.new(x, 6.5, -1.5) * CFrame.Angles(math.rad(-16), 0, 0),
			if i % 2 == 0 then theme.top else theme.counter
		)
	end

	local face = Instance.new("Part")
	face.Name = "SignFace"
	face.Size = V3(width + 0.6, 2.1, 0.1)
	face.CFrame = frame * CFrame.new(0, 8.3, 0) * tilt * CFrame.new(0, 0, -0.42)
	face.Transparency = 1
	face.Anchored = true
	face.CanCollide = false
	face.CanQuery = false
	face.CanTouch = false
	face.Parent = sign

	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0.2
	gui.Parent = face
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = "ORDER UP!"
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = Palette.ui.ink
	label.Parent = gui

	sign.Parent = model
end

-- The splashback: a tiled wall behind the far run of cabinets, open where the pass is.
local function buildWalls(model: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	local style = Palette.style(theme)
	local walls = Instance.new("Model")
	walls.Name = "Walls"
	local H = Config.COUNTER_HEIGHT
	local tall = H + 2.4
	for _, cell in parsed.stations do
		local behind = cell.z == 0 or Grid.isVoid(parsed, cell.x, cell.z - 1)
		if cell.dir == "S" and behind and cell.kind ~= "pass" and cell.kind ~= "belt" then
			local pos = Grid.cellToWorld(parsed, cell.x, cell.z)
			local at = CFrame.new(pos + V3(0, 0, -CELL / 2 - 0.3))
			Kit.block(walls, V3(CELL, tall, 0.6), at * CFrame.new(0, tall / 2, 0), style.wall, {
				reflectance = 0.05,
				name = "Wall",
			})
			-- a band of tiles at worktop height, and a cap along the top
			Kit.block(
				walls,
				V3(CELL, 0.5, 0.66),
				at * CFrame.new(0, H + 0.7, 0),
				theme.accent,
				{ shadow = false, name = "Band" }
			)
			Kit.block(
				walls,
				V3(CELL, 0.36, 0.9),
				at * CFrame.new(0, tall + 0.18, 0),
				theme.counterDark,
				{ name = "Cap" }
			)
		end
	end
	walls.Parent = model
end

-- Lighting ------------------------------------------------------------------------

local function effect<T>(className: string, name: string): T
	local existing = Lighting:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return (existing :: any) :: T
	end
	if existing then
		existing:Destroy()
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = Lighting
	return (created :: any) :: T
end

function LevelBuilder.applyLighting(theme: Palette.Theme)
	local look = theme.lighting
	Lighting.ClockTime = look.clockTime
	Lighting.Brightness = look.brightness
	Lighting.Ambient = look.ambient
	Lighting.OutdoorAmbient = look.outdoorAmbient
	Lighting.ColorShift_Top = look.colorShiftTop
	Lighting.ExposureCompensation = look.exposure
	Lighting.GlobalShadows = true
	Lighting.ShadowSoftness = 0.55
	Lighting.EnvironmentDiffuseScale = 0.4
	Lighting.EnvironmentSpecularScale = 0.25
	Lighting.FogEnd = 100000

	local grade: ColorCorrectionEffect = effect("ColorCorrectionEffect", "OrderUpGrade")
	grade.Saturation = look.saturation
	grade.Contrast = look.contrast
	grade.TintColor = look.tint

	local bloom: BloomEffect = effect("BloomEffect", "OrderUpBloom")
	bloom.Intensity = 0.25
	bloom.Size = 22
	bloom.Threshold = 1.6

	local atmosphere: Atmosphere = effect("Atmosphere", "OrderUpAir")
	atmosphere.Density = 0.1 -- the camera sits ~100 studs back: more than this greys the kitchen
	atmosphere.Offset = 0.3
	atmosphere.Color = look.hazeColor
	atmosphere.Decay = look.hazeColor
	atmosphere.Glare = 0
	atmosphere.Haze = look.haze
end

-- Entry point -----------------------------------------------------------------------

function LevelBuilder.build(level: Types.LevelDef, parent: Instance): Built
	local parsed = Grid.parse(level)
	local theme = Palette.theme(level.theme)

	local model = Instance.new("Model")
	model.Name = "Kitchen"
	model:SetAttribute("LevelId", level.id)
	model:SetAttribute("Theme", level.theme)
	model:SetAttribute("Dish", level.dish)
	model:SetAttribute("Width", parsed.width * CELL)
	model:SetAttribute("Depth", parsed.height * CELL)

	buildFloor(model, parsed, theme)
	buildGround(model, parsed, theme)
	buildRails(model, parsed, theme)
	buildScenery(model, parsed, level, theme)
	buildWalls(model, parsed, theme)
	buildPassSign(model, parsed, theme, 1)
	buildPassSign(model, parsed, theme, 2)

	local stationFolder = Instance.new("Folder")
	stationFolder.Name = "Stations"
	stationFolder.Parent = model
	local stations: { [number]: Model } = {}
	for _, cell in parsed.stations do
		stations[cell.id] = Stations.build(
			stationFolder,
			cell,
			Grid.cellToWorld(parsed, cell.x, cell.z),
			theme,
			level
		)
	end

	local twists = Twists.build(model, parsed, level, theme, stations)

	local items = Instance.new("Folder")
	items.Name = "Items"
	items.Parent = model

	local spawns: { CFrame } = {}
	for _, spawn in parsed.spawns do
		local pos = Grid.cellToWorld(parsed, spawn.x, spawn.z)
		table.insert(spawns, CFrame.lookAt(pos + V3(0, 3.2, 0), pos + V3(0, 3.2, -1)))
	end

	LevelBuilder.applyLighting(theme)
	model.Parent = parent

	return {
		model = model,
		stations = stations,
		items = items,
		spawns = spawns,
		parsed = parsed,
		twists = twists,
	}
end

return LevelBuilder

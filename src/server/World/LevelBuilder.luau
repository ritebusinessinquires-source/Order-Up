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
local Stations = require(script.Parent.Stations)

local LevelBuilder = {}

export type Built = {
	model: Model,
	stations: { [number]: Model },
	items: Folder,
	spawns: { CFrame },
	parsed: Grid.Parsed,
}

local C = Palette.food
local CELL = Config.CELL
local MARGIN = 10 -- studs of island around the kitchen
local V3 = Vector3.new
local rgb = Color3.fromRGB

local function yaw(degrees: number): CFrame
	return CFrame.Angles(0, math.rad(degrees), 0)
end

-- Collision ---------------------------------------------------------------------

local function solid(parent: Instance, size: Vector3, cf: CFrame, name: string): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cf
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = true
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Parent = parent
	return part
end

-- Floor, ground and rails -----------------------------------------------------------

local function buildFloor(model: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	local floor = Instance.new("Model")
	floor.Name = "Floor"

	for z = 0, parsed.height - 1 do
		-- one flat collider per run of cells, so chefs never catch on tile seams
		local runStart: number? = nil
		for x = 0, parsed.width do
			local filled = x < parsed.width and not Grid.isVoid(parsed, x, z)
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
				runStart = nil
			end
		end

		for x = 0, parsed.width - 1 do
			if not Grid.isVoid(parsed, x, z) then
				local pos = Grid.cellToWorld(parsed, x, z)
				local bridge = Grid.isChasmColumn(parsed, x)
				local color = if bridge
					then (if (x + z) % 2 == 0 then C.wood else C.woodLight)
					elseif (x + z) % 2 == 0 then theme.floorA
					else theme.floorB
				Kit.mesh(
					floor,
					"RoundSlab",
					V3(3.94, 0.5, 3.94),
					CFrame.new(pos + V3(0, -0.25, 0)),
					color,
					{ shadow = false }
				)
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
		for dir, edge in EDGE do
			local o = Grid.OFFSET[dir]
			if Grid.isVoid(parsed, cell.x + o.x, cell.z + o.z) then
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

local function tree(parent: Instance, pos: Vector3, scale: number, leaf: Color3)
	Kit.mesh(
		parent,
		"SoftCyl",
		V3(1.0, 3.4, 1.0) * scale,
		CFrame.new(pos + V3(0, 1.7, 0) * scale),
		C.woodDark
	)
	Kit.mesh(
		parent,
		"Blob",
		V3(5.2, 4.4, 5.2) * scale,
		CFrame.new(pos + V3(0, 4.9, 0) * scale),
		leaf
	)
end

local function bush(parent: Instance, pos: Vector3, scale: number, leaf: Color3)
	Kit.mesh(
		parent,
		"Blob",
		V3(3.2, 2.2, 3.2) * scale,
		CFrame.new(pos + V3(0, 1.0, 0) * scale),
		leaf
	)
end

local function stool(parent: Instance, pos: Vector3, seat: Color3)
	Kit.cyl(parent, 0.4, 1.9, CFrame.new(pos + V3(0, 0.95, 0)), C.steel)
	Kit.mesh(parent, "SoftDisc", V3(1.7, 0.5, 1.7), CFrame.new(pos + V3(0, 2.05, 0)), seat)
	Kit.mesh(parent, "SoftDisc", V3(1.2, 0.2, 1.2), CFrame.new(pos + V3(0, 0.1, 0)), C.steel)
end

local function diningTable(parent: Instance, pos: Vector3, theme: Palette.Theme, seats: number)
	Kit.mesh(parent, "SoftCyl", V3(0.8, 2.6, 0.8), CFrame.new(pos + V3(0, 1.3, 0)), C.steel)
	Kit.mesh(parent, "SoftDisc", V3(4.4, 0.5, 4.4), CFrame.new(pos + V3(0, 2.8, 0)), theme.top)
	for i = 1, seats do
		local angle = (i / seats) * math.pi * 2 + 0.6
		stool(parent, pos + V3(math.cos(angle) * 3.2, 0, math.sin(angle) * 3.2), theme.counter)
	end
end

local function lanternPost(parent: Instance, pos: Vector3, glow: Color3)
	Kit.cyl(parent, 0.4, 8.5, CFrame.new(pos + V3(0, 4.25, 0)), C.woodDark)
	Kit.mesh(parent, "SoftDisc", V3(1.4, 0.4, 1.4), CFrame.new(pos + V3(0, 0.2, 0)), C.woodDark)
	local lantern = Kit.mesh(
		parent,
		"Lantern",
		V3(1.9, 2.4, 1.9),
		CFrame.new(pos + V3(0, 9.4, 0)),
		glow,
		{ material = Enum.Material.Neon, shadow = false }
	)
	Kit.light(lantern, glow, 1.6, 26)
end

local function cactus(parent: Instance, pos: Vector3, scale: number, turn: number)
	Kit.mesh(
		parent,
		"Cactus",
		V3(1.8, 3.2, 0.9) * scale,
		CFrame.new(pos + V3(0, 1.6, 0) * scale) * yaw(turn),
		rgb(98, 176, 118)
	)
	Kit.ball(parent, 0.5 * scale, CFrame.new(pos + V3(0, 3.3, 0) * scale), rgb(255, 130, 160))
end

local function rock(parent: Instance, pos: Vector3, scale: number, color: Color3, turn: number)
	Kit.mesh(
		parent,
		"Rock",
		V3(3, 2, 2.6) * scale,
		CFrame.new(pos + V3(0, 1, 0) * scale) * yaw(turn),
		color
	)
end

local function cloud(parent: Instance, pos: Vector3, scale: number, color: Color3)
	Kit.mesh(
		parent,
		"Blob",
		V3(9, 4.2, 6.5) * scale,
		CFrame.new(pos),
		color,
		{ shadow = false, transparency = 0.04 }
	)
end

local function buildScenery(
	model: Model,
	parsed: Grid.Parsed,
	level: Types.LevelDef,
	theme: Palette.Theme
)
	local scenery = Instance.new("Model")
	scenery.Name = "Scenery"
	local rng = Random.new(level.index * 977)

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
			if level.theme == "diner" then
				if far and index % 4 == 1 then
					diningTable(scenery, pos + V3(0, 0, -0.5), theme, 3)
				elseif far or math.abs(spot.X) > hx then
					tree(scenery, pos, rng:NextNumber(0.85, 1.15), rgb(88, 186, 108))
				else
					bush(scenery, pos, rng:NextNumber(0.8, 1.1), rgb(104, 196, 112))
				end
			elseif level.theme == "market" then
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
	for i = 1, 14 do
		local angle = (i / 14) * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local radius = rng:NextNumber(hx + 34, hx + 110)
		local pos =
			V3(math.cos(angle) * radius, rng:NextNumber(-55, -18), math.sin(angle) * radius * 0.8)
		if level.theme == "diner" then
			cloud(scenery, pos, rng:NextNumber(1.2, 2.6), rgb(255, 255, 255))
		elseif level.theme == "market" then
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

	if level.theme == "market" then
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

	scenery.Parent = model
end

-- "ORDER UP!" hatch above the pass, facing the kitchen.
local function buildPassSign(model: Model, parsed: Grid.Parsed, theme: Palette.Theme)
	local sum, count = V3(0, 0, 0), 0
	local dir: Grid.Dir = "S"
	for _, station in parsed.stations do
		if station.kind == "pass" then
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
	sign.Name = "PassSign"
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
	buildPassSign(model, parsed, theme)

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

	return { model = model, stations = stations, items = items, spawns = spawns, parsed = parsed }
end

return LevelBuilder

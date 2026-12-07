--!strict
-- The plaza: a sunny food court on its own floating island where every chef arrives.
-- Along the far side stand the queue booths (solo, duo, trio, squad); stepping onto a booth's
-- floor pad joins that queue. Built from the same kit as the kitchens.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Config = require(Shared.Config)
local Palette = require(Shared.Palette)
local Kit = require(script.Parent.Kit)
local LevelBuilder = require(script.Parent.LevelBuilder)
local Props = require(script.Parent.Props)

local PlazaBuilder = {}

export type Pad = {
	id: number,
	size: number,
	position: Vector3, -- centre of the pad on the floor
	radius: number,
	model: Model,
	ring: BasePart,
}

export type Built = {
	model: Model,
	pads: { Pad },
	spawns: { CFrame },
	width: number,
	depth: number,
}

local UI = Palette.ui
local V3 = Vector3.new
local rgb = Color3.fromRGB

local TILE = 8
local COLUMNS, ROWS = 15, 7
local WIDTH, DEPTH = COLUMNS * TILE, ROWS * TILE -- the paved court chefs can walk on
local RIM = 11 -- grass around the court
local PAD_Z = -DEPTH / 2 + 13
local BOOTH_Z = -DEPTH / 2 + 4.2

PlazaBuilder.WIDTH = WIDTH
PlazaBuilder.DEPTH = DEPTH

local SIZE_NAMES = { "SOLO", "DUO", "TRIO", "SQUAD" }
local SIZE_NOTES = { "1 chef", "2 chefs", "3 chefs" }

function PlazaBuilder.sizeName(size: number): string
	return SIZE_NAMES[size] or (tostring(size) .. " CHEFS")
end

local function signFace(
	parent: Instance,
	size: Vector3,
	cf: CFrame,
	pixelsPerStud: number
): SurfaceGui
	local face = Instance.new("Part")
	face.Name = "SignFace"
	face.Size = size
	face.CFrame = cf
	face.Transparency = 1
	face.Anchored = true
	face.CanCollide = false
	face.CanQuery = false
	face.CanTouch = false
	face.CastShadow = false
	face.Parent = parent

	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pixelsPerStud
	gui.LightInfluence = 0.2
	gui.Parent = face
	return gui
end

local function signText(gui: SurfaceGui, text: string, size: UDim2, position: UDim2, color: Color3)
	local label = Instance.new("TextLabel")
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.Text = text
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = color
	label.Parent = gui
end

-- Ground ------------------------------------------------------------------------------

local function buildGround(model: Model, theme: Palette.Theme)
	local ground = Instance.new("Model")
	ground.Name = "Ground"

	local size = V3(WIDTH + RIM * 2, 7, DEPTH + RIM * 2)
	Kit.mesh(ground, "RoundSlab", size, CFrame.new(0, -4, 0), theme.ground)
	Kit.mesh(
		ground,
		"RoundSlab",
		V3(size.X - 3, 16, size.Z - 3),
		CFrame.new(0, -13, 0),
		theme.groundEdge
	)
	Kit.mesh(
		ground,
		"Cone",
		V3(size.Z * 0.9, 34, size.Z * 0.9),
		CFrame.new(0, -35, 0) * CFrame.Angles(math.rad(180), 0, 0),
		theme.groundEdge,
		{ shadow = false }
	)
	Kit.block(
		ground,
		V3(4000, 2, 4000),
		CFrame.new(0, -90, 0),
		theme.backdrop,
		{ name = "Backdrop", shadow = false }
	)

	-- paved court: big two-tone pavers on one flat collider
	Props.solid(ground, V3(WIDTH, 1, DEPTH), CFrame.new(0, -0.5, 0), "Walk")
	for column = 0, COLUMNS - 1 do
		for row = 0, ROWS - 1 do
			local x = -WIDTH / 2 + (column + 0.5) * TILE
			local z = -DEPTH / 2 + (row + 0.5) * TILE
			Kit.mesh(
				ground,
				"RoundSlab",
				V3(TILE - 0.1, 0.5, TILE - 0.1),
				CFrame.new(x, -0.25, z),
				if (column + row) % 2 == 0 then theme.floorA else theme.floorB,
				{ shadow = false }
			)
		end
	end

	-- nobody walks off the court: tall invisible walls and a low rail to show the edge
	local hx, hz = WIDTH / 2, DEPTH / 2
	local walls = {
		{ pos = V3(0, 8, -hz - 0.4), size = V3(WIDTH + 2, 18, 0.8) },
		{ pos = V3(0, 8, hz + 0.4), size = V3(WIDTH + 2, 18, 0.8) },
		{ pos = V3(-hx - 0.4, 8, 0), size = V3(0.8, 18, DEPTH + 2) },
		{ pos = V3(hx + 0.4, 8, 0), size = V3(0.8, 18, DEPTH + 2) },
	}
	for _, wall in walls do
		Props.solid(ground, wall.size, CFrame.new(wall.pos), "Wall")
	end
	for _, side in { -1, 1 } do
		Kit.mesh(
			ground,
			"Pill",
			V3(0.4, WIDTH, 0.4),
			CFrame.new(0, 1.7, side * (hz + 0.4)) * CFrame.Angles(0, 0, math.rad(90)),
			theme.rail
		)
		Kit.mesh(
			ground,
			"Pill",
			V3(0.4, DEPTH, 0.4),
			CFrame.new(side * (hx + 0.4), 1.7, 0) * CFrame.Angles(math.rad(90), 0, 0),
			theme.rail
		)
		for step = 0, COLUMNS do
			Kit.mesh(
				ground,
				"SoftCyl",
				V3(0.55, 2.0, 0.55),
				CFrame.new(-hx + step * TILE, 1.0, side * (hz + 0.4)),
				theme.rail
			)
		end
		for step = 1, ROWS - 1 do
			Kit.mesh(
				ground,
				"SoftCyl",
				V3(0.55, 2.0, 0.55),
				CFrame.new(side * (hx + 0.4), 1.0, -hz + step * TILE),
				theme.rail
			)
		end
	end

	ground.Parent = model
end

-- Queue booths -------------------------------------------------------------------------

-- Where the chefs of a queue are meant to stand, relative to the pad centre.
local SLOTS: { { Vector3 } } = {
	{ V3(0, 0, 0) },
	{ V3(-2.1, 0, 0), V3(2.1, 0, 0) },
	{ V3(-2.3, 0, 1.3), V3(2.3, 0, 1.3), V3(0, 0, -2.2) },
}

local function buildPad(parent: Instance, id: number, size: number, x: number): Pad
	local color = Palette.queues[math.clamp(size, 1, #Palette.queues)]
	local radius = Config.QUEUE_RADIUS
	local centre = V3(x, 0, PAD_Z)

	local model = Instance.new("Model")
	model.Name = "Queue" .. id

	local disc = Kit.mesh(
		model,
		"SoftDisc",
		V3(radius * 2, 0.36, radius * 2),
		CFrame.new(centre + V3(0, 0.1, 0)),
		color,
		{ name = "Disc", shadow = false }
	)
	local ring = Kit.mesh(
		model,
		"Torus",
		V3(radius * 2 + 0.7, 0.42, radius * 2 + 0.7),
		CFrame.new(centre + V3(0, 0.16, 0)),
		UI.white,
		{ name = "Ring", shadow = false }
	)
	for index, slot in SLOTS[math.clamp(size, 1, #SLOTS)] do
		Kit.mesh(
			model,
			"SoftDisc",
			V3(2.5, 0.2, 2.5),
			CFrame.new(centre + slot + V3(0, 0.26, 0)),
			color:Lerp(UI.white, 0.55),
			{ name = "Slot" .. index, shadow = false }
		)
	end

	-- the stall behind the pad: counter, posts, striped awning and a name board
	local frame = CFrame.lookAt(V3(x, 0, BOOTH_Z), V3(x, 0, BOOTH_Z + 1))
	local width = 11
	Kit.mesh(
		model,
		"RoundBox",
		V3(width, 3.2, 2.4),
		frame * CFrame.new(0, 1.6, 0),
		Palette.theme("plaza").counter
	)
	Kit.mesh(
		model,
		"RoundBox",
		V3(width + 0.5, 0.5, 2.9),
		frame * CFrame.new(0, 3.4, 0),
		Palette.theme("plaza").top
	)
	Props.solid(model, V3(width + 0.6, 7, 3), frame * CFrame.new(0, 3.5, 0), "Stall")
	for _, side in { -1, 1 } do
		Kit.mesh(
			model,
			"SoftCyl",
			V3(0.7, 9.4, 0.7),
			frame * CFrame.new(side * (width / 2 - 0.2), 4.7, -0.2),
			UI.white
		)
	end
	local stripes = 7
	for index = 1, stripes do
		local offset = -width / 2 + (index - 0.5) * (width / stripes)
		Kit.mesh(
			model,
			"RoundBox",
			V3(width / stripes + 0.05, 0.5, 4.2),
			frame * CFrame.new(offset, 8.4, -1.6) * CFrame.Angles(math.rad(-15), 0, 0),
			if index % 2 == 0 then UI.white else color
		)
	end
	local tilt = CFrame.Angles(math.rad(-22), 0, 0)
	Kit.mesh(
		model,
		"RoundBox",
		V3(width - 1, 3.3, 0.8),
		frame * CFrame.new(0, 11.2, 0.2) * tilt,
		color
	)
	local gui = signFace(
		model,
		V3(width - 1.6, 2.9, 0.1),
		frame * CFrame.new(0, 11.2, 0.2) * tilt * CFrame.new(0, 0, -0.42),
		40
	)
	signText(gui, PlazaBuilder.sizeName(size), UDim2.fromScale(1, 0.66), UDim2.new(), UI.ink)
	signText(
		gui,
		SIZE_NOTES[size] or "",
		UDim2.fromScale(1, 0.36),
		UDim2.fromScale(0, 0.62),
		UI.ink
	)
	-- a balloon for a little life
	local knot = frame * CFrame.new(width / 2 - 0.2, 9.4, -0.2)
	Kit.cyl(model, 0.08, 3.2, knot * CFrame.new(0, 1.6, 0), UI.white, { shadow = false })
	Kit.ball(model, 2.1, knot * CFrame.new(0, 4.1, 0), color, { name = "Balloon" })

	model.PrimaryPart = disc
	model:SetAttribute("PadId", id)
	model:SetAttribute("Size", size)
	model:SetAttribute("Pos", centre)
	model:SetAttribute("Radius", radius)
	model:SetAttribute("Members", "")
	model:SetAttribute("FriendsOnly", false)
	model:SetAttribute("State", "open")
	model:SetAttribute("LaunchAt", 0)
	model:AddTag(Config.TAG_PAD)
	model.Parent = parent

	return { id = id, size = size, position = centre, radius = radius, model = model, ring = ring }
end

-- Decoration ---------------------------------------------------------------------------

-- A round, invisible obstacle for things chefs should walk around.
local function pillar(parent: Instance, radius: number, height: number, pos: Vector3)
	local part =
		Props.solid(parent, V3(height, radius * 2, radius * 2), CFrame.new(pos), "Obstacle")
	part.Shape = Enum.PartType.Cylinder
	part.CFrame = CFrame.new(pos + V3(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90))
end

local function buildCentrepiece(model: Model, theme: Palette.Theme)
	local piece = Instance.new("Model")
	piece.Name = "Centrepiece"
	local base = V3(0, 0, 4)

	Kit.mesh(piece, "SoftDisc", V3(9, 1.2, 9), CFrame.new(base + V3(0, 0.6, 0)), theme.top)
	Kit.mesh(piece, "Torus", V3(9.4, 0.7, 9.4), CFrame.new(base + V3(0, 1.1, 0)), theme.counter)
	Kit.mesh(piece, "SoftCyl", V3(3.6, 2.6, 3.6), CFrame.new(base + V3(0, 2.3, 0)), theme.accent)
	Kit.mesh(piece, "SoftDisc", V3(4.6, 0.6, 4.6), CFrame.new(base + V3(0, 3.8, 0)), theme.top)
	-- the giant toque everyone meets under
	Kit.mesh(piece, "ChefHat", V3(5.4, 4.8, 5.4), CFrame.new(base + V3(0, 6.4, 0)), UI.white)
	Kit.mesh(piece, "Torus", V3(5.1, 0.9, 5.1), CFrame.new(base + V3(0, 4.6, 0)), theme.counter)
	for index = 1, 6 do
		local angle = index / 6 * math.pi * 2
		local spot = base + V3(math.cos(angle) * 3.5, 1.2, math.sin(angle) * 3.5)
		Kit.mesh(
			piece,
			"Blob",
			V3(1.9, 1.4, 1.9),
			CFrame.new(spot + V3(0, 0.4, 0)),
			if index % 2 == 0 then rgb(104, 196, 112) else rgb(255, 150, 170)
		)
	end
	pillar(piece, 4.7, 8, base)
	piece.Parent = model
end

local function buildMarquee(model: Model, theme: Palette.Theme)
	local marquee = Instance.new("Model")
	marquee.Name = "Marquee"
	local z = -DEPTH / 2 - 6
	local frame = CFrame.lookAt(V3(0, 0, z), V3(0, 0, z + 1))
	for _, side in { -1, 1 } do
		Kit.mesh(
			marquee,
			"SoftCyl",
			V3(1.1, 17, 1.1),
			frame * CFrame.new(side * 10.4, 8.5, 0.4),
			UI.white
		)
		local bulb =
			Kit.ball(marquee, 1.6, frame * CFrame.new(side * 10.4, 17.5, 0.4), theme.accent, {
				material = Enum.Material.Neon,
				shadow = false,
			})
		Kit.light(bulb, theme.accent, 1.2, 22)
	end
	local tilt = CFrame.Angles(math.rad(-14), 0, 0)
	local board = frame * CFrame.new(0, 13.6, 0) * tilt
	Kit.mesh(marquee, "RoundBox", V3(23.6, 11, 1.2), board, theme.counter)
	Kit.mesh(marquee, "RoundBox", V3(22.2, 9.6, 1.3), board * CFrame.new(0, 0, -0.1), theme.top)
	local gui = signFace(marquee, V3(19.2, 9.6, 0.1), board * CFrame.new(0, 0, -0.8), 30)
	local logo = Instance.new("ImageLabel")
	logo.Size = UDim2.fromScale(1, 1)
	logo.BackgroundTransparency = 1
	logo.Image = Assets.logo
	logo.ScaleType = Enum.ScaleType.Fit
	logo.Parent = gui
	marquee.Parent = model
end

-- The two notice boards, one down each side of the court, facing in: the chefs with the
-- most stars, and the biggest donors. Each is a title, a line under it and ten rows; the
-- Boards system fills the rows in. The donors' board has a stand in front of it with a
-- prompt (see the client's Donate controller).
PlazaBuilder.BOARD_ROWS = 10

local function buildBoard(
	parent: Instance,
	name: string,
	title: string,
	sub: string,
	side: number,
	color: Color3,
	theme: Palette.Theme
): Model
	local board = Instance.new("Model")
	board.Name = name
	local at = V3(side * (WIDTH / 2 - 2.2), 0, -5)
	local frame = CFrame.lookAt(at, V3(0, 0, at.Z))
	for _, offset in { -5.2, 5.2 } do
		Kit.mesh(board, "SoftCyl", V3(0.9, 13, 0.9), frame * CFrame.new(offset, 6.5, 0.3), UI.white)
	end
	local slab = frame * CFrame.new(0, 8.4, 0)
	Kit.mesh(board, "RoundBox", V3(12.4, 13.4, 1), slab, theme.counter)
	Kit.mesh(board, "RoundBox", V3(11.4, 12.4, 1.1), slab * CFrame.new(0, 0, -0.1), UI.paper)
	local gui = signFace(board, V3(11, 12, 0.1), slab * CFrame.new(0, 0, -0.7), 40)
	gui.Name = "Face"
	local band = Instance.new("Frame")
	band.Name = "Band"
	band.Size = UDim2.new(1, 0, 0, 74)
	band.BackgroundColor3 = color
	band.BorderSizePixel = 0
	band.Parent = gui
	local heading = Instance.new("TextLabel")
	heading.Name = "Title"
	heading.Size = UDim2.new(1, -20, 0, 50)
	heading.Position = UDim2.fromOffset(10, 2)
	heading.BackgroundTransparency = 1
	heading.Text = title
	heading.Font = Enum.Font.FredokaOne
	heading.TextScaled = true
	heading.TextColor3 = UI.white
	heading.TextStrokeColor3 = UI.ink
	heading.TextStrokeTransparency = 0
	heading.Parent = gui
	local under = Instance.new("TextLabel")
	under.Name = "Sub"
	under.Size = UDim2.new(1, -20, 0, 22)
	under.Position = UDim2.fromOffset(10, 50)
	under.BackgroundTransparency = 1
	under.Text = sub
	under.Font = Enum.Font.FredokaOne
	under.TextScaled = true
	under.TextColor3 = UI.white
	under.Parent = gui
	local rowHeight = 39
	for index = 1, PlazaBuilder.BOARD_ROWS do
		local row = Instance.new("Frame")
		row.Name = "Row" .. index
		row.Size = UDim2.new(1, -16, 0, rowHeight - 4)
		row.Position = UDim2.fromOffset(8, 80 + (index - 1) * rowHeight)
		row.BackgroundColor3 = if index % 2 == 1 then UI.paperShade else UI.paper
		row.BorderSizePixel = 0
		row.Parent = gui
		local function cell(
			cellName: string,
			text: string,
			x: number,
			w: number,
			align: Enum.TextXAlignment
		)
			local label = Instance.new("TextLabel")
			label.Name = cellName
			label.Size = UDim2.new(0, w, 1, -6)
			label.Position = UDim2.fromOffset(x, 3)
			label.BackgroundTransparency = 1
			label.Text = text
			label.Font = Enum.Font.FredokaOne
			label.TextScaled = true
			label.TextXAlignment = align
			label.TextColor3 = UI.ink
			label.Parent = row
		end
		cell("Place", tostring(index), 6, 34, Enum.TextXAlignment.Center)
		cell("Who", "-", 48, 250, Enum.TextXAlignment.Left)
		cell("Value", "", 304, 112, Enum.TextXAlignment.Right)
	end
	board.Parent = parent
	return board
end

local function buildBoards(model: Model, theme: Palette.Theme)
	local folder = Instance.new("Folder")
	folder.Name = "Boards"
	folder.Parent = model
	buildBoard(folder, "TopChefs", "TOP CHEFS", "Most stars collected", -1, UI.sun, theme)
	local donors =
		buildBoard(folder, "TopDonors", "TOP DONORS", "Thank you for the tips!", 1, UI.mint, theme)
	-- the stand in front of it: walk up and tip
	local at = V3(WIDTH / 2 - 6.5, 0, -5)
	local frame = CFrame.lookAt(at, V3(0, 0, at.Z))
	Kit.mesh(donors, "RoundBox", V3(4.4, 3, 2.2), frame * CFrame.new(0, 1.5, 0), theme.counter)
	local jar =
		Kit.mesh(donors, "SoftCyl", V3(1.6, 1.8, 1.6), frame * CFrame.new(0, 3.9, 0), UI.sky)
	jar.Name = "Jar"
	jar.Transparency = 0.35
	Kit.ball(donors, 0.7, frame * CFrame.new(0, 3.6, 0), UI.sun)
	local gui = signFace(donors, V3(4, 1.6, 0.1), frame * CFrame.new(0, 1.7, -1.16), 40)
	signText(gui, "TIP JAR", UDim2.fromScale(1, 0.6), UDim2.fromScale(0, 0), UI.white)
	signText(
		gui,
		"tips give nothing in game",
		UDim2.fromScale(1, 0.36),
		UDim2.fromScale(0, 0.62),
		UI.white
	)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "DonatePrompt"
	prompt.ActionText = "Donate"
	prompt.ObjectText = "Tip jar"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 11
	prompt.RequiresLineOfSight = false
	prompt.Parent = jar
end

local function buildScenery(model: Model, theme: Palette.Theme)
	local scenery = Instance.new("Model")
	scenery.Name = "Scenery"
	local rng = Random.new(4242)
	local hx, hz = WIDTH / 2, DEPTH / 2
	local leaf, leafLight = rgb(88, 186, 108), rgb(104, 196, 112)

	-- places to sit, inside the court
	local tables = {
		V3(-hx + 8, 0, 4),
		V3(hx - 8, 0, 4),
		V3(-hx + 22, 0, hz - 7.5),
		V3(hx - 22, 0, hz - 7.5),
		V3(-hx + 9, 0, hz - 8),
		V3(hx - 9, 0, hz - 8),
	}
	for _, spot in tables do
		Props.diningTable(scenery, spot, theme, 3)
		pillar(scenery, 4.3, 4, spot)
	end

	-- lantern posts at the corners of the court
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			Props.lanternPost(
				scenery,
				V3(sx * (hx + 3.5), 0, sz * (hz + 3.5)),
				if sx * sz > 0 then rgb(255, 196, 110) else rgb(255, 150, 130)
			)
		end
	end

	-- trees behind the booths and along the sides; low bushes at the front so nothing
	-- stands between the camera and the court
	for index = 0, 9 do
		local x = -hx - 2 + index * ((WIDTH + 4) / 9)
		if math.abs(x) > 15 then
			Props.tree(
				scenery,
				V3(x + rng:NextNumber(-1, 1), 0, -hz - 6 + rng:NextNumber(-1, 1)),
				rng:NextNumber(0.95, 1.3),
				if index % 2 == 0 then leaf else leafLight
			)
		end
	end
	for _, side in { -1, 1 } do
		for index = 0, 4 do
			local z = -hz + 6 + index * ((DEPTH - 8) / 4)
			local pos = V3(side * (hx + 6 + rng:NextNumber(-1, 1)), 0, z)
			if index < 3 then
				Props.tree(scenery, pos, rng:NextNumber(0.85, 1.1), leaf)
			else
				Props.bush(scenery, pos, rng:NextNumber(0.9, 1.2), leafLight)
			end
		end
	end
	for index = 0, 8 do
		local x = -hx + 4 + index * ((WIDTH - 8) / 8)
		Props.bush(
			scenery,
			V3(x + rng:NextNumber(-1, 1), 0, hz + 5.5),
			rng:NextNumber(0.8, 1.15),
			if index % 3 == 0 then rgb(255, 150, 170) else leafLight
		)
	end

	-- clouds drifting past the island
	for index = 1, 16 do
		local angle = (index / 16) * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		local radius = rng:NextNumber(hx + 40, hx + 120)
		Props.cloud(
			scenery,
			V3(math.cos(angle) * radius, rng:NextNumber(-55, -18), math.sin(angle) * radius * 0.8),
			rng:NextNumber(1.2, 2.6),
			rgb(255, 255, 255)
		)
	end

	-- painted hint on the floor in front of the booths
	local hint = Instance.new("Part")
	hint.Name = "FloorHint"
	hint.Size = V3(40, 0.1, 3.6)
	hint.CFrame = CFrame.new(0, 0.06, PAD_Z + 10)
	hint.Transparency = 1
	hint.Anchored = true
	hint.CanCollide = false
	hint.CanQuery = false
	hint.CanTouch = false
	hint.CastShadow = false
	hint.Parent = scenery
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0.4
	gui.Parent = hint
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = "STEP ON A TABLE TO QUEUE UP"
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = theme.counterDark
	label.TextTransparency = 0.25
	label.Parent = gui

	scenery.Parent = model
end

-- Entry point ---------------------------------------------------------------------------

function PlazaBuilder.build(parent: Instance): Built
	local theme = Palette.theme("plaza")

	local model = Instance.new("Model")
	model.Name = "Plaza"
	model:SetAttribute("Width", WIDTH)
	model:SetAttribute("Depth", DEPTH)

	buildGround(model, theme)
	buildCentrepiece(model, theme)
	buildMarquee(model, theme)
	buildBoards(model, theme)
	buildScenery(model, theme)

	local padFolder = Instance.new("Folder")
	padFolder.Name = "Queues"
	padFolder.Parent = model
	local pads: { Pad } = {}
	local sizes = Config.QUEUE_SIZES
	local spacing = (WIDTH - 20) / math.max(1, #sizes - 1)
	for index, size in sizes do
		local x = -(WIDTH - 20) / 2 + (index - 1) * spacing
		pads[index] = buildPad(padFolder, index, size, x)
	end

	-- everyone arrives together at the front of the court, facing the booths
	local spawns: { CFrame } = {}
	local spawnFolder = Instance.new("Folder")
	spawnFolder.Name = "Spawns"
	spawnFolder.Parent = model
	for row = 0, 2 do
		for column = 0, 7 do
			local pos = V3(-14 + column * 4, 3.2, DEPTH / 2 - 15 + row * 4)
			local cf = CFrame.lookAt(pos, pos + V3(0, 0, -1))
			table.insert(spawns, cf)
			-- an engine spawn too, so a fresh body starts in the right place
			local pad = Instance.new("SpawnLocation")
			pad.Name = "Arrive" .. #spawns
			pad.Anchored = true
			pad.CanCollide = false
			pad.CanQuery = false
			pad.CanTouch = false
			pad.Transparency = 1
			pad.Neutral = true
			pad.Duration = 0
			pad.Size = V3(3, 0.2, 3)
			pad.CFrame = CFrame.new(pos.X, 0.1, pos.Z) * cf.Rotation
			pad.Parent = spawnFolder
		end
	end

	LevelBuilder.applyLighting(theme)
	model.Parent = parent

	return { model = model, pads = pads, spawns = spawns, width = WIDTH, depth = DEPTH }
end

return PlazaBuilder

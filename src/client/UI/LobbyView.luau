--!strict
-- The between-rounds panel, docked along the bottom so the practice kitchen stays in
-- view. Three columns: the kitchens as a list, one tab per group (the three streets of
-- six, then a DLC pack's three, padlocked until somebody in the party owns the pack); the
-- picked kitchen in detail (its picture, twist, how hard it is, the menu, your best result); and
-- the party as player icons, a crown over whoever leads. Only the leader picks and starts.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Hazards = require(Shared.Hazards)
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Store = require(Shared.Store)
local Sticker = require(script.Parent.Sticker)

local LobbyView = {}

local UI = Palette.ui

LobbyView.WIDTH = 1040
LobbyView.HEIGHT = 300

local MAX_CHEFS = 4
local LIST_X = 18
local LIST_WIDTH = 420
local ROW_HEIGHT = 33
local ROW_GAP = 3
local TAB_GAP = 4
local TAB_PAD = 10 -- room in a tab beside its letters
local DETAIL_X = 452
local DETAIL_WIDTH = 298
local PARTY_X = 764
local PARTY_WIDTH = 258
local GOLD = Color3.fromRGB(255, 205, 64)

export type Card = {
	button: Sticker.Button,
	stars: { ImageLabel },
	bonus: TextLabel, -- "+1" / "+2": bonus stars from Spicy or Inferno
	check: Frame,
	group: number,
	lock: ImageLabel, -- shown instead of the stars while the kitchen's pack is not owned
	level: any,
	thumb: ImageLabel,
	name: TextLabel,
	twist: TextLabel?,
	flames: { ImageLabel },
	secret: boolean?, -- not earned yet: the row says nothing about the kitchen
	pack: string?, -- the pass that opens it, for a DLC kitchen
}

-- One chef of the party: their picture, with a crown over it if they lead.
export type Row = {
	root: Frame,
	ring: Frame,
	picture: ImageLabel,
	name: TextLabel,
	crown: Frame,
	vip: ImageLabel,
	shows: number, -- whose picture is loaded
}

export type Tab = {
	button: Sticker.Button,
	page: Frame,
	color: Color3,
	pack: string?, -- a DLC pack's tab: the pass that opens it
	lock: ImageLabel?, -- ...its padlock (or a street's, until the street before it is cleared)
	unlock: Sticker.Button?, -- ...and the button under its kitchens that offers the pack
	street: boolean, -- one of the streets everyone has
	note: TextLabel?, -- a locked street: what opens it
	sealed: boolean?, -- was the street locked when last shown (nil: not seen yet)
	breaking: boolean?, -- just opened: its padlock breaks when the picker next shows
}

export type Detail = {
	picture: ImageLabel,
	twist: Frame,
	twistName: TextLabel,
	band: Frame,
	name: TextLabel,
	flames: { ImageLabel },
	difficulty: TextLabel,
	menu: Frame,
	stars: { ImageLabel },
	bonus: TextLabel,
	best: TextLabel,
	shows: string,
}

export type View = {
	root: Frame,
	scale: UIScale,
	panel: Frame,
	title: TextLabel,
	sub: TextLabel,
	tagline: TextLabel,
	cards: { [string]: Card },
	tabs: { Tab },
	tab: number, -- the group whose kitchens are listed
	followed: string, -- the pick the tabs last followed
	detail: Detail,
	rows: { Row },
	tray: { [string]: Sticker.Button }, -- boost id -> its switch
	start: Sticker.Button,
	status: TextLabel,
	leave: Sticker.Button,
	shown: boolean,
	built: number, -- os.clock() when it was made
	sound: (name: string) -> (),
}

export type Callbacks = {
	onPick: (levelId: string) -> (),
	onStart: () -> (),
	onLeave: () -> (),
	onBoost: (boostId: string) -> (), -- a tap on a boost switch
	onUnlock: (pack: string) -> (), -- a tap on a locked pack's "get it" button
	onSound: ((name: string) -> ())?, -- plays a sound (the padlock breaking)
}

export type Member = {
	userId: number,
	name: string,
	color: Color3,
	leader: boolean,
	me: boolean,
	vip: boolean,
}

export type Model = {
	selected: string, -- the kitchen the leader has picked
	best: { [string]: { score: number, stars: number } },
	leading: boolean, -- is this player the party leader?
	leaderName: string,
	gathering: boolean, -- nobody leads yet: the party is still arriving
	party: { Member }, -- leader first
	note: string, -- how the round is scaled for this party
	twist: string, -- the picked kitchen's twist in a sentence, "" if it has none
	boosts: { [string]: number }, -- boosts this player owns
	armed: { [string]: boolean }, -- boosts this player has switched on for the next round
	packs: { [string]: boolean }, -- DLC packs somebody in the party owns
	open: { [string]: boolean }?, -- kitchens the party has earned (nil: all of them)
}

-- Points a picture at a kitchen's cell of the preview sheet; its colours until that loads.
local function showPreview(image: ImageLabel, level: any)
	image.BackgroundColor3 = Palette.theme(level.theme).backdrop
	local cell = Assets.previewCells[level.id]
	if Assets.previews ~= "" and cell then
		local size = Assets.previewSize
		image.Image = Assets.previews
		-- one pixel in from the cell's edge, so the neighbouring picture never bleeds in
		image.ImageRectSize = Vector2.new(size[1] - 2, size[2] - 2)
		image.ImageRectOffset = Vector2.new(cell[1] * size[1] + 1, cell[2] * size[2] + 1)
	else
		image.Image = ""
	end
end

local function picture(parent: Instance, name: string, radius: number): ImageLabel
	local image = Instance.new("ImageLabel")
	image.Name = name
	image.BorderSizePixel = 0
	image.ScaleType = Enum.ScaleType.Crop
	image.ZIndex = 4
	Sticker.corner(image, radius)
	Sticker.stroke(image, 2)
	image.Parent = parent
	return image
end

-- One line of the list: place in its group, a thumbnail, the name, flames, best stars.
local function levelRow(parent: Instance, level: any, callbacks: Callbacks): Card
	local button = Sticker.button(parent, {
		name = "Level_" .. level.id,
		size = UDim2.new(1, -8, 0, ROW_HEIGHT),
		color = UI.paper,
		radius = 10,
		depth = 3,
		stroke = 2,
		order = level.order,
		onActivated = function()
			callbacks.onPick(level.id)
		end,
	})
	local face = button.face

	Sticker.text(face, {
		name = "Order",
		text = tostring(level.order),
		size = UDim2.fromOffset(20, 24),
		position = UDim2.fromOffset(4, 3),
		textSize = 16,
		font = Sticker.TITLE,
		textColor = UI.inkSoft,
		z = 4,
	})
	local thumb = picture(face, "Preview", 6)
	thumb.Size = UDim2.fromOffset(46, 24)
	thumb.Position = UDim2.fromOffset(26, 3)
	showPreview(thumb, level)

	local name = Sticker.text(face, {
		name = "Name",
		text = level.name,
		size = UDim2.fromOffset(156, if #Hazards.names(level) > 0 then 17 else 28),
		position = UDim2.fromOffset(80, 1),
		textSize = 16,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	-- kitchens with a twist or hazards carry their names under their own
	local twistLabel: TextLabel? = nil
	local dangers = Hazards.names(level)
	if #dangers > 0 then
		local twist = Sticker.text(face, {
			name = "Twist",
			text = table.concat(dangers, " + "),
			size = UDim2.fromOffset(156, 12),
			position = UDim2.fromOffset(80, 16),
			textSize = 11,
			textColor = UI.skyDark,
			xAlign = Enum.TextXAlignment.Left,
			z = 4,
		})
		twist.TextTruncate = Enum.TextTruncate.AtEnd
		twistLabel = twist
	end

	-- how hard: one to three flames (four, squeezed up, for an expert kitchen)
	local flames: { ImageLabel } = {}
	local flameCount = math.max(3, level.difficulty)
	local step = if flameCount > 3 then 12 else 16
	for index = 1, flameCount do
		local flame = Sticker.icon(face, "flame", {
			name = "Flame" .. index,
			size = UDim2.fromOffset(
				if flameCount > 3 then 16 else 18,
				if flameCount > 3 then 16 else 18
			),
			position = UDim2.fromOffset(240 + (index - 1) * step, if flameCount > 3 then 7 else 6),
			z = 4,
		})
		if index > level.difficulty then
			flame.ImageTransparency = 0.78
		end
		flame:SetAttribute("Lit", index <= level.difficulty)
		flames[index] = flame
	end

	-- best result
	local stars: { ImageLabel } = {}
	for index = 1, 3 do
		stars[index] = Sticker.icon(face, "star_empty", {
			name = "Star" .. index,
			size = UDim2.fromOffset(20, 20),
			position = UDim2.fromOffset(298 + (index - 1) * 20, 5),
			z = 4,
		})
	end
	local bonus = Sticker.text(face, {
		name = "Bonus",
		text = "",
		size = UDim2.fromOffset(26, 20),
		position = UDim2.fromOffset(360, 5),
		textSize = 16,
		font = Sticker.TITLE,
		textColor = Color3.fromRGB(238, 82, 72),
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})

	-- a pack's kitchen nobody here may play yet
	local lock = Sticker.icon(face, "lock", {
		name = "Lock",
		size = UDim2.fromOffset(22, 22),
		position = UDim2.fromOffset(316, 4),
		z = 5,
		visible = false,
	})

	-- "this one" marker
	local check = Sticker.frame(face, {
		name = "Check",
		size = UDim2.fromOffset(24, 24),
		position = UDim2.new(1, -5, 0, 3),
		anchor = Vector2.new(1, 0),
		color = UI.mint,
		z = 6,
		visible = false,
	})
	Sticker.corner(check, 12)
	Sticker.stroke(check, 2)
	Sticker.icon(check, "check", {
		name = "Icon",
		size = UDim2.fromOffset(18, 18),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		z = 7,
	})

	return {
		button = button,
		stars = stars,
		bonus = bonus,
		check = check,
		group = level.group,
		lock = lock,
		pack = Levels.packOf(level),
		level = level,
		thumb = thumb,
		name = name,
		twist = twistLabel,
		flames = flames,
	}
end

-- A king's crown out of plain frames: three points behind a jewelled band.
local function crown(parent: Instance): Frame
	local root = Sticker.frame(parent, {
		name = "Crown",
		size = UDim2.fromOffset(34, 24),
		position = UDim2.new(0.5, 0, 0, 2),
		anchor = Vector2.new(0.5, 0),
		z = 8,
		visible = false,
	})
	root.Rotation = -6
	for index, x in { 6, 17, 28 } do
		local point = Sticker.frame(root, {
			name = "Point" .. index,
			size = UDim2.fromOffset(11, 11),
			position = UDim2.fromOffset(x, if index == 2 then 8 else 10),
			anchor = Vector2.new(0.5, 0.5),
			color = GOLD,
			z = 8,
		})
		point.Rotation = 45
		Sticker.stroke(point, 2)
	end
	local band = Sticker.frame(root, {
		name = "Band",
		size = UDim2.fromOffset(30, 11),
		position = UDim2.fromOffset(2, 11),
		color = GOLD,
		z = 9,
	})
	Sticker.corner(band, 3)
	Sticker.stroke(band, 2)
	for index, color in { UI.tomato, UI.sky, UI.tomato } do
		local jewel = Sticker.frame(band, {
			name = "Jewel" .. index,
			size = UDim2.fromOffset(5, 5),
			position = UDim2.new(index * 0.25, 0, 0.5, 0),
			anchor = Vector2.new(0.5, 0.5),
			color = color,
			z = 10,
		})
		Sticker.corner(jewel, 3)
	end
	return root
end

local function partyIcon(parent: Instance, index: number): Row
	local root = Sticker.frame(parent, {
		name = "Chef" .. index,
		size = UDim2.fromOffset(62, 92),
		order = index,
		z = 3,
		visible = false,
	})
	-- a disc in the chef's colour; their picture sits on it once it loads
	local ring = Sticker.frame(root, {
		name = "Ring",
		size = UDim2.fromOffset(52, 52),
		position = UDim2.new(0.5, 0, 0, 20),
		anchor = Vector2.new(0.5, 0),
		color = UI.sun,
		z = 4,
	})
	Sticker.corner(ring, 26)
	Sticker.stroke(ring, 3)
	Sticker.icon(ring, "chef_hat", {
		name = "Blank",
		size = UDim2.fromOffset(30, 30),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		z = 5,
	})
	local face = Instance.new("ImageLabel")
	face.Name = "Picture"
	face.Size = UDim2.fromScale(1, 1)
	face.BackgroundTransparency = 1
	face.BorderSizePixel = 0
	face.ZIndex = 6
	Sticker.corner(face, 26)
	face.Parent = ring

	local name = Sticker.text(root, {
		name = "Name",
		text = "",
		size = UDim2.new(1, 0, 0, 16),
		position = UDim2.fromOffset(0, 75),
		textSize = 12,
		z = 4,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	-- a VIP's star sits on the corner of their picture
	local vip = Sticker.icon(root, "star_full", {
		name = "Vip",
		size = UDim2.fromOffset(20, 20),
		position = UDim2.new(1, -1, 0, 54),
		anchor = Vector2.new(1, 0),
		z = 9,
		visible = false,
	})
	return {
		root = root,
		ring = ring,
		picture = face,
		name = name,
		crown = crown(root),
		vip = vip,
		shows = 0,
	}
end

local function showTab(view: View, group: number)
	view.tab = group
	for index, tab in view.tabs do
		local on = index == group
		tab.page.Visible = on
		tab.button.setColor(if on then tab.color else UI.paperShade)
		tab.button.root:SetAttribute("On", on)
	end
	local info = Levels.groups[group]
	view.tagline.Text = if info then info.tagline else ""
end

local function showDetail(detail: Detail, level: any)
	if detail.shows == level.id then
		return
	end
	detail.shows = level.id
	showPreview(detail.picture, level)
	local dangers = Hazards.names(level)
	detail.twist.Visible = #dangers > 0
	detail.twistName.Text = table.concat(dangers, " + ")
	detail.band.BackgroundColor3 = Palette.theme(level.theme).signature
	detail.name.Text = level.name
	for index, flame in detail.flames do
		flame.ImageTransparency = if index > level.difficulty then 0.78 else 0
		flame.Visible = index <= math.max(3, level.difficulty)
	end
	detail.difficulty.Text = Levels.difficultyName(level)
	for _, child in detail.menu:GetChildren() do
		if child:IsA("ImageLabel") then
			child:Destroy()
		end
	end
	for index, recipeId in level.recipes do
		local recipe = Recipes.get(recipeId)
		if recipe and index <= 5 then
			Sticker.icon(
				detail.menu,
				recipe.icon,
				{ name = recipeId, size = UDim2.fromOffset(24, 24), order = index, z = 4 }
			)
		end
	end
end

local function buildDetail(face: Frame): Detail
	local image = picture(face, "Preview", 12)
	image.Size = UDim2.fromOffset(DETAIL_WIDTH, 96)
	image.Position = UDim2.fromOffset(DETAIL_X, 42)

	local tag = Sticker.frame(image, {
		name = "Twist",
		size = UDim2.fromOffset(0, 24),
		position = UDim2.fromOffset(6, 6),
		color = UI.sky,
		z = 5,
		visible = false,
	})
	tag.AutomaticSize = Enum.AutomaticSize.X
	Sticker.corner(tag, 9)
	Sticker.stroke(tag, 2)
	Sticker.pad(tag, 5, 0, 9, 0)
	Sticker.list(
		tag,
		Enum.FillDirection.Horizontal,
		4,
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	)
	Sticker.icon(
		tag,
		"sparkle",
		{ name = "Icon", size = UDim2.fromOffset(16, 16), order = 1, z = 6 }
	)
	local twistName = Sticker.text(tag, {
		name = "Name",
		text = "",
		size = UDim2.fromOffset(0, 24),
		textSize = 14,
		font = Sticker.TITLE,
		order = 2,
		z = 6,
	})
	twistName.AutomaticSize = Enum.AutomaticSize.X

	local band = Sticker.frame(face, {
		name = "Band",
		size = UDim2.fromOffset(DETAIL_WIDTH, 30),
		position = UDim2.fromOffset(DETAIL_X, 143),
		color = UI.sun,
		z = 4,
	})
	Sticker.corner(band, 10)
	Sticker.stroke(band, 2)
	local name = Sticker.text(band, {
		name = "Name",
		text = "",
		size = UDim2.new(1, -12, 1, 0),
		position = UDim2.fromOffset(8, 0),
		textSize = 18,
		textColor = UI.white,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		outline = 2.5,
		z = 5,
	})

	local flames: { ImageLabel } = {}
	for index = 1, 4 do
		flames[index] = Sticker.icon(face, "flame", {
			name = "Flame" .. index,
			size = UDim2.fromOffset(22, 22),
			position = UDim2.fromOffset(DETAIL_X + 2 + (index - 1) * 18, 178),
			z = 4,
		})
	end
	local difficulty = Sticker.text(face, {
		name = "Difficulty",
		text = "",
		size = UDim2.fromOffset(80, 22),
		position = UDim2.fromOffset(DETAIL_X + 82, 178),
		textSize = 16,
		font = Sticker.TITLE,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	-- what's on the menu
	local menu = Sticker.frame(face, {
		name = "Menu",
		size = UDim2.fromOffset(140, 24),
		position = UDim2.fromOffset(DETAIL_X + DETAIL_WIDTH, 177),
		anchor = Vector2.new(1, 0),
		z = 4,
	})
	Sticker.list(
		menu,
		Enum.FillDirection.Horizontal,
		2,
		Enum.HorizontalAlignment.Right,
		Enum.VerticalAlignment.Center
	)

	local stars: { ImageLabel } = {}
	for index = 1, 3 do
		stars[index] = Sticker.icon(face, "star_empty", {
			name = "BestStar" .. index,
			size = UDim2.fromOffset(22, 22),
			position = UDim2.fromOffset(DETAIL_X + 2 + (index - 1) * 22, 202),
			z = 4,
		})
	end
	local bonus = Sticker.text(face, {
		name = "BestBonus",
		text = "",
		size = UDim2.fromOffset(26, 22),
		position = UDim2.fromOffset(DETAIL_X + 68, 202),
		textSize = 18,
		font = Sticker.TITLE,
		textColor = Color3.fromRGB(238, 82, 72),
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	local best = Sticker.text(face, {
		name = "Best",
		text = "",
		size = UDim2.fromOffset(200, 22),
		position = UDim2.fromOffset(DETAIL_X + 94, 202),
		textSize = 15,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})

	return {
		picture = image,
		twist = tag,
		twistName = twistName,
		band = band,
		name = name,
		flames = flames,
		difficulty = difficulty,
		menu = menu,
		stars = stars,
		bonus = bonus,
		best = best,
		shows = "",
	}
end

function LobbyView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Lobby")
	root.Visible = false

	local panel, face = Sticker.card(root, {
		name = "Panel",
		size = UDim2.fromOffset(LobbyView.WIDTH, LobbyView.HEIGHT),
		position = UDim2.new(0.5, 0, 1, -12),
		anchor = Vector2.new(0.5, 1),
		radius = 22,
		depth = 7,
	})

	-- the kitchens: a tab per group, each a list of its six
	local view: View
	local tabs: { Tab } = {}
	local cards: { [string]: Card } = {}
	-- (tabs carry the groups' short names and share the row by how long those are)
	local count = math.max(1, #Levels.groups)
	local letters = 0
	for _, group in Levels.groups do
		letters += #group.tab
	end
	local perLetter = (LIST_WIDTH - (count - 1) * TAB_GAP - count * TAB_PAD) / math.max(1, letters)
	local tabX = LIST_X
	for index, group in Levels.groups do
		local tabWidth = math.floor(TAB_PAD + #group.tab * perLetter)
		local button = Sticker.button(face, {
			name = "Group" .. index,
			size = UDim2.fromOffset(tabWidth, 30),
			position = UDim2.fromOffset(tabX, 8),
			color = UI.paperShade,
			text = group.tab,
			textSize = 13,
			radius = 10,
			depth = 4,
			stroke = 2,
			z = 4,
			onActivated = function()
				showTab(view, index)
			end,
		})
		local kitchens = Levels.inGroup(index)
		local page = Instance.new("ScrollingFrame")
		page.Name = "Levels" .. index
		page.Size = UDim2.fromOffset(LIST_WIDTH, 6 * (ROW_HEIGHT + ROW_GAP) + 4)
		page.Position = UDim2.fromOffset(LIST_X, 62)
		page.BackgroundTransparency = 1
		page.BorderSizePixel = 0
		page.ScrollingDirection = Enum.ScrollingDirection.Y
		page.ScrollBarThickness = 5
		page.ScrollBarImageColor3 = UI.ink
		page.ScrollBarImageTransparency = 0.35
		page.CanvasSize = UDim2.fromOffset(0, #kitchens * (ROW_HEIGHT + ROW_GAP))
		page.ZIndex = 3
		page.Visible = false
		page.Parent = face
		Sticker.list(page, Enum.FillDirection.Vertical, ROW_GAP)
		for _, level in kitchens do
			cards[level.id] = levelRow(page, level, callbacks)
		end
		tabX += tabWidth + TAB_GAP

		-- a DLC pack: a padlock on the tab's corner, and under its kitchens a way to get it
		local lock: ImageLabel? = nil
		local unlock: Sticker.Button? = nil
		local note: TextLabel? = nil
		local street = Levels.isStreet(index)
		if street and index > 1 then
			-- a street after the first: padlocked until the one before it is cleared
			lock = Sticker.icon(button.root, "lock", {
				name = "Lock",
				size = UDim2.fromOffset(17, 17),
				position = UDim2.new(1, 3, 0, -6),
				anchor = Vector2.new(1, 0),
				z = 6,
				visible = false,
			})
			local before = Levels.groups[index - 1]
			local said = Sticker.text(page, {
				name = "LockedNote",
				text = "Finish every kitchen of " .. before.name .. " to open this street.",
				size = UDim2.new(1, -8, 0, 40),
				textSize = 15,
				font = Sticker.TITLE,
				textColor = UI.inkSoft,
				wrap = true,
				order = 99,
				visible = false,
			})
			note = said
			page.CanvasSize = UDim2.fromOffset(0, #kitchens * (ROW_HEIGHT + ROW_GAP) + 46)
		end
		if group.pack then
			local pack: string = group.pack
			lock = Sticker.icon(button.root, "lock", {
				name = "Lock",
				size = UDim2.fromOffset(17, 17),
				position = UDim2.new(1, 3, 0, -6),
				anchor = Vector2.new(1, 0),
				z = 6,
			})
			local pass = Store.pass(pack)
			local forSale = pass ~= nil and pass.id > 0
			local offer = Sticker.button(page, {
				name = "Unlock",
				size = UDim2.new(1, -8, 0, 42),
				color = group.color,
				icon = "lock",
				iconSize = 22,
				text = if forSale then "Get the " .. group.name else "Coming soon",
				textSize = 17,
				radius = 12,
				depth = 4,
				stroke = 2,
				order = 99,
				onActivated = function()
					callbacks.onUnlock(pack)
				end,
			})
			offer.setEnabled(forSale)
			unlock = offer
			page.CanvasSize = UDim2.fromOffset(0, #kitchens * (ROW_HEIGHT + ROW_GAP) + 46)
		end
		tabs[index] = {
			button = button,
			page = page,
			color = group.color,
			pack = group.pack,
			lock = lock,
			unlock = unlock,
			street = street,
			note = note,
			sealed = nil,
		}
	end
	-- what the group is like, between its tab and its kitchens
	local tagline = Sticker.text(face, {
		name = "Tagline",
		text = "",
		size = UDim2.fromOffset(LIST_WIDTH, 16),
		position = UDim2.fromOffset(LIST_X + 2, 43),
		textSize = 13,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	tagline.TextTruncate = Enum.TextTruncate.AtEnd

	-- the picked kitchen, in full
	local title = Sticker.text(face, {
		name = "Title",
		text = "Pick a kitchen",
		size = UDim2.fromOffset(DETAIL_WIDTH, 30),
		position = UDim2.fromOffset(DETAIL_X, 7),
		textSize = 22,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local detail = buildDetail(face)
	-- how the round is scaled for this party, and the picked kitchen's twist
	local sub = Sticker.text(face, {
		name = "Sub",
		text = "",
		size = UDim2.fromOffset(DETAIL_WIDTH, 62),
		position = UDim2.fromOffset(DETAIL_X, 226),
		textSize = 13,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		wrap = true,
		z = 3,
	})
	sub.TextYAlignment = Enum.TextYAlignment.Top
	sub.TextTruncate = Enum.TextTruncate.AtEnd

	-- the party, leader first
	Sticker.text(face, {
		name = "PartyTitle",
		text = "Your party",
		size = UDim2.fromOffset(120, 30),
		position = UDim2.fromOffset(PARTY_X, 7),
		textSize = 20,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local leave = Sticker.confirmButton(face, {
		name = "Leave",
		size = UDim2.fromOffset(86, 30),
		position = UDim2.fromOffset(PARTY_X + PARTY_WIDTH, 8),
		anchor = Vector2.new(1, 0),
		color = UI.paperShade,
		text = "Leave",
		ask = "Sure?",
		textSize = 16,
		radius = 10,
		depth = 4,
		stroke = 2,
		onConfirmed = callbacks.onLeave,
	})
	local list = Sticker.frame(face, {
		name = "Party",
		size = UDim2.fromOffset(PARTY_WIDTH, 92),
		position = UDim2.fromOffset(PARTY_X, 36),
		z = 3,
	})
	Sticker.list(list, Enum.FillDirection.Horizontal, 3)
	local rows: { Row } = {}
	for index = 1, MAX_CHEFS do
		rows[index] = partyIcon(list, index)
	end

	-- boosts: one switch each. Any chef can put theirs into the next round.
	Sticker.text(face, {
		name = "BoostsTitle",
		text = "Boosts for the next round",
		size = UDim2.fromOffset(PARTY_WIDTH, 16),
		position = UDim2.fromOffset(PARTY_X, 131),
		textSize = 13,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local tray: { [string]: Sticker.Button } = {}
	local step = (PARTY_WIDTH + 8) / math.max(1, #Store.boosts)
	for index, boost in Store.boosts do
		tray[boost.id] = Sticker.button(face, {
			name = "Boost_" .. boost.id,
			size = UDim2.fromOffset(step - 8, 33),
			position = UDim2.fromOffset(PARTY_X + (index - 1) * step, 150),
			color = UI.paperShade,
			icon = boost.icon,
			iconSize = 20,
			text = "+",
			textSize = 16,
			radius = 10,
			depth = 4,
			stroke = 2,
			z = 4,
			onActivated = function()
				callbacks.onBoost(boost.id)
			end,
		})
	end

	local start = Sticker.button(face, {
		name = "Start",
		size = UDim2.fromOffset(PARTY_WIDTH, 78),
		position = UDim2.fromOffset(PARTY_X, 200),
		color = UI.mint,
		text = "Start!",
		textSize = 32,
		radius = 18,
		depth = 8,
		onActivated = callbacks.onStart,
	})
	local status = Sticker.text(face, {
		name = "Status",
		text = "",
		size = UDim2.fromOffset(PARTY_WIDTH, 78),
		position = UDim2.fromOffset(PARTY_X, 198),
		textSize = 17,
		textColor = UI.inkSoft,
		wrap = true,
		z = 3,
		visible = false,
	})

	view = {
		root = root,
		scale = scale,
		panel = panel,
		title = title,
		sub = sub,
		tagline = tagline,
		cards = cards,
		tabs = tabs,
		tab = 1,
		followed = "",
		detail = detail,
		rows = rows,
		tray = tray,
		start = start,
		status = status,
		leave = leave,
		shown = false,
		built = os.clock(),
		sound = function(name: string)
			if callbacks.onSound then
				callbacks.onSound(name)
			end
		end,
	}
	showTab(view, 1)
	return view
end

-- Lists the kitchens of group `group` (as a tap on its tab does).
function LobbyView.showTab(view: View, group: number)
	showTab(view, group)
end

-- A street has just been opened: its padlock shakes, cracks and bursts apart, and the tab
-- jumps to say so. About a second and a half, start to finish.
function LobbyView.breakLock(view: View, group: number)
	local tab = view.tabs[group]
	local lock = tab and tab.lock
	if not tab or not lock then
		return
	end
	local root = tab.button.root
	lock.Visible = true
	lock.Rotation = 0
	view.sound("lock_rattle")
	task.spawn(function()
		-- 1. it rattles, harder and harder
		local started = os.clock()
		while os.clock() - started < 0.55 do
			local age = os.clock() - started
			lock.Rotation = math.sin(age * 60) * (6 + 22 * age)
			task.wait()
		end
		lock.Rotation = 0
		-- 2. it cracks: a white flash and a jolt
		view.sound("lock_crack")
		Sticker.pop(lock, 1.45)
		local flash = Instance.new("Frame")
		flash.Name = "Flash"
		flash.AnchorPoint = Vector2.new(0.5, 0.5)
		flash.Position = UDim2.new(1, -5, 0, 2)
		flash.Size = UDim2.fromOffset(8, 8)
		flash.BackgroundColor3 = UI.white
		flash.BackgroundTransparency = 0.1
		flash.ZIndex = 7
		Sticker.corner(flash, 99)
		flash.Parent = root
		Sticker.tween(
			flash,
			Sticker.SMOOTH,
			{ Size = UDim2.fromOffset(54, 54), BackgroundTransparency = 1 }
		)
		task.wait(0.28)
		-- 3. it bursts: two halves fly apart, sparks scatter
		view.sound("lock_break")
		lock.Visible = false
		local size = Assets.atlasCell
		for side = -1, 1, 2 do
			local half = lock:Clone()
			half.Name = "LockHalf"
			half.Visible = true
			half.ImageTransparency = 0
			half.Size = UDim2.fromOffset(8.5, 17)
			half.ImageRectSize = Vector2.new(size / 2, size)
			if side > 0 then
				half.ImageRectOffset = lock.ImageRectOffset + Vector2.new(size / 2, 0)
				half.Position = UDim2.new(1, 3, 0, -6)
			else
				half.Position = UDim2.new(1, 3 - 8.5, 0, -6)
			end
			half.ZIndex = 8
			half.Parent = root
			Sticker.tween(
				half,
				TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{
					Position = half.Position + UDim2.fromOffset(side * 26, 30),
					Rotation = side * 160,
					ImageTransparency = 1,
				}
			)
			task.delay(0.75, function()
				half:Destroy()
			end)
		end
		for i = 1, 8 do
			local angle = i / 8 * math.pi * 2
			local spark = Sticker.icon(root, "star_full", {
				name = "Spark",
				size = UDim2.fromOffset(10, 10),
				position = UDim2.new(1, -5, 0, 2),
				anchor = Vector2.new(0.5, 0.5),
				z = 8,
			})
			Sticker.tween(
				spark,
				TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{
					Position = UDim2.new(1, -5 + math.cos(angle) * 34, 0, 2 + math.sin(angle) * 34),
					Rotation = 180,
					ImageTransparency = 1,
				}
			)
			task.delay(0.6, function()
				spark:Destroy()
			end)
		end
		task.wait(0.15)
		-- 4. the tab jumps, and a fanfare
		view.sound("unlock")
		Sticker.pop(root, 1.25)
		flash:Destroy()
	end)
end

function LobbyView.update(view: View, model: Model)
	-- (while the party is still arriving the list is empty: that is one chef, not none)
	local chefs = math.max(1, #model.party)
	for levelId, card in view.cards do
		local best = model.best[levelId]
		local earned = if best then best.stars else 0
		for index, star in card.stars do
			Sticker.setIcon(star, if index <= earned then "star_full" else "star_empty")
		end
		card.bonus.Text = if earned > 3 then "+" .. (earned - 3) else ""

		-- team kitchens are not shown to a party too small to run them
		card.button.root.Visible = chefs >= Levels.minChefs(card.level)

		-- a pack's kitchens wear a padlock until somebody in the party owns the pack
		local needs = card.pack
		local locked = needs ~= nil and model.packs[needs] ~= true
		-- a kitchen not earned yet keeps itself to itself: no name, no twist, no picture
		local secret = model.open ~= nil and model.open[levelId] ~= true
		if secret ~= (card.secret == true) then
			card.secret = secret
			card.name.Text = if secret then "? ? ?" else card.level.name
			card.name.TextColor3 = if secret then UI.inkSoft else UI.ink
			card.name.Size = UDim2.fromOffset(156, if secret or not card.twist then 28 else 17)
			if card.twist then
				card.twist.Visible = not secret
			end
			for _, flame in card.flames do
				flame.Visible = not secret
			end
			if secret then
				card.thumb.Image = ""
				card.thumb.BackgroundColor3 = UI.paperShade
			else
				showPreview(card.thumb, card.level)
			end
		end
		locked = locked or secret
		card.button.root:SetAttribute("Secret", secret)
		card.lock.Visible = locked
		for _, star in card.stars do
			star.Visible = not locked
		end
		card.button.root:SetAttribute("Locked", locked)

		local picked = model.selected == levelId
		if picked and not card.check.Visible then
			Sticker.pop(card.check, 1.6)
		end
		card.check.Visible = picked
		card.button.setColor(
			if picked then UI.white elseif locked then UI.paperShade else UI.paper,
			if picked then UI.mintDark else UI.ink
		)
	end
	for group, tab in view.tabs do
		local needs = tab.pack
		local owned = needs == nil or model.packs[needs] == true
		if tab.street then
			-- a street opens once its first kitchen has been earned
			local first = Levels.inGroup(group)[1]
			local sealed = model.open ~= nil and first ~= nil and model.open[first.id] ~= true
			owned = not sealed
			if tab.note then
				tab.note.Visible = sealed
			end
			-- Just opened by the kitchen this party played (not by a save arriving as a
			-- chef joins): the padlock breaks, as soon as the picker is on screen.
			local picked = Levels.get(model.selected)
			local earned = tab.sealed == true
				and not sealed
				and picked ~= nil
				and picked.group == group - 1
				and os.clock() - view.built > 8
			if earned then
				tab.breaking = true
			elseif sealed then
				tab.breaking = false
			end
			if tab.breaking and view.shown then
				tab.breaking = false
				LobbyView.breakLock(view, group)
			elseif tab.lock and not tab.breaking then
				tab.lock.Visible = sealed
			end
			tab.sealed = sealed
		elseif tab.lock then
			tab.lock.Visible = not owned
		end
		if tab.unlock then
			tab.unlock.root.Visible = not owned
		end
		tab.button.root:SetAttribute("Locked", not owned)
		-- (a group none of whose kitchens is shown loses its tab too)
		local shown = false
		for _, level in Levels.inGroup(group) do
			shown = shown or chefs >= Levels.minChefs(level)
		end
		tab.button.root.Visible = shown
		if not shown and view.tab == group then
			-- (the party shrank while this tab was open: back to the picked kitchen's)
			local picked = Levels.get(model.selected)
			showTab(view, if picked and picked.group ~= group then picked.group else 1)
		end
	end

	view.title.Text = if model.leading
		then "Pick a kitchen"
		elseif model.gathering then "Getting the party together"
		else model.leaderName .. " is picking the kitchen"
	view.sub.Text = if model.twist ~= "" then model.note .. "\n" .. model.twist else model.note

	-- the picked kitchen in full, and its group's list in view, whoever picked it and however
	local level = Levels.get(model.selected)
	if level then
		showDetail(view.detail, level)
		local best = model.best[level.id]
		local earned = if best then best.stars else 0
		for index, star in view.detail.stars do
			Sticker.setIcon(star, if index <= earned then "star_full" else "star_empty")
		end
		view.detail.bonus.Text = if earned > 3 then "+" .. (earned - 3) else ""
		view.detail.best.Text = if best and best.score > 0
			then "Best " .. best.score
			else "Not played yet"
		if view.followed ~= level.id then
			view.followed = level.id
			showTab(view, level.group)
		end
	end

	for index, row in view.rows do
		local member = model.party[index]
		row.root.Visible = member ~= nil
		if member then
			row.ring.BackgroundColor3 = member.color
			row.name.Text = if member.me then member.name .. " (you)" else member.name
			row.name.TextColor3 = if member.me then UI.ink else UI.inkSoft
			if member.leader and not row.crown.Visible then
				Sticker.pop(row.crown, 1.5)
			end
			row.crown.Visible = member.leader
			row.vip.Visible = member.vip
			if row.shows ~= member.userId then
				row.shows = member.userId
				row.picture.Image = if member.userId > 0
					then string.format(
						"rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150",
						member.userId
					)
					else ""
			end
		end
	end

	-- "+" opens the shop, a count means tap to switch on, ON means it goes into the round
	for _, boost in Store.boosts do
		local switch = view.tray[boost.id]
		local have = model.boosts[boost.id] or 0
		local on = model.armed[boost.id] == true and have > 0
		switch.setText(if on then "ON" elseif have > 0 then "x" .. have else "+")
		switch.setColor(if on then boost.color elseif have > 0 then UI.white else UI.paperShade)
		switch.root:SetAttribute("On", on)
	end

	view.start.root.Visible = model.leading
	view.status.Visible = not model.leading
	view.status.Text = if model.gathering
		then "Waiting for your party to arrive"
		else "Waiting for " .. model.leaderName .. " to start"
end

-- Slides the panel in from below, or back out.
function LobbyView.setShown(view: View, shown: boolean)
	if view.shown == shown then
		return
	end
	view.shown = shown
	if shown then
		-- a street opened while the picker was away: break its padlock once it has slid in
		for group, tab in view.tabs do
			if tab.breaking then
				tab.breaking = false
				task.delay(0.45, function()
					LobbyView.breakLock(view, group)
				end)
			end
		end
		view.root.Visible = true
		view.panel.Position = UDim2.new(0.5, 0, 1, LobbyView.HEIGHT + 40)
		Sticker.tween(view.panel, Sticker.POP, { Position = UDim2.new(0.5, 0, 1, -12) })
	else
		Sticker.tween(
			view.panel,
			Sticker.SMOOTH,
			{ Position = UDim2.new(0.5, 0, 1, LobbyView.HEIGHT + 40) }
		)
		task.delay(0.32, function()
			if not view.shown then
				view.root.Visible = false
			end
		end)
	end
end

return LobbyView

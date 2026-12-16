--!strict
-- The Shop window: five pages behind tabs. Hats (the hat shop: buy with coins, wear),
-- Perks (the perk spinner and the perks to equip - drawn by UI/BuffsView), Daily (a
-- seven-day run of coin rewards), Group (join the group, press Verify) and How to play
-- (reopens the tutorial). Pure UI: what is owned, what day it is and what
-- the server last said are handed in, and every press goes out through a callback.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Palette = require(Shared.Palette)
local Perks = require(Shared.Perks)
local BuffsView = require(script.Parent.BuffsView)
local Sticker = require(script.Parent.Sticker)

local PerksView = {}

local UI = Palette.ui

PerksView.WIDTH = 900
PerksView.HEIGHT = 566

local PAGE_WIDTH = 860
local TABS = { "Hats", "Perks", "Daily", "Group", "Help" }
local TAB_TITLES: { [string]: string } = {
	Hats = "Hats",
	Perks = "Perks",
	Daily = "Daily",
	Group = "Group",
	Help = "How to play",
}
local TAB_WIDTHS: { [string]: number } =
	{ Hats = 84, Perks = 88, Daily = 84, Group = 88, Help = 136 }

export type Tab = "Hats" | "Perks" | "Daily" | "Group" | "Help"

export type HatCard = { buy: Sticker.Button, root: Frame, face: Frame, tag: TextLabel }
export type DayTile = { root: Frame, face: Frame, state: TextLabel, check: ImageLabel }

export type View = {
	root: Frame,
	scale: UIScale,
	dim: TextButton,
	panel: Frame,
	panelScale: UIScale,
	balance: TextLabel,
	tabs: { [string]: Sticker.Button },
	dots: { [string]: Frame },
	pages: { [string]: Frame },
	hats: { [string]: HatCard },
	buffs: BuffsView.View, -- the Perks page
	days: { DayTile },
	streak: TextLabel,
	claim: Sticker.Button,
	nextIn: TextLabel,
	join: Sticker.Button,
	verify: Sticker.Button,
	groupStatus: TextLabel,
	tutorial: Sticker.Button,
	tutorialNote: TextLabel,
	toast: Frame,
	toastText: TextLabel,
	toastToken: number,
	tab: Tab,
	open: boolean,
}

export type Callbacks = {
	onClose: () -> (),
	onBuyHat: (hatId: string) -> (),
	onWearHat: (hatId: string) -> (),
	onClaimDaily: () -> (),
	onJoinGroup: () -> (),
	onVerifyGroup: () -> (),
	onTutorial: () -> (),
	onSpin: (free: boolean) -> (),
	onBuySpins: () -> (),
	onEquipPerk: (buffId: string, on: boolean) -> (),
}

export type Model = {
	ready: boolean, -- the server has seen this player's stored wallet
	coins: number,
	owned: { [string]: boolean }, -- hat id -> bought
	hat: string, -- hat id being worn
	today: number, -- UTC day number, by the server's clock
	dailyDay: number, -- UTC day of the last claim (0 = never)
	dailyStreak: number, -- the run that claim made
	untilTomorrow: number, -- seconds to the next UTC day
	flags: { [string]: boolean },
	pending: string?, -- what is on its way to the server: "hat:<id>" | "daily" | "group"
	groupStatus: string, -- the last thing said about the group ("" = nothing yet)
	groupGood: boolean,
	perksOwned: { [string]: boolean }, -- gameplay perk id -> won on the spinner
	perksOn: { string }, -- gameplay perk ids equipped
	freeSpin: boolean, -- today's free spin has not been used
	paidSpins: boolean, -- the server lets this player buy spins with coins
	bought: number, -- perk spins bought with Robux, not used yet
	spinPrice: number?, -- Robux for the spin pack (nil: not on sale)
	-- hats that come with a game pass, by hat id: its Robux price (nil: not on sale) and,
	-- for a limited one, how many have been sold everywhere (nil: not known yet)
	passHats: { [string]: { price: number?, sold: number?, soldOut: boolean } },
}

-- 12500 -> "12,500"
function PerksView.comma(value: number): string
	local text = tostring(math.floor(value))
	local out = ""
	while #text > 3 do
		out = "," .. string.sub(text, -3) .. out
		text = string.sub(text, 1, -4)
	end
	return text .. out
end

-- Hat pictures --------------------------------------------------------------------------
-- Drawn from rounded rectangles on a square canvas, in fractions of its size, so the same
-- drawing works at any size.

local function blob(
	parent: Instance,
	name: string,
	x: number,
	y: number,
	width: number,
	height: number,
	color: Color3,
	round: number,
	z: number,
	turn: number?
): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(x, y)
	frame.Size = UDim2.fromScale(width, height)
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.Rotation = turn or 0
	frame.ZIndex = z
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(round, 0)
	corner.Parent = frame
	Sticker.stroke(frame, 2)
	frame.Parent = parent
	return frame
end

local function spot(parent: Instance, icon: string, x: number, y: number, size: number, z: number)
	Sticker.icon(parent, icon, {
		name = "Fx_" .. icon,
		size = UDim2.fromScale(size, size),
		position = UDim2.fromScale(x, y),
		anchor = Vector2.new(0.5, 0.5),
		z = z,
	})
end

local SHAPES: { [string]: (canvas: Frame, hat: Perks.Hat, z: number) -> () } = {
	toque = function(canvas, hat, z)
		blob(canvas, "Puff", 0.5, 0.42, 0.74, 0.5, hat.color, 0.5, z)
		blob(canvas, "Band", 0.5, 0.72, 0.5, 0.26, hat.color, 0.12, z + 1)
	end,
	beret = function(canvas, hat, z)
		blob(canvas, "Stalk", 0.57, 0.36, 0.08, 0.14, hat.accent, 0.5, z)
		blob(canvas, "Disc", 0.5, 0.56, 0.84, 0.36, hat.color, 0.5, z + 1, -8)
	end,
	cap = function(canvas, hat, z)
		blob(canvas, "Cap", 0.5, 0.52, 0.8, 0.46, hat.color, 0.22, z)
		blob(canvas, "Stripe", 0.5, 0.65, 0.8, 0.13, hat.accent, 0.2, z + 1)
	end,
	pot = function(canvas, hat, z)
		blob(canvas, "Handles", 0.5, 0.72, 0.96, 0.1, hat.color:Lerp(UI.ink, 0.25), 0.5, z)
		blob(canvas, "Pot", 0.5, 0.56, 0.68, 0.46, hat.color, 0.14, z + 1)
		blob(canvas, "Knob", 0.5, 0.28, 0.16, 0.12, hat.accent, 0.5, z)
	end,
	tophat = function(canvas, hat, z)
		blob(canvas, "Crown", 0.5, 0.46, 0.48, 0.58, hat.color, 0.1, z)
		blob(canvas, "Band", 0.5, 0.64, 0.48, 0.1, hat.accent, 0, z + 1)
		blob(canvas, "Brim", 0.5, 0.77, 0.88, 0.12, hat.color, 0.5, z + 2)
	end,
	crown = function(canvas, hat, z)
		for index, x in { 0.28, 0.5, 0.72 } do
			blob(canvas, "Point" .. index, x, 0.44, 0.2, 0.2, hat.color, 0.12, z, 45)
		end
		blob(canvas, "Base", 0.5, 0.63, 0.72, 0.3, hat.color, 0.1, z + 1)
		for index, x in { 0.3, 0.5, 0.7 } do
			blob(canvas, "Jewel" .. index, x, 0.63, 0.1, 0.1, hat.accent, 0.5, z + 2)
		end
	end,
}

-- What a hat's effect looks like in a picture: more going on the rarer it is.
local EFFECTS: { [string]: (canvas: Frame, hat: Perks.Hat, z: number) -> () } = {
	none = function() end,
	sparkle = function(canvas, _, z)
		spot(canvas, "sparkle", 0.16, 0.24, 0.22, z + 4)
		spot(canvas, "sparkle", 0.86, 0.4, 0.16, z + 4)
	end,
	glow = function(canvas, hat, z)
		local halo = blob(canvas, "Halo", 0.5, 0.5, 0.98, 0.98, hat.accent, 0.5, z - 1)
		halo.BackgroundTransparency = 0.5
		local stroke = halo:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke:Destroy()
		end
		spot(canvas, "sparkle", 0.16, 0.2, 0.22, z + 4)
		spot(canvas, "sparkle", 0.86, 0.3, 0.18, z + 4)
		spot(canvas, "sparkle", 0.8, 0.86, 0.14, z + 4)
	end,
	flames = function(canvas, _, z)
		spot(canvas, "flame", 0.3, 0.2, 0.34, z - 1)
		spot(canvas, "flame", 0.5, 0.12, 0.42, z - 1)
		spot(canvas, "flame", 0.7, 0.2, 0.34, z - 1)
		spot(canvas, "sparkle", 0.12, 0.6, 0.16, z + 4)
		spot(canvas, "sparkle", 0.9, 0.56, 0.16, z + 4)
	end,
	rainbow = function(canvas, _, z)
		local stripes = {
			Color3.fromRGB(255, 96, 96),
			Color3.fromRGB(255, 220, 72),
			Color3.fromRGB(88, 220, 110),
			Color3.fromRGB(92, 172, 255),
		}
		for index, color in stripes do
			local stripe = blob(
				canvas,
				"Stripe" .. index,
				0.5,
				0.2 + index * 0.085,
				0.6,
				0.06,
				color,
				0.5,
				z + 1
			)
			local stroke = stripe:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke:Destroy()
			end
		end
		spot(canvas, "sparkle", 0.14, 0.2, 0.24, z + 4)
		spot(canvas, "sparkle", 0.88, 0.26, 0.2, z + 4)
		spot(canvas, "sparkle", 0.84, 0.84, 0.16, z + 4)
		spot(canvas, "sparkle", 0.14, 0.8, 0.14, z + 4)
	end,
	stars = function(canvas, _, z)
		spot(canvas, "star_full", 0.14, 0.3, 0.24, z + 4)
		spot(canvas, "star_full", 0.5, 0.14, 0.2, z + 4)
		spot(canvas, "star_full", 0.86, 0.3, 0.24, z + 4)
		spot(canvas, "sparkle", 0.12, 0.8, 0.16, z + 4)
		spot(canvas, "sparkle", 0.88, 0.8, 0.16, z + 4)
	end,
}
EFFECTS.trail = EFFECTS.glow

-- Draws `hat` into a square canvas of `size` pixels and returns it.
function PerksView.drawHat(parent: Instance, hat: Perks.Hat, size: number, z: number): Frame
	local canvas = Sticker.frame(parent, {
		name = "Hat_" .. hat.id,
		size = UDim2.fromOffset(size, size),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		z = z,
	})
	-- the drawn icon where the sheet has one; shapes built from frames otherwise
	local icon = "hat_" .. hat.id
	if (Assets.icons :: { [string]: any })[icon] then
		Sticker.icon(canvas, icon, { name = "Icon", size = UDim2.fromScale(1, 1), z = z + 2 })
		return canvas
	end
	(SHAPES[hat.shape] or SHAPES.toque)(canvas, hat, z + 2);
	(EFFECTS[hat.effect] or EFFECTS.none)(canvas, hat, z + 2)
	return canvas
end

-- Pages ---------------------------------------------------------------------------------

local function page(parent: Instance, name: string, caption: string): Frame
	local frame = Sticker.frame(parent, {
		name = name,
		size = UDim2.fromOffset(PAGE_WIDTH, 474),
		position = UDim2.fromOffset(20, 70),
		z = 3,
		visible = false,
	})
	Sticker.text(frame, {
		name = "Caption",
		text = caption,
		size = UDim2.new(1, 0, 0, 24),
		textSize = 15,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	return frame
end

local HAT_WIDTH, HAT_HEIGHT, HAT_GAP = 164, 214, 8

local function hatCard(
	parent: Instance,
	hat: Perks.Hat,
	index: number,
	callbacks: Callbacks
): HatCard
	local column = (index - 1) % 5
	local row = math.floor((index - 1) / 5)
	local rarity = Perks.rarityColors[hat.rarity] or UI.paperShade
	local root, face = Sticker.card(parent, {
		name = "Hat_" .. hat.id,
		size = UDim2.fromOffset(HAT_WIDTH, HAT_HEIGHT),
		position = UDim2.fromOffset(column * (HAT_WIDTH + HAT_GAP), 30 + row * (HAT_HEIGHT + 8)),
		color = UI.white,
		radius = 16,
		depth = 5,
		z = 3,
	})
	-- the picture, on a tile tinted by the rarity
	local tile = Sticker.frame(face, {
		name = "Tile",
		size = UDim2.fromOffset(HAT_WIDTH - 16, 86),
		position = UDim2.fromOffset(8, 8),
		color = rarity:Lerp(UI.white, 0.62),
		z = 3,
		clip = true,
	})
	Sticker.corner(tile, 12)
	Sticker.stroke(tile, 2)
	PerksView.drawHat(tile, hat, 80, 3)
	local tag = Sticker.text(face, {
		name = "Rarity",
		text = if hat.limited then "LIMITED" else hat.rarity,
		size = UDim2.fromOffset(if hat.limited then 136 else 92, 20),
		position = UDim2.new(0.5, 0, 0, 86),
		anchor = Vector2.new(0.5, 0),
		textSize = 13,
		textColor = UI.white,
		font = Sticker.TITLE,
		outline = 2,
		z = 8,
	})
	tag.BackgroundTransparency = 0
	tag.BackgroundColor3 = if hat.limited then UI.tomato else rarity
	Sticker.corner(tag, 10)
	local name = Sticker.text(face, {
		name = "Name",
		text = hat.name,
		size = UDim2.fromOffset(HAT_WIDTH - 12, 38),
		position = UDim2.fromOffset(6, 108),
		textSize = 16,
		font = Sticker.TITLE,
		wrap = true,
		z = 3,
	})
	name.LineHeight = 0.9
	local buy = Sticker.button(face, {
		name = "Buy",
		size = UDim2.fromOffset(HAT_WIDTH - 16, 52),
		position = UDim2.fromOffset(8, 150),
		color = UI.mint,
		icon = "coin",
		iconSize = 26,
		text = PerksView.comma(hat.price),
		textSize = 20,
		radius = 13,
		depth = 5,
		z = 4,
	})
	-- (one button, two jobs: what it does follows what it says)
	buy.root.Activated:Connect(function()
		if not buy.root.Active then
			return
		end
		if buy.root:GetAttribute("Does") == "wear" then
			callbacks.onWearHat(hat.id)
		elseif buy.root:GetAttribute("Does") == "buy" then
			callbacks.onBuyHat(hat.id)
		end
	end)
	return { buy = buy, root = root, face = face, tag = tag }
end

local DAY_WIDTH, DAY_GAP = 112, 12

local function dayTile(parent: Instance, index: number, coins: number): DayTile
	local big = index == #Perks.DAILY
	local root, face = Sticker.card(parent, {
		name = "Day" .. index,
		size = UDim2.fromOffset(DAY_WIDTH, 176),
		position = UDim2.fromOffset((index - 1) * (DAY_WIDTH + DAY_GAP) + 2, 44),
		color = UI.white,
		radius = 16,
		depth = 5,
		z = 3,
	})
	Sticker.text(face, {
		name = "Day",
		text = "Day " .. index,
		size = UDim2.new(1, 0, 0, 26),
		position = UDim2.fromOffset(0, 8),
		textSize = 18,
		font = Sticker.TITLE,
		z = 3,
	})
	Sticker.icon(face, "coin", {
		name = "Coin",
		size = UDim2.fromOffset(if big then 62 else 50, if big then 62 else 50),
		position = UDim2.new(0.5, 0, 0, 68),
		anchor = Vector2.new(0.5, 0.5),
		z = 3,
	})
	if big then
		Sticker.icon(face, "sparkle", {
			name = "Sparkle",
			size = UDim2.fromOffset(30, 30),
			position = UDim2.new(1, -8, 0, 34),
			anchor = Vector2.new(1, 0),
			z = 4,
		})
	end
	Sticker.text(face, {
		name = "Coins",
		text = "+" .. coins,
		size = UDim2.new(1, 0, 0, 30),
		position = UDim2.fromOffset(0, 100),
		textSize = 24,
		font = Sticker.TITLE,
		z = 3,
	})
	local state = Sticker.text(face, {
		name = "State",
		text = "",
		size = UDim2.new(1, 0, 0, 22),
		position = UDim2.fromOffset(0, 138),
		textSize = 14,
		textColor = UI.inkSoft,
		z = 3,
	})
	local check = Sticker.icon(face, "check", {
		name = "Check",
		size = UDim2.fromOffset(34, 34),
		position = UDim2.fromOffset(4, 30),
		z = 5,
		visible = false,
	})
	return { root = root, face = face, state = state, check = check }
end

function PerksView.setTab(view: View, tab: Tab)
	view.tab = tab
	for name, frame in view.pages do
		frame.Visible = name == tab
	end
	for name, button in view.tabs do
		button.setColor(if name == tab then UI.sun else UI.paperShade)
	end
end

function PerksView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Perks")

	-- (sized far beyond the screen so the UIScale cannot uncover an edge; a tap beside
	-- the window closes it)
	local dim = Instance.new("TextButton")
	dim.Name = "Dim"
	dim.Text = ""
	dim.AutoButtonColor = false
	dim.Selectable = false
	dim.BorderSizePixel = 0
	dim.Size = UDim2.fromScale(4, 4)
	dim.Position = UDim2.fromScale(0.5, 0.5)
	dim.AnchorPoint = Vector2.new(0.5, 0.5)
	dim.BackgroundColor3 = UI.night
	dim.BackgroundTransparency = 1
	dim.ZIndex = 5
	dim.Visible = false
	dim.Parent = root
	dim.Activated:Connect(callbacks.onClose)

	local panel, face = Sticker.card(root, {
		name = "Panel",
		size = UDim2.fromOffset(PerksView.WIDTH, PerksView.HEIGHT),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		radius = 26,
		depth = 9,
		z = 6,
		visible = false,
	})
	panel.Active = true -- taps on the window stay on the window
	face.Active = true
	local panelScale = Instance.new("UIScale")
	panelScale.Parent = panel

	Sticker.text(face, {
		name = "Title",
		text = "Shop",
		size = UDim2.fromOffset(92, 44),
		position = UDim2.fromOffset(24, 12),
		textSize = 32,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	local view: View
	local tabs: { [string]: Sticker.Button } = {}
	local dots: { [string]: Frame } = {}
	local x = 120
	for _, name in TABS do
		local width = TAB_WIDTHS[name]
		local button = Sticker.button(face, {
			name = "Tab_" .. name,
			size = UDim2.fromOffset(width, 46),
			position = UDim2.fromOffset(x, 12),
			color = UI.paperShade,
			text = TAB_TITLES[name],
			textSize = 17,
			radius = 14,
			depth = 5,
			z = 4,
			onActivated = function()
				PerksView.setTab(view, name :: Tab)
			end,
		})
		-- "something to collect here"
		local dot = Sticker.frame(button.root, {
			name = "News",
			size = UDim2.fromOffset(16, 16),
			position = UDim2.new(1, -2, 0, -4),
			anchor = Vector2.new(1, 0),
			color = UI.tomato,
			z = 6,
			visible = false,
		})
		Sticker.corner(dot, 8)
		Sticker.stroke(dot, 2)
		tabs[name] = button
		dots[name] = dot
		x += width + 6
	end

	local purse = Sticker.frame(face, {
		name = "Balance",
		size = UDim2.fromOffset(176, 42),
		position = UDim2.new(1, -86, 0, 13),
		anchor = Vector2.new(1, 0),
		color = UI.paperShade,
		z = 3,
	})
	Sticker.corner(purse, 21)
	Sticker.stroke(purse, 2)
	Sticker.icon(purse, "coin", {
		name = "Coin",
		size = UDim2.fromOffset(30, 30),
		position = UDim2.fromOffset(7, 6),
		z = 4,
	})
	local balance = Sticker.text(purse, {
		name = "Value",
		text = "0",
		size = UDim2.new(1, -52, 1, 0),
		position = UDim2.fromOffset(42, 0),
		textSize = 22,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})

	Sticker.button(face, {
		name = "Close",
		size = UDim2.fromOffset(48, 48),
		position = UDim2.new(1, -22, 0, 11),
		anchor = Vector2.new(1, 0),
		color = UI.paper,
		icon = "cross",
		iconSize = 30,
		radius = 14,
		depth = 5,
		z = 4,
		onActivated = callbacks.onClose,
	})

	-- Hats ---------------------------------------------------------------------------------
	local hatPage = page(face, "Hats", "")
	local hats: { [string]: HatCard } = {}
	-- limited hats first (they are the news), then the rest cheapest first; more than two
	-- rows scroll
	local order: { Perks.Hat } = {}
	for _, hat in Perks.hats do
		if hat.limited then
			table.insert(order, hat)
		end
	end
	for _, hat in Perks.hats do
		if not hat.limited then
			table.insert(order, hat)
		end
	end
	local rows = math.ceil(#order / 5)
	local hatList = Instance.new("ScrollingFrame")
	hatList.Name = "List"
	hatList.Size = UDim2.new(1, 0, 1, 0)
	hatList.BackgroundTransparency = 1
	hatList.BorderSizePixel = 0
	hatList.ScrollingDirection = Enum.ScrollingDirection.Y
	hatList.ScrollBarThickness = 6
	hatList.ScrollBarImageColor3 = UI.ink
	hatList.ScrollBarImageTransparency = 0.35
	hatList.CanvasSize = UDim2.fromOffset(0, 30 + rows * (HAT_HEIGHT + 8) + 4)
	hatList.ZIndex = 3
	hatList.Parent = hatPage
	for index, hat in order do
		hats[hat.id] = hatCard(hatList, hat, index, callbacks)
	end

	-- Perks --------------------------------------------------------------------------------
	local buffPage =
		page(face, "Perks", "Spin to win perks, then equip up to two. They work in every round.")
	local buffs = BuffsView.build(buffPage, {
		onSpin = callbacks.onSpin,
		onBuySpins = callbacks.onBuySpins,
		onEquip = callbacks.onEquipPerk,
	})

	-- Daily --------------------------------------------------------------------------------
	local dailyPage = page(
		face,
		"Daily",
		"Come back every day: each day in a row pays more, and day 7 pays the most."
	)
	local days: { DayTile } = {}
	for index, coins in Perks.DAILY do
		days[index] = dayTile(dailyPage, index, coins)
	end
	local streak = Sticker.text(dailyPage, {
		name = "Streak",
		text = "",
		size = UDim2.new(1, 0, 0, 34),
		position = UDim2.fromOffset(0, 250),
		textSize = 24,
		font = Sticker.TITLE,
		z = 3,
	})
	local claim = Sticker.button(dailyPage, {
		name = "Claim",
		size = UDim2.fromOffset(340, 78),
		position = UDim2.new(0.5, 0, 0, 300),
		anchor = Vector2.new(0.5, 0),
		color = UI.mint,
		icon = "coin",
		iconSize = 36,
		text = "Claim",
		textSize = 30,
		radius = 18,
		depth = 7,
		z = 4,
		onActivated = callbacks.onClaimDaily,
	})
	local nextIn = Sticker.text(dailyPage, {
		name = "Next",
		text = "",
		size = UDim2.new(1, 0, 0, 26),
		position = UDim2.fromOffset(0, 392),
		textSize = 17,
		textColor = UI.inkSoft,
		z = 3,
	})
	Sticker.text(dailyPage, {
		name = "Rule",
		text = "A new day starts at midnight UTC. Miss a day and the run starts again at day 1.",
		size = UDim2.new(1, 0, 0, 22),
		position = UDim2.fromOffset(0, 430),
		textSize = 14,
		textColor = UI.inkSoft,
		z = 3,
	})

	-- Group --------------------------------------------------------------------------------
	local groupPage =
		page(face, "Group", "A thank-you for joining the group. It is paid once per chef.")
	local _, groupFace = Sticker.card(groupPage, {
		name = "Offer",
		size = UDim2.fromOffset(PAGE_WIDTH, 400),
		position = UDim2.fromOffset(0, 40),
		color = UI.white,
		radius = 18,
		depth = 6,
		z = 3,
	})
	local badge = Sticker.frame(groupFace, {
		name = "Tile",
		size = UDim2.fromOffset(150, 150),
		position = UDim2.fromOffset(28, 28),
		color = UI.sun,
		z = 3,
	})
	Sticker.corner(badge, 34)
	Sticker.stroke(badge, 3)
	Sticker.icon(badge, "chef_hat", {
		name = "Icon",
		size = UDim2.fromScale(0.74, 0.74),
		position = UDim2.fromScale(0.5, 0.48),
		anchor = Vector2.new(0.5, 0.5),
		z = 4,
	})
	Sticker.text(groupFace, {
		name = "Title",
		text = "Join the group and like the game!",
		size = UDim2.fromOffset(620, 40),
		position = UDim2.fromOffset(204, 26),
		textSize = 30,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	Sticker.text(groupFace, {
		name = "Text",
		text = "1. Press Join group (or join from the game's page).\n"
			.. "2. Give the game a thumbs up - it really helps.\n"
			.. "3. Press Verify to collect your coins.",
		size = UDim2.fromOffset(620, 84),
		position = UDim2.fromOffset(204, 72),
		textSize = 18,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 3,
	})
	local prize = Sticker.frame(groupFace, {
		name = "Reward",
		size = UDim2.fromOffset(190, 50),
		position = UDim2.fromOffset(204, 160),
		color = UI.paperShade,
		z = 3,
	})
	Sticker.corner(prize, 25)
	Sticker.stroke(prize, 2)
	Sticker.icon(prize, "coin", {
		name = "Coin",
		size = UDim2.fromOffset(38, 38),
		position = UDim2.fromOffset(8, 6),
		z = 4,
	})
	Sticker.text(prize, {
		name = "Value",
		text = "+" .. PerksView.comma(Perks.GROUP_REWARD),
		size = UDim2.new(1, -60, 1, 0),
		position = UDim2.fromOffset(52, 0),
		textSize = 28,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	local join = Sticker.button(groupFace, {
		name = "Join",
		size = UDim2.fromOffset(300, 74),
		position = UDim2.fromOffset(110, 240),
		color = UI.sky,
		text = "Join group",
		textSize = 28,
		radius = 18,
		depth = 7,
		z = 4,
		onActivated = callbacks.onJoinGroup,
	})
	local verify = Sticker.button(groupFace, {
		name = "Verify",
		size = UDim2.fromOffset(300, 74),
		position = UDim2.fromOffset(450, 240),
		color = UI.mint,
		icon = "check",
		iconSize = 34,
		text = "Verify",
		textSize = 28,
		radius = 18,
		depth = 7,
		z = 4,
		onActivated = callbacks.onVerifyGroup,
	})
	local groupStatus = Sticker.text(groupFace, {
		name = "Status",
		text = "",
		size = UDim2.new(1, -40, 0, 32),
		position = UDim2.fromOffset(20, 326),
		textSize = 22,
		textColor = UI.tomatoDark,
		font = Sticker.TITLE,
		z = 3,
	})
	Sticker.text(groupFace, {
		name = "Small",
		text = "Verify checks the group only. A game cannot see who liked it, so that part is on trust.",
		size = UDim2.new(1, -40, 0, 20),
		position = UDim2.fromOffset(20, 364),
		textSize = 13,
		textColor = UI.inkSoft,
		z = 3,
	})

	-- How to play --------------------------------------------------------------------------
	local helpPage = page(face, "Help", "New here, or showing a friend the ropes?")
	local _, helpFace = Sticker.card(helpPage, {
		name = "Offer",
		size = UDim2.fromOffset(PAGE_WIDTH, 400),
		position = UDim2.fromOffset(0, 40),
		color = UI.white,
		radius = 18,
		depth = 6,
		z = 3,
	})
	local strip = Sticker.frame(helpFace, {
		name = "Strip",
		size = UDim2.new(1, 0, 0, 96),
		position = UDim2.fromOffset(0, 30),
		z = 3,
	})
	Sticker.list(
		strip,
		Enum.FillDirection.Horizontal,
		18,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	)
	for index, icon in { "hand", "knife", "pan", "plate_clean", "bell" } do
		local tile = Sticker.frame(strip, {
			name = "Tile" .. index,
			size = UDim2.fromOffset(88, 88),
			color = ({ UI.sky, UI.mint, UI.tomato, UI.paperShade, UI.sun })[index],
			order = index,
			z = 3,
		})
		Sticker.corner(tile, 22)
		Sticker.stroke(tile, 3)
		Sticker.icon(tile, icon, {
			name = "Icon",
			size = UDim2.fromScale(0.72, 0.72),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			z = 4,
		})
	end
	Sticker.text(helpFace, {
		name = "Title",
		text = "How to play",
		size = UDim2.new(1, 0, 0, 40),
		position = UDim2.fromOffset(0, 144),
		textSize = 30,
		font = Sticker.TITLE,
		z = 3,
	})
	Sticker.text(helpFace, {
		name = "Text",
		text = "Eight quick cards: moving, chopping, cooking, serving, washing up, "
			.. "putting out fires, quick chat and queueing with friends.",
		size = UDim2.new(1, -160, 0, 50),
		position = UDim2.fromOffset(80, 186),
		textSize = 18,
		textColor = UI.inkSoft,
		wrap = true,
		z = 3,
	})
	local tutorial = Sticker.button(helpFace, {
		name = "Tutorial",
		size = UDim2.fromOffset(340, 74),
		position = UDim2.new(0.5, 0, 0, 252),
		anchor = Vector2.new(0.5, 0),
		color = UI.sun,
		text = "Show me",
		textSize = 28,
		radius = 18,
		depth = 7,
		z = 4,
		onActivated = callbacks.onTutorial,
	})
	local tutorialNote = Sticker.text(helpFace, {
		name = "Note",
		text = "",
		size = UDim2.new(1, -40, 0, 26),
		position = UDim2.fromOffset(20, 340),
		textSize = 17,
		textColor = UI.inkSoft,
		z = 3,
	})

	-- What the server said last, as a pill that pops up for a few seconds ------------------
	local toast = Sticker.frame(root, {
		name = "Toast",
		size = UDim2.fromOffset(520, 48),
		position = UDim2.new(0.5, 0, 0, 96),
		anchor = Vector2.new(0.5, 0.5),
		color = UI.mintDark,
		z = 20,
		visible = false,
	})
	Sticker.corner(toast, 24)
	Sticker.stroke(toast, 3)
	local toastText = Sticker.text(toast, {
		name = "Text",
		text = "",
		textSize = 22,
		textColor = UI.white,
		font = Sticker.TITLE,
		outline = 2,
		z = 21,
	})

	view = {
		root = root,
		scale = scale,
		dim = dim,
		panel = panel,
		panelScale = panelScale,
		balance = balance,
		tabs = tabs,
		dots = dots,
		pages = {
			Hats = hatPage,
			Perks = buffPage,
			Daily = dailyPage,
			Group = groupPage,
			Help = helpPage,
		},
		hats = hats,
		buffs = buffs,
		days = days,
		streak = streak,
		claim = claim,
		nextIn = nextIn,
		join = join,
		verify = verify,
		groupStatus = groupStatus,
		tutorial = tutorial,
		tutorialNote = tutorialNote,
		toast = toast,
		toastText = toastText,
		toastToken = 0,
		tab = "Hats",
		open = false,
	}
	PerksView.setTab(view, "Hats")
	return view
end

-- "5 h 12 min" / "12 min" / "under a minute"
local function howLong(seconds: number): string
	local minutes = math.floor(math.max(0, seconds) / 60)
	if minutes >= 60 then
		return string.format("%d h %02d min", math.floor(minutes / 60), minutes % 60)
	elseif minutes >= 1 then
		return string.format("%d min", minutes)
	end
	return "under a minute"
end

-- Can today's reward be claimed, and which streak would that claim make?
function PerksView.daily(model: Model): (boolean, number)
	if model.dailyDay >= model.today then
		return false, math.max(1, model.dailyStreak)
	end
	return true, if model.dailyDay == model.today - 1 then model.dailyStreak + 1 else 1
end

function PerksView.update(view: View, model: Model)
	view.balance.Text = PerksView.comma(model.coins)

	-- Hats
	for _, hat in Perks.hats do
		local card = view.hats[hat.id]
		local button = card.buy
		local owned = Perks.free(hat) or model.owned[hat.id] == true
		local wearing = model.hat == hat.id
		local waiting = model.pending == "hat:" .. hat.id
		local icon = button.icon
		if icon then
			icon.Visible = not owned and not waiting
		end
		if waiting then
			button.setText("...")
			button.setEnabled(false)
			button.root:SetAttribute("Does", "")
		elseif wearing then
			button.setText("Wearing")
			button.setColor(UI.paperShade)
			button.setEnabled(false)
			button.root:SetAttribute("Does", "")
		elseif owned then
			button.setText("Wear")
			button.setColor(UI.sun)
			button.setEnabled(model.pending == nil)
			button.root:SetAttribute("Does", "wear")
		elseif hat.pass then
			-- sold for Robux, with its game pass; a limited one says how many have gone
			local offer = model.passHats[hat.id]
			if icon then
				icon.Visible = false
			end
			if offer and offer.soldOut then
				button.setText("SOLD OUT")
				button.setColor(UI.paperShade)
				button.setEnabled(false)
				button.root:SetAttribute("Does", "")
			elseif offer and offer.price then
				button.setText("R$" .. PerksView.comma(offer.price))
				button.setColor(UI.grape)
				button.setEnabled(model.pending == nil)
				button.root:SetAttribute("Does", "buy")
			else
				button.setText("Soon")
				button.setColor(UI.paperShade)
				button.setEnabled(false)
				button.root:SetAttribute("Does", "")
			end
		else
			button.setText(PerksView.comma(hat.price))
			button.setColor(UI.mint)
			button.setEnabled(model.ready and model.pending == nil and model.coins >= hat.price)
			button.root:SetAttribute("Does", "buy")
		end
		local limit = hat.limited
		if limit then
			local offer = model.passHats[hat.id]
			local sold = offer and offer.sold
			card.tag.Text = if sold
				then string.format("LIMITED %d/%d", math.min(sold, limit), limit)
				else "LIMITED"
		end
	end

	-- Perks
	BuffsView.update(view.buffs, {
		ready = model.ready,
		coins = model.coins,
		owned = model.perksOwned,
		equipped = model.perksOn,
		freeReady = model.freeSpin,
		untilTomorrow = model.untilTomorrow,
		paidSpins = model.paidSpins,
		bought = model.bought,
		spinPrice = model.spinPrice,
		pending = model.pending,
	})
	view.dots.Perks.Visible = model.ready and model.freeSpin

	-- Daily
	local ready, streak = PerksView.daily(model)
	local slot = Perks.dailySlot(streak)
	for index, tile in view.days do
		local claimed = index < slot or (index == slot and not ready)
		local today = index == slot and ready
		local tomorrow = not ready and index == slot % #Perks.DAILY + 1
		tile.check.Visible = claimed
		tile.face.BackgroundColor3 = if today
			then UI.sun
			elseif claimed then UI.paperShade
			else UI.white
		tile.state.Text = if today
			then "Today"
			elseif claimed then "Claimed"
			elseif tomorrow then "Tomorrow"
			else ""
		tile.state.TextColor3 = if today then UI.ink else UI.inkSoft
	end
	local waiting = model.pending == "daily"
	view.streak.Text = if ready
		then string.format("Day %d is ready: +%d coins", slot, Perks.dailyReward(streak))
		else string.format("%d day%s in a row!", streak, if streak == 1 then "" else "s")
	view.claim.setText(if waiting then "..." elseif ready then "Claim" else "Claimed")
	view.claim.setColor(if ready then UI.mint else UI.paperShade)
	view.claim.setEnabled(model.ready and ready and model.pending == nil)
	view.nextIn.Text = if ready
		then "Claim before midnight UTC to keep the run going"
		else "Next reward in " .. howLong(model.untilTomorrow)
	view.dots.Daily.Visible = model.ready and ready

	-- Group
	local paid = model.flags[Perks.FLAG_GROUP] == true
	local checking = model.pending == "group"
	view.verify.setText(if paid then "Claimed" elseif checking then "Checking..." else "Verify")
	view.verify.setColor(if paid then UI.paperShade else UI.mint)
	view.verify.setEnabled(model.ready and not paid and model.pending == nil)
	view.join.setEnabled(not paid)
	view.groupStatus.Text = if paid and model.groupStatus == ""
		then "Thank you for joining!"
		else model.groupStatus
	view.groupStatus.TextColor3 = if paid or model.groupGood then UI.mintDark else UI.tomatoDark
	view.dots.Group.Visible = model.ready and not paid

	-- How to play
	view.tutorialNote.Text = if model.flags[Perks.FLAG_TUTORIAL_PAID]
		then "You have had the reward - the cards are always here."
		else string.format("Read to the last card for +%d coins.", Perks.TUTORIAL_REWARD)
end

-- Pops the pill up with `text` for a few seconds: over the window's lower edge while the
-- window is open, near the top of the screen otherwise.
function PerksView.showToast(view: View, text: string, good: boolean)
	view.toastToken += 1
	local token = view.toastToken
	view.toastText.Text = text
	view.toast.BackgroundColor3 = if good then UI.mintDark else UI.tomato
	view.toast.Position = if view.open
		then UDim2.new(0.5, 0, 0.5, PerksView.HEIGHT / 2 - 6)
		else UDim2.new(0.5, 0, 0, 96)
	view.toast.Visible = true
	Sticker.pop(view.toast, 1.15)
	task.delay(3.2, function()
		if view.toastToken == token then
			view.toast.Visible = false
		end
	end)
end

function PerksView.setOpen(view: View, open: boolean, tab: Tab?)
	if tab then
		PerksView.setTab(view, tab)
	end
	if view.open == open then
		return
	end
	view.open = open
	if open then
		view.dim.Visible = true
		view.panel.Visible = true
		Sticker.tween(view.dim, Sticker.SMOOTH, { BackgroundTransparency = 0.45 })
		view.panelScale.Scale = 0.6
		Sticker.tween(view.panelScale, Sticker.POP, { Scale = 1 })
	else
		Sticker.tween(view.dim, Sticker.FAST, { BackgroundTransparency = 1 })
		Sticker.tween(view.panelScale, Sticker.FAST, { Scale = 0.6 })
		task.delay(0.13, function()
			if not view.open then
				view.dim.Visible = false
				view.panel.Visible = false
			end
		end)
	end
end

return PerksView

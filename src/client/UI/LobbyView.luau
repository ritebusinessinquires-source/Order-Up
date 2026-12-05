--!strict
-- The between-rounds panel, docked along the bottom so the practice kitchen stays in
-- view. A carousel of kitchen cards (a picture, its twist, how hard it is, what is on the
-- menu, your best result) and the party list. Only the party leader can pick and start.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Store = require(Shared.Store)
local Sticker = require(script.Parent.Sticker)

local LobbyView = {}

local UI = Palette.ui

LobbyView.WIDTH = 1040
LobbyView.HEIGHT = 300

local MAX_ROWS = 4
local CARD_WIDTH = 252
local CARD_HEIGHT = 228
local CARD_GAP = 11
local WINDOW = 778 -- width of the strip the cards scroll through
local LIFT = 12 -- room above the cards for the "picked" tick, which pokes out of its card

export type Card = {
	button: Sticker.Button,
	stars: { ImageLabel },
	best: TextLabel,
	check: Frame,
	index: number, -- position along the carousel
}

export type Row = {
	root: Frame,
	dot: Frame,
	name: TextLabel,
	hat: ImageLabel,
	vip: ImageLabel,
}

export type View = {
	root: Frame,
	scale: UIScale,
	panel: Frame,
	title: TextLabel,
	sub: TextLabel,
	cards: { [string]: Card },
	strip: ScrollingFrame,
	back: Sticker.Button,
	forward: Sticker.Button,
	centred: string, -- kitchen the carousel last scrolled to
	rows: { Row },
	tray: { [string]: Sticker.Button }, -- boost id -> its switch
	start: Sticker.Button,
	status: TextLabel,
	leave: Sticker.Button,
	shown: boolean,
}

export type Callbacks = {
	onPick: (levelId: string) -> (),
	onStart: () -> (),
	onLeave: () -> (),
	onBoost: (boostId: string) -> (), -- a tap on a boost switch
}

export type Member = { name: string, color: Color3, leader: boolean, me: boolean, vip: boolean }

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
}

-- The picture of a kitchen: a cell of the preview sheet, or its colours until that loads.
local function preview(parent: Instance, level: any): ImageLabel
	local theme = Palette.theme(level.theme)
	local image = Instance.new("ImageLabel")
	image.Name = "Preview"
	image.Size = UDim2.new(1, -10, 0, 110)
	image.Position = UDim2.fromOffset(5, 5)
	image.BorderSizePixel = 0
	image.BackgroundColor3 = theme.backdrop
	image.ScaleType = Enum.ScaleType.Crop
	image.ZIndex = 3
	local cell = Assets.previewCells[level.id]
	if Assets.previews ~= "" and cell then
		local size = Assets.previewSize
		image.Image = Assets.previews
		-- one pixel in from the cell's edge, so the neighbouring picture never bleeds in
		image.ImageRectSize = Vector2.new(size[1] - 2, size[2] - 2)
		image.ImageRectOffset = Vector2.new(cell[1] * size[1] + 1, cell[2] * size[2] + 1)
	end
	Sticker.corner(image, 12)
	Sticker.stroke(image, 2)
	image.Parent = parent
	return image
end

local function levelCard(parent: Instance, level: any, order: number, callbacks: Callbacks): Card
	local theme = Palette.theme(level.theme)
	local button = Sticker.button(parent, {
		name = "Level_" .. level.id,
		size = UDim2.fromOffset(CARD_WIDTH, CARD_HEIGHT),
		color = UI.paper,
		radius = 16,
		order = order,
		onActivated = function()
			callbacks.onPick(level.id)
		end,
	})
	local face = button.face

	local picture = preview(face, level)

	-- kitchens with a twist wear its name on the picture
	if level.twist then
		local tag = Sticker.frame(picture, {
			name = "Twist",
			size = UDim2.fromOffset(0, 24),
			position = UDim2.fromOffset(6, 6),
			color = UI.sky,
			z = 4,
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
		Sticker.icon(tag, "sparkle", {
			name = "Icon",
			size = UDim2.fromOffset(16, 16),
			order = 1,
			z = 5,
		})
		local name = Sticker.text(tag, {
			name = "Name",
			text = level.twist.name,
			size = UDim2.fromOffset(0, 24),
			textSize = 14,
			font = Sticker.TITLE,
			order = 2,
			z = 5,
		})
		name.AutomaticSize = Enum.AutomaticSize.X
	end

	local band = Sticker.frame(face, {
		name = "Band",
		size = UDim2.new(1, -10, 0, 32),
		position = UDim2.fromOffset(5, 120),
		color = theme.signature,
		z = 3,
	})
	Sticker.corner(band, 10)
	Sticker.stroke(band, 2)
	Sticker.text(band, {
		name = "Name",
		text = level.name,
		size = UDim2.new(1, -12, 1, 0),
		position = UDim2.fromOffset(8, 0),
		textSize = 18,
		textColor = UI.white,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		outline = 2.5,
		z = 5,
	})

	-- how hard: one to three flames
	for index = 1, 3 do
		local flame = Sticker.icon(face, "flame", {
			name = "Flame" .. index,
			size = UDim2.fromOffset(22, 22),
			position = UDim2.fromOffset(8 + (index - 1) * 20, 159),
			z = 3,
		})
		if index > level.difficulty then
			flame.ImageTransparency = 0.78
		end
		flame:SetAttribute("Lit", index <= level.difficulty)
	end
	Sticker.text(face, {
		name = "Difficulty",
		text = Levels.difficultyName(level),
		size = UDim2.fromOffset(70, 22),
		position = UDim2.fromOffset(72, 159),
		textSize = 16,
		font = Sticker.TITLE,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	-- what's on the menu
	local menu = Sticker.frame(face, {
		name = "Menu",
		size = UDim2.fromOffset(112, 26),
		position = UDim2.new(1, -8, 0, 157),
		anchor = Vector2.new(1, 0),
		z = 3,
	})
	Sticker.list(
		menu,
		Enum.FillDirection.Horizontal,
		2,
		Enum.HorizontalAlignment.Right,
		Enum.VerticalAlignment.Center
	)
	for index, recipeId in level.recipes do
		local recipe = Recipes.get(recipeId)
		if recipe and index <= 4 then
			Sticker.icon(
				menu,
				recipe.icon,
				{ name = recipeId, size = UDim2.fromOffset(26, 26), order = index, z = 3 }
			)
		end
	end

	-- best result
	local stars: { ImageLabel } = {}
	for index = 1, 3 do
		stars[index] = Sticker.icon(face, "star_empty", {
			name = "Star" .. index,
			size = UDim2.fromOffset(24, 24),
			position = UDim2.fromOffset(8 + (index - 1) * 24, 190),
			z = 3,
		})
	end
	local best = Sticker.text(face, {
		name = "Best",
		text = "",
		size = UDim2.fromOffset(150, 24),
		position = UDim2.fromOffset(86, 190),
		textSize = 15,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	-- "this one" marker
	local check = Sticker.frame(face, {
		name = "Check",
		size = UDim2.fromOffset(34, 34),
		position = UDim2.new(1, 8, 0, -10),
		anchor = Vector2.new(1, 0),
		color = UI.mint,
		z = 8,
		visible = false,
	})
	Sticker.corner(check, 17)
	Sticker.stroke(check, 3)
	Sticker.icon(check, "check", {
		name = "Icon",
		size = UDim2.fromOffset(24, 24),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		z = 9,
	})

	return { button = button, stars = stars, best = best, check = check, index = order }
end

-- How far along the carousel has to be for card `index` to sit in the middle of it.
local function centreOn(index: number, count: number): number
	local total = count * (CARD_WIDTH + CARD_GAP) - CARD_GAP + 12
	local middle = (index - 1) * (CARD_WIDTH + CARD_GAP) + CARD_WIDTH / 2
	return math.clamp(middle - WINDOW / 2, 0, math.max(0, total - WINDOW))
end

local function scrollTo(view: View, x: number, instant: boolean)
	local limit = math.max(0, view.strip.CanvasSize.X.Offset - WINDOW)
	local goal = Vector2.new(math.clamp(x, 0, limit), 0)
	if instant then
		view.strip.CanvasPosition = goal
	else
		Sticker.tween(view.strip, Sticker.SMOOTH, { CanvasPosition = goal })
	end
	view.back.root.Visible = goal.X > 1
	view.forward.root.Visible = goal.X < limit - 1
end

local function partyRow(parent: Instance, index: number): Row
	local root = Sticker.frame(parent, {
		name = "Chef" .. index,
		size = UDim2.new(1, 0, 0, 26),
		order = index,
		z = 3,
		visible = false,
	})
	local dot = Sticker.frame(root, {
		name = "Dot",
		size = UDim2.fromOffset(16, 16),
		position = UDim2.fromOffset(2, 5),
		color = UI.sun,
		z = 4,
	})
	Sticker.corner(dot, 8)
	Sticker.stroke(dot, 2)
	local name = Sticker.text(root, {
		name = "Name",
		text = "",
		size = UDim2.new(1, -76, 1, 0),
		position = UDim2.fromOffset(26, 0),
		textSize = 16,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local hat = Sticker.icon(root, "chef_hat", {
		name = "Leader",
		size = UDim2.fromOffset(22, 22),
		position = UDim2.new(1, -2, 0, 2),
		anchor = Vector2.new(1, 0),
		z = 4,
		visible = false,
	})
	-- a VIP's star sits beside the leader's hat
	local vip = Sticker.icon(root, "star_full", {
		name = "Vip",
		size = UDim2.fromOffset(20, 20),
		position = UDim2.new(1, -27, 0, 3),
		anchor = Vector2.new(1, 0),
		z = 4,
		visible = false,
	})
	return { root = root, dot = dot, name = name, hat = hat, vip = vip }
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

	local title = Sticker.text(face, {
		name = "Title",
		text = "Pick a kitchen",
		size = UDim2.fromOffset(318, 34),
		position = UDim2.fromOffset(20, 7),
		textSize = 26,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	title.TextTruncate = Enum.TextTruncate.AtEnd
	-- two lines: how the round is scaled for this party, and the picked kitchen's twist
	local sub = Sticker.text(face, {
		name = "Sub",
		text = "",
		size = UDim2.fromOffset(450, 38),
		position = UDim2.fromOffset(796, 4),
		anchor = Vector2.new(1, 0),
		textSize = 14,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Right,
		wrap = true,
		z = 3,
	})

	-- the kitchens: a strip of cards that scrolls sideways
	local strip = Instance.new("ScrollingFrame")
	strip.Name = "Levels"
	strip.Size = UDim2.fromOffset(WINDOW, CARD_HEIGHT + LIFT + 8)
	strip.Position = UDim2.fromOffset(18, 52 - LIFT)
	strip.BackgroundTransparency = 1
	strip.BorderSizePixel = 0
	strip.ScrollingDirection = Enum.ScrollingDirection.X
	strip.ScrollBarThickness = 5
	strip.ScrollBarImageColor3 = UI.ink
	strip.ScrollBarImageTransparency = 0.35
	strip.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	strip.CanvasSize = UDim2.fromOffset(#Levels.list * (CARD_WIDTH + CARD_GAP) - CARD_GAP + 12, 0)
	strip.ZIndex = 3
	strip.Parent = face
	Sticker.pad(strip, 0, LIFT, 12, 0)
	Sticker.list(strip, Enum.FillDirection.Horizontal, CARD_GAP)
	local cards: { [string]: Card } = {}
	for index, level in Levels.list do
		cards[level.id] = levelCard(strip, level, index, callbacks)
	end

	-- arrows over the ends of the strip, for mice and for anyone who misses the scrollbar
	local view: View
	local function arrow(name: string, x: number, step: number): Sticker.Button
		local button = Sticker.button(face, {
			name = name,
			size = UDim2.fromOffset(38, 46),
			position = UDim2.fromOffset(x, 52 + CARD_HEIGHT / 2),
			anchor = Vector2.new(0.5, 0.5),
			color = UI.sun,
			icon = "arrow_right",
			iconSize = 24,
			radius = 14,
			depth = 5,
			z = 12,
			onActivated = function()
				scrollTo(
					view,
					view.strip.CanvasPosition.X + step * 2 * (CARD_WIDTH + CARD_GAP),
					false
				)
			end,
		})
		if step < 0 and button.icon then
			button.icon.Rotation = 180
		end
		return button
	end
	local back = arrow("Back", 20, -1)
	-- kept inside the strip: the party column starts right after it
	local forward = arrow("Forward", 18 + WINDOW - 14, 1)

	-- the party, leader first
	Sticker.text(face, {
		name = "PartyTitle",
		text = "Your party",
		size = UDim2.fromOffset(120, 30),
		position = UDim2.fromOffset(814, 11),
		textSize = 20,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local leave = Sticker.confirmButton(face, {
		name = "Leave",
		size = UDim2.fromOffset(86, 32),
		position = UDim2.fromOffset(1022, 10),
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
		size = UDim2.fromOffset(208, MAX_ROWS * 28),
		position = UDim2.fromOffset(814, 46),
		z = 3,
	})
	Sticker.list(list, Enum.FillDirection.Vertical, 2)
	local rows: { Row } = {}
	for index = 1, MAX_ROWS do
		rows[index] = partyRow(list, index)
	end

	-- boosts: one switch each. Any chef can put theirs into the next round.
	Sticker.text(face, {
		name = "BoostsTitle",
		text = "Boosts for the next round",
		size = UDim2.fromOffset(208, 16),
		position = UDim2.fromOffset(814, 159),
		textSize = 13,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local tray: { [string]: Sticker.Button } = {}
	for index, boost in Store.boosts do
		tray[boost.id] = Sticker.button(face, {
			name = "Boost_" .. boost.id,
			size = UDim2.fromOffset(64, 33),
			position = UDim2.fromOffset(814 + (index - 1) * 72, 177),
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
		size = UDim2.fromOffset(208, 68),
		position = UDim2.fromOffset(814, 212),
		color = UI.mint,
		text = "Start!",
		textSize = 30,
		radius = 18,
		depth = 8,
		onActivated = callbacks.onStart,
	})
	local status = Sticker.text(face, {
		name = "Status",
		text = "",
		size = UDim2.fromOffset(208, 68),
		position = UDim2.fromOffset(814, 208),
		textSize = 16,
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
		cards = cards,
		strip = strip,
		back = back,
		forward = forward,
		centred = "",
		rows = rows,
		tray = tray,
		start = start,
		status = status,
		leave = leave,
		shown = false,
	}
	scrollTo(view, 0, true)
	return view
end

function LobbyView.update(view: View, model: Model)
	for levelId, card in view.cards do
		local best = model.best[levelId]
		local earned = if best then best.stars else 0
		for index, star in card.stars do
			Sticker.setIcon(star, if index <= earned then "star_full" else "star_empty")
		end
		card.best.Text = if best and best.score > 0 then "Best " .. best.score else "Not played yet"

		local picked = model.selected == levelId
		if picked and not card.check.Visible then
			Sticker.pop(card.check, 1.6)
		end
		card.check.Visible = picked
		card.button.setColor(
			if picked then UI.white else UI.paper,
			if picked then UI.mintDark else UI.ink
		)
	end

	view.title.Text = if model.leading
		then "Pick a kitchen"
		elseif model.gathering then "Getting the party together"
		else model.leaderName .. " is picking the kitchen"
	view.sub.Text = if model.twist ~= "" then model.note .. "\n" .. model.twist else model.note

	-- keep the picked kitchen in view, whoever picked it and however (card, pad, leader)
	local picked = view.cards[model.selected]
	if picked and view.centred ~= model.selected then
		local first = view.centred == ""
		view.centred = model.selected
		scrollTo(view, centreOn(picked.index, #Levels.list), first or not view.shown)
	end

	for index, row in view.rows do
		local member = model.party[index]
		row.root.Visible = member ~= nil
		if member then
			row.dot.BackgroundColor3 = member.color
			row.name.Text = if member.me then member.name .. " (you)" else member.name
			row.name.TextColor3 = if member.me then UI.ink else UI.inkSoft
			row.hat.Visible = member.leader
			row.vip.Visible = member.vip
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

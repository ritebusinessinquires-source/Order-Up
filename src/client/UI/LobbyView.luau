--!strict
-- The between-rounds panel, docked along the bottom so the practice kitchen stays in
-- view. Three kitchen cards (a picture, how hard it is, what is on the menu, your best
-- result) and the party list. Only the party leader can pick a kitchen and start.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Assets = require(Shared.Assets)
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Sticker = require(script.Parent.Sticker)

local LobbyView = {}

local UI = Palette.ui

LobbyView.WIDTH = 1040
LobbyView.HEIGHT = 300

local MAX_ROWS = 4

export type Card = {
	button: Sticker.Button,
	stars: { ImageLabel },
	best: TextLabel,
	check: Frame,
}

export type Row = {
	root: Frame,
	dot: Frame,
	name: TextLabel,
	hat: ImageLabel,
}

export type View = {
	root: Frame,
	scale: UIScale,
	panel: Frame,
	title: TextLabel,
	sub: TextLabel,
	cards: { [string]: Card },
	rows: { Row },
	start: Sticker.Button,
	status: TextLabel,
	leave: Sticker.Button,
	shown: boolean,
}

export type Callbacks = {
	onPick: (levelId: string) -> (),
	onStart: () -> (),
	onLeave: () -> (),
}

export type Member = { name: string, color: Color3, leader: boolean, me: boolean }

export type Model = {
	selected: string, -- the kitchen the leader has picked
	best: { [string]: { score: number, stars: number } },
	leading: boolean, -- is this player the party leader?
	leaderName: string,
	gathering: boolean, -- nobody leads yet: the party is still arriving
	party: { Member }, -- leader first
	note: string, -- how the round is scaled for this party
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
		size = UDim2.fromOffset(252, 228),
		color = UI.paper,
		radius = 16,
		order = order,
		onActivated = function()
			callbacks.onPick(level.id)
		end,
	})
	local face = button.face

	preview(face, level)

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

	return { button = button, stars = stars, best = best, check = check }
end

local function partyRow(parent: Instance, index: number): Row
	local root = Sticker.frame(parent, {
		name = "Chef" .. index,
		size = UDim2.new(1, 0, 0, 28),
		order = index,
		z = 3,
		visible = false,
	})
	local dot = Sticker.frame(root, {
		name = "Dot",
		size = UDim2.fromOffset(16, 16),
		position = UDim2.fromOffset(2, 6),
		color = UI.sun,
		z = 4,
	})
	Sticker.corner(dot, 8)
	Sticker.stroke(dot, 2)
	local name = Sticker.text(root, {
		name = "Name",
		text = "",
		size = UDim2.new(1, -56, 1, 0),
		position = UDim2.fromOffset(26, 0),
		textSize = 16,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local hat = Sticker.icon(root, "chef_hat", {
		name = "Leader",
		size = UDim2.fromOffset(24, 24),
		position = UDim2.new(1, -2, 0, 2),
		anchor = Vector2.new(1, 0),
		z = 4,
		visible = false,
	})
	return { root = root, dot = dot, name = name, hat = hat }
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
		size = UDim2.fromOffset(420, 34),
		position = UDim2.fromOffset(20, 9),
		textSize = 26,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local sub = Sticker.text(face, {
		name = "Sub",
		text = "",
		size = UDim2.fromOffset(360, 34),
		position = UDim2.fromOffset(796, 10),
		anchor = Vector2.new(1, 0),
		textSize = 15,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Right,
		z = 3,
	})

	local row = Sticker.frame(face, {
		name = "Levels",
		size = UDim2.fromOffset(778, 228),
		position = UDim2.fromOffset(18, 52),
		z = 3,
	})
	Sticker.list(row, Enum.FillDirection.Horizontal, 11)
	local cards: { [string]: Card } = {}
	for index, level in Levels.list do
		cards[level.id] = levelCard(row, level, index, callbacks)
	end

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
		size = UDim2.fromOffset(208, MAX_ROWS * 30),
		position = UDim2.fromOffset(814, 52),
		z = 3,
	})
	Sticker.list(list, Enum.FillDirection.Vertical, 2)
	local rows: { Row } = {}
	for index = 1, MAX_ROWS do
		rows[index] = partyRow(list, index)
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

	return {
		root = root,
		scale = scale,
		panel = panel,
		title = title,
		sub = sub,
		cards = cards,
		rows = rows,
		start = start,
		status = status,
		leave = leave,
		shown = false,
	}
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
	view.sub.Text = model.note

	for index, row in view.rows do
		local member = model.party[index]
		row.root.Visible = member ~= nil
		if member then
			row.dot.BackgroundColor3 = member.color
			row.name.Text = if member.me then member.name .. " (you)" else member.name
			row.name.TextColor3 = if member.me then UI.ink else UI.inkSoft
			row.hat.Visible = member.leader
		end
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

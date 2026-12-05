--!strict
-- The between-rounds panel, docked along the bottom so the practice kitchen stays in
-- view: three kitchen cards to vote on (with your best result on each) and a Ready
-- button. The round starts when every chef is ready.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Levels = require(Shared.Levels)
local Palette = require(Shared.Palette)
local Recipes = require(Shared.Recipes)
local Sticker = require(script.Parent.Sticker)

local LobbyView = {}

local UI = Palette.ui

LobbyView.WIDTH = 996
LobbyView.HEIGHT = 236

export type Card = {
	button: Sticker.Button,
	stars: { ImageLabel },
	best: TextLabel,
	votes: TextLabel,
	voteChip: Frame,
	check: Frame,
}

export type View = {
	root: Frame,
	scale: UIScale,
	panel: Frame,
	cards: { [string]: Card },
	ready: Sticker.Button,
	status: TextLabel,
	shown: boolean,
}

export type Callbacks = {
	onVote: (levelId: string) -> (),
	onReady: () -> (),
}

export type Model = {
	selected: string, -- this player's vote
	votes: { [string]: number }, -- level id -> vote count
	best: { [string]: { score: number, stars: number } },
	ready: boolean,
	readyCount: number,
	playerCount: number,
}

local function levelCard(parent: Instance, level: any, order: number, callbacks: Callbacks): Card
	local theme = Palette.theme(level.theme)
	local button = Sticker.button(parent, {
		name = "Level_" .. level.id,
		size = UDim2.fromOffset(250, 150),
		color = UI.paper,
		radius = 16,
		order = order,
		onActivated = function()
			callbacks.onVote(level.id)
		end,
	})
	local face = button.face

	-- themed header band
	local band = Sticker.frame(
		face,
		{ name = "Band", size = UDim2.new(1, 0, 0, 44), color = theme.signature, z = 3 }
	)
	Sticker.corner(band, 16)
	-- square off the band's bottom corners
	Sticker.frame(band, {
		name = "Square",
		size = UDim2.new(1, 0, 0, 16),
		position = UDim2.new(0, 0, 1, -16),
		color = theme.signature,
		z = 3,
	})
	Sticker.frame(face, {
		name = "Rule",
		size = UDim2.new(1, 0, 0, 3),
		position = UDim2.fromOffset(0, 44),
		color = UI.ink,
		z = 4,
	})
	Sticker.text(band, {
		name = "Name",
		text = level.name,
		size = UDim2.new(1, -16, 1, 0),
		position = UDim2.fromOffset(10, 0),
		textSize = 19,
		textColor = UI.white,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		outline = 2.5,
		z = 5,
	})

	Sticker.text(face, {
		name = "Tagline",
		text = level.tagline,
		size = UDim2.new(1, -20, 0, 34),
		position = UDim2.fromOffset(10, 50),
		textSize = 14,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 3,
	})

	-- what's on the menu
	local menu = Sticker.frame(face, {
		name = "Menu",
		size = UDim2.fromOffset(140, 30),
		position = UDim2.fromOffset(8, 84),
		z = 3,
	})
	Sticker.list(
		menu,
		Enum.FillDirection.Horizontal,
		2,
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Center
	)
	for index, recipeId in level.recipes do
		local recipe = Recipes.get(recipeId)
		if recipe and index <= 4 then
			Sticker.icon(
				menu,
				recipe.icon,
				{ name = recipeId, size = UDim2.fromOffset(30, 30), order = index, z = 3 }
			)
		end
	end

	-- best result
	local stars: { ImageLabel } = {}
	for index = 1, 3 do
		stars[index] = Sticker.icon(face, "star_empty", {
			name = "Star" .. index,
			size = UDim2.fromOffset(24, 24),
			position = UDim2.fromOffset(8 + (index - 1) * 24, 116),
			z = 3,
		})
	end
	local best = Sticker.text(face, {
		name = "Best",
		text = "",
		size = UDim2.fromOffset(150, 24),
		position = UDim2.fromOffset(86, 116),
		textSize = 15,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	-- votes
	local voteChip = Sticker.frame(face, {
		name = "Votes",
		size = UDim2.fromOffset(58, 30),
		position = UDim2.new(1, -8, 0, 84),
		anchor = Vector2.new(1, 0),
		color = UI.paperShade,
		z = 3,
		visible = false,
	})
	Sticker.corner(voteChip, 15)
	Sticker.stroke(voteChip, 2)
	Sticker.icon(
		voteChip,
		"chef_hat",
		{ name = "Hat", size = UDim2.fromOffset(24, 24), position = UDim2.fromOffset(5, 3), z = 4 }
	)
	local votes = Sticker.text(voteChip, {
		name = "Count",
		text = "0",
		size = UDim2.fromOffset(24, 30),
		position = UDim2.fromOffset(30, 0),
		textSize = 18,
		font = Sticker.TITLE,
		z = 4,
	})

	-- "your pick" marker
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

	return {
		button = button,
		stars = stars,
		best = best,
		votes = votes,
		voteChip = voteChip,
		check = check,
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

	Sticker.text(face, {
		name = "Title",
		text = "Pick a kitchen",
		size = UDim2.fromOffset(300, 34),
		position = UDim2.fromOffset(20, 10),
		textSize = 28,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	Sticker.text(face, {
		name = "Sub",
		text = "The stoves are on - practise while everyone gets ready.",
		size = UDim2.fromOffset(520, 34),
		position = UDim2.fromOffset(228, 12),
		textSize = 16,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	local row = Sticker.frame(face, {
		name = "Levels",
		size = UDim2.fromOffset(770, 150),
		position = UDim2.fromOffset(18, 56),
		z = 3,
	})
	Sticker.list(row, Enum.FillDirection.Horizontal, 10)
	local cards: { [string]: Card } = {}
	for index, level in Levels.list do
		cards[level.id] = levelCard(row, level, index, callbacks)
	end

	local ready = Sticker.button(face, {
		name = "Ready",
		size = UDim2.fromOffset(172, 104),
		position = UDim2.fromOffset(804, 56),
		color = UI.mint,
		text = "Ready!",
		textSize = 34,
		radius = 18,
		depth = 8,
		onActivated = callbacks.onReady,
	})
	local status = Sticker.text(face, {
		name = "Status",
		text = "",
		size = UDim2.fromOffset(172, 40),
		position = UDim2.fromOffset(804, 166),
		textSize = 15,
		textColor = UI.inkSoft,
		wrap = true,
		z = 3,
	})

	return {
		root = root,
		scale = scale,
		panel = panel,
		cards = cards,
		ready = ready,
		status = status,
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

		local count = model.votes[levelId] or 0
		card.voteChip.Visible = count > 0
		card.votes.Text = tostring(count)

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

	view.ready.setText(if model.ready then "Wait..." else "Ready!")
	view.ready.setColor(if model.ready then UI.sun else UI.mint)
	if model.playerCount <= 1 then
		view.status.Text = if model.ready then "Starting..." else "Press Ready to open the doors"
	else
		view.status.Text =
			string.format("%d of %d chefs ready", model.readyCount, model.playerCount)
	end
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

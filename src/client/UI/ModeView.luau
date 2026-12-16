--!strict
-- The difficulty card: after the leader picks a kitchen and presses Start, four big
-- buttons (Chill, Normal, Spicy, Inferno) ask how hard this round should be. It is a
-- choice about the round, separate from the kitchen's own flame rating, so it shows
-- chillies, never flames. Choosing one starts the round; Back returns to the kitchens.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Modes = require(Shared.Modes)
local Palette = require(Shared.Palette)
local Sticker = require(script.Parent.Sticker)

local ModeView = {}

local UI = Palette.ui

ModeView.WIDTH = 840
ModeView.HEIGHT = 300

local PAD = 18
local GAP = 12
local CHOICE_Y = 86
local CHOICE_HEIGHT = 196
local CHOICE_WIDTH = (ModeView.WIDTH - PAD * 2 - GAP * 3) / 4

-- Button colours, mildest first.
local COLORS = { UI.mint, UI.sky, UI.sun, UI.tomato }

export type Choice = {
	button: Sticker.Button,
	last: Frame, -- "last time" badge
	focus: UIStroke, -- the pad's highlight
}

export type View = {
	root: Frame,
	scale: UIScale,
	card: Frame,
	title: TextLabel,
	sub: TextLabel,
	back: Sticker.Button,
	choices: { Choice },
	open: boolean,
	focus: number,
}

export type Callbacks = {
	onChoose: (index: number) -> (),
	onBack: () -> (),
}

local function choice(face: Frame, index: number, callbacks: Callbacks): Choice
	local mode = Modes.list[index]
	local button = Sticker.button(face, {
		name = "Mode_" .. mode.id,
		size = UDim2.fromOffset(CHOICE_WIDTH, CHOICE_HEIGHT),
		position = UDim2.fromOffset(PAD + (index - 1) * (CHOICE_WIDTH + GAP), CHOICE_Y),
		color = COLORS[index],
		radius = 18,
		depth = 7,
		z = 4,
		onActivated = function()
			callbacks.onChoose(index)
		end,
	})
	local inner = button.face
	-- chillies for how hot it runs (Chill gets a clock: more time for everything)
	local icons = Sticker.frame(inner, {
		name = "Icons",
		size = UDim2.new(1, 0, 0, 40),
		position = UDim2.fromOffset(0, 12),
		z = 5,
	})
	local names = if mode.peppers == 0 then { "clock" } else table.create(mode.peppers, "pepper")
	local size, step = 38, 30
	local span = size + (#names - 1) * step
	for i, name in names do
		Sticker.icon(icons, name, {
			name = "Icon" .. i,
			size = UDim2.fromOffset(size, size),
			position = UDim2.new(0.5, -span / 2 + (i - 1) * step, 0, 0),
			z = 5 + i,
		})
	end
	Sticker.text(inner, {
		name = "Name",
		text = mode.name,
		size = UDim2.new(1, -12, 0, 34),
		position = UDim2.fromOffset(6, 54),
		textSize = 28,
		font = Sticker.TITLE,
		textColor = UI.white,
		outline = 2,
		z = 5,
	})
	Sticker.text(inner, {
		name = "Blurb",
		text = mode.blurb,
		size = UDim2.new(1, -16, 0, 40),
		position = UDim2.fromOffset(8, 92),
		textSize = 16,
		wrap = true,
		z = 5,
	})
	local reward = Sticker.frame(inner, {
		name = "Reward",
		size = UDim2.new(1, -16, 0, 40),
		position = UDim2.fromOffset(8, 138),
		color = UI.paper,
		z = 5,
	})
	Sticker.corner(reward, 10)
	Sticker.text(reward, {
		name = "Text",
		text = mode.reward,
		size = UDim2.new(1, -8, 1, 0),
		position = UDim2.fromOffset(4, 0),
		textSize = 15,
		font = Sticker.TITLE,
		wrap = true,
		z = 6,
	})
	local last = Sticker.frame(button.root, {
		name = "Last",
		size = UDim2.fromOffset(86, 22),
		position = UDim2.new(0.5, 0, 0, -10),
		anchor = Vector2.new(0.5, 0),
		color = UI.ink,
		z = 8,
		visible = false,
	})
	Sticker.corner(last, 11)
	Sticker.text(last, {
		name = "Text",
		text = "LAST TIME",
		textSize = 11,
		font = Sticker.TITLE,
		textColor = UI.white,
		z = 9,
	})
	local focus = Instance.new("UIStroke")
	focus.Name = "Focus"
	focus.Thickness = 5
	focus.Color = UI.white
	focus.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	focus.Enabled = false
	focus.Parent = inner
	return { button = button, last = last, focus = focus }
end

function ModeView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Modes", 3)
	root.Visible = false
	local card, face = Sticker.card(root, {
		name = "Card",
		size = UDim2.fromOffset(ModeView.WIDTH, ModeView.HEIGHT),
		position = UDim2.new(0.5, 0, 1, -14),
		anchor = Vector2.new(0.5, 1),
		radius = 22,
		depth = 7,
		z = 3,
	})
	local title = Sticker.text(face, {
		name = "Title",
		text = "Choose a difficulty",
		size = UDim2.new(1, -260, 0, 40),
		position = UDim2.fromOffset(PAD, 10),
		textSize = 30,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	local sub = Sticker.text(face, {
		name = "Sub",
		text = "",
		size = UDim2.new(1, -260, 0, 24),
		position = UDim2.fromOffset(PAD, 48),
		textSize = 15,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	local back = Sticker.button(face, {
		name = "Back",
		size = UDim2.fromOffset(110, 40),
		position = UDim2.new(1, -PAD, 0, 14),
		anchor = Vector2.new(1, 0),
		color = UI.paperShade,
		text = "Back",
		textSize = 18,
		radius = 12,
		depth = 4,
		z = 4,
		onActivated = callbacks.onBack,
	})
	local choices: { Choice } = {}
	for index in Modes.list do
		choices[index] = choice(face, index, callbacks)
	end
	return {
		root = root,
		scale = scale,
		card = card,
		title = title,
		sub = sub,
		back = back,
		choices = choices,
		open = false,
		focus = Modes.DEFAULT,
	}
end

-- Moves the pad's highlight (0: none).
function ModeView.setFocus(view: View, index: number)
	view.focus = index
	for i, entry in view.choices do
		entry.focus.Enabled = i == index
	end
end

-- Shows the card for a kitchen. `last` is the mode the party played last.
function ModeView.open(view: View, kitchen: string, rating: string, last: number, pad: boolean)
	view.sub.Text = string.format("%s  -  %s kitchen", kitchen, rating)
	for index, entry in view.choices do
		entry.last.Visible = index == last
	end
	ModeView.setFocus(view, if pad then last else 0)
	if view.open then
		return
	end
	view.open = true
	view.root.Visible = true
	view.card.Position = UDim2.new(0.5, 0, 1, ModeView.HEIGHT + 40)
	Sticker.tween(view.card, Sticker.POP, { Position = UDim2.new(0.5, 0, 1, -14) })
end

function ModeView.close(view: View)
	if not view.open then
		return
	end
	view.open = false
	Sticker.tween(
		view.card,
		Sticker.SMOOTH,
		{ Position = UDim2.new(0.5, 0, 1, ModeView.HEIGHT + 40) }
	)
	task.delay(0.3, function()
		if not view.open then
			view.root.Visible = false
		end
	end)
end

return ModeView

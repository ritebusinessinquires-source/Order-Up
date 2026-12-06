--!strict
-- The tutorial: a small card that offers it to a first-time chef, and the deck of
-- illustrated cards itself. Each card names its buttons for the device in hand. Pure UI:
-- which card is showing is handed in, and every press goes out through a callback.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Perks = require(Shared.Perks)
local Sticker = require(script.Parent.Sticker)

local TutorialView = {}

local UI = Palette.ui

TutorialView.WIDTH = 780
TutorialView.HEIGHT = 500

export type Device = "keyboard" | "gamepad" | "touch"

-- A button a card talks about: what it does, and what it is called on each device.
export type Key = { label: string, keyboard: string, gamepad: string, touch: string }

export type Step = {
	title: string,
	text: string,
	icons: { string }, -- atlas icons, drawn left to right with arrows between
	color: Color3, -- the tiles the icons sit on
	keys: { Key },
}

local MOVE: Key =
	{ label = "Move", keyboard = "W A S D", gamepad = "Left stick", touch = "Thumbstick" }
local GRAB: Key =
	{ label = "Pick up / put down", keyboard = "Space or E", gamepad = "A", touch = "Hand button" }
local WORK: Key = { label = "Work", keyboard = "Ctrl or F", gamepad = "X", touch = "Knife button" }
local THROW: Key = { label = "Throw", keyboard = "Q", gamepad = "B", touch = "Throw button" }
local SHOUT: Key = { label = "Quick chat", keyboard = "C", gamepad = "LB", touch = "Chat button" }

TutorialView.STEPS = table.freeze({
	{
		title = "Move and carry",
		text = "Walk up to a crate, a counter or a plate and press pick up. "
			.. "The same button puts things down. Chefs carry one thing at a time, and nobody jumps.",
		icons = { "hand", "tomato", "plate_clean" },
		color = UI.sky,
		keys = { MOVE, GRAB },
	},
	{
		title = "Chop",
		text = "Put an ingredient on a chopping board and press work once. "
			.. "Stay close until it is done - walk away and the chopping waits for you.",
		icons = { "lettuce", "knife", "lettuce_chopped" },
		color = UI.mint,
		keys = { GRAB, WORK },
	},
	{
		title = "Cook - and don't burn it",
		text = "Put food on a stove and it cooks by itself. Take it off when it is ready: "
			.. "leave it and it beeps, then burns.",
		icons = { "patty_raw", "pan", "patty", "burnt" },
		color = UI.sun,
		keys = { GRAB },
	},
	{
		title = "Plate and serve",
		text = "Build the dish on a plate, just as the ticket shows, and carry it to the pass. "
			.. "Serve the oldest ticket first (it wears a flame) and the tips multiply.",
		icons = { "plate_clean", "dish_burger_plain", "bell", "coin" },
		color = UI.paperShade,
		keys = { GRAB },
	},
	{
		title = "Wash the plates",
		text = "Served plates come back dirty. One press takes the whole stack: carry it to "
			.. "the sink, then press work once and stay close while they wash.",
		icons = { "plate_dirty", "bubbles", "plate_clean" },
		color = UI.sky,
		keys = { GRAB, WORK },
	},
	{
		title = "Fire!",
		text = "Burnt food sets its burner alight, and a fire spreads. Pick up the extinguisher, "
			.. "face the fire and press work until it is out. Then bin the burnt food.",
		icons = { "burnt", "flame", "spray", "trash" },
		color = UI.tomato,
		keys = { GRAB, WORK },
	},
	{
		title = "Throw and shout",
		text = "Throw what you are holding across the kitchen - a team-mate with empty hands "
			.. "catches it. Quick chat calls for what you need without typing.",
		icons = { "tomato", "arrow_right", "hand" },
		color = UI.mint,
		keys = { THROW, SHOUT },
	},
	{
		title = "Queue up with friends",
		text = "In the plaza, step onto a Solo, Duo or Trio table to queue. The first chef on "
			.. "is the party leader: they pick the kitchen and start the round.",
		icons = { "chef_hat", "star_full", "check" },
		color = UI.sun,
		keys = { MOVE },
	},
} :: { Step })

export type Chip = { root: Frame, label: TextLabel, key: TextLabel }

export type View = {
	root: Frame,
	scale: UIScale,
	dim: TextButton,
	offer: Frame,
	offerScale: UIScale,
	yes: Sticker.Button,
	no: Sticker.Button,
	deck: Frame,
	deckScale: UIScale,
	count: TextLabel,
	title: TextLabel,
	text: TextLabel,
	tiles: { Frame },
	icons: { ImageLabel },
	arrows: { ImageLabel },
	chips: { Chip },
	dots: { Frame },
	back: Sticker.Button,
	next: Sticker.Button,
	offered: boolean,
	open: boolean,
	step: number,
}

export type Callbacks = {
	onYes: () -> (), -- "Show me" on the offer
	onNo: () -> (), -- "Skip" on the offer
	onBack: () -> (),
	onNext: () -> (), -- also "Done" on the last card
	onClose: () -> (), -- the cross: leaves the deck early
}

local MAX_ICONS = 4
local MAX_KEYS = 2

function TutorialView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Tutorial")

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

	-- The offer ------------------------------------------------------------------------
	local offer, offerFace = Sticker.card(root, {
		name = "Offer",
		size = UDim2.fromOffset(560, 262),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		radius = 24,
		depth = 8,
		z = 6,
		visible = false,
	})
	offer.Active = true
	offerFace.Active = true
	local offerScale = Instance.new("UIScale")
	offerScale.Parent = offer
	local badge = Sticker.frame(offerFace, {
		name = "Tile",
		size = UDim2.fromOffset(96, 96),
		position = UDim2.fromOffset(24, 24),
		color = UI.sun,
		z = 3,
	})
	Sticker.corner(badge, 24)
	Sticker.stroke(badge, 3)
	Sticker.icon(badge, "chef_hat", {
		name = "Icon",
		size = UDim2.fromScale(0.76, 0.76),
		position = UDim2.fromScale(0.5, 0.48),
		anchor = Vector2.new(0.5, 0.5),
		z = 4,
	})
	Sticker.text(offerFace, {
		name = "Title",
		text = "First time here?",
		size = UDim2.fromOffset(400, 42),
		position = UDim2.fromOffset(138, 24),
		textSize = 32,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	Sticker.text(offerFace, {
		name = "Text",
		text = string.format(
			"Take the quick tutorial: eight cards, about a minute, and %d coins when you finish.",
			Perks.TUTORIAL_REWARD
		),
		size = UDim2.fromOffset(400, 60),
		position = UDim2.fromOffset(138, 68),
		textSize = 18,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 3,
	})
	local yes = Sticker.button(offerFace, {
		name = "Yes",
		size = UDim2.fromOffset(300, 74),
		position = UDim2.fromOffset(24, 156),
		color = UI.mint,
		text = "Show me",
		textSize = 28,
		radius = 18,
		depth = 7,
		z = 4,
		onActivated = callbacks.onYes,
	})
	local no = Sticker.button(offerFace, {
		name = "No",
		size = UDim2.fromOffset(196, 74),
		position = UDim2.fromOffset(340, 156),
		color = UI.paperShade,
		text = "Skip",
		textSize = 26,
		radius = 18,
		depth = 7,
		z = 4,
		onActivated = callbacks.onNo,
	})

	-- The deck -------------------------------------------------------------------------
	local deck, face = Sticker.card(root, {
		name = "Deck",
		size = UDim2.fromOffset(TutorialView.WIDTH, TutorialView.HEIGHT),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		radius = 26,
		depth = 9,
		z = 6,
		visible = false,
	})
	deck.Active = true
	face.Active = true
	local deckScale = Instance.new("UIScale")
	deckScale.Parent = deck

	Sticker.text(face, {
		name = "Heading",
		text = "How to play",
		size = UDim2.fromOffset(300, 40),
		position = UDim2.fromOffset(26, 14),
		textSize = 26,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local count = Sticker.text(face, {
		name = "Count",
		text = "",
		size = UDim2.fromOffset(120, 40),
		position = UDim2.new(1, -90, 0, 14),
		anchor = Vector2.new(1, 0),
		textSize = 20,
		textColor = UI.inkSoft,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Right,
		z = 3,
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

	-- the picture: up to four icons on tiles, with arrows between
	local strip = Sticker.frame(face, {
		name = "Picture",
		size = UDim2.new(1, 0, 0, 112),
		position = UDim2.fromOffset(0, 68),
		z = 3,
	})
	Sticker.list(
		strip,
		Enum.FillDirection.Horizontal,
		10,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	)
	local tiles: { Frame } = {}
	local icons: { ImageLabel } = {}
	local arrows: { ImageLabel } = {}
	for index = 1, MAX_ICONS do
		if index > 1 then
			arrows[index - 1] = Sticker.icon(strip, "arrow_right", {
				name = "Arrow" .. (index - 1),
				size = UDim2.fromOffset(36, 36),
				order = index * 2 - 1,
				z = 3,
			})
		end
		local tile = Sticker.frame(strip, {
			name = "Tile" .. index,
			size = UDim2.fromOffset(104, 104),
			color = UI.sky,
			order = index * 2,
			z = 3,
		})
		Sticker.corner(tile, 26)
		Sticker.stroke(tile, 3)
		icons[index] = Sticker.icon(tile, "hand", {
			name = "Icon",
			size = UDim2.fromScale(0.74, 0.74),
			position = UDim2.fromScale(0.5, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			z = 4,
		})
		tiles[index] = tile
	end

	local title = Sticker.text(face, {
		name = "Title",
		text = "",
		size = UDim2.new(1, -40, 0, 44),
		position = UDim2.fromOffset(20, 190),
		textSize = 34,
		font = Sticker.TITLE,
		z = 3,
	})
	local text = Sticker.text(face, {
		name = "Text",
		text = "",
		size = UDim2.new(1, -120, 0, 76),
		position = UDim2.fromOffset(60, 236),
		textSize = 19,
		textColor = UI.inkSoft,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 3,
	})

	-- the buttons this card talks about, by the names they have on this device
	local keyRow = Sticker.frame(face, {
		name = "Keys",
		size = UDim2.new(1, 0, 0, 48),
		position = UDim2.fromOffset(0, 322),
		z = 3,
	})
	Sticker.list(
		keyRow,
		Enum.FillDirection.Horizontal,
		16,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	)
	local chips: { Chip } = {}
	for index = 1, MAX_KEYS do
		local chip = Sticker.frame(keyRow, {
			name = "Key" .. index,
			size = UDim2.fromOffset(0, 46),
			color = UI.paperShade,
			order = index,
			z = 3,
		})
		chip.AutomaticSize = Enum.AutomaticSize.X
		Sticker.corner(chip, 23)
		Sticker.stroke(chip, 2)
		Sticker.pad(chip, 16, 0, 8, 0)
		Sticker.list(
			chip,
			Enum.FillDirection.Horizontal,
			10,
			Enum.HorizontalAlignment.Center,
			Enum.VerticalAlignment.Center
		)
		local label = Sticker.text(chip, {
			name = "Label",
			text = "",
			size = UDim2.fromOffset(0, 46),
			textSize = 17,
			textColor = UI.inkSoft,
			order = 1,
			z = 4,
		})
		label.AutomaticSize = Enum.AutomaticSize.X
		-- the key cap
		local cap = Sticker.frame(chip, {
			name = "Cap",
			size = UDim2.fromOffset(0, 34),
			color = UI.white,
			order = 2,
			z = 4,
		})
		cap.AutomaticSize = Enum.AutomaticSize.X
		Sticker.corner(cap, 10)
		Sticker.stroke(cap, 2)
		Sticker.pad(cap, 12, 0)
		local key = Sticker.text(cap, {
			name = "Key",
			text = "",
			size = UDim2.fromOffset(0, 34),
			textSize = 18,
			font = Sticker.TITLE,
			z = 5,
		})
		key.AutomaticSize = Enum.AutomaticSize.X
		chips[index] = { root = chip, label = label, key = key }
	end

	-- where in the deck this is
	local dotRow = Sticker.frame(face, {
		name = "Dots",
		size = UDim2.fromOffset(240, 16),
		position = UDim2.new(0.5, 0, 1, -48),
		anchor = Vector2.new(0.5, 0.5),
		z = 3,
	})
	Sticker.list(
		dotRow,
		Enum.FillDirection.Horizontal,
		8,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	)
	local dots: { Frame } = {}
	for index = 1, #TutorialView.STEPS do
		local dot = Sticker.frame(dotRow, {
			name = "Dot" .. index,
			size = UDim2.fromOffset(14, 14),
			color = UI.paperShade,
			order = index,
			z = 3,
		})
		Sticker.corner(dot, 7)
		Sticker.stroke(dot, 2)
		dots[index] = dot
	end

	local back = Sticker.button(face, {
		name = "Back",
		size = UDim2.fromOffset(170, 66),
		position = UDim2.new(0, 24, 1, -82),
		color = UI.paperShade,
		text = "Back",
		textSize = 24,
		radius = 16,
		depth = 6,
		z = 4,
		onActivated = callbacks.onBack,
	})
	local nextButton = Sticker.button(face, {
		name = "Next",
		size = UDim2.fromOffset(230, 66),
		position = UDim2.new(1, -24, 1, -82),
		anchor = Vector2.new(1, 0),
		color = UI.mint,
		text = "Next",
		textSize = 26,
		radius = 16,
		depth = 6,
		z = 4,
		onActivated = callbacks.onNext,
	})

	return {
		root = root,
		scale = scale,
		dim = dim,
		offer = offer,
		offerScale = offerScale,
		yes = yes,
		no = no,
		deck = deck,
		deckScale = deckScale,
		count = count,
		title = title,
		text = text,
		tiles = tiles,
		icons = icons,
		arrows = arrows,
		chips = chips,
		dots = dots,
		back = back,
		next = nextButton,
		offered = false,
		open = false,
		step = 1,
	}
end

local function dimmed(view: View)
	local on = view.offered or view.open
	if on then
		view.dim.Visible = true
		Sticker.tween(view.dim, Sticker.SMOOTH, { BackgroundTransparency = 0.45 })
	else
		Sticker.tween(view.dim, Sticker.FAST, { BackgroundTransparency = 1 })
		task.delay(0.13, function()
			if not (view.offered or view.open) then
				view.dim.Visible = false
			end
		end)
	end
end

local function show(card: Frame, scale: UIScale, on: boolean, still: () -> boolean)
	if on then
		card.Visible = true
		scale.Scale = 0.6
		Sticker.tween(scale, Sticker.POP, { Scale = 1 })
	else
		Sticker.tween(scale, Sticker.FAST, { Scale = 0.6 })
		task.delay(0.13, function()
			if not still() then
				card.Visible = false
			end
		end)
	end
end

-- Shows or hides the "First time here?" card.
function TutorialView.setOffer(view: View, offered: boolean)
	if view.offered == offered then
		return
	end
	view.offered = offered
	show(view.offer, view.offerScale, offered, function()
		return view.offered
	end)
	dimmed(view)
end

-- Shows or hides the deck.
function TutorialView.setOpen(view: View, open: boolean)
	if view.open == open then
		return
	end
	view.open = open
	show(view.deck, view.deckScale, open, function()
		return view.open
	end)
	dimmed(view)
end

-- Puts card `index` on the deck, with its buttons named for `device`. `reward` is what
-- finishing will pay (0 once it has been paid).
function TutorialView.showStep(view: View, index: number, device: Device, reward: number)
	local steps = TutorialView.STEPS
	local step = steps[math.clamp(index, 1, #steps)]
	local changed = view.step ~= index
	view.step = index
	view.count.Text = string.format("%d / %d", index, #steps)
	view.title.Text = step.title
	view.text.Text = step.text
	for slot, tile in view.tiles do
		local icon = step.icons[slot]
		tile.Visible = icon ~= nil
		tile.BackgroundColor3 = step.color
		if icon then
			Sticker.setIcon(view.icons[slot], icon)
		end
		local arrow = view.arrows[slot - 1]
		if arrow then
			arrow.Visible = icon ~= nil
		end
	end
	for slot, chip in view.chips do
		local key = step.keys[slot]
		chip.root.Visible = key ~= nil
		if key then
			chip.label.Text = key.label
			chip.key.Text = if device == "gamepad"
				then key.gamepad
				elseif device == "touch" then key.touch
				else key.keyboard
		end
	end
	for slot, dot in view.dots do
		dot.BackgroundColor3 = if slot == index
			then UI.sun
			elseif slot < index then UI.mint
			else UI.paperShade
	end
	view.back.setEnabled(index > 1)
	local last = index >= #steps
	view.next.setText(
		if not last then "Next" elseif reward > 0 then string.format("Done  +%d", reward) else "Done"
	)
	view.next.setColor(if last then UI.sun else UI.mint)
	if changed and view.open then
		Sticker.pop(view.title, 1.08)
	end
end

return TutorialView

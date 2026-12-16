--!strict
-- End-of-service card: stars, score, a few stats, and what to do next.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Modes = require(Shared.Modes)
local Palette = require(Shared.Palette)
local Types = require(Shared.Types)
local Sticker = require(script.Parent.Sticker)

local ResultsView = {}

local UI = Palette.ui
local BONUS_TINT = Color3.fromRGB(255, 120, 70) -- bonus stars glow hot

export type Callbacks = {
	onNext: () -> (),
	onRetry: () -> (),
	onLobby: () -> (),
	onLeave: () -> (),
	onStar: (index: number) -> (), -- a star just landed (for sound)
	onBest: (() -> ())?, -- the "new best" ribbon has just appeared
}

export type View = {
	root: Frame,
	scale: UIScale,
	dim: Frame,
	card: Frame,
	cardScale: UIScale,
	title: TextLabel,
	stars: { ImageLabel },
	bonus: { ImageLabel }, -- Spicy's and Inferno's bonus stars, beside the three
	score: TextLabel,
	ribbon: Frame,
	served: TextLabel,
	missed: TextLabel,
	streak: TextLabel,
	nextStar: TextLabel,
	coins: Frame,
	coinsLabel: TextLabel,
	coinsShown: number,
	next: Sticker.Button,
	retry: Sticker.Button,
	lobby: Sticker.Button,
	waiting: TextLabel,
	leave: Sticker.Button,
	callbacks: Callbacks,
	token: number,
	shown: boolean,
}

local function stat(parent: Instance, icon: string, caption: string, order: number): TextLabel
	local holder = Sticker.frame(parent, {
		name = caption,
		size = UDim2.fromOffset(136, 64),
		order = order,
		color = UI.paperShade,
		z = 3,
	})
	Sticker.corner(holder, 14)
	Sticker.stroke(holder, 2)
	Sticker.icon(holder, icon, {
		name = "Icon",
		size = UDim2.fromOffset(34, 34),
		position = UDim2.fromOffset(8, 15),
		z = 4,
	})
	local value = Sticker.text(holder, {
		name = "Value",
		text = "0",
		size = UDim2.fromOffset(84, 34),
		position = UDim2.fromOffset(46, 4),
		textSize = 30,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	Sticker.text(holder, {
		name = "Caption",
		text = caption,
		size = UDim2.fromOffset(84, 20),
		position = UDim2.fromOffset(46, 38),
		textSize = 14,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 4,
	})
	return value
end

function ResultsView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Results")
	root.Visible = false

	-- The dimmer ignores the UIScale by being sized far beyond the screen.
	local dim = Sticker.frame(root, {
		name = "Dim",
		size = UDim2.fromScale(4, 4),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		color = UI.night,
		transparency = 1,
	})

	local card, face = Sticker.card(root, {
		name = "Card",
		size = UDim2.fromOffset(500, 552),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		radius = 26,
		depth = 9,
		z = 2,
	})
	local cardScale = Instance.new("UIScale")
	cardScale.Parent = card

	local title = Sticker.text(face, {
		name = "Title",
		text = "",
		size = UDim2.new(1, -40, 0, 40),
		position = UDim2.fromOffset(20, 16),
		textSize = 30,
		font = Sticker.TITLE,
		z = 3,
	})

	local stars: { ImageLabel } = {}
	for index = 1, 3 do
		stars[index] = Sticker.icon(face, "star_empty", {
			name = "Star" .. index,
			size = UDim2.fromOffset(if index == 2 then 104 else 88, if index == 2 then 104 else 88),
			position = UDim2.new(0.5, (index - 2) * 108, 0, if index == 2 then 112 else 122),
			anchor = Vector2.new(0.5, 0.5),
			z = 4,
		})
	end

	-- bonus stars: hot-coloured, smaller, outside the three (4th right, 5th left)
	local bonus: { ImageLabel } = {}
	for index = 1, 2 do
		local side = if index == 1 then 1 else -1
		bonus[index] = Sticker.icon(face, "star_empty", {
			name = "Bonus" .. index,
			size = UDim2.fromOffset(62, 62),
			position = UDim2.new(0.5, side * 196, 0, 132),
			anchor = Vector2.new(0.5, 0.5),
			z = 4,
		})
		bonus[index].Visible = false
	end

	local score = Sticker.text(face, {
		name = "Score",
		text = "0",
		size = UDim2.new(1, 0, 0, 74),
		position = UDim2.fromOffset(0, 168),
		textSize = 72,
		font = Sticker.TITLE,
		z = 3,
	})

	local ribbon = Sticker.frame(face, {
		name = "NewBest",
		size = UDim2.fromOffset(150, 34),
		position = UDim2.new(1, 18, 0, 196),
		anchor = Vector2.new(1, 0),
		color = UI.tomato,
		z = 6,
		visible = false,
	})
	ribbon.Rotation = -8
	Sticker.corner(ribbon, 10)
	Sticker.stroke(ribbon, 3)
	Sticker.text(ribbon, {
		name = "Text",
		text = "New best!",
		textSize = 20,
		textColor = UI.white,
		font = Sticker.TITLE,
		z = 7,
	})

	local stats = Sticker.frame(face, {
		name = "Stats",
		size = UDim2.new(1, -40, 0, 64),
		position = UDim2.fromOffset(20, 252),
		z = 3,
	})
	Sticker.list(stats, Enum.FillDirection.Horizontal, 10, Enum.HorizontalAlignment.Center)
	local served = stat(stats, "check", "served", 1)
	local missed = stat(stats, "cross", "missed", 2)
	local streak = stat(stats, "flame", "best streak", 3)

	local nextStar = Sticker.text(face, {
		name = "NextStar",
		text = "",
		size = UDim2.new(1, -40, 0, 24),
		position = UDim2.fromOffset(20, 324),
		textSize = 16,
		textColor = UI.inkSoft,
		z = 3,
	})

	-- what this chef took home
	local coins = Sticker.frame(face, {
		name = "Coins",
		size = UDim2.fromOffset(0, 34),
		position = UDim2.new(0.5, 0, 0, 354),
		anchor = Vector2.new(0.5, 0),
		color = UI.sun,
		z = 3,
		visible = false,
	})
	coins.AutomaticSize = Enum.AutomaticSize.X
	Sticker.corner(coins, 17)
	Sticker.stroke(coins, 2)
	Sticker.pad(coins, 8, 0, 14, 0)
	Sticker.list(
		coins,
		Enum.FillDirection.Horizontal,
		6,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Center
	)
	Sticker.icon(coins, "coin", {
		name = "Icon",
		size = UDim2.fromOffset(26, 26),
		order = 1,
		z = 4,
	})
	local coinsLabel = Sticker.text(coins, {
		name = "Value",
		text = "",
		size = UDim2.fromOffset(0, 34),
		textSize = 19,
		font = Sticker.TITLE,
		order = 2,
		z = 4,
	})
	coinsLabel.AutomaticSize = Enum.AutomaticSize.X

	-- three choices for the leader: on to the next kitchen, this one again, or the list
	local function choice(name: string, x: number, color: Color3, text: string, run: () -> ())
		return Sticker.button(face, {
			name = name,
			size = UDim2.fromOffset(148, 74),
			position = UDim2.fromOffset(x, 402),
			color = color,
			text = text,
			textSize = 25,
			radius = 18,
			depth = 8,
			onActivated = run,
		})
	end
	local next = choice("Next", 22, UI.sun, "Next!", callbacks.onNext)
	local retry = choice("Retry", 176, UI.mint, "Retry", callbacks.onRetry)
	local lobby = choice("Lobby", 330, UI.sky, "Kitchens", callbacks.onLobby)

	-- everyone but the party leader waits for the leader's choice
	local waiting = Sticker.text(face, {
		name = "Waiting",
		text = "",
		size = UDim2.fromOffset(456, 68),
		position = UDim2.fromOffset(22, 402),
		textSize = 20,
		textColor = UI.inkSoft,
		wrap = true,
		z = 3,
		visible = false,
	})
	local leave = Sticker.confirmButton(face, {
		name = "Leave",
		size = UDim2.fromOffset(190, 36),
		position = UDim2.new(0.5, 0, 0, 492),
		anchor = Vector2.new(0.5, 0),
		color = UI.paperShade,
		text = "Leave to the plaza",
		ask = "Leave the party?",
		textSize = 16,
		radius = 10,
		depth = 4,
		stroke = 2,
		onConfirmed = callbacks.onLeave,
	})

	return {
		root = root,
		scale = scale,
		dim = dim,
		card = card,
		cardScale = cardScale,
		title = title,
		stars = stars,
		bonus = bonus,
		score = score,
		ribbon = ribbon,
		served = served,
		missed = missed,
		streak = streak,
		nextStar = nextStar,
		coins = coins,
		coinsLabel = coinsLabel,
		coinsShown = 0,
		next = next,
		retry = retry,
		lobby = lobby,
		waiting = waiting,
		leave = leave,
		callbacks = callbacks,
		token = 0,
		shown = false,
	}
end

-- Plays the reveal: card pops in, score counts up, stars land one by one.
function ResultsView.show(view: View, results: Types.ResultsView, levelName: string)
	view.token += 1
	local token = view.token
	view.shown = true

	local mode = Modes.get(results.mode)
	view.title.Text = if mode.index == Modes.DEFAULT
		then levelName
		else levelName .. " - " .. mode.name
	view.served.Text = tostring(results.served)
	view.missed.Text = tostring(results.missed)
	view.streak.Text = tostring(results.bestStreak)
	view.ribbon.Visible = false
	view.score.Text = "0"
	for _, star in view.stars do
		Sticker.setIcon(star, "star_empty")
	end
	for index, star in view.bonus do
		Sticker.setIcon(star, "star_empty")
		star.ImageColor3 = Color3.new(1, 1, 1)
		star.Visible = index <= mode.bonus
	end

	local nextNeed: number? = nil
	for _, need in results.thresholds do
		if results.score < need then
			nextNeed = need
			break
		end
	end
	view.nextStar.Text = if results.stars >= mode.maxStars
			and mode.maxStars < #results.thresholds
		then string.format(
			"%s rounds stop at %d stars - try Normal for more",
			mode.name,
			mode.maxStars
		)
		elseif nextNeed then string.format(
			"%d more for the next star",
			nextNeed - results.score
		)
		else "Every star earned. The kitchen is yours!"

	view.next.setEnabled(false)
	view.retry.setEnabled(false)
	view.lobby.setEnabled(false)

	view.root.Visible = true
	view.dim.BackgroundTransparency = 1
	Sticker.tween(view.dim, Sticker.SMOOTH, { BackgroundTransparency = 0.45 })
	view.cardScale.Scale = 0.5
	Sticker.tween(view.cardScale, Sticker.POP, { Scale = 1 })

	task.spawn(function()
		-- score count-up
		local steps = 24
		for step = 1, steps do
			task.wait(0.03)
			if view.token ~= token then
				return
			end
			view.score.Text = tostring(math.floor(results.score * step / steps + 0.5))
		end
		Sticker.pop(view.score, 1.2)
		for index = 1, math.clamp(results.stars, 0, 3) do
			task.wait(0.35)
			if view.token ~= token then
				return
			end
			Sticker.setIcon(view.stars[index], "star_full")
			Sticker.pop(view.stars[index], 2)
			view.callbacks.onStar(index)
		end
		for index = 1, math.clamp(results.stars - 3, 0, #view.bonus) do
			task.wait(0.4)
			if view.token ~= token then
				return
			end
			local star = view.bonus[index]
			Sticker.setIcon(star, "star_full")
			star.ImageColor3 = BONUS_TINT
			Sticker.pop(star, 2.4)
			view.callbacks.onStar(3 + index)
		end
		if results.newBest then
			task.wait(0.3)
			if view.token ~= token then
				return
			end
			view.ribbon.Visible = true
			if view.callbacks.onBest then
				view.callbacks.onBest()
			end
			Sticker.pop(view.ribbon, 1.8)
		end
	end)
end

-- The coins this chef took home from the round (0 hides the line).
function ResultsView.setCoins(view: View, coins: number)
	if coins == view.coinsShown then
		return
	end
	view.coinsShown = coins
	view.coins.Visible = coins > 0
	if coins > 0 then
		view.coinsLabel.Text = string.format("+%d coins", coins)
		Sticker.pop(view.coins, 1.35)
	end
end

-- The leader gets the buttons; everyone else is told who they are waiting for.
function ResultsView.setLeading(view: View, leading: boolean, leaderName: string)
	view.next.root.Visible = leading
	view.retry.root.Visible = leading
	view.lobby.root.Visible = leading
	view.waiting.Visible = not leading
	view.waiting.Text = "Waiting for " .. leaderName .. " to pick what's next"
end

function ResultsView.setButtonsEnabled(view: View, enabled: boolean)
	view.next.setEnabled(enabled)
	view.retry.setEnabled(enabled)
	view.lobby.setEnabled(enabled)
end

function ResultsView.hide(view: View)
	if not view.shown then
		return
	end
	view.shown = false
	view.token += 1
	local token = view.token
	Sticker.tween(view.dim, Sticker.SMOOTH, { BackgroundTransparency = 1 })
	Sticker.tween(view.cardScale, Sticker.SMOOTH, { Scale = 0 })
	task.delay(0.32, function()
		if view.token == token then
			view.root.Visible = false
		end
	end)
end

return ResultsView

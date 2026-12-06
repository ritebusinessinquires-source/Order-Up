--!strict
-- The in-round heads-up display: order rail, score with star progress, clock, streak
-- chip, centre banner and the control hints. Builds instances and exposes small update
-- functions; the Hud controller decides when to call them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Palette = require(Shared.Palette)
local Store = require(Shared.Store)
local Types = require(Shared.Types)
local Sticker = require(script.Parent.Sticker)
local Ticket = require(script.Parent.Ticket)

local HudView = {}

local UI = Palette.ui
local MARGIN = 16

export type Hint = { key: string, text: string }

export type View = {
	root: Frame,
	scale: UIScale,
	topInset: number,
	roundVisible: boolean,
	rail: Frame,
	tickets: { [number]: Ticket.Ticket },
	scoreCard: Frame,
	scoreLabel: TextLabel,
	starBar: Sticker.Bar,
	stars: { ImageLabel },
	shownScore: number,
	streakChip: Frame,
	streakLabel: TextLabel,
	timerCard: Frame,
	timerFace: Frame,
	timerLabel: TextLabel,
	music: Sticker.Button,
	musicPanel: Frame,
	musicMute: Sticker.Button,
	musicDown: Sticker.Button,
	musicUp: Sticker.Button,
	musicTrack: TextButton,
	musicFill: Frame,
	musicKnob: Frame,
	twistCard: Frame,
	twistName: TextLabel,
	twistLine: TextLabel,
	twistShown: string, -- name of the twist the chip is showing, "" while hidden
	boostRow: Frame,
	boostKey: string, -- the boosts the row is showing, joined, and whether the chip is above it
	banner: TextLabel,
	bannerSub: TextLabel,
	bannerScale: UIScale,
	hints: Frame,
	bannerToken: number,
}

local function formatClock(seconds: number): string
	local whole = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", whole // 60, whole % 60)
end

function HudView.build(parent: Instance?): View
	local root, scale = Sticker.screen(parent, "Hud")

	-- Score -----------------------------------------------------------------------
	local scoreCard, scoreFace = Sticker.card(root, {
		name = "Score",
		size = UDim2.fromOffset(214, 92),
		position = UDim2.fromOffset(MARGIN, MARGIN),
		radius = 16,
	})
	Sticker.icon(scoreFace, "coin", {
		name = "Coin",
		size = UDim2.fromOffset(40, 40),
		position = UDim2.fromOffset(10, 6),
		z = 3,
	})
	local scoreLabel = Sticker.text(scoreFace, {
		name = "Value",
		text = "0",
		size = UDim2.fromOffset(150, 40),
		position = UDim2.fromOffset(56, 6),
		textSize = 36,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local starBar = Sticker.bar(scoreFace, {
		name = "StarBar",
		size = UDim2.fromOffset(182, 10),
		position = UDim2.fromOffset(14, 64),
		fillColor = UI.sun,
		z = 3,
	})
	local stars: { ImageLabel } = {}
	for index = 1, 3 do
		stars[index] = Sticker.icon(starBar.root, "star_empty", {
			name = "Star" .. index,
			size = UDim2.fromOffset(26, 26),
			position = UDim2.fromScale(index / 3, 0.5),
			anchor = Vector2.new(0.5, 0.5),
			z = 6,
		})
	end

	local streakChip, streakFace = Sticker.card(root, {
		name = "Streak",
		size = UDim2.fromOffset(124, 40),
		position = UDim2.fromOffset(MARGIN, MARGIN + 100),
		color = UI.tomato,
		radius = 18,
		depth = 4,
		visible = false,
	})
	Sticker.icon(streakFace, "flame", {
		name = "Flame",
		size = UDim2.fromOffset(28, 28),
		position = UDim2.fromOffset(8, 4),
		z = 3,
	})
	local streakLabel = Sticker.text(streakFace, {
		name = "Value",
		text = "",
		size = UDim2.new(1, -44, 1, 0),
		position = UDim2.fromOffset(40, 0),
		textSize = 20,
		textColor = UI.white,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	-- Clock -----------------------------------------------------------------------
	local timerCard, timerFace = Sticker.card(root, {
		name = "Timer",
		size = UDim2.fromOffset(156, 66),
		position = UDim2.new(1, -MARGIN, 0, MARGIN),
		anchor = Vector2.new(1, 0),
		radius = 16,
	})
	Sticker.icon(timerFace, "clock", {
		name = "Clock",
		size = UDim2.fromOffset(40, 40),
		position = UDim2.fromOffset(10, 10),
		z = 3,
	})
	local timerLabel = Sticker.text(timerFace, {
		name = "Value",
		text = "0:00",
		size = UDim2.fromOffset(96, 60),
		position = UDim2.fromOffset(54, 0),
		textSize = 34,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	local music = Sticker.button(root, {
		name = "Music",
		size = UDim2.fromOffset(48, 50),
		position = UDim2.new(1, -MARGIN - 164, 0, MARGIN + 8),
		anchor = Vector2.new(1, 0),
		color = UI.paper,
		icon = "music_on",
		iconSize = 30,
		radius = 14,
		depth = 5,
	})

	-- Music panel: drops down from the music button with a mute switch and a slider
	local musicPanel, musicFace = Sticker.card(music.root, {
		name = "Panel",
		size = UDim2.fromOffset(262, 60),
		position = UDim2.new(1, 0, 1, 12),
		anchor = Vector2.new(1, 0),
		color = UI.paper,
		radius = 14,
		depth = 4,
		visible = false,
		z = 20,
	})
	local musicMute = Sticker.button(musicFace, {
		name = "Mute",
		size = UDim2.fromOffset(42, 40),
		position = UDim2.fromOffset(8, 6),
		color = UI.mint,
		icon = "music_on",
		iconSize = 26,
		radius = 10,
		depth = 4,
		z = 21,
	})
	local musicDown = Sticker.button(musicFace, {
		name = "Down",
		size = UDim2.fromOffset(34, 40),
		position = UDim2.fromOffset(58, 6),
		color = UI.paperShade,
		text = "-",
		textSize = 26,
		radius = 10,
		depth = 4,
		z = 21,
	})
	local musicUp = Sticker.button(musicFace, {
		name = "Up",
		size = UDim2.fromOffset(34, 40),
		position = UDim2.new(1, -8, 0, 6),
		anchor = Vector2.new(1, 0),
		color = UI.paperShade,
		text = "+",
		textSize = 26,
		radius = 10,
		depth = 4,
		z = 21,
	})
	local musicTrack = Instance.new("TextButton")
	musicTrack.Name = "Track"
	musicTrack.Text = ""
	musicTrack.AutoButtonColor = false
	musicTrack.BackgroundTransparency = 1
	musicTrack.Size = UDim2.fromOffset(110, 44)
	musicTrack.Position = UDim2.fromOffset(100, 4)
	musicTrack.ZIndex = 21
	musicTrack.Parent = musicFace
	local groove = Instance.new("Frame")
	groove.Name = "Groove"
	groove.Size = UDim2.new(1, 0, 0, 10)
	groove.Position = UDim2.fromScale(0, 0.5)
	groove.AnchorPoint = Vector2.new(0, 0.5)
	groove.BackgroundColor3 = UI.paperShade
	groove.BorderSizePixel = 0
	groove.ZIndex = 21
	groove.Parent = musicTrack
	local grooveCorner = Instance.new("UICorner")
	grooveCorner.CornerRadius = UDim.new(1, 0)
	grooveCorner.Parent = groove
	local musicFill = Instance.new("Frame")
	musicFill.Name = "Fill"
	musicFill.Size = UDim2.fromScale(0.5, 1)
	musicFill.BackgroundColor3 = UI.sky
	musicFill.BorderSizePixel = 0
	musicFill.ZIndex = 22
	musicFill.Parent = groove
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(1, 0)
	fillCorner.Parent = musicFill
	local musicKnob = Instance.new("Frame")
	musicKnob.Name = "Knob"
	musicKnob.Size = UDim2.fromOffset(20, 20)
	musicKnob.AnchorPoint = Vector2.new(0.5, 0.5)
	musicKnob.Position = UDim2.fromScale(0.5, 0.5)
	musicKnob.BackgroundColor3 = UI.white
	musicKnob.BorderSizePixel = 0
	musicKnob.ZIndex = 23
	musicKnob.Parent = musicTrack
	local knobCorner = Instance.new("UICorner")
	knobCorner.CornerRadius = UDim.new(1, 0)
	knobCorner.Parent = musicKnob
	local knobStroke = Instance.new("UIStroke")
	knobStroke.Thickness = 3
	knobStroke.Color = UI.ink
	knobStroke.Parent = musicKnob

	-- Twist chip: what this kitchen's twist is up to, under the clock ------------------
	local twistCard, twistFace = Sticker.card(root, {
		name = "Twist",
		size = UDim2.fromOffset(214, 58),
		position = UDim2.new(1, -MARGIN, 0, MARGIN + 76),
		anchor = Vector2.new(1, 0),
		color = UI.sky,
		radius = 14,
		depth = 4,
		visible = false,
	})
	Sticker.icon(twistFace, "sparkle", {
		name = "Icon",
		size = UDim2.fromOffset(30, 30),
		position = UDim2.fromOffset(8, 10),
		z = 3,
	})
	local twistName = Sticker.text(twistFace, {
		name = "Name",
		text = "",
		size = UDim2.new(1, -52, 0, 22),
		position = UDim2.fromOffset(44, 5),
		textSize = 17,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local twistLine = Sticker.text(twistFace, {
		name = "Line",
		text = "",
		size = UDim2.new(1, -52, 0, 20),
		position = UDim2.fromOffset(44, 27),
		textSize = 15,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	-- Boosts at work this round: badges under the clock ---------------------------------
	local boostRow = Sticker.frame(root, {
		name = "Boosts",
		size = UDim2.fromOffset(214, 44),
		position = UDim2.new(1, -MARGIN, 0, MARGIN + 76),
		anchor = Vector2.new(1, 0),
		visible = false,
	})
	Sticker.list(
		boostRow,
		Enum.FillDirection.Horizontal,
		8,
		Enum.HorizontalAlignment.Right,
		Enum.VerticalAlignment.Center
	)

	-- Order rail ------------------------------------------------------------------
	local rail = Sticker.frame(root, {
		name = "Rail",
		size = UDim2.new(1, -2 * (214 + MARGIN * 2), 0, Ticket.HEIGHT + 14),
		position = UDim2.new(0.5, 0, 0, 2),
		anchor = Vector2.new(0.5, 0),
	})
	Sticker.list(
		rail,
		Enum.FillDirection.Horizontal,
		8,
		Enum.HorizontalAlignment.Center,
		Enum.VerticalAlignment.Top
	)
	-- the wire the tickets hang from
	local wire = Sticker.frame(root, {
		name = "Wire",
		size = UDim2.new(1, -2 * (214 + MARGIN * 2) - 40, 0, 5),
		position = UDim2.new(0.5, 0, 0, 9),
		anchor = Vector2.new(0.5, 0),
		color = UI.ink,
	})
	Sticker.corner(wire, 3)

	-- Banner ----------------------------------------------------------------------
	local banner = Sticker.text(root, {
		name = "Banner",
		text = "",
		size = UDim2.new(1, 0, 0, 130),
		position = UDim2.fromScale(0.5, 0.4),
		anchor = Vector2.new(0.5, 0.5),
		textSize = 110,
		textColor = UI.white,
		font = Sticker.TITLE,
		outline = 7,
		z = 20,
		visible = false,
	})
	local bannerScale = Instance.new("UIScale")
	bannerScale.Parent = banner
	local bannerSub = Sticker.text(banner, {
		name = "Sub",
		text = "",
		size = UDim2.new(1, 0, 0, 40),
		position = UDim2.new(0.5, 0, 1, 4),
		anchor = Vector2.new(0.5, 0),
		textSize = 30,
		textColor = UI.sun,
		font = Sticker.TITLE,
		outline = 4,
		z = 20,
	})

	-- Control hints -----------------------------------------------------------------
	local hints = Sticker.frame(root, {
		name = "Hints",
		size = UDim2.fromOffset(600, 40),
		position = UDim2.new(0, MARGIN, 1, -MARGIN),
		anchor = Vector2.new(0, 1),
	})
	Sticker.list(
		hints,
		Enum.FillDirection.Horizontal,
		8,
		Enum.HorizontalAlignment.Left,
		Enum.VerticalAlignment.Bottom
	)

	return {
		root = root,
		scale = scale,
		topInset = 0,
		roundVisible = true,
		rail = rail,
		tickets = {},
		scoreCard = scoreCard,
		scoreLabel = scoreLabel,
		starBar = starBar,
		stars = stars,
		shownScore = 0,
		streakChip = streakChip,
		streakLabel = streakLabel,
		timerCard = timerCard,
		timerFace = timerFace,
		timerLabel = timerLabel,
		music = music,
		musicPanel = musicPanel,
		musicMute = musicMute,
		musicDown = musicDown,
		musicUp = musicUp,
		musicTrack = musicTrack,
		musicFill = musicFill,
		musicKnob = musicKnob,
		twistCard = twistCard,
		twistName = twistName,
		twistLine = twistLine,
		twistShown = "",
		boostRow = boostRow,
		boostKey = "",
		banner = banner,
		bannerSub = bannerSub,
		bannerScale = bannerScale,
		hints = hints,
		bannerToken = 0,
	}
end

-- Shows the round widgets (score, clock, rail) or hides them for the lobby.
function HudView.setRoundVisible(view: View, visible: boolean)
	view.scoreCard.Visible = visible
	view.timerCard.Visible = visible
	view.rail.Visible = visible
	local wire = view.root:FindFirstChild("Wire")
	if wire and wire:IsA("GuiObject") then
		wire.Visible = visible
	end
	if not visible then
		view.streakChip.Visible = false
		view.twistCard.Visible = false
		view.twistShown = ""
		view.boostRow.Visible = false
		view.boostKey = ""
	end
	-- In the lobby the bottom of the screen belongs to the kitchen picker, and the
	-- score corner is free: the control legend moves up there.
	view.roundVisible = visible
	-- the music button sits beside the clock while a round is on, and takes its corner otherwise
	view.music.root.Position = if visible
		then UDim2.new(1, -MARGIN - 164, 0, MARGIN + 8)
		else UDim2.new(1, -MARGIN, 0, MARGIN)
	view.hints.AnchorPoint = if visible then Vector2.new(0, 1) else Vector2.zero
	view.hints.Position = if visible
		then UDim2.new(0, MARGIN, 1, -MARGIN)
		else UDim2.fromOffset(MARGIN, MARGIN + view.topInset)
	local layout = view.hints:FindFirstChildOfClass("UIListLayout")
	if layout then
		layout.VerticalAlignment = if visible
			then Enum.VerticalAlignment.Bottom
			else Enum.VerticalAlignment.Top
	end
end

-- Roblox keeps its own buttons in the top-left corner. `inset` is how far down they
-- reach, in this view's own (scaled) units: the score corner starts below them.
function HudView.setTopInset(view: View, inset: number)
	view.topInset = inset
	view.scoreCard.Position = UDim2.fromOffset(MARGIN, MARGIN + inset)
	view.streakChip.Position = UDim2.fromOffset(MARGIN, MARGIN + inset + 100)
	if not view.roundVisible then
		view.hints.Position = UDim2.fromOffset(MARGIN, MARGIN + inset)
	end
end

function HudView.setScore(view: View, score: number, thresholds: { number })
	if score ~= view.shownScore then
		local gained = score > view.shownScore
		view.shownScore = score
		view.scoreLabel.Text = tostring(score)
		if gained then
			Sticker.pop(view.scoreLabel, 1.25)
		end
	end
	local top = thresholds[#thresholds] or 1
	view.starBar.set(score / math.max(top, 1), UI.sun)
	for index, star in view.stars do
		local need = thresholds[index]
		if need then
			star.Position = UDim2.fromScale(math.clamp(need / math.max(top, 1), 0, 1), 0.5)
			local earned = score >= need
			local name = if earned then "star_full" else "star_empty"
			if star:GetAttribute("Icon") ~= name then
				Sticker.setIcon(star, name)
				if earned then
					Sticker.pop(star, 1.8)
				end
			end
		end
	end
end

-- The tip multiplier the next dish earns: it grows while tickets go out in the order
-- they came in, so the chip only shows once there is something to lose.
function HudView.setStreak(view: View, streak: number)
	local multiplier = math.clamp(streak + 1, 1, Config.TIP_MULTIPLIER_MAX)
	local shown = multiplier > 1
	if shown then
		local text = string.format("Tip x%d", multiplier)
		if not view.streakChip.Visible or view.streakLabel.Text ~= text then
			Sticker.pop(view.streakChip, 1.3)
		end
		view.streakLabel.Text = text
	end
	view.streakChip.Visible = shown
end

-- The twist chip under the clock. `name` nil hides it; `left` adds a countdown.
function HudView.setTwist(view: View, name: string?, line: string, left: number?)
	if not name or not view.roundVisible then
		if view.twistShown ~= "" then
			view.twistShown = ""
			view.twistCard.Visible = false
		end
		return
	end
	local text = if left then string.format("%s  %ds", line, math.ceil(left)) else line
	if view.twistLine.Text ~= text then
		local changed = not string.find(view.twistLine.Text, line, 1, true)
		view.twistLine.Text = text
		if changed and view.twistShown == name then
			Sticker.pop(view.twistCard, 1.12) -- the twist moved on a phase
		end
	end
	if view.twistShown ~= name then
		view.twistShown = name
		view.twistName.Text = name
		view.twistCard.Visible = true
		Sticker.pop(view.twistCard, 1.2)
	end
end

-- The boosts the party put into this round: a row of badges under the clock (and under
-- the twist chip, when there is one).
function HudView.setBoosts(view: View, ids: { string })
	local shown = if view.roundVisible then ids else {}
	local low = view.twistCard.Visible
	local key = table.concat(shown, ",") .. (if low then "|low" else "")
	if key == view.boostKey then
		return
	end
	view.boostKey = key
	view.boostRow.Visible = #shown > 0
	view.boostRow.Position = UDim2.new(1, -MARGIN, 0, MARGIN + 76 + (if low then 66 else 0))
	local have: { [string]: boolean } = {}
	for _, child in view.boostRow:GetChildren() do
		if child:IsA("Frame") then
			if table.find(shown, child.Name) then
				have[child.Name] = true
			else
				child:Destroy()
			end
		end
	end
	for index, id in shown do
		local boost = Store.boost(id)
		if boost and not have[id] then
			local badge = Sticker.frame(view.boostRow, {
				name = id,
				size = UDim2.fromOffset(42, 42),
				color = boost.color,
				order = index,
				z = 3,
			})
			Sticker.corner(badge, 21)
			Sticker.stroke(badge, 3)
			Sticker.icon(badge, boost.icon, {
				name = "Icon",
				size = UDim2.fromOffset(30, 30),
				position = UDim2.fromScale(0.5, 0.5),
				anchor = Vector2.new(0.5, 0.5),
				z = 4,
			})
			Sticker.pop(badge, 1.8)
		end
	end
end

function HudView.setTimer(view: View, seconds: number, now: number)
	view.timerLabel.Text = formatClock(seconds)
	local low = seconds <= Config.TIME_LOW and seconds > 0
	local pulse = low and (now % 1) < 0.5
	view.timerFace.BackgroundColor3 = if pulse then UI.tomato else UI.paper
	view.timerLabel.TextColor3 = if pulse then UI.white else UI.ink
end

-- Brings the rail in line with the server's open orders. Returns how many tickets
-- were added (so the caller can decide whether to make a sound).
function HudView.syncOrders(view: View, orders: { Types.OrderView }): number
	local open: { [number]: boolean } = {}
	local added = 0
	for _, order in orders do
		open[order.id] = true
		local ticket = view.tickets[order.id]
		if ticket then
			ticket.expiresAt = order.expiresAt
			ticket.duration = order.duration
		else
			local created =
				Ticket.new(view.rail, order.id, order.recipe, order.duration, order.expiresAt)
			view.tickets[order.id] = created
			Ticket.enter(created)
			added += 1
		end
	end
	for id, ticket in view.tickets do
		if not open[id] then
			view.tickets[id] = nil
			Ticket.close(ticket, "gone")
		end
	end
	-- the oldest ticket is the one that keeps the tip multiplier growing
	local oldest = math.huge
	for id in view.tickets do
		oldest = math.min(oldest, id)
	end
	for id, ticket in view.tickets do
		Ticket.setFirst(ticket, id == oldest)
	end
	return added
end

-- An order was resolved: colour its ticket before the next sync removes it.
function HudView.resolveOrder(view: View, orderId: number, verdict: "served" | "expired")
	local ticket = view.tickets[orderId]
	if ticket then
		view.tickets[orderId] = nil
		Ticket.close(ticket, verdict)
	end
end

function HudView.tick(view: View, now: number)
	for _, ticket in view.tickets do
		Ticket.update(ticket, now)
	end
end

-- Big centre lettering ("3", "Order up!", "Time!"). Replaces any banner still showing.
function HudView.showBanner(view: View, text: string, sub: string?, color: Color3?, hold: number?)
	view.bannerToken += 1
	local token = view.bannerToken
	local banner = view.banner
	banner.Text = text
	banner.TextColor3 = color or UI.white
	banner.TextTransparency = 0
	view.bannerSub.Text = sub or ""
	view.bannerSub.TextTransparency = 0
	banner.Visible = true
	for _, label in { banner, view.bannerSub } do
		local stroke = label:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Transparency = 0
		end
	end
	view.bannerScale.Scale = 0.3
	Sticker.tween(view.bannerScale, Sticker.POP, { Scale = 1 })
	task.delay(hold or 0.8, function()
		if view.bannerToken ~= token then
			return
		end
		for _, label in { banner, view.bannerSub } do
			Sticker.tween(label, Sticker.SMOOTH, { TextTransparency = 1 })
			local stroke = label:FindFirstChildOfClass("UIStroke")
			if stroke then
				Sticker.tween(stroke, Sticker.SMOOTH, { Transparency = 1 })
			end
		end
		task.delay(0.32, function()
			if view.bannerToken == token then
				banner.Visible = false
			end
		end)
	end)
end

-- Bottom-left legend: one chip per control. An empty list hides it (touch devices).
function HudView.setHints(view: View, list: { Hint })
	for _, child in view.hints:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for index, hint in list do
		local chip, face = Sticker.card(view.hints, {
			name = "Hint" .. index,
			size = UDim2.fromOffset(0, 36),
			radius = 12,
			depth = 4,
			stroke = 2.5,
			order = index,
		})
		chip.AutomaticSize = Enum.AutomaticSize.X
		Sticker.list(
			face,
			Enum.FillDirection.Horizontal,
			6,
			Enum.HorizontalAlignment.Left,
			Enum.VerticalAlignment.Center
		)
		Sticker.pad(face, 8, 0, 12, 0)
		face.AutomaticSize = Enum.AutomaticSize.X
		face.Size = UDim2.new(0, 0, 1, -4)
		local key = Sticker.text(face, {
			name = "Key",
			text = hint.key,
			size = UDim2.fromOffset(0, 22),
			textSize = 14,
			textColor = UI.white,
			font = Sticker.TITLE,
			order = 1,
			z = 3,
		})
		key.BackgroundColor3 = UI.ink
		key.BackgroundTransparency = 0
		key.AutomaticSize = Enum.AutomaticSize.X
		Sticker.corner(key, 6)
		Sticker.pad(key, 7, 0)
		local text = Sticker.text(face, {
			name = "Text",
			text = hint.text,
			size = UDim2.fromOffset(0, 22),
			textSize = 16,
			order = 2,
			z = 3,
		})
		text.AutomaticSize = Enum.AutomaticSize.X
	end
end

-- The music panel: where the slider stands (0 to 1) and whether the music is on.
function HudView.setMusic(view: View, level: number, on: boolean)
	view.musicFill.Size = UDim2.fromScale(level, 1)
	view.musicKnob.Position = UDim2.fromScale(level, 0.5)
	view.musicFill.BackgroundColor3 = if on then UI.sky else UI.paperShade
	view.musicMute.setColor(if on then UI.mint else UI.paperShade)
	local shown = on and level > 0
	for _, button in { view.music, view.musicMute } do
		if button.icon then
			Sticker.setIcon(button.icon, if shown then "music_on" else "music_off")
		end
	end
end

return HudView

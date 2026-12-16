--!strict
-- The "Perks" page of the shop window (UI/PerksView): the perk spinner on the left - a
-- reel, a coin spin, the free daily spin and the exact odds - and every perk in the
-- catalogue on the right, to equip once it has been won. Also draws the small card that
-- lists the equipped perks during a round (Controllers/PerkBar). Pure UI: what is owned
-- and equipped is handed in, the server's answer to a spin is handed in, and every press
-- goes out through a callback.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Buffs = require(Shared.Buffs)
local Palette = require(Shared.Palette)
local Sticker = require(script.Parent.Sticker)

local BuffsView = {}

local UI = Palette.ui

export type Card = {
	root: Frame,
	face: Frame,
	tile: Frame,
	icon: ImageLabel,
	unknown: TextLabel,
	name: TextLabel,
	text: TextLabel,
	tag: TextLabel,
	equip: Sticker.Button,
}

export type View = {
	page: Frame,
	cards: { [string]: Card },
	list: ScrollingFrame,
	slots: TextLabel,
	reel: Frame,
	reelIcon: ImageLabel,
	reelUnknown: TextLabel,
	reelName: TextLabel,
	reelTag: TextLabel,
	result: TextLabel,
	spin: Sticker.Button,
	free: Sticker.Button,
	buy: Sticker.Button, -- spins for Robux (Store.spinPacks), beside the free spin
	odds: { [string]: TextLabel },
	blocked: TextLabel,
	spinning: boolean, -- the reel is turning (waiting for the server, or landing)
	spinToken: number,
	shown: string, -- id of the perk on the reel ("" = the question mark)
}

export type Callbacks = {
	onSpin: (free: boolean) -> (), -- (a paid spin uses a bought spin first, else coins)
	onBuySpins: () -> (),
	onEquip: (buffId: string, on: boolean) -> (),
}

export type Model = {
	ready: boolean, -- the server has seen this player's stored wallet
	coins: number,
	owned: { [string]: boolean }, -- perk id -> won
	equipped: { string }, -- perk ids switched on
	freeReady: boolean, -- today's free spin has not been used
	untilTomorrow: number, -- seconds to the next UTC day
	paidSpins: boolean, -- the server lets this player buy spins with coins
	bought: number, -- spins bought with Robux, not used yet
	spinPrice: number?, -- Robux for a pack of spins (nil: not on sale)
	pending: string?, -- what is on its way to the server: "spin" | "perk:<id>" | ...
}

local LIST_WIDTH, LIST_HEIGHT = 547, 439 -- the scrolling list of perks
local ROW_HEIGHT, ROW_GAP = 54, 6
local SPIN_WIDTH = 300
local REEL_TICK = 0.07 -- seconds a perk stays on the reel while it turns at full speed
local LAND_STEPS = 12 -- perks the reel still shows, ever slower, once the answer is in

-- "5 h 12 min" / "12 min" / "under a minute"
local function shortWait(seconds: number): string
	local minutes = math.ceil(math.max(0, seconds) / 60)
	if minutes >= 60 then
		return string.format("%dh %02dm", math.floor(minutes / 60), minutes % 60)
	end
	return string.format("%dm", math.max(1, minutes))
end

local function howLong(seconds: number): string
	local minutes = math.floor(math.max(0, seconds) / 60)
	if minutes >= 60 then
		return string.format("%d h %02d min", math.floor(minutes / 60), minutes % 60)
	elseif minutes >= 1 then
		return string.format("%d min", minutes)
	end
	return "under a minute"
end

local function rarityColor(buff: Buffs.Buff): Color3
	return Buffs.rarityColors[buff.rarity] or UI.paperShade
end

-- A small pill naming a rarity, in its colour.
local function rarityTag(parent: Instance, name: string, position: UDim2, z: number): TextLabel
	local tag = Sticker.text(parent, {
		name = name,
		text = "",
		size = UDim2.fromOffset(84, 18),
		position = position,
		textSize = 12,
		textColor = UI.white,
		font = Sticker.TITLE,
		outline = 2,
		z = z,
	})
	tag.BackgroundTransparency = 0
	tag.BackgroundColor3 = UI.paperShade
	Sticker.corner(tag, 9)
	return tag
end

-- One line of the list: the perk's picture, name and rarity, what it does, and the button
-- that equips it. A perk that has not been won shows none of that (see update).
local function perkCard(
	parent: Instance,
	buff: Buffs.Buff,
	index: number,
	callbacks: Callbacks
): Card
	local color = rarityColor(buff)
	local root, face = Sticker.card(parent, {
		name = "Perk_" .. buff.id,
		size = UDim2.fromOffset(LIST_WIDTH - 12, ROW_HEIGHT),
		color = UI.white,
		radius = 12,
		depth = 4,
		z = 3,
	})
	root.LayoutOrder = index
	local tile = Sticker.frame(face, {
		name = "Tile",
		size = UDim2.fromOffset(40, 40),
		position = UDim2.fromOffset(6, 5),
		color = color:Lerp(UI.white, 0.55),
		z = 3,
	})
	Sticker.corner(tile, 10)
	Sticker.stroke(tile, 2)
	local icon = Sticker.icon(tile, buff.icon, {
		name = "Icon",
		size = UDim2.fromOffset(32, 32),
		position = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		z = 4,
	})
	local unknown = Sticker.text(tile, {
		name = "Unknown",
		text = "?",
		textSize = 28,
		textColor = UI.inkSoft,
		font = Sticker.TITLE,
		z = 4,
		visible = false,
	})
	local name = Sticker.text(face, {
		name = "Name",
		text = buff.name,
		size = UDim2.fromOffset(190, 20),
		position = UDim2.fromOffset(54, 4),
		textSize = 16,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local tag = rarityTag(face, "Rarity", UDim2.fromOffset(250, 5), 4)
	tag.Text = buff.rarity
	tag.BackgroundColor3 = color
	local text = Sticker.text(face, {
		name = "Text",
		text = buff.text,
		size = UDim2.fromOffset(LIST_WIDTH - 12 - 54 - 126, 20),
		position = UDim2.fromOffset(54, 26),
		textSize = 13,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	text.TextTruncate = Enum.TextTruncate.AtEnd
	local equip = Sticker.button(face, {
		name = "Equip",
		size = UDim2.fromOffset(112, 36),
		position = UDim2.new(1, -6, 0, 6),
		anchor = Vector2.new(1, 0),
		color = UI.sun,
		text = "Equip",
		textSize = 16,
		radius = 10,
		depth = 4,
		z = 4,
	})
	-- (one button, two jobs: what it does follows what it says)
	equip.root.Activated:Connect(function()
		if not equip.root.Active then
			return
		end
		local does = equip.root:GetAttribute("Does")
		if does == "on" then
			callbacks.onEquip(buff.id, true)
		elseif does == "off" then
			callbacks.onEquip(buff.id, false)
		end
	end)
	return {
		root = root,
		face = face,
		tile = tile,
		icon = icon,
		unknown = unknown,
		name = name,
		text = text,
		tag = tag,
		equip = equip,
	}
end

-- Puts a perk on the reel (nil: the question mark it rests on).
local function showOnReel(view: View, buff: Buffs.Buff?)
	view.shown = if buff then buff.id else ""
	view.reelIcon.Visible = buff ~= nil
	view.reelUnknown.Visible = buff == nil
	view.reelTag.Visible = buff ~= nil
	if buff then
		local color = rarityColor(buff)
		Sticker.setIcon(view.reelIcon, buff.icon)
		view.reelName.Text = buff.name
		view.reelTag.Text = buff.rarity
		view.reelTag.BackgroundColor3 = color
		view.reel.BackgroundColor3 = color:Lerp(UI.white, 0.6)
	else
		view.reelName.Text = "Spin for a random perk"
		view.reel.BackgroundColor3 = UI.white
	end
end

-- Builds the page into `page` (a frame PerksView made, 860 wide, with its caption in the
-- first 24 pixels).
function BuffsView.build(page: Frame, callbacks: Callbacks): View
	local slots = Sticker.text(page, {
		name = "Slots",
		text = "",
		size = UDim2.fromOffset(200, 24),
		position = UDim2.new(1, 0, 0, 0),
		anchor = Vector2.new(1, 0),
		textSize = 16,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Right,
		z = 3,
	})

	-- The spinner ----------------------------------------------------------------------
	local _, spinFace = Sticker.card(page, {
		name = "Spinner",
		size = UDim2.fromOffset(SPIN_WIDTH, 439),
		position = UDim2.fromOffset(0, 30),
		color = UI.paperShade,
		radius = 18,
		depth = 6,
		z = 3,
	})
	local inner = SPIN_WIDTH - 28
	local reel = Sticker.frame(spinFace, {
		name = "Reel",
		size = UDim2.fromOffset(inner, 104),
		position = UDim2.fromOffset(14, 12),
		color = UI.white,
		z = 3,
		clip = true,
	})
	Sticker.corner(reel, 16)
	Sticker.stroke(reel, 3)
	local reelIcon = Sticker.icon(reel, "sparkle", {
		name = "Icon",
		size = UDim2.fromOffset(68, 68),
		position = UDim2.fromOffset(12, 18),
		z = 4,
		visible = false,
	})
	local reelUnknown = Sticker.text(reel, {
		name = "Unknown",
		text = "?",
		size = UDim2.fromOffset(68, 68),
		position = UDim2.fromOffset(12, 18),
		textSize = 58,
		textColor = UI.inkSoft,
		font = Sticker.TITLE,
		z = 4,
	})
	local reelName = Sticker.text(reel, {
		name = "Name",
		text = "",
		size = UDim2.fromOffset(inner - 98, 46),
		position = UDim2.fromOffset(88, 14),
		textSize = 20,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		wrap = true,
		z = 4,
	})
	reelName.LineHeight = 0.9
	local reelTag = rarityTag(reel, "Rarity", UDim2.fromOffset(88, 66), 5)
	reelTag.Size = UDim2.fromOffset(98, 22)
	reelTag.TextSize = 14
	local result = Sticker.text(spinFace, {
		name = "Result",
		text = "",
		size = UDim2.fromOffset(inner, 34),
		position = UDim2.fromOffset(14, 120),
		textSize = 15,
		textColor = UI.inkSoft,
		font = Sticker.TITLE,
		wrap = true,
		z = 3,
	})
	local spin = Sticker.button(spinFace, {
		name = "Spin",
		size = UDim2.fromOffset(inner, 60),
		position = UDim2.fromOffset(14, 158),
		color = UI.mint,
		icon = "coin",
		iconSize = 30,
		text = "Spin  " .. Buffs.SPIN_COST,
		textSize = 24,
		radius = 16,
		depth = 6,
		z = 4,
		onActivated = function()
			callbacks.onSpin(false)
		end,
	})
	local half = (inner - 8) / 2
	local free = Sticker.button(spinFace, {
		name = "Free",
		size = UDim2.fromOffset(half, 52),
		position = UDim2.fromOffset(14, 224),
		color = UI.sun,
		text = "Free spin",
		textSize = 18,
		radius = 14,
		depth = 5,
		z = 4,
		onActivated = function()
			callbacks.onSpin(true)
		end,
	})
	local buy = Sticker.button(spinFace, {
		name = "BuySpins",
		size = UDim2.fromOffset(half, 52),
		position = UDim2.fromOffset(14 + half + 8, 224),
		color = UI.grape,
		text = "3 spins",
		textSize = 17,
		radius = 14,
		depth = 5,
		z = 4,
		onActivated = callbacks.onBuySpins,
	})
	Sticker.text(spinFace, {
		name = "OddsTitle",
		text = "Chances on every spin",
		size = UDim2.fromOffset(inner, 18),
		position = UDim2.fromOffset(14, 281),
		textSize = 14,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local odds: { [string]: TextLabel } = {}
	for index, rarity in Buffs.rarities do
		local column = (index - 1) % 2
		local row = math.floor((index - 1) / 2)
		local cell = Sticker.frame(spinFace, {
			name = "Odds_" .. rarity,
			size = UDim2.fromOffset(inner / 2, 22),
			position = UDim2.fromOffset(14 + column * (inner / 2), 302 + row * 24),
			z = 3,
		})
		local dot = Sticker.frame(cell, {
			name = "Dot",
			size = UDim2.fromOffset(14, 14),
			position = UDim2.fromOffset(0, 4),
			color = Buffs.rarityColors[rarity] or UI.paperShade,
			z = 4,
		})
		Sticker.corner(dot, 7)
		Sticker.stroke(dot, 2)
		odds[rarity] = Sticker.text(cell, {
			name = "Text",
			text = string.format("%s  %d%%", rarity, Buffs.ODDS[rarity] or 0),
			size = UDim2.new(1, -20, 1, 0),
			position = UDim2.fromOffset(20, 0),
			textSize = 14,
			xAlign = Enum.TextXAlignment.Left,
			z = 4,
		})
	end
	Sticker.text(spinFace, {
		name = "Rules",
		text = string.format(
			"Perks of the same rarity are equally likely. "
				.. "A perk you already own pays back %d coins instead.",
			Buffs.DUPLICATE_REFUND
		),
		size = UDim2.fromOffset(inner, 46),
		position = UDim2.fromOffset(14, 352),
		textSize = 12,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 3,
	})
	local blocked = Sticker.text(spinFace, {
		name = "Blocked",
		text = "Coin spins are not available for your account. The free spin is.",
		size = UDim2.fromOffset(inner, 32),
		position = UDim2.fromOffset(14, 398),
		textSize = 12,
		textColor = UI.tomatoDark,
		xAlign = Enum.TextXAlignment.Left,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 3,
		visible = false,
	})

	-- Every perk there is ----------------------------------------------------------------
	local list = Instance.new("ScrollingFrame")
	list.Name = "Perks"
	list.Size = UDim2.fromOffset(LIST_WIDTH, LIST_HEIGHT)
	list.Position = UDim2.fromOffset(SPIN_WIDTH + 12, 30)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.ScrollBarThickness = 6
	list.ScrollBarImageColor3 = UI.ink
	list.ScrollBarImageTransparency = 0.35
	list.CanvasSize = UDim2.fromOffset(0, #Buffs.list * (ROW_HEIGHT + ROW_GAP + 4))
	list.ZIndex = 3
	list.Parent = page
	Sticker.list(list, Enum.FillDirection.Vertical, ROW_GAP + 4)
	local cards: { [string]: Card } = {}
	for index, buff in Buffs.list do
		cards[buff.id] = perkCard(list, buff, index, callbacks)
	end

	local view: View = {
		page = page,
		cards = cards,
		list = list,
		slots = slots,
		reel = reel,
		reelIcon = reelIcon,
		reelUnknown = reelUnknown,
		reelName = reelName,
		reelTag = reelTag,
		result = result,
		spin = spin,
		free = free,
		buy = buy,
		odds = odds,
		blocked = blocked,
		spinning = false,
		spinToken = 0,
		shown = "",
	}
	showOnReel(view, nil)
	return view
end

function BuffsView.update(view: View, model: Model)
	local equipped = Buffs.clean(model.equipped)
	local full = #equipped >= Buffs.SLOTS
	local idle = model.pending == nil and not view.spinning
	view.slots.Text = string.format("Equipped %d/%d", #equipped, Buffs.SLOTS)

	local ownedCount = 0
	for _, buff in Buffs.list do
		local card = view.cards[buff.id]
		local button = card.equip
		local owned = model.owned[buff.id] == true
		local on = table.find(equipped, buff.id) ~= nil
		local waiting = model.pending == "perk:" .. buff.id
		if owned then
			ownedCount += 1
		end
		local color = rarityColor(buff)
		card.icon.Visible = owned
		card.unknown.Visible = not owned
		card.tile.BackgroundColor3 = if owned then color:Lerp(UI.white, 0.55) else UI.paperShade
		card.face.BackgroundColor3 = if on
			then UI.sun:Lerp(UI.white, 0.6)
			elseif owned then UI.white
			else UI.paper
		-- a perk still to be won keeps what it is to itself: no name, no effect, no rarity
		card.name.Text = if owned then buff.name else "? ? ?"
		card.name.TextTransparency = if owned then 0 else 0.35
		card.text.Text = if owned then buff.text else "Spin to find out"
		card.text.TextTransparency = if owned then 0 else 0.25
		card.tag.Visible = owned
		card.root:SetAttribute("Secret", not owned)
		if waiting then
			button.setText("...")
			button.setEnabled(false)
			button.root:SetAttribute("Does", "")
		elseif not owned then
			button.setText("Locked")
			button.setColor(UI.paperShade)
			button.setEnabled(false)
			button.root:SetAttribute("Does", "")
		elseif on then
			-- (pressing a perk that is on takes it off again)
			button.setText("Equipped")
			button.setColor(UI.mint)
			button.setEnabled(model.ready and idle)
			button.root:SetAttribute("Does", "off")
		else
			button.setText(if full then "Slots full" else "Equip")
			button.setColor(UI.sun)
			button.setEnabled(model.ready and idle and not full)
			button.root:SetAttribute("Does", if full then "" else "on")
		end
	end

	-- The spinner
	local all = ownedCount >= #Buffs.list
	local waiting = model.pending == "spin" or view.spinning
	local spinIcon = view.spin.icon
	if spinIcon then
		spinIcon.Visible = model.paidSpins and not all
	end
	if not model.paidSpins then
		view.spin.setText("Unavailable")
		view.spin.setColor(UI.paperShade)
		view.spin.setEnabled(false)
	elseif all then
		view.spin.setText("All perks owned")
		view.spin.setColor(UI.paperShade)
		view.spin.setEnabled(false)
	elseif model.bought > 0 then
		-- spins bought with Robux are used before any coins are
		if spinIcon then
			spinIcon.Visible = false
		end
		view.spin.setText(if waiting then "..." else string.format("Spin  (%d left)", model.bought))
		view.spin.setColor(UI.grape)
		view.spin.setEnabled(model.ready and idle)
	else
		view.spin.setText(if waiting then "..." else "Spin  " .. Buffs.SPIN_COST)
		view.spin.setColor(UI.mint)
		view.spin.setEnabled(model.ready and idle and model.coins >= Buffs.SPIN_COST)
	end
	-- Robux spins are paid random items too: only where coin spins are allowed
	view.buy.root.Visible = model.paidSpins and model.spinPrice ~= nil
	view.buy.setText(if model.spinPrice then "3 spins  R$" .. model.spinPrice else "")
	view.buy.setEnabled(model.ready and not all)
	view.blocked.Visible = model.ready and not model.paidSpins
	local selling = view.buy.root.Visible
	local inner = SPIN_WIDTH - 28
	view.free.root.Size = UDim2.fromOffset(if selling then (inner - 8) / 2 else inner, 52)
	view.free.setText(
		if model.freeReady
			then "Free spin"
			elseif selling then "Free in " .. shortWait(model.untilTomorrow)
			else "Free spin in " .. howLong(model.untilTomorrow)
	)
	view.free.setColor(if model.freeReady then UI.sun else UI.paperShade)
	view.free.setEnabled(model.ready and idle and model.freeReady)
end

-- The reel starts turning: a spin has been asked for and the server has yet to answer.
function BuffsView.startSpin(view: View)
	view.spinToken += 1
	local token = view.spinToken
	view.spinning = true
	view.result.Text = "Spinning..."
	view.result.TextColor3 = UI.inkSoft
	task.spawn(function()
		local index = 0
		while view.spinToken == token do
			index = index % #Buffs.list + 1
			showOnReel(view, Buffs.list[index])
			task.wait(REEL_TICK)
		end
	end)
end

-- The server answered: the reel slows down and stops on `buff`, shows `text` under it
-- and then calls `done`. `instant` skips the slowing down (test sessions).
function BuffsView.land(
	view: View,
	buff: Buffs.Buff,
	text: string,
	good: boolean,
	instant: boolean,
	done: () -> ()
)
	view.spinToken += 1
	local token = view.spinToken
	view.spinning = true
	local function finish()
		showOnReel(view, buff)
		Sticker.pop(view.reel, 1.12)
		view.result.Text = text
		view.result.TextColor3 = if good then UI.mintDark else UI.inkSoft
		view.spinning = false
		done()
	end
	if instant then
		finish()
		return
	end
	task.spawn(function()
		local count = #Buffs.list
		local target = table.find(Buffs.list, buff) or 1
		for step = LAND_STEPS, 1, -1 do
			showOnReel(view, Buffs.list[(target - step - 1) % count + 1])
			task.wait(REEL_TICK + (LAND_STEPS - step) * 0.022)
			if view.spinToken ~= token then
				return -- another spin, or this one was called off
			end
		end
		finish()
	end)
end

-- The spin did not happen (refused, or no answer): the reel goes back to rest.
function BuffsView.stopSpin(view: View)
	if view.spinning then
		view.spinToken += 1
		view.spinning = false
		view.result.Text = ""
		showOnReel(view, nil)
	end
end

-- The little card shown during a round ---------------------------------------------------

BuffsView.ROW_HEIGHT = 50
BuffsView.CARD_WIDTH = 380

-- Fills `face` (the face of a card BuffsView.CARD_WIDTH wide) with one row per equipped
-- perk - icon, name, what it does - under a title, replacing whatever rows were there.
-- Returns the height the card needs.
function BuffsView.fillCard(face: Frame, equipped: { string }): number
	for _, child in face:GetChildren() do
		if child:IsA("GuiObject") and string.sub(child.Name, 1, 4) == "Row_" then
			child:Destroy()
		end
	end
	local y = 38
	for _, id in Buffs.clean(equipped) do
		local buff = Buffs.get(id)
		if buff then
			local row = Sticker.frame(face, {
				name = "Row_" .. id,
				size = UDim2.new(1, -16, 0, BuffsView.ROW_HEIGHT - 6),
				position = UDim2.fromOffset(8, y),
				color = rarityColor(buff):Lerp(UI.white, 0.7),
				z = 3,
			})
			Sticker.corner(row, 10)
			Sticker.icon(row, buff.icon, {
				name = "Icon",
				size = UDim2.fromOffset(34, 34),
				position = UDim2.fromOffset(6, 5),
				z = 4,
			})
			Sticker.text(row, {
				name = "Name",
				text = buff.name,
				size = UDim2.new(1, -52, 0, 20),
				position = UDim2.fromOffset(46, 3),
				textSize = 16,
				font = Sticker.TITLE,
				xAlign = Enum.TextXAlignment.Left,
				z = 4,
			})
			Sticker.text(row, {
				name = "Text",
				text = buff.text,
				size = UDim2.new(1, -52, 0, 18),
				position = UDim2.fromOffset(46, 23),
				textSize = 13,
				textColor = UI.inkSoft,
				xAlign = Enum.TextXAlignment.Left,
				z = 4,
			})
			y += BuffsView.ROW_HEIGHT
		end
	end
	return y + 10
end

return BuffsView

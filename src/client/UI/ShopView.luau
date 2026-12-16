--!strict
-- The shop: a wallet chip in the corner that opens a window with five pages. Boosts are
-- bought with coins; coin packs, boost packs, passes and the DLC packs with Robux, through Roblox's own
-- purchase prompts. Pure UI: what is owned and what things cost is handed in.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Palette = require(Shared.Palette)
local Gadgets = require(Shared.Gadgets)
local Store = require(Shared.Store)
local Perks = require(Shared.Perks)
local Sticker = require(script.Parent.Sticker)

local ShopView = {}

local UI = Palette.ui

ShopView.WIDTH = 900
ShopView.HEIGHT = 566

local MARGIN = 16
local PAGE_WIDTH = 860
local TABS = { "Boosts", "Coins", "Passes", "Gadgets", "Packs" }

export type Tab = "Boosts" | "Coins" | "Passes" | "Gadgets" | "Packs"

export type BoostCard = { buy: Sticker.Button, owned: TextLabel }
export type ProductCard = { buy: Sticker.Button, value: TextLabel? }
export type PassCard = { buy: Sticker.Button }

export type View = {
	root: Frame,
	scale: UIScale,
	chip: Sticker.Button,
	chipLabel: TextLabel,
	dim: TextButton,
	panel: Frame,
	panelScale: UIScale,
	balance: TextLabel,
	tabs: { [string]: Sticker.Button },
	pages: { [string]: Frame },
	boosts: { [string]: BoostCard },
	products: { [string]: ProductCard },
	passes: { [string]: PassCard },
	tab: Tab,
	open: boolean,
	shownCoins: number,
}

export type Callbacks = {
	onOpen: () -> (),
	onClose: () -> (),
	onBuyBoost: (boostId: string) -> (),
	onBuyProduct: (product: Store.Product) -> (),
	onBuyPass: (pass: Store.Pass) -> (),
}

export type Model = {
	coins: number,
	boosts: { [string]: number }, -- boost id -> how many this player owns
	passes: { [string]: boolean }, -- pass key -> owned
	prices: { [number]: number }, -- product or pass id -> live price in Robux, when known
	buying: string?, -- boost id whose purchase is on its way to the server
}

-- 12500 -> "12,500"
function ShopView.comma(value: number): string
	local text = tostring(math.floor(value))
	local out = ""
	while #text > 3 do
		out = "," .. string.sub(text, -3) .. out
		text = string.sub(text, 1, -4)
	end
	return text .. out
end

-- "3 Extra Time" / "2 of every boost" / "500 coins"
local function grantText(product: Store.Product): string
	if product.coins > 0 then
		return ShopView.comma(product.coins) .. " coins"
	end
	for _, gadget in Gadgets.list do
		local uses = gadget.charge and product.boosts[gadget.charge]
		if uses then
			return string.format("%d uses, in any kitchen", uses)
		end
	end
	local kinds, each = 0, 0
	local only = ""
	for id, count in product.boosts do
		kinds += 1
		each = count
		only = id
	end
	if kinds == 1 then
		local boost = Store.boost(only)
		return string.format("%d %s boosts", each, if boost then boost.name else only)
	end
	return string.format("%d of every boost", each)
end

-- The coloured square an item's icon sits on, with an optional badge in its corner.
local function tile(
	parent: Instance,
	size: number,
	position: UDim2,
	anchor: Vector2,
	color: Color3,
	icon: string,
	badge: string?
): Frame
	local frame = Sticker.frame(parent, {
		name = "Tile",
		size = UDim2.fromOffset(size, size),
		position = position,
		anchor = anchor,
		color = color,
		z = 3,
	})
	Sticker.corner(frame, math.floor(size * 0.24))
	Sticker.stroke(frame, 3)
	Sticker.icon(frame, icon, {
		name = "Icon",
		size = UDim2.fromScale(0.74, 0.74),
		position = UDim2.fromScale(0.5, 0.47),
		anchor = Vector2.new(0.5, 0.5),
		z = 4,
	})
	if badge and badge ~= "" then
		Sticker.text(frame, {
			name = "Badge",
			text = badge,
			size = UDim2.new(1, 6, 0, math.floor(size * 0.34)),
			position = UDim2.new(1, 4, 1, 4),
			anchor = Vector2.new(1, 1),
			textSize = math.floor(size * 0.3),
			textColor = UI.white,
			font = Sticker.TITLE,
			xAlign = Enum.TextXAlignment.Right,
			outline = 3,
			z = 5,
		})
	end
	return frame
end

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

local function boostCard(
	parent: Instance,
	boost: Store.Boost,
	x: number,
	callbacks: Callbacks
): BoostCard
	local _, face = Sticker.card(parent, {
		name = "Boost_" .. boost.id,
		size = UDim2.fromOffset(278, 184),
		position = UDim2.fromOffset(x, 32),
		color = UI.white,
		radius = 16,
		depth = 5,
		z = 3,
	})
	tile(face, 62, UDim2.fromOffset(12, 12), Vector2.zero, boost.color, boost.icon, nil)
	Sticker.text(face, {
		name = "Name",
		text = boost.name,
		size = UDim2.fromOffset(182, 26),
		position = UDim2.fromOffset(84, 10),
		textSize = 20,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	Sticker.text(face, {
		name = "Text",
		text = boost.text,
		size = UDim2.fromOffset(182, 38),
		position = UDim2.fromOffset(84, 36),
		textSize = 14,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		yAlign = Enum.TextYAlignment.Top,
		wrap = true,
		z = 3,
	})
	local owned = Sticker.text(face, {
		name = "Owned",
		text = "",
		size = UDim2.fromOffset(254, 22),
		position = UDim2.fromOffset(12, 82),
		textSize = 15,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local buy = Sticker.button(face, {
		name = "Buy",
		size = UDim2.fromOffset(254, 58),
		position = UDim2.fromOffset(12, 110),
		color = UI.mint,
		icon = "coin",
		iconSize = 30,
		text = tostring(boost.cost),
		textSize = 26,
		radius = 14,
		depth = 6,
		z = 4,
		onActivated = function()
			callbacks.onBuyBoost(boost.id)
		end,
	})
	return { buy = buy, owned = owned }
end

-- A small card for a boost pack (Robux).
local function packCard(
	parent: Instance,
	product: Store.Product,
	x: number,
	callbacks: Callbacks,
	y: number?
): ProductCard
	local _, face = Sticker.card(parent, {
		name = "Product_" .. product.key,
		size = UDim2.fromOffset(205, 184),
		position = UDim2.fromOffset(x, y or 280),
		color = UI.white,
		radius = 16,
		depth = 5,
		z = 3,
	})
	tile(
		face,
		54,
		UDim2.fromOffset(10, 10),
		Vector2.zero,
		product.color,
		product.icon,
		product.badge
	)
	Sticker.text(face, {
		name = "Name",
		text = product.name,
		size = UDim2.fromOffset(124, 54),
		position = UDim2.fromOffset(74, 10),
		textSize = 17,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		wrap = true,
		z = 3,
	})
	Sticker.text(face, {
		name = "Text",
		text = grantText(product),
		size = UDim2.fromOffset(185, 22),
		position = UDim2.fromOffset(10, 76),
		textSize = 14,
		textColor = UI.inkSoft,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	local buy = Sticker.button(face, {
		name = "Buy",
		size = UDim2.fromOffset(185, 58),
		position = UDim2.fromOffset(10, 110),
		color = UI.sky,
		text = "R$" .. product.price,
		textSize = 24,
		radius = 14,
		depth = 6,
		z = 4,
		onActivated = function()
			callbacks.onBuyProduct(product)
		end,
	})
	return { buy = buy, value = nil }
end

-- A tall card for a coin pack (Robux).
local function coinCard(
	parent: Instance,
	product: Store.Product,
	x: number,
	callbacks: Callbacks
): ProductCard
	local _, face = Sticker.card(parent, {
		name = "Product_" .. product.key,
		size = UDim2.fromOffset(205, 340),
		position = UDim2.fromOffset(x, 62),
		color = UI.white,
		radius = 18,
		depth = 6,
		z = 3,
	})
	tile(face, 116, UDim2.new(0.5, 0, 0, 18), Vector2.new(0.5, 0), product.color, product.icon, nil)
	Sticker.text(face, {
		name = "Amount",
		text = ShopView.comma(product.coins),
		size = UDim2.new(1, -16, 0, 40),
		position = UDim2.fromOffset(8, 142),
		textSize = 34,
		font = Sticker.TITLE,
		z = 3,
	})
	Sticker.text(face, {
		name = "Name",
		text = product.name,
		size = UDim2.new(1, -16, 0, 22),
		position = UDim2.fromOffset(8, 182),
		textSize = 15,
		textColor = UI.inkSoft,
		z = 3,
	})
	-- how much further the Robux go than in the smallest pack
	local value = Sticker.text(face, {
		name = "Value",
		text = "",
		size = UDim2.fromOffset(150, 26),
		position = UDim2.new(0.5, 0, 0, 212),
		anchor = Vector2.new(0.5, 0),
		textSize = 15,
		textColor = UI.white,
		font = Sticker.TITLE,
		outline = 2,
		z = 4,
		visible = false,
	})
	value.BackgroundTransparency = 0
	value.BackgroundColor3 = UI.mint
	Sticker.corner(value, 13)
	local buy = Sticker.button(face, {
		name = "Buy",
		size = UDim2.fromOffset(185, 62),
		position = UDim2.fromOffset(10, 258),
		color = UI.sky,
		text = "R$" .. product.price,
		textSize = 26,
		radius = 14,
		depth = 6,
		z = 4,
		onActivated = function()
			callbacks.onBuyProduct(product)
		end,
	})
	return { buy = buy, value = value }
end

local function passCard(
	parent: Instance,
	pass: Store.Pass,
	x: number,
	callbacks: Callbacks,
	note: string?
): PassCard
	local _, face = Sticker.card(parent, {
		name = "Pass_" .. pass.key,
		size = UDim2.fromOffset(278, 380),
		position = UDim2.fromOffset(x, 50),
		color = UI.white,
		radius = 18,
		depth = 6,
		z = 3,
	})
	tile(
		face,
		124,
		UDim2.new(0.5, 0, 0, 20),
		Vector2.new(0.5, 0),
		pass.color,
		pass.icon,
		pass.badge
	)
	Sticker.text(face, {
		name = "Name",
		text = pass.name,
		size = UDim2.new(1, -20, 0, 32),
		position = UDim2.fromOffset(10, 156),
		textSize = 24,
		font = Sticker.TITLE,
		z = 3,
	})
	Sticker.text(face, {
		name = "Perk",
		text = pass.perk,
		size = UDim2.new(1, -36, 0, 48),
		position = UDim2.fromOffset(18, 192),
		textSize = 16,
		textColor = UI.inkSoft,
		wrap = true,
		z = 3,
	})
	Sticker.text(face, {
		name = "Note",
		text = note or "Buy once, keep it",
		size = UDim2.new(1, -20, 0, 20),
		position = UDim2.fromOffset(10, 250),
		textSize = 13,
		textColor = UI.inkSoft,
		z = 3,
	})
	local buy = Sticker.button(face, {
		name = "Buy",
		size = UDim2.fromOffset(254, 66),
		position = UDim2.fromOffset(12, 290),
		color = UI.sky,
		text = "R$" .. pass.price,
		textSize = 28,
		radius = 16,
		depth = 7,
		z = 4,
		onActivated = function()
			callbacks.onBuyPass(pass)
		end,
	})
	return { buy = buy }
end

function ShopView.setTab(view: View, tab: Tab)
	view.tab = tab
	for name, frame in view.pages do
		frame.Visible = name == tab
	end
	for name, button in view.tabs do
		button.setColor(if name == tab then UI.sun else UI.paperShade)
	end
end

function ShopView.build(parent: Instance?, callbacks: Callbacks): View
	local root, scale = Sticker.screen(parent, "Shop")

	-- Wallet chip: coins at a glance, and the way into the shop --------------------------
	local chip = Sticker.button(root, {
		name = "Wallet",
		size = UDim2.fromOffset(146, 50),
		position = UDim2.new(1, -MARGIN - 58, 0, MARGIN),
		anchor = Vector2.new(1, 0),
		color = UI.paper,
		radius = 14,
		depth = 5,
		onActivated = callbacks.onOpen,
	})
	Sticker.icon(chip.face, "coin", {
		name = "Coin",
		size = UDim2.fromOffset(32, 32),
		position = UDim2.fromOffset(7, 6),
		z = 3,
	})
	local chipLabel = Sticker.text(chip.face, {
		name = "Value",
		text = "0",
		size = UDim2.fromOffset(68, 45),
		position = UDim2.fromOffset(42, 0),
		textSize = 21,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})
	chipLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local plus = Sticker.text(chip.face, {
		name = "Plus",
		text = "+",
		size = UDim2.fromOffset(26, 26),
		position = UDim2.new(1, -8, 0, 9),
		anchor = Vector2.new(1, 0),
		textSize = 24,
		textColor = UI.white,
		font = Sticker.TITLE,
		outline = 2,
		z = 4,
	})
	plus.BackgroundTransparency = 0
	plus.BackgroundColor3 = UI.mint
	Sticker.corner(plus, 13)

	-- The window ---------------------------------------------------------------------
	-- The dimmer ignores the UIScale by being sized far beyond the screen. It is a
	-- button: a tap beside the window closes it.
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
		size = UDim2.fromOffset(ShopView.WIDTH, ShopView.HEIGHT),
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
		size = UDim2.fromOffset(110, 44),
		position = UDim2.fromOffset(24, 12),
		textSize = 32,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	local view: View
	local tabs: { [string]: Sticker.Button } = {}
	for index, name in TABS do
		tabs[name] = Sticker.button(face, {
			name = "Tab_" .. name,
			size = UDim2.fromOffset(91, 46),
			position = UDim2.fromOffset(142 + (index - 1) * 97, 12),
			color = UI.paperShade,
			text = name,
			textSize = 17,
			radius = 14,
			depth = 5,
			z = 4,
			onActivated = function()
				ShopView.setTab(view, name :: Tab)
			end,
		})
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

	-- Boosts: three to buy with coins, and the Robux packs that hold them ------------------
	local boostPage = page(
		face,
		"Boosts",
		"Switch boosts on in the kitchen lobby. Each one lasts a round and helps your whole party."
	)
	local boosts: { [string]: BoostCard } = {}
	for index, boost in Store.boosts do
		boosts[boost.id] = boostCard(boostPage, boost, (index - 1) * 291, callbacks)
	end
	Sticker.text(boostPage, {
		name = "PacksTitle",
		text = "Boost packs",
		size = UDim2.fromOffset(300, 28),
		position = UDim2.fromOffset(0, 240),
		textSize = 20,
		font = Sticker.TITLE,
		xAlign = Enum.TextXAlignment.Left,
		z = 3,
	})

	-- Coins --------------------------------------------------------------------------------
	local coinPage = page(
		face,
		"Coins",
		"Coins buy boosts. Every round pays some too: more points and more stars, more coins."
	)

	-- Gadgets: the two passes and the two packs of charges for the things on the counters --
	local gadgetPage = page(
		face,
		"Gadgets",
		"Gadgets sit on the counters of every kitchen. Walk up to one and press a button."
	)
	local gadgetPass: { [string]: boolean } = {}
	local gadgetCharge: { [string]: boolean } = {}
	for _, gadget in Gadgets.list do
		if gadget.pass then
			gadgetPass[gadget.pass] = true
		elseif gadget.product then
			gadgetCharge[gadget.product] = true
		end
	end

	local products: { [string]: ProductCard } = {}
	local packs, coins, charges = 0, 0, 0
	for _, product in Store.products do
		if gadgetCharge[product.key] then
			products[product.key] =
				packCard(gadgetPage, product, 620, callbacks, 50 + charges * 196)
			charges += 1
		elseif product.coins > 0 then
			products[product.key] = coinCard(coinPage, product, coins * 218.3, callbacks)
			coins += 1
		else
			products[product.key] = packCard(boostPage, product, packs * 218.3, callbacks)
			packs += 1
		end
	end

	-- Passes -------------------------------------------------------------------------------
	local passPage = page(face, "Passes", "Passes change every round you play from now on.")
	local passes: { [string]: PassCard } = {}
	-- DLC packs: each opens a group of kitchens for the whole party of whoever owns it ------
	local packPage = page(
		face,
		"Packs",
		"A pack adds three kitchens with dishes of their own. One chef with the pack brings the whole party."
	)
	local plain, special, extra = 0, 0, 0
	for _, pass in Store.passes do
		if Perks.hatForPass(pass.key) then
			continue -- a hat's pass is sold from its card in the Hats tab
		elseif pass.pack then
			passes[pass.key] = passCard(
				packPage,
				pass,
				extra * 291,
				callbacks,
				"Buy once: your party cooks there too"
			)
			extra += 1
		elseif gadgetPass[pass.key] then
			passes[pass.key] = passCard(gadgetPage, pass, special * 291, callbacks)
			special += 1
		else
			passes[pass.key] = passCard(passPage, pass, plain * 291, callbacks)
			plain += 1
		end
	end

	view = {
		root = root,
		scale = scale,
		chip = chip,
		chipLabel = chipLabel,
		dim = dim,
		panel = panel,
		panelScale = panelScale,
		balance = balance,
		tabs = tabs,
		pages = {
			Boosts = boostPage,
			Coins = coinPage,
			Passes = passPage,
			Gadgets = gadgetPage,
			Packs = packPage,
		},
		boosts = boosts,
		products = products,
		passes = passes,
		tab = "Boosts",
		open = false,
		shownCoins = -1,
	}
	ShopView.setTab(view, "Boosts")
	return view
end

function ShopView.update(view: View, model: Model)
	local coins = ShopView.comma(model.coins)
	view.chipLabel.Text = coins
	view.balance.Text = coins
	if view.shownCoins >= 0 and model.coins > view.shownCoins then
		Sticker.pop(view.chip.root, 1.15)
	end
	view.shownCoins = model.coins

	for _, boost in Store.boosts do
		local card = view.boosts[boost.id]
		local have = model.boosts[boost.id] or 0
		card.owned.Text = if have > 0 then "You have " .. have else "You have none"
		card.owned.TextColor3 = if have > 0 then UI.ink else UI.inkSoft
		local waiting = model.buying == boost.id
		card.buy.setText(if waiting then "..." else tostring(boost.cost))
		card.buy.setEnabled(not waiting and model.buying == nil and model.coins >= boost.cost)
	end

	-- coins per Robux in the smallest pack: what the bigger packs are measured against
	local base = 0
	for _, product in Store.products do
		if product.coins > 0 and base == 0 then
			base = product.coins / (model.prices[product.id] or product.price)
		end
	end
	for _, product in Store.products do
		local card = view.products[product.key]
		local price = model.prices[product.id] or product.price
		card.buy.setText("R$" .. ShopView.comma(price))
		local value = card.value
		if value then
			local more = if base > 0
				then math.floor((product.coins / price / base - 1) * 100)
				else 0
			value.Visible = more >= 5
			value.Text = string.format("+%d%% more coins", more)
		end
	end

	for _, pass in Store.passes do
		local card = view.passes[pass.key]
		if not card then
			continue
		end
		local owned = model.passes[pass.key] == true
		local price = model.prices[pass.id] or pass.price
		-- (a pass that is in the catalogue but not yet on sale has no id)
		local forSale = pass.id > 0
		card.buy.setText(
			if owned then "Owned" elseif forSale then "R$" .. ShopView.comma(price) else "Soon"
		)
		card.buy.setColor(if owned then UI.mint else UI.sky)
		card.buy.setEnabled(forSale and not owned)
	end
end

-- The chip shows wherever there is time to shop: the plaza and the kitchen lobby.
function ShopView.setChipVisible(view: View, visible: boolean)
	view.chip.root.Visible = visible
end

function ShopView.setOpen(view: View, open: boolean, tab: Tab?)
	if tab then
		ShopView.setTab(view, tab)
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

return ShopView

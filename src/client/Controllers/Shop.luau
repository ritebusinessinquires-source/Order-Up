--!strict
-- The shop on the client: shows the wallet, asks the server to buy boosts with coins and
-- opens Roblox's own prompts for anything that costs Robux. Nothing is granted here: the
-- server decides, and this screen follows the attributes it publishes.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net)
local Store = require(Shared.Store)

local Local = require(script.Parent.Parent.Local)
local State = require(script.Parent.Parent.State)
local ShopView = require(script.Parent.Parent.UI.ShopView)
local Sticker = require(script.Parent.Parent.UI.Sticker)
local Audio = require(script.Parent.Audio)

local Shop = {}

local BUY_TIMEOUT = 15 -- seconds before a coin purchase with no answer stops showing as pending

local view: ShopView.View? = nil
local prices: { [number]: number } = {} -- live Robux prices, by product or pass id
local buying: string? = nil -- boost whose purchase has been sent to the server
local buyToken = 0

-- Test sessions only: the Robux prompts that would have opened.
Shop.prompted = {} :: { { kind: string, id: number } }

function Shop.view(): ShopView.View?
	return view
end

local function refresh()
	local shop = view
	if not shop then
		return
	end
	ShopView.update(shop, {
		coins = State.coins(),
		boosts = State.boosts(),
		passes = State.passes(),
		prices = prices,
		buying = buying,
	})
end

local function shopping(): boolean
	local phase = State.phase()
	return phase == "hub" or phase == "lobby"
end

function Shop.isOpen(): boolean
	local shop = view
	return shop ~= nil and shop.open
end

function Shop.close()
	local shop = view
	if shop and shop.open then
		ShopView.setOpen(shop, false)
		Audio.play("ui_close", 0.04)
		if RunService:IsClient() then
			GuiService.SelectedObject = nil
		end
	end
end

-- Opens the shop, on `tab` if one is given. Only where there is time to shop.
function Shop.open(tab: ShopView.Tab?)
	local shop = view
	if not shop or not shopping() then
		return
	end
	refresh()
	if not shop.open then
		Audio.play("ui_open", 0.04)
		Net.fire("ShopStep", "open") -- for the shop funnel
	end
	ShopView.setOpen(shop, true, tab)
end

local function settle()
	if buying then
		buying = nil
		refresh()
	end
end

-- Asks the server to buy one boost with coins. The button waits for the answer.
local function buyBoost(boostId: string)
	local boost = Store.boost(boostId)
	if not boost or buying or State.coins() < boost.cost then
		return
	end
	buying = boostId
	buyToken += 1
	local token = buyToken
	Net.fire("BuyBoost", boostId)
	refresh()
	task.delay(BUY_TIMEOUT, function()
		if buyToken == token then
			settle()
		end
	end)
end

local function prompt(kind: string, id: number)
	Net.fire("ShopStep", "prompt") -- for the shop funnel: the server cannot see a prompt
	if Local.isTest() then
		table.insert(Shop.prompted, { kind = kind, id = id })
		return
	end
	local player = Players.LocalPlayer
	if not player then
		return
	end
	local ok, problem = pcall(function()
		if kind == "pass" then
			MarketplaceService:PromptGamePassPurchase(player, id)
		else
			MarketplaceService:PromptProductPurchase(player, id)
		end
	end)
	if not ok then
		warn(`[Shop] could not open the purchase prompt: {problem}`)
	end
end

-- What Roblox would charge this player right now (prices can differ by region).
-- Opens Roblox's purchase prompt for a pass or product from the Store, by key (a chef
-- walked up to a gadget they do not own yet).
-- Opens Roblox's own purchase window for a developer product.
-- What Roblox says a product or pass costs now, else what the catalogue says.
function Shop.price(id: number, listed: number): number
	return prices[id] or listed
end

function Shop.promptProduct(id: number)
	prompt("product", id)
end

function Shop.offer(kind: "pass" | "product", key: string)
	if kind == "pass" then
		local pass = Store.pass(key)
		if pass and pass.id > 0 then
			prompt("pass", pass.id)
		end
		return
	end
	for _, list in { Store.products, Store.spinPacks } do
		for _, product in list do
			if product.key == key and product.id > 0 then
				prompt("product", product.id)
			end
		end
	end
end

local function livePrice(id: number, infoType: Enum.InfoType): number?
	local ok, info = pcall(function(): any
		return (MarketplaceService :: any):GetProductInfoAsync(id, infoType)
	end)
	if not ok then
		ok, info = pcall(function(): any
			return MarketplaceService:GetProductInfo(id, infoType)
		end)
	end
	if ok and typeof(info) == "table" then
		local price = (info :: any).PriceInRobux
		if typeof(price) == "number" and price == price and price >= 0 then
			return price
		end
	end
	return nil
end

local function fetchPrices()
	for _, list in { Store.products, Store.spinPacks } do
		for _, product in list do
			prices[product.id] = livePrice(product.id, Enum.InfoType.Product)
		end
	end
	for _, pass in Store.passes do
		if pass.id > 0 then -- (not on sale yet otherwise: there is nothing to ask about)
			prices[pass.id] = livePrice(pass.id, Enum.InfoType.GamePass)
		end
	end
	refresh()
end

function Shop.init()
	local gui = Local.screen("OrderUpShop", 12)
	local shop = ShopView.build(gui, {
		onOpen = function()
			Shop.open(nil)
		end,
		onClose = Shop.close,
		onBuyBoost = buyBoost,
		onBuyProduct = function(product)
			prompt("product", product.id)
		end,
		onBuyPass = function(pass)
			if pass.id > 0 then
				prompt("pass", pass.id)
			end
		end,
	})
	view = shop
	Local.onViewport(function(viewport)
		Sticker.setFit(shop.root, shop.scale, Sticker.fit(viewport))
	end)

	State.WalletChanged:Connect(function()
		-- the wallet moved: whatever was being bought has been answered
		buying = nil
		refresh()
	end)
	State.Changed:Connect(function(name)
		if name == "Phase" then
			ShopView.setChipVisible(shop, shopping())
			if not shopping() then
				Shop.close()
			end
		end
	end)
	Net.on("Notice", function(code: unknown)
		if code == "shop_poor" or code == "shop_failed" or code == "shop_bought" then
			settle()
		end
		if code == "shop_bought" then
			Audio.play("coin", 0.05)
		elseif code == "shop_thanks" then
			Audio.play("purchase", 0.03)
		end
	end)
end

function Shop.start()
	local shop = view
	if shop then
		ShopView.setChipVisible(shop, shopping())
	end
	refresh()
	if not RunService:IsClient() or Local.isTest() then
		return
	end
	task.spawn(fetchPrices)

	-- Gamepad: D-pad up opens and closes the shop wherever the chip shows; B closes it.
	-- Once open, the pad moves Roblox's own selection around its buttons.
	ContextActionService:BindActionAtPriority(
		"OrderUpPadShop",
		function(_, state: Enum.UserInputState)
			if not shopping() then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				if Shop.isOpen() then
					Shop.close()
				elseif shop then
					Shop.open(nil)
					GuiService.SelectedObject = shop.tabs.Boosts.root
				end
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 1,
		Enum.KeyCode.DPadUp
	)
	ContextActionService:BindActionAtPriority(
		"OrderUpPadShopClose",
		function(_, state: Enum.UserInputState)
			if not Shop.isOpen() then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				Shop.close()
			end
			return Enum.ContextActionResult.Sink
		end,
		false,
		Enum.ContextActionPriority.High.Value + 2,
		Enum.KeyCode.ButtonB
	)
end

-- For tests and tooling.
function Shop._debug()
	return {
		buyBoost = buyBoost,
		prompt = prompt,
		refresh = refresh,
		setPrices = function(live: { [number]: number })
			prices = live
			refresh()
		end,
	}
end

return Shop

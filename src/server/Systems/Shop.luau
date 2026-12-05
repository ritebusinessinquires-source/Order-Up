--!strict
-- What chefs can buy, and what it does for them.
--
--   * Robux products (coin packs, boost packs) arrive as receipts from Roblox and are
--     granted exactly once (Ledger.grant keeps the purchase ids).
--   * Game passes are checked with Roblox every time they matter. The "purchase finished"
--     event is only a hint to look again: a client can fake that event, never the check.
--   * Boosts are bought with coins, armed in the lobby and used up when a round begins.
--
-- Clients only ever ask (BuyBoost, Arm). Prices, balances and ownership are decided here.

local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Store = require(Shared.Store)

local Server = script.Parent.Parent
local Ledger = require(Server.Shop.Ledger)
local Chefs = require(script.Parent.Chefs)
local Kitchen = require(script.Parent.Kitchen)
local Wallet = require(script.Parent.Wallet)

local Shop = {}

local PASS_RETRIES = { 3, 8, 20 } -- seconds between attempts when Roblox does not answer
local PASS_AFTER_PROMPT = { 0, 2, 6 } -- when to look again after a purchase prompt closes

type Chef = {
	userId: number,
	holder: Instance, -- the Player (a stand-in in tests): carries the replicated attributes
	passes: { [string]: boolean },
	armed: { [string]: boolean }, -- boosts this chef will put into the next round
	buying: boolean, -- a coin purchase is being written
}

local chefs: { [number]: Chef } = {}

local function notice(chef: Chef, code: string)
	local holder = chef.holder
	if holder:IsA("Player") then
		Net.send(holder, "Notice", code)
	end
end

-- Passes ----------------------------------------------------------------------------

local function publishPasses(chef: Chef)
	local owned: { string } = {}
	for _, pass in Store.passes do
		if chef.passes[pass.key] then
			table.insert(owned, pass.key)
		end
	end
	chef.holder:SetAttribute("Vip", chef.passes.vip == true)
	chef.holder:SetAttribute("Passes", HttpService:JSONEncode(owned))
end

-- Makes a chef's passes count in the world: the golden hat, and their own pace.
local function applyPerks(chef: Chef)
	publishPasses(chef)
	Kitchen.setChefSpeed(chef.userId, if chef.passes.pro_knives then Config.PRO_KNIVES else 1)
	local holder = chef.holder
	if holder:IsA("Player") then
		Chefs.redress(holder)
	end
end

local function setPass(chef: Chef, key: string, owns: boolean): boolean
	if (chef.passes[key] == true) == owns then
		return false
	end
	chef.passes[key] = if owns then true else nil
	return true
end

-- Asks Roblox which passes the chef owns. An unanswered question changes nothing: a pass
-- is never granted on a failed check, and never taken away by one. Returns true when
-- every pass was answered.
local function checkPasses(chef: Chef, only: Store.Pass?): boolean
	local answered = true
	local changed = false
	for _, pass in Store.passes do
		if only == nil or only == pass then
			local ok, owns = pcall(function(): boolean
				return MarketplaceService:UserOwnsGamePassAsync(chef.userId, pass.id)
			end)
			if chefs[chef.userId] ~= chef then
				return true -- left while Roblox was thinking
			end
			if ok then
				changed = setPass(chef, pass.key, owns == true) or changed
			else
				answered = false
			end
		end
	end
	if changed then
		applyPerks(chef)
	end
	return answered
end

function Shop.owns(userId: number, passKey: string): boolean
	local chef = chefs[userId]
	return chef ~= nil and chef.passes[passKey] == true
end

-- Boosts ----------------------------------------------------------------------------

local function publishArmed(chef: Chef)
	local list: { string } = {}
	for _, boost in Store.boosts do
		if chef.armed[boost.id] then
			table.insert(list, boost.id)
		end
	end
	chef.holder:SetAttribute("Armed", HttpService:JSONEncode(list))
end

-- A chef buys one boost with coins. Yields while the purchase is written.
local function buyBoost(userId: number, boostId: unknown)
	local chef = chefs[userId]
	if not chef or typeof(boostId) ~= "string" then
		return
	end
	local boost = Store.boost(boostId :: string)
	if not boost or chef.buying then
		return
	end
	if Wallet.loaded(userId) and Wallet.coins(userId) < boost.cost then
		notice(chef, "shop_poor")
		return
	end
	chef.buying = true
	local ok, bought = Wallet.transact(userId, function(wallet)
		return Ledger.buyBoost(wallet, boost)
	end)
	chef.buying = false
	if chefs[userId] ~= chef then
		return
	end
	notice(chef, if not ok then "shop_failed" elseif bought then "shop_bought" else "shop_poor")
end

-- A chef puts a boost they own into the next round, or takes it back out.
local function arm(userId: number, boostId: unknown, on: unknown)
	local chef = chefs[userId]
	if not chef or typeof(boostId) ~= "string" or typeof(on) ~= "boolean" then
		return
	end
	local boost = Store.boost(boostId :: string)
	if not boost then
		return
	end
	if on and Wallet.count(userId, boost.id) < 1 then
		return
	end
	chef.armed[boost.id] = if on then true else nil
	publishArmed(chef)
end

-- A round's countdown has begun. Uses up the boosts the party armed: one of each kind at
-- most, taken from the first chef in `order` who armed one. `activate` is called for
-- each boost once it has been paid for, which can be a few seconds later; if it answers
-- false (the round is no longer there) the boost is handed back.
function Shop.spend(order: { number }, activate: (boostId: string) -> boolean)
	local taken: { [string]: boolean } = {}
	for _, userId in order do
		local chef = chefs[userId]
		if chef then
			local mine: { string } = {}
			for _, boost in Store.boosts do
				local wanted = chef.armed[boost.id] and not taken[boost.id]
				if wanted and Wallet.count(userId, boost.id) > 0 then
					taken[boost.id] = true
					table.insert(mine, boost.id)
				end
			end
			-- Arming covers one round. Nothing is ever spent on a round its owner did
			-- not arm it for, such as a quick "Again!".
			if next(chef.armed) then
				table.clear(chef.armed)
				publishArmed(chef)
			end
			if #mine > 0 then
				task.spawn(function()
					local ok, used = Wallet.transact(userId, function(wallet)
						return Ledger.useBoosts(wallet, mine)
					end)
					if not ok or typeof(used) ~= "table" then
						notice(chef, "boost_failed")
						return
					end
					local back: { string } = {}
					for _, id in used :: { string } do
						if not activate(id) then
							table.insert(back, id)
						end
					end
					if #back > 0 then
						Wallet.transact(userId, function(wallet)
							Ledger.refund(wallet, back)
							return true
						end)
					end
				end)
			end
		end
	end
end

-- Coins ------------------------------------------------------------------------------

-- Pays a chef for a finished round. Returns the coins they took home.
function Shop.payout(userId: number, score: number, stars: number): number
	local chef = chefs[userId]
	if not chef then
		return 0
	end
	local coins = Ledger.payout(score, stars, Ledger.multiplier(chef.passes))
	chef.holder:SetAttribute("Earned", coins)
	Wallet.earn(userId, coins)
	return coins
end

-- A new round, or back to the lobby: last round's takings leave the results card.
function Shop.clearEarned()
	for _, chef in chefs do
		chef.holder:SetAttribute("Earned", 0)
	end
end

-- Roblox passes: asked again before every round, so a pass bought on the website (or a
-- trial that ran out) is picked up without rejoining. Answers are cached by Roblox.
function Shop.recheck(order: { number })
	for _, userId in order do
		local chef = chefs[userId]
		if chef and chef.holder:IsA("Player") then
			task.spawn(checkPasses, chef, nil)
		end
	end
end

-- Receipts ---------------------------------------------------------------------------

-- Roblox calls this for every developer product bought, and again (on any server the
-- chef joins) until it hears PurchaseGranted. The grant is one write that also records
-- the purchase id, so hearing about a purchase twice never grants it twice.
local function processReceipt(info: unknown): Enum.ProductPurchaseDecision
	local notYet = Enum.ProductPurchaseDecision.NotProcessedYet
	if typeof(info) ~= "table" then
		return notYet
	end
	local receipt = info :: { [string]: unknown }
	local userId, purchaseId, productId = receipt.PlayerId, receipt.PurchaseId, receipt.ProductId
	if
		typeof(userId) ~= "number"
		or typeof(productId) ~= "number"
		or typeof(purchaseId) ~= "string"
		or purchaseId == ""
	then
		return notYet
	end
	local product = Store.productById(productId :: number)
	if not product then
		-- sold by a newer build than this server is running: leave it for that one
		warn(`[Shop] receipt for a product this server does not know: {productId}`)
		return notYet
	end
	local id = purchaseId :: string
	local ok, granted = Wallet.transact(userId :: number, function(wallet)
		Ledger.grant(wallet, id, product)
		return Ledger.hasReceipt(wallet, id)
	end)
	if not ok or granted ~= true then
		return notYet
	end
	local chef = chefs[userId :: number]
	if chef then
		notice(chef, "shop_thanks")
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

-- Lifecycle --------------------------------------------------------------------------

local function join(userId: number, holder: Instance)
	if chefs[userId] then
		return
	end
	local chef: Chef = { userId = userId, holder = holder, passes = {}, armed = {}, buying = false }
	chefs[userId] = chef
	publishPasses(chef)
	publishArmed(chef)
	holder:SetAttribute("Earned", 0)
	if not holder:IsA("Player") then
		return
	end
	task.spawn(function()
		for attempt = 0, #PASS_RETRIES do
			if attempt > 0 then
				task.wait(PASS_RETRIES[attempt])
			end
			if chefs[userId] ~= chef or checkPasses(chef, nil) then
				return
			end
		end
	end)
end

local function leave(userId: number)
	if chefs[userId] then
		chefs[userId] = nil
		Kitchen.setChefSpeed(userId, 1)
	end
end

function Shop.init()
	-- The one receipt handler for the whole experience.
	MarketplaceService.ProcessReceipt = processReceipt :: any

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(
		function(player: Player, passId: number, wasPurchased: boolean)
			local pass = Store.passById(passId)
			local chef = chefs[player.UserId]
			if not pass or not chef or not wasPurchased then
				return
			end
			for _, pause in PASS_AFTER_PROMPT do
				task.wait(pause)
				if chefs[player.UserId] ~= chef then
					return
				end
				checkPasses(chef, pass)
				if chef.passes[pass.key] then
					notice(chef, "shop_thanks")
					return
				end
			end
		end
	)

	Net.handle("BuyBoost", 1, 3, function(player, boostId)
		buyBoost(player.UserId, boostId)
	end)
	Net.handle("Arm", 4, 8, function(player, boostId, on)
		arm(player.UserId, boostId, on)
	end)

	Players.PlayerAdded:Connect(function(player)
		join(player.UserId, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		leave(player.UserId)
	end)

	-- A boost that ran out (used, or never there once the wallet loaded) cannot stay armed.
	Wallet.Changed:Connect(function(userId)
		local chef = chefs[userId]
		if not chef or not Wallet.loaded(userId) then
			return
		end
		local changed = false
		for id in chef.armed do
			if Wallet.count(userId, id) < 1 then
				chef.armed[id] = nil
				changed = true
			end
		end
		if changed then
			publishArmed(chef)
		end
	end)
end

function Shop.start()
	for _, player in Players:GetPlayers() do
		join(player.UserId, player)
	end
end

-- For tests and tooling.
function Shop._debug()
	return {
		join = join,
		leave = leave,
		buyBoost = buyBoost,
		arm = arm,
		processReceipt = processReceipt,
		setPass = function(userId: number, key: string, owns: boolean)
			local chef = chefs[userId]
			if chef and setPass(chef, key, owns) then
				applyPerks(chef)
			end
		end,
	}
end

return Shop

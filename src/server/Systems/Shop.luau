--!strict
-- What chefs can buy, and what it does for them.
--
--   * Robux products (coin packs, boost packs) arrive as receipts from Roblox and are
--     granted exactly once (Ledger.grant keeps the purchase ids).
--   * Game passes are checked with Roblox when a chef joins and before every round. A
--     pass bought here counts from the moment Roblox reports the purchase, for as long
--     as the chef stays on this server: the ownership check can go on answering "no" for
--     a while after a purchase made in the experience, and somebody who has just paid
--     should not have to rejoin. Nothing about passes is ever saved; the next server
--     asks Roblox afresh.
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
local Signal = require(Shared.Util.Signal)
local Store = require(Shared.Store)

local Server = script.Parent.Parent
local Ledger = require(Server.Shop.Ledger)
local Analytics = require(script.Parent.Analytics)
local Chefs = require(script.Parent.Chefs)
local Kitchen = require(script.Parent.Kitchen)
local Wallet = require(script.Parent.Wallet)

local Shop = {}

-- Fired when what somebody here owns may have changed: a pass was found, bought or lost,
-- or a chef came or went. (The DLC packs a party holds follow from this: see Round.)
Shop.PassesChanged = Signal.new() :: Signal.Signal<>

local PASS_RETRIES = { 3, 8, 20 } -- seconds between attempts when Roblox does not answer
local REFUND_TRIES = 4 -- a boost that has to be handed back is tried this often
local REFUND_RETRY = 5 -- seconds before the second try; doubles after that
local RECEIPT_RETRIES = { 10, 20, 40 } -- when a purchase that could not be saved is tried again

type Chef = {
	userId: number,
	holder: Instance, -- the Player (a stand-in in tests): carries the replicated attributes
	passes: { [string]: boolean },
	checking: boolean, -- Roblox is being asked about this chef's passes
	armed: { [string]: boolean }, -- boosts this chef will put into the next round
	buying: boolean, -- a coin purchase is being written
}

local chefs: { [number]: Chef } = {}
-- Passes Roblox reported as bought on this server, by user id. Kept for as long as the
-- server lives (a buyer who steps out and back in still has theirs), never saved.
local boughtHere: { [number]: { [string]: boolean } } = {}
local retrying: { [string]: {} } = {} -- purchase ids being tried again in the background

-- Does this user own this pass? Asks Roblox; errors when Roblox does not answer.
local ask = function(userId: number, passId: number): boolean
	return MarketplaceService:UserOwnsGamePassAsync(userId, passId)
end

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
	Shop.PassesChanged:Fire()
end

local function setPass(chef: Chef, key: string, owns: boolean): boolean
	if (chef.passes[key] == true) == owns then
		return false
	end
	chef.passes[key] = if owns then true else nil
	return true
end

-- Asks Roblox which passes the chef owns. An unanswered question changes nothing: a pass
-- is never granted on a failed check, and never taken away by one. A pass bought on this
-- server stays whatever the answer. Returns true when every pass was answered (false
-- also when another check for this chef is still running).
local function checkPasses(chef: Chef): boolean
	if chef.checking then
		return false
	end
	chef.checking = true
	local answered = true
	local changed = false
	for _, pass in Store.passes do
		-- (a pass that has not been created on Roblox yet has no id: nobody owns it)
		local ok, owns = true, false
		if pass.id > 0 then
			ok, owns = pcall(ask, chef.userId, pass.id)
		end
		if chefs[chef.userId] ~= chef then
			chef.checking = false
			return true -- left while Roblox was thinking
		end
		if ok then
			local here = boughtHere[chef.userId]
			local has = owns == true or (here ~= nil and here[pass.key] == true)
			changed = setPass(chef, pass.key, has) or changed
		else
			answered = false
		end
	end
	chef.checking = false
	if changed then
		applyPerks(chef)
	end
	return answered
end

-- A pass was bought on this server. It counts at once, here only.
local function passBought(userId: number, passId: number)
	local pass = Store.passById(passId)
	local chef = chefs[userId]
	if not pass or not chef then
		return
	end
	local mine = boughtHere[userId] or {}
	boughtHere[userId] = mine
	mine[pass.key] = true
	Analytics.shop(userId, "bought")
	if setPass(chef, pass.key, true) then
		applyPerks(chef)
		notice(chef, "shop_thanks")
	end
end

-- Roblox reports that a pass prompt closed. Every argument is checked: this event is not
-- one to take on trust.
local function passPrompted(player: unknown, passId: unknown, wasPurchased: unknown)
	if wasPurchased ~= true or typeof(passId) ~= "number" then
		return
	end
	if typeof(player) ~= "Instance" or not (player :: Instance):IsA("Player") then
		return
	end
	local userId = (player :: Player).UserId
	local chef = chefs[userId]
	if chef and chef.holder == player then
		passBought(userId, passId :: number)
	end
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

-- Returns boosts that were used up for a round that is no longer there. Tried a few
-- times, because nothing else would give them back; works whether or not the chef is
-- still here.
local function handBack(userId: number, back: { string })
	local pause = REFUND_RETRY
	for attempt = 1, REFUND_TRIES do
		local ok = Wallet.transact(userId, function(wallet)
			Ledger.refund(wallet, back)
			return true
		end)
		if ok then
			return
		end
		if attempt < REFUND_TRIES then
			task.wait(pause)
			pause *= 2
		end
	end
	warn(`[Shop] could not hand back {table.concat(back, ", ")} to {userId}`)
end

-- Gadget charges (Sparkle Spray, Dinner Bell) live in the wallet beside the boosts.
function Shop.charges(userId: number, id: string): number
	return if chefs[userId] then Wallet.count(userId, id) else 0
end

-- Uses up one charge. Yields while that is written; true once it is.
function Shop.useCharge(userId: number, id: string): boolean
	if not chefs[userId] then
		return false
	end
	local ok, used = Wallet.transact(userId, function(wallet)
		return Ledger.useBoosts(wallet, { id })
	end)
	return ok and typeof(used) == "table" and table.find(used :: { string }, id) ~= nil
end

-- Hands a charge back (the round it was used in ended before it could do anything).
function Shop.returnCharge(userId: number, id: string)
	task.spawn(handBack, userId, { id })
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
						handBack(userId, back)
					end
				end)
			end
		end
	end
end

-- Coins ------------------------------------------------------------------------------

-- Pays a chef for a finished round. Returns the coins they took home.
-- `factor` is the round's difficulty (Modes.coins): applied after the passes.
function Shop.payout(userId: number, score: number, stars: number, factor: number?): number
	local chef = chefs[userId]
	if not chef then
		return 0
	end
	local scale = math.clamp(factor or 1, 0, 3)
	local coins =
		math.floor(Ledger.payout(score, stars, Ledger.multiplier(chef.passes)) * scale + 0.5)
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
			task.spawn(checkPasses, chef)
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
	if not Wallet.persists() then
		-- this server cannot save anything: let one that can grant it
		warn(`[Shop] no DataStores here, leaving purchase {purchaseId} for another server`)
		return notYet
	end
	local buyer, id = userId :: number, purchaseId :: string
	local spent = if typeof(receipt.CurrencySpent) == "number"
		then receipt.CurrencySpent :: number
		else nil
	-- Writes the purchase. Answers whether it is saved, and whether this was the write
	-- that granted it (rather than a purchase this wallet already had).
	local function grant(): (boolean, boolean)
		local ok, outcome = Wallet.transact(buyer, function(wallet)
			local fresh = Ledger.grant(wallet, id, product, spent)
			if not Ledger.hasReceipt(wallet, id) then
				return 0
			end
			return if fresh then 1 else 2
		end)
		return ok and (outcome == 1 or outcome == 2), ok and outcome == 1
	end
	local function thank()
		local chef = chefs[buyer]
		if chef then
			notice(chef, if product.donation then "donate_thanks" else "shop_thanks")
		end
	end
	local saved, fresh = grant()
	if saved then
		retrying[id] = nil -- a background retry for this purchase has nothing left to do
		if fresh then
			thank()
			Analytics.shop(buyer, "bought")
		end
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	-- Could not be saved. Roblox only asks again when the chef next joins or buys, so try
	-- a few more times while they are here. Safe: once the purchase id is stored, hearing
	-- about this purchase again grants nothing and answers "granted".
	local chef = chefs[buyer]
	if chef and retrying[id] == nil then
		local mine = {}
		retrying[id] = mine
		notice(chef, "shop_pending")
		task.spawn(function()
			for _, pause in RECEIPT_RETRIES do
				task.wait(pause)
				if retrying[id] ~= mine or chefs[buyer] ~= chef then
					break -- granted meanwhile, or gone: Roblox brings the receipt back
				end
				local savedLater, freshLater = grant()
				if savedLater then
					if freshLater then
						thank()
						Analytics.shop(buyer, "bought")
					end
					break
				end
			end
			if retrying[id] == mine then
				retrying[id] = nil
			end
		end)
	end
	return notYet
end

-- Lifecycle --------------------------------------------------------------------------

local function join(userId: number, holder: Instance)
	if chefs[userId] then
		return
	end
	local chef: Chef = {
		userId = userId,
		holder = holder,
		passes = {},
		checking = false,
		armed = {},
		buying = false,
	}
	chefs[userId] = chef
	for key in boughtHere[userId] or {} do
		chef.passes[key] = true
	end
	publishPasses(chef)
	publishArmed(chef)
	holder:SetAttribute("Earned", 0)
	if next(chef.passes) then
		Shop.PassesChanged:Fire() -- back with a pass bought here earlier
	end
	if not holder:IsA("Player") then
		return
	end
	task.spawn(function()
		for attempt = 0, #PASS_RETRIES do
			if attempt > 0 then
				task.wait(PASS_RETRIES[attempt])
			end
			if chefs[userId] ~= chef or checkPasses(chef) then
				return
			end
		end
	end)
end

local function leave(userId: number)
	if chefs[userId] then
		chefs[userId] = nil
		Kitchen.setChefSpeed(userId, 1)
		Shop.PassesChanged:Fire()
	end
end

function Shop.init()
	-- The one receipt handler for the whole experience.
	MarketplaceService.ProcessReceipt = processReceipt :: any

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(passPrompted)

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
		-- What Roblox's "pass prompt finished" event would deliver.
		passPrompted = passPrompted,
		-- What that event leads to once it has been checked.
		passBought = passBought,
		-- Stands in for Roblox's ownership check (nil puts the real one back).
		setOwnership = function(answer: ((userId: number, passId: number) -> boolean)?)
			ask = answer
				or function(userId: number, passId: number): boolean
					return MarketplaceService:UserOwnsGamePassAsync(userId, passId)
				end
		end,
		-- Asks about a chef's passes now, as joining or a new round would.
		checkPasses = function(userId: number): boolean
			local chef = chefs[userId]
			return chef ~= nil and checkPasses(chef)
		end,
	}
end

return Shop

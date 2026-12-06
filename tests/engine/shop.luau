-- Engine check (python3 tools/oc.py run tests/engine/shop.luau): the shop on the server.
-- Boots the real systems in a headless session with wallets held in memory, stands a chef
-- in by id, and walks receipts, coin purchases, boosts through a round, passes and
-- outages. No Robux move and nothing real is written: receipts are handed straight to
-- the receipt handler, as Roblox would hand them over.
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)
local Store = require(Shared.Store)
local OrderBook = require(Server.Kitchen.OrderBook)
local Ledger = require(Server.Shop.Ledger)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER = { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Round" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
local Wallet, Shop, Round, Kitchen = systems.Wallet, systems.Shop, systems.Round, systems.Kitchen
local bank, shop, round = Wallet._debug(), Shop._debug(), Round._debug()
bank.useMemory()
check("wallets are in memory for this test", bank.isMemory())
round.setAllowEmpty(true)
for _, name in { "Chefs", "Data", "Kitchen", "Shop" } do
	task.spawn(systems[name].start)
end

local out = { steps = {} }
local state = ReplicatedStorage:WaitForChild("RoundState")
local GRANTED = Enum.ProductPurchaseDecision.PurchaseGranted
local NOT_YET = Enum.ProductPurchaseDecision.NotProcessedYet

-- (ProcessReceipt can be set but not read back, so the handler is called through Shop._debug.)
local remotes = ReplicatedStorage:FindFirstChild("Remotes")
check("BuyBoost remote", remotes:FindFirstChild("BuyBoost") ~= nil)
check("Arm remote", remotes:FindFirstChild("Arm") ~= nil)

local function product(key)
	for _, item in Store.products do
		if item.key == key then
			return item
		end
	end
	error("no product " .. key)
end

-- A chef, standing in for a Player: an id and something to carry the attributes.
local ME, OTHER, GONE = 11, 12, 99
local holders = {}
local function join(userId)
	local holder = Instance.new("Folder")
	holder.Name = "Chef" .. userId
	holder.Parent = ReplicatedStorage
	holders[userId] = holder
	bank.open(userId, holder)
	shop.join(userId, holder)
	return holder
end
local me, other = join(ME), join(OTHER)
round.setStandIns({ ME, OTHER })
task.wait(0.2)

local function boosts(holder)
	return HttpService:JSONDecode(holder:GetAttribute("Boosts"))
end
local function list(holder, name)
	return table.concat(HttpService:JSONDecode(holder:GetAttribute(name)), ",")
end

-- 1. Receipts ------------------------------------------------------------------------------
do
	check("a new chef's wallet is ready and empty", me:GetAttribute("WalletReady") == true)
	check("no coins", me:GetAttribute("Coins") == 0, me:GetAttribute("Coins"))

	local coins = product("coins_500")
	local receipt = { PlayerId = ME, PurchaseId = "r-1", ProductId = coins.id, CurrencySpent = 99 }
	check("coin pack granted", shop.processReceipt(receipt) == GRANTED)
	check("coins arrive", me:GetAttribute("Coins") == 500, me:GetAttribute("Coins"))
	check("delivered again: still 'granted'", shop.processReceipt(receipt) == GRANTED)
	check("but nothing added", me:GetAttribute("Coins") == 500, me:GetAttribute("Coins"))
	check("stored once", bank.stored(ME).coins == 500 and #bank.stored(ME).receipts == 1)

	local bundle = product("boost_bundle")
	check(
		"boost bundle granted",
		shop.processReceipt({ PlayerId = ME, PurchaseId = "r-2", ProductId = bundle.id }) == GRANTED
	)
	local have = boosts(me)
	check("two of every boost", have.time == 2 and have.patience == 2 and have.prep == 2)

	-- things that must not be granted
	check(
		"unknown product waits",
		shop.processReceipt({ PlayerId = ME, PurchaseId = "r-3", ProductId = 1 }) == NOT_YET
	)
	check("junk waits", shop.processReceipt("junk") == NOT_YET)
	check(
		"a receipt with no purchase id waits",
		shop.processReceipt({ PlayerId = ME, ProductId = coins.id }) == NOT_YET
	)
	check(
		"a pass id is not a product",
		shop.processReceipt({ PlayerId = ME, PurchaseId = "r-4", ProductId = Store.passes[1].id })
			== NOT_YET
	)
	check("none of that changed the wallet", me:GetAttribute("Coins") == 500)

	-- an outage: Roblox is told to ask again, and asking again grants it once
	bank.failWrites(3)
	local late = { PlayerId = ME, PurchaseId = "r-5", ProductId = product("coins_100").id }
	check("an outage answers 'not yet'", shop.processReceipt(late) == NOT_YET)
	check("and grants nothing", me:GetAttribute("Coins") == 500, me:GetAttribute("Coins"))
	check("the retry is granted", shop.processReceipt(late) == GRANTED)
	check("once", me:GetAttribute("Coins") == 600, me:GetAttribute("Coins"))

	-- the buyer left before the receipt was handled: their wallet still gets it
	check(
		"a receipt for someone not here",
		shop.processReceipt({ PlayerId = GONE, PurchaseId = "r-6", ProductId = coins.id })
			== GRANTED
	)
	check("is written to their wallet", bank.stored(GONE).coins == 500, bank.stored(GONE).coins)
	check(
		"and to nobody else's",
		me:GetAttribute("Coins") == 600 and other:GetAttribute("Coins") == 0
	)
	table.insert(out.steps, "receipts ok")
end

-- 2. Buying boosts with coins ----------------------------------------------------------------
do
	local time = Store.boost("time")
	shop.buyBoost(ME, "time")
	check("coins spent", me:GetAttribute("Coins") == 600 - time.cost, me:GetAttribute("Coins"))
	check("boost added", boosts(me).time == 3)
	shop.buyBoost(OTHER, "time")
	check("no coins, no boost", other:GetAttribute("Coins") == 0 and boosts(other).time == nil)
	shop.buyBoost(ME, "everything")
	shop.buyBoost(ME, 5)
	shop.buyBoost(ME, nil)
	check("nonsense buys nothing", me:GetAttribute("Coins") == 600 - time.cost)
	bank.failWrites(3)
	shop.buyBoost(ME, "time")
	check(
		"an outage takes no coins and gives no boost",
		me:GetAttribute("Coins") == 600 - time.cost and boosts(me).time == 3
	)
	check("what is stored agrees", bank.stored(ME).coins == 600 - time.cost)
	table.insert(out.steps, "coin purchases ok")
end

-- 3. Boosts through a round ----------------------------------------------------------------
local level = Levels.get("market")
do
	round.toLobby()
	shop.arm(ME, "time", true)
	shop.arm(ME, "prep", true)
	shop.arm(OTHER, "time", true) -- owns none
	shop.arm(ME, "nonsense", true)
	shop.arm(ME, "patience", "yes")
	check("armed", list(me, "Armed") == "time,prep", list(me, "Armed"))
	check("cannot arm what you do not own", list(other, "Armed") == "")
	shop.arm(ME, "prep", false)
	check("disarmed", list(me, "Armed") == "time", list(me, "Armed"))
	shop.arm(ME, "prep", true)
	shop.arm(ME, "patience", true)

	round.beginRound(level)
	task.wait(0.2)
	check("countdown", state:GetAttribute("Phase") == "countdown")
	check(
		"all three boosts went in",
		state:GetAttribute("Boosts") == HttpService:JSONEncode({ "time", "patience", "prep" }),
		state:GetAttribute("Boosts")
	)
	local have = boosts(me)
	check("one of each used", have.time == 2 and have.patience == 1 and have.prep == 1)
	check("the switches are off again", list(me, "Armed") == "")
	check(
		"longer round announced",
		state:GetAttribute("Duration") == level.duration + Config.BOOST_TIME,
		state:GetAttribute("Duration")
	)
	local sim = Kitchen._current().sim
	check("everyone preps faster", sim.prepSpeed == Config.BOOST_PREP, sim.prepSpeed)

	round.startService()
	local left = state:GetAttribute("EndsAt") - Workspace:GetServerTimeNow()
	check(
		"extra time on the clock",
		math.abs(left - (level.duration + Config.BOOST_TIME)) < 1,
		left
	)
	local book = Round._debug().book
	local plain = OrderBook.new(level, 1, 1) -- no real players here: scaled for one chef
	check(
		"customers are more patient",
		math.abs(book.patience - plain.patience * Config.BOOST_PATIENCE) < 1e-6,
		book.patience
	)
	check("prep speed lasts into service", Kitchen._current().sim.prepSpeed == Config.BOOST_PREP)

	-- the round pays out; back in the lobby nothing of it is left
	book.score = 240
	round.finish()
	local stars = HttpService:JSONDecode(state:GetAttribute("Results")).stars
	local pay = 240 // Config.COINS_SCORE_DIVISOR + Config.COINS_PER_STAR * stars
	check(
		"both chefs are paid",
		me:GetAttribute("Earned") == pay and other:GetAttribute("Earned") == pay,
		pay
	)
	check("into their wallets", other:GetAttribute("Coins") == pay, other:GetAttribute("Coins"))
	task.wait(0.2)
	check("and stored", bank.stored(OTHER).coins == pay, bank.stored(OTHER).coins)
	round.toLobby()
	check(
		"boosts end with the round",
		state:GetAttribute("Boosts") == "[]",
		state:GetAttribute("Boosts")
	)
	check("the next kitchen is back to normal speed", Kitchen._current().sim.prepSpeed == 1)
	check("takings cleared", me:GetAttribute("Earned") == 0)

	-- "Again!" without arming spends nothing
	round.beginRound(level)
	task.wait(0.2)
	check(
		"nothing armed, nothing used",
		state:GetAttribute("Boosts") == "[]" and boosts(me).time == 2
	)
	round.toLobby()
	table.insert(out.steps, "boosts ok")
end

-- 4. A boost that lands late, or not at all ------------------------------------------------
do
	-- only one of a kind per round: the leader's is used, the other chef keeps theirs
	shop.processReceipt({
		PlayerId = OTHER,
		PurchaseId = "r-7",
		ProductId = product("boost_time").id,
	})
	shop.arm(ME, "time", true)
	shop.arm(OTHER, "time", true)
	round.beginRound(level)
	task.wait(0.2)
	check("one Extra Time in the round", state:GetAttribute("Boosts") == '["time"]')
	check("the first chef's was used", boosts(me).time == 1, boosts(me).time)
	check("the second chef kept theirs", boosts(other).time == 3, boosts(other).time)
	check("both switches are off", list(me, "Armed") == "" and list(other, "Armed") == "")
	round.toLobby()

	-- the round is gone by the time the boost is paid for: it is handed back
	shop.arm(OTHER, "time", true)
	local asked = 0
	Shop.spend({ OTHER }, function()
		asked += 1
		return false
	end)
	task.wait(0.3)
	check("the round was asked", asked == 1, asked)
	check("refused, so refunded", boosts(other).time == 3, boosts(other).time)
	check("stored that way too", bank.stored(OTHER).boosts.time == 3)

	-- the write fails: nothing is used and the round goes on without it
	shop.arm(OTHER, "time", true)
	bank.failWrites(3)
	local activated = 0
	Shop.spend({ OTHER }, function()
		activated += 1
		return true
	end)
	task.wait(4.5)
	check("no boost without a write", activated == 0, activated)
	check("and it is still theirs", boosts(other).time == 3 and bank.stored(OTHER).boosts.time == 3)

	-- a slow write: the boost lands after service has begun, and still counts
	shop.arm(OTHER, "time", true)
	bank.slowWrite(1)
	round.beginRound(level)
	check(
		"not in the round yet",
		state:GetAttribute("Boosts") == "[]",
		state:GetAttribute("Boosts")
	)
	round.startService()
	local endsAt = state:GetAttribute("EndsAt")
	task.wait(1.5)
	check(
		"it arrives mid-service",
		state:GetAttribute("Boosts") == '["time"]',
		state:GetAttribute("Boosts")
	)
	check(
		"and the clock is put back",
		math.abs(state:GetAttribute("EndsAt") - endsAt - Config.BOOST_TIME) < 1e-3,
		state:GetAttribute("EndsAt") - endsAt
	)
	check("paid for", boosts(other).time == 2, boosts(other).time)
	round.toLobby()

	-- a slow write, and the round is abandoned before it lands: handed back
	shop.arm(OTHER, "time", true)
	bank.slowWrite(1)
	round.beginRound(level)
	round.toLobby()
	task.wait(1.6)
	check(
		"no boost in the lobby",
		state:GetAttribute("Boosts") == "[]",
		state:GetAttribute("Boosts")
	)
	check("the abandoned round's boost came back", boosts(other).time == 2, boosts(other).time)
	check("in storage too", bank.stored(OTHER).boosts.time == 2, bank.stored(OTHER).boosts.time)
	table.insert(out.steps, "late boosts ok")
end

-- 5. Passes -------------------------------------------------------------------------------
do
	check("no passes to start with", list(me, "Passes") == "" and me:GetAttribute("Vip") == false)
	shop.setPass(ME, "pro_knives", true)
	check("pass published", list(me, "Passes") == "pro_knives", list(me, "Passes"))
	check(
		"Pro Knives: that chef preps faster",
		Kitchen._current().sim.speeds[ME] == Config.PRO_KNIVES,
		Kitchen._current().sim.speeds[ME]
	)
	check("the other chef does not", Kitchen._current().sim.speeds[OTHER] == nil)
	round.pickLevel(Levels.get("diner"))
	check(
		"it follows them to the next kitchen",
		Kitchen._current().sim.speeds[ME] == Config.PRO_KNIVES
	)

	shop.setPass(ME, "vip", true)
	shop.setPass(ME, "double_coins", true)
	check("VIP flag for the hat and the star", me:GetAttribute("Vip") == true)
	check(
		"Shop.owns",
		Shop.owns(ME, "vip") and not Shop.owns(OTHER, "vip") and not Shop.owns(GONE, "vip")
	)
	local coinsBefore = me:GetAttribute("Coins")
	local paid = Shop.payout(ME, 240, 2)
	local base = 240 // Config.COINS_SCORE_DIVISOR + 2 * Config.COINS_PER_STAR
	local want = math.floor(base * Config.VIP_COINS * Config.DOUBLE_COINS + 0.5)
	check("VIP and Double Coins stack", paid == want, paid)
	check("paid into the wallet", me:GetAttribute("Coins") == coinsBefore + want)
	check("no passes, plain pay", Shop.payout(OTHER, 240, 2) == base)
	check("nobody there, no pay", Shop.payout(GONE, 240, 2) == 0)

	shop.setPass(ME, "pro_knives", false) -- a trial that ran out
	check("a pass that lapses stops counting", Kitchen._current().sim.speeds[ME] == 1)

	-- a pass bought on this server: Roblox's event, and what it may and may not do
	local vip, knives = Store.pass("vip"), Store.pass("pro_knives")
	shop.passPrompted(other, vip.id, true) -- not a Player
	shop.passPrompted("somebody", vip.id, true)
	shop.passPrompted(nil, nil, nil)
	shop.passBought(OTHER, 12345) -- not a pass of ours
	shop.passBought(GONE, vip.id) -- nobody here
	check("only a real purchase event counts", list(other, "Passes") == "", list(other, "Passes"))
	shop.passBought(OTHER, vip.id)
	check(
		"a pass bought here counts at once",
		list(other, "Passes") == "vip" and other:GetAttribute("Vip") == true,
		list(other, "Passes")
	)
	-- Roblox's ownership answer can lag behind a purchase made in the experience
	local asked = 0
	shop.setOwnership(function()
		asked += 1
		return false
	end)
	check("the check is answered", shop.checkPasses(OTHER) == true)
	-- (a pass still waiting to be created on Roblox has no id, and nobody is asked about it)
	local forSale = 0
	for _, pass in Store.passes do
		if pass.id > 0 then
			forSale += 1
		end
	end
	check("every pass is asked about", asked == forSale, asked)
	check("a late 'no' does not take back a pass bought here", list(other, "Passes") == "vip")
	-- a pass Roblox knows about (bought on the website) is picked up, and lapses again
	shop.setOwnership(function(_, passId)
		return passId == knives.id
	end)
	shop.checkPasses(OTHER)
	check(
		"a pass bought elsewhere is picked up",
		list(other, "Passes") == "vip,pro_knives",
		list(other, "Passes")
	)
	check("with its perk", Kitchen._current().sim.speeds[OTHER] == Config.PRO_KNIVES)
	shop.setOwnership(function()
		error("Roblox is not answering")
	end)
	check("an unanswered check says so", shop.checkPasses(OTHER) == false)
	check("and changes nothing", list(other, "Passes") == "vip,pro_knives", list(other, "Passes"))
	shop.setOwnership(function()
		return false
	end)
	shop.checkPasses(OTHER)
	check(
		"a pass Roblox no longer reports lapses; the one bought here stays",
		list(other, "Passes") == "vip" and Kitchen._current().sim.speeds[OTHER] == 1,
		list(other, "Passes")
	)
	-- stepping out and back in on the same server keeps it
	shop.leave(OTHER)
	shop.join(OTHER, other)
	check("the pass is still there after rejoining", list(other, "Passes") == "vip")
	shop.setOwnership(nil)
	table.insert(out.steps, "passes ok")
end

-- 5b. Answers that get lost, and writes that pile up behind a failing one ----------------
do
	task.wait(0.3)
	local time = Store.boost("time")
	shop.processReceipt({
		PlayerId = ME,
		PurchaseId = "r-top",
		ProductId = product("coins_500").id,
	})
	local coins, have = me:GetAttribute("Coins"), boosts(me).time or 0

	-- the write lands, Roblox reports an error, and the same write goes out again
	bank.lostReply(1)
	shop.buyBoost(ME, "time")
	check("a lost answer still buys one boost", boosts(me).time == have + 1, boosts(me).time)
	check(
		"and takes the coins once",
		me:GetAttribute("Coins") == coins - time.cost,
		me:GetAttribute("Coins")
	)
	check(
		"storage agrees",
		bank.stored(ME).coins == coins - time.cost and bank.stored(ME).boosts.time == have + 1,
		bank.stored(ME).coins
	)

	-- every answer lost: the coins went in once, and are not counted again later
	local before = bank.stored(ME).coins
	bank.lostReply(3)
	Wallet.earn(ME, 40)
	task.wait(4.5) -- three attempts, one and two seconds apart
	check("the coins did land", bank.stored(ME).coins == before + 40, bank.stored(ME).coins)
	check(
		"and are shown once meanwhile",
		me:GetAttribute("Coins") == before + 40,
		me:GetAttribute("Coins")
	)
	Wallet.earn(ME, 1) -- the next write sends them again, under the id they had
	task.wait(0.3)
	check("counted once in storage", bank.stored(ME).coins == before + 41, bank.stored(ME).coins)
	check("and on screen", me:GetAttribute("Coins") == before + 41, me:GetAttribute("Coins"))

	-- a write that is failing slowly, and a purchase that arrives behind it
	local stored = bank.stored(ME)
	bank.failWrites(3)
	bank.slowWrite(1)
	local queued = { PlayerId = ME, PurchaseId = "r-queued", ProductId = product("coins_100").id }
	local first, second = nil, nil
	task.spawn(function()
		first = {
			Wallet.transact(ME, function(wallet)
				return Ledger.buyBoost(wallet, time)
			end),
		}
	end)
	task.wait(0.3)
	task.spawn(function()
		second = { shop.processReceipt(queued) }
	end)
	local waited = 0
	while (first == nil or second == nil) and waited < 15 do
		waited += task.wait(0.2)
	end
	check("the failing write answers", first ~= nil and first[1] == false)
	check(
		"and so does the purchase queued behind it",
		second ~= nil and second[1] == NOT_YET,
		second and tostring(second[1])
	)
	check(
		"neither changed the wallet",
		bank.stored(ME).coins == stored.coins and bank.stored(ME).boosts.time == stored.boosts.time,
		bank.stored(ME).coins
	)
	check("delivered again, the purchase is granted", shop.processReceipt(queued) == GRANTED)
	shop.buyBoost(ME, "time")
	check(
		"and the shop is not left jammed",
		bank.stored(ME).coins == stored.coins + 100 - time.cost,
		bank.stored(ME).coins
	)
	table.insert(out.steps, "lost answers ok")
end

-- 6. Coins earned during an outage are kept and written later --------------------------------
do
	task.wait(0.3)
	local stored = bank.stored(OTHER).coins
	bank.failWrites(3)
	Wallet.earn(OTHER, 25)
	check(
		"shown straight away",
		other:GetAttribute("Coins") == stored + 25,
		other:GetAttribute("Coins")
	)
	task.wait(4.5)
	check(
		"not stored during the outage",
		bank.stored(OTHER).coins == stored,
		bank.stored(OTHER).coins
	)
	check("still shown", other:GetAttribute("Coins") == stored + 25)
	-- the next write of any kind carries them
	shop.processReceipt({
		PlayerId = OTHER,
		PurchaseId = "r-8",
		ProductId = product("coins_100").id,
	})
	check(
		"stored with the next write",
		bank.stored(OTHER).coins == stored + 125,
		bank.stored(OTHER).coins
	)
	check("counted once", other:GetAttribute("Coins") == stored + 125, other:GetAttribute("Coins"))

	-- leaving writes what is pending
	Wallet.earn(ME, 7)
	local expect = me:GetAttribute("Coins")
	shop.leave(ME)
	bank.close(ME)
	task.wait(0.3)
	check(
		"a leaving chef's coins are stored",
		bank.stored(ME).coins == expect,
		bank.stored(ME).coins
	)
	check("their own pace leaves with them", Kitchen._current().sim.speeds[ME] == 1)

	-- leaving while the store is not answering: what they earned is tried again
	local owed = bank.stored(OTHER).coins
	bank.failWrites(3)
	Wallet.earn(OTHER, 9)
	shop.leave(OTHER)
	task.spawn(bank.close, OTHER)
	task.wait(1)
	check("not stored while the store is down", bank.stored(OTHER).coins == owed)
	local waited = 0
	while bank.stored(OTHER).coins ~= owed + 9 and waited < 20 do
		waited += task.wait(0.5)
	end
	check(
		"a chef who left during an outage is still paid",
		bank.stored(OTHER).coins == owed + 9,
		bank.stored(OTHER).coins
	)
	table.insert(out.steps, "outage ok")
end

out.failures = failures
out.catalogue = { products = #Store.products, passes = #Store.passes, boosts = #Store.boosts }
return out

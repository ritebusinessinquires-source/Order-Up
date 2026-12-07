-- Engine check (python3 tools/oc.py run tests/engine/buffs.luau): gameplay perks on the
-- server - the spinner, equipping, and what the equipped perks do to a round. Boots the
-- real systems in a headless session with wallets held in memory and chefs standing in by
-- id. Where a spin lands, which day it is and Roblox's policy answer are injected (a
-- headless session has no players to have a policy). Nothing real is written.
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Server = ServerScriptService.Server
local Catalog = require(Shared.Buffs)
local Config = require(Shared.Config)
local Levels = require(Shared.Levels)
local Net = require(Shared.Net)
local OrderBook = require(Server.Kitchen.OrderBook)

local failures = {}
local function check(label, ok, detail)
	if not ok then
		table.insert(failures, label .. (if detail ~= nil then ": " .. tostring(detail) else ""))
	end
end

Net.setup()
local ORDER = { "Chefs", "Data", "Wallet", "Kitchen", "Shop", "Buffs", "Round" }
local systems = {}
for _, name in ORDER do
	systems[name] = require(Server.Systems[name])
end
for _, name in ORDER do
	systems[name].init()
end
local Wallet, Kitchen, Buffs, Round = systems.Wallet, systems.Kitchen, systems.Buffs, systems.Round
local bank, shop, buffs, round =
	Wallet._debug(), systems.Shop._debug(), Buffs._debug(), Round._debug()
Round._debug().setDone(false)
bank.useMemory()
check("wallets are in memory for this test", bank.isMemory())
round.setAllowEmpty(true)
for _, name in { "Chefs", "Data", "Kitchen", "Shop", "Buffs" } do
	task.spawn(systems[name].start)
end

local out = { steps = {} }
local state = ReplicatedStorage:WaitForChild("RoundState")

local remotes = ReplicatedStorage:FindFirstChild("Remotes")
for _, name in { "Spin", "EquipPerk", "Spun", "Notice" } do
	check(name .. " remote", remotes:FindFirstChild(name) ~= nil)
end

-- A chef, standing in for a Player: an id and something to carry the attributes.
local ME, OTHER, THIRD, LATE = 41, 42, 43, 44
local holders = {}
local function join(userId)
	local holder = Instance.new("Folder")
	holder.Name = "Chef" .. userId
	holder.Parent = ReplicatedStorage
	holders[userId] = holder
	bank.open(userId, holder)
	shop.join(userId, holder)
	buffs.join(userId, holder)
	return holder
end
local me = join(ME)
task.wait(0.3)

local function owned(holder)
	return HttpService:JSONDecode(holder:GetAttribute("PerksOwned"))
end
local function on(holder)
	return table.concat(HttpService:JSONDecode(holder:GetAttribute("PerksOn")), ",")
end

local DAY = 20000
buffs.setDay(DAY)

-- 1. A new chef ---------------------------------------------------------------------------
do
	check("the wallet loaded", me:GetAttribute("WalletReady") == true)
	check("a new chef owns no perk", #owned(me) == 0)
	check("and has none equipped", on(me) == "")
	check("has never spun", me:GetAttribute("SpinDay") == 0)
	check("a stand-in may buy spins", me:GetAttribute("PaidSpins") == true)
	check("nothing in effect", #Buffs.loadout(ME) == 0 and Buffs.tip(ME) == 1)
	table.insert(out.steps, "new chef ok")
end

-- 2. Spins ----------------------------------------------------------------------------------
do
	-- arguments a client could send
	for _, bad in { 5, "yes", "", {} } do
		check("spin(" .. tostring(bad) .. ") is refused", buffs.spin(ME, bad) == "")
	end
	check("no argument at all is refused", buffs.spin(ME, nil) == "")
	check("a stranger is ignored", buffs.spin(999, true) == "")

	check("no coins: no paid spin", buffs.spin(ME, false) == "perk_spin_poor")
	check("nothing was won", #owned(me) == 0 and bank.stored(ME).coins == 0)

	-- the free spin: once per UTC day
	buffs.forceSpin("sharp")
	check("the free spin", buffs.spin(ME, true) == "perk_spun")
	check("won the perk", table.find(owned(me), "sharp") ~= nil)
	check("it cost nothing", bank.stored(ME).coins == 0)
	check("the day is remembered", me:GetAttribute("SpinDay") == DAY, me:GetAttribute("SpinDay"))
	check("stored", bank.stored(ME).spinDay == DAY and #bank.stored(ME).buffs == 1)
	buffs.forceSpin("suds")
	check("not twice in a day", buffs.spin(ME, true) == "perk_spin_wait")
	check("nothing more was won", #owned(me) == 1)

	-- paid spins
	Wallet.earn(ME, Catalog.SPIN_COST * 3)
	task.wait(0.2)
	check("a paid spin", buffs.spin(ME, false) == "perk_spun")
	check("won", table.find(owned(me), "suds") ~= nil)
	check(
		"charged in storage",
		bank.stored(ME).coins == Catalog.SPIN_COST * 2,
		bank.stored(ME).coins
	)
	check("the coins on show followed", me:GetAttribute("Coins") == Catalog.SPIN_COST * 2)
	-- a duplicate pays part of it back
	check("the same perk again", buffs.spin(ME, false) == "perk_spun")
	check("still owned once", #owned(me) == 2, #owned(me))
	check(
		"charged, less the refund",
		bank.stored(ME).coins == Catalog.SPIN_COST + Catalog.DUPLICATE_REFUND,
		bank.stored(ME).coins
	)

	-- an outage: nothing is won, nothing is charged
	local before = bank.stored(ME).coins
	buffs.forceSpin("feet")
	bank.failWrites(3)
	check("a write that fails wins nothing", buffs.spin(ME, false) == "perk_spin_failed")
	check("and charges nothing", bank.stored(ME).coins == before, bank.stored(ME).coins)
	check("and the perk is not theirs", table.find(owned(me), "feet") == nil)
	-- an answer that gets lost: the write is sent again and counts once
	bank.lostReply(1)
	check("a lost answer still spins", buffs.spin(ME, false) == "perk_spun")
	check(
		"charged once",
		bank.stored(ME).coins == before - Catalog.SPIN_COST,
		bank.stored(ME).coins
	)
	check("won once", #owned(me) == 3 and table.find(owned(me), "feet") ~= nil)
	check("too poor for another", buffs.spin(ME, false) == "perk_spin_poor")

	-- tomorrow there is a free spin again
	buffs.setDay(DAY + 1)
	buffs.forceSpin("overtime")
	check("tomorrow's free spin", buffs.spin(ME, true) == "perk_spun")
	check("a legendary", table.find(owned(me), "overtime") ~= nil)
	-- the clock going backwards gives nothing
	buffs.setDay(DAY)
	check("yesterday again: nothing", buffs.spin(ME, true) == "perk_spin_wait")
	buffs.setDay(DAY + 1)

	-- the real draw only ever lands on the catalogue, and mostly on the common perks
	buffs.forceSpin(nil)
	local byRarity = {}
	for _ = 1, 400 do
		local buff = Catalog.get(buffs.draw())
		check("a real draw is a real perk", buff ~= nil)
		if buff then
			byRarity[buff.rarity] = (byRarity[buff.rarity] or 0) + 1
		end
	end
	check(
		"commons come up most, legendaries least",
		(byRarity.Common or 0) > (byRarity.Rare or 0)
			and (byRarity.Rare or 0) > (byRarity.Legendary or 0),
		HttpService:JSONEncode(byRarity)
	)
	table.insert(out.steps, "spins ok")
end

-- 3. Roblox's policy on paid random items ---------------------------------------------------------
do
	Wallet.earn(ME, Catalog.SPIN_COST * 2)
	task.wait(0.2)
	local before = bank.stored(ME).coins
	buffs.setPaidSpins(ME, false)
	check("published", me:GetAttribute("PaidSpins") == false)
	check("a restricted chef cannot buy a spin", buffs.spin(ME, false) == "perk_spin_blocked")
	check("and is not charged", bank.stored(ME).coins == before)
	buffs.setDay(DAY + 2)
	buffs.forceSpin("regulars")
	check("their free spin still works", buffs.spin(ME, true) == "perk_spun")
	check("and wins", table.find(owned(me), "regulars") ~= nil)
	buffs.setPaidSpins(ME, true)

	-- what the answer for somebody joining decides
	buffs.setPolicy(function()
		return true -- "paid random items are restricted"
	end)
	local other = join(OTHER)
	task.wait(0.3)
	check("restricted by policy", other:GetAttribute("PaidSpins") == false)
	Wallet.earn(OTHER, Catalog.SPIN_COST)
	task.wait(0.2)
	check("so no coin spins", buffs.spin(OTHER, false) == "perk_spin_blocked")
	check("nothing charged", bank.stored(OTHER).coins == Catalog.SPIN_COST)
	buffs.forceSpin("service")
	check("the free spin is theirs all the same", buffs.spin(OTHER, true) == "perk_spun")
	-- Roblox not answering counts as restricted
	buffs.setPolicy(function()
		error("policy service is down")
	end)
	local late = join(LATE)
	task.wait(0.3)
	check("no answer: no coin spins", late:GetAttribute("PaidSpins") == false)
	check("refused", buffs.spin(LATE, false) == "perk_spin_blocked")
	buffs.leave(LATE)
	bank.close(LATE)
	buffs.setPolicy(function()
		return false
	end)
	local third = join(THIRD)
	task.wait(0.3)
	check("allowed by policy", third:GetAttribute("PaidSpins") == true)
	table.insert(out.steps, "policy ok")
end

-- 4. Equipping -----------------------------------------------------------------------------
do
	round.toLobby()
	for _, bad in { 5, true, "", "no-such-perk", string.rep("x", 200) } do
		check("equipping " .. tostring(bad) .. " is refused", buffs.equip(ME, bad, true) == "")
	end
	check("on must be a boolean", buffs.equip(ME, "sharp", "yes") == "")
	check("nothing at all is refused", buffs.equip(ME, nil, nil) == "")
	check("a perk that is not owned", buffs.equip(ME, "pockets", true) == "")
	check("a stranger is ignored", buffs.equip(999, "sharp", true) == "")

	check("equipped", buffs.equip(ME, "sharp", true) == "perk_equip_on")
	check("published", on(me) == "sharp", on(me))
	check("stored", table.concat(bank.stored(ME).equipped, ",") == "sharp")
	check("equipping it again writes nothing", buffs.equip(ME, "sharp", true) == "")
	check("the second slot", buffs.equip(ME, "suds", true) == "perk_equip_on")
	check("there is no third", buffs.equip(ME, "feet", true) == "perk_equip_full")
	check("two on", on(me) == "sharp,suds", on(me))
	check("in effect", table.concat(Buffs.loadout(ME), ",") == "sharp,suds")
	local sim = Kitchen._current().sim
	local rates = sim.rates[ME]
	check(
		"their chopping and washing are faster in the kitchen",
		rates ~= nil and rates.chop == 1.12 and rates.wash == 1.12 and rates.douse == 1
	)
	check("nobody else's is", sim.rates[OTHER] == nil)
	check("taken off", buffs.equip(ME, "suds", false) == "perk_equip_off")
	check("taking it off again writes nothing", buffs.equip(ME, "suds", false) == "")
	check("one on", on(me) == "sharp", on(me))
	check("the kitchen followed", sim.rates[ME].wash == 1 and sim.rates[ME].chop == 1.12)

	-- an outage
	bank.failWrites(3)
	check(
		"a write that fails equips nothing",
		buffs.equip(ME, "overtime", true) == "perk_equip_failed"
	)
	check("still one on", on(me) == "sharp")
	check("once the store is back", buffs.equip(ME, "overtime", true) == "perk_equip_on")
	table.insert(out.steps, "equipping ok")
end

-- 5. What the perks do to a round -------------------------------------------------------------
-- ME: Sharp Knives + Overtime.  OTHER: Five-Star Service + Patient Regulars.
-- THIRD: Low Simmer + Deep Pockets.
do
	for _, id in { "regulars" } do
		check("granted " .. id, buffs.grant(OTHER, id))
	end
	for _, id in { "simmer", "pockets" } do
		check("granted " .. id, buffs.grant(THIRD, id))
	end
	check("already owned: not granted twice", buffs.grant(THIRD, "simmer") == false)
	check("other equips", buffs.equip(OTHER, "service", true) == "perk_equip_on")
	check("other equips two", buffs.equip(OTHER, "regulars", true) == "perk_equip_on")
	check("third equips", buffs.equip(THIRD, "simmer", true) == "perk_equip_on")
	check("third equips two", buffs.equip(THIRD, "pockets", true) == "perk_equip_on")
	round.setStandIns({ ME, OTHER, THIRD })

	local party = Buffs.party({ ME, OTHER, THIRD })
	check("the party's perks", party.time == 10 and party.patience == 1.08 and party.burn == 1.15)
	check("a kitchen without them", Buffs.party({ 999 }).time == 0)

	local level = Levels.get("diner")
	round.pickLevel(level)
	check("no extra time in the lobby", state:GetAttribute("Duration") == level.duration)
	round.beginRound(level)
	task.wait(0.2)
	check("countdown", state:GetAttribute("Phase") == "countdown")
	check(
		"a longer round is announced",
		state:GetAttribute("Duration") == level.duration + 10,
		state:GetAttribute("Duration")
	)
	check("perks are locked", buffs.equip(ME, "sharp", false) == "perk_equip_locked")
	check("nothing came off", on(me) == "sharp,overtime", on(me))
	local sim = Kitchen._current().sim
	check("the new kitchen knows the chopper", sim.rates[ME] ~= nil and sim.rates[ME].chop == 1.12)

	round.startService()
	local left = state:GetAttribute("EndsAt") - Workspace:GetServerTimeNow()
	check("ten more seconds on the clock", math.abs(left - (level.duration + 10)) < 1, left)
	local book = Round._debug().book
	local plain = OrderBook.new(level, 1, 1) -- no real players here: scaled for one chef
	check(
		"orders wait 8% longer",
		math.abs(book.patience - plain.patience * 1.08) < 1e-6,
		book.patience
	)
	check("food takes 15% longer to burn", sim.burnTime == 1.15, sim.burnTime)
	check("locked while playing", buffs.equip(OTHER, "service", false) == "perk_equip_locked")

	-- a write that lands mid-round is stored, but the round keeps what it started with
	Wallet.transact(OTHER, function(wallet)
		wallet.equipped = {}
		return true
	end)
	task.wait(0.1)
	check("published as stored", on(holders[OTHER]) == "")
	check(
		"the round keeps its perks",
		table.concat(Buffs.loadout(OTHER), ",") == "service,regulars"
	)
	check("the tip perk is still in", Buffs.tip(OTHER) == 1.15)

	-- the first order arrives; the chef with the tip perk carries it up
	for _ = 1, 20 do
		round.step(0.1)
	end
	check("an order is waiting", #book.orders == 1, #book.orders)
	local order = book.orders[1]
	local speed = order.remaining / order.duration
	local price = 30
	Kitchen.Served:Fire(OTHER, 1, { "patty", "bun" })
	local tip = math.floor(price * Config.TIP_FRACTION * speed * 1.15)
	check("the dish scored with a bigger tip", book.score == price + tip, book.score)
	check("than it would have", tip > math.floor(price * Config.TIP_FRACTION * speed), tip)

	-- the round pays out: the chef with Deep Pockets takes home 10% more
	book.score = 240
	round.finish()
	local stars = HttpService:JSONDecode(state:GetAttribute("Results")).stars
	local pay = 240 // Config.COINS_SCORE_DIVISOR + Config.COINS_PER_STAR * stars
	local extra = math.floor(pay * 0.1 + 0.5)
	check("plain pay without the perk", me:GetAttribute("Earned") == pay, me:GetAttribute("Earned"))
	check(
		"10% more with it",
		holders[THIRD]:GetAttribute("Earned") == pay + extra,
		holders[THIRD]:GetAttribute("Earned")
	)
	task.wait(0.3)
	check("and stored", bank.stored(THIRD).coins == pay + extra, bank.stored(THIRD).coins)
	check(
		"still locked on the results screen",
		buffs.equip(ME, "sharp", false) == "perk_equip_locked"
	)

	round.toLobby()
	check("the clock is back to normal", state:GetAttribute("Duration") == level.duration)
	check("the next kitchen burns as ever", Kitchen._current().sim.burnTime == 1)
	check("what was stored mid-round counts now", #Buffs.loadout(OTHER) == 0)
	check("and can be changed again", buffs.equip(ME, "sharp", false) == "perk_equip_off")
	check("the kitchen forgot the chopper", Kitchen._current().sim.rates[ME] == nil)
	table.insert(out.steps, "round ok")
end

-- 6. Leaving and coming back: everything was in the wallet -------------------------------------
do
	check("back on", buffs.equip(ME, "sharp", true) == "perk_equip_on")
	buffs.leave(ME)
	bank.close(ME)
	check("a chef who has left is ignored", buffs.spin(ME, true) == "")
	check("their pace left with them", Kitchen._current().sim.rates[ME] == nil)
	local again = join(ME)
	task.wait(0.3)
	check("the perks are still theirs", #owned(again) == 5, #owned(again))
	check("and still equipped", on(again) == "overtime,sharp", on(again))
	check("in effect again", Kitchen._current().sim.rates[ME] ~= nil)
	check("today's free spin stays used", buffs.spin(ME, true) == "perk_spin_wait")

	-- a chef who owns everything cannot pay for a spin that can only be a duplicate
	for _, buff in Catalog.list do
		buffs.grant(ME, buff.id)
	end
	Wallet.earn(ME, Catalog.SPIN_COST)
	task.wait(0.3)
	check("every perk owned", #owned(again) == #Catalog.list)
	local before = bank.stored(ME).coins
	check("nothing left to win", buffs.spin(ME, false) == "perk_spin_all")
	check("nothing charged", bank.stored(ME).coins == before)
	table.insert(out.steps, "rejoin ok")
end

buffs.setDay(nil)
buffs.forceSpin(nil)
out.failures = failures
return out

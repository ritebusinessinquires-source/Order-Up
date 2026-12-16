--!strict
-- The rules of a chef's wallet: coins, boosts and the receipts of Robux purchases already
-- granted. Pure logic on plain tables, so tests can run it as often, and in whatever
-- order, a pair of servers might.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Buffs = require(Shared.Buffs)
local Perks = require(Shared.Perks)
local Store = require(Shared.Store)

local Ledger = {}

Ledger.VERSION = 1
Ledger.MAX_COINS = 10000000
Ledger.MAX_BOOSTS = 9999
Ledger.MAX_RECEIPTS = 100 -- purchase ids remembered per chef, newest kept
Ledger.MAX_WRITES = 6 -- ids of the latest writes remembered per chef, newest kept
Ledger.MAX_HATS = 64 -- hats one chef can own
Ledger.SPIN_CREDIT = "spin" -- spins bought with Robux, kept with the boosts (a count)
Ledger.MAX_DONATED = 100000000
Ledger.MAX_DAY = 1000000 -- (UTC day numbers; far beyond any real date)
Ledger.MAX_BUFFS = 64 -- gameplay perks one chef can own

export type Wallet = {
	coins: number,
	boosts: { [string]: number },
	receipts: { string }, -- PurchaseIds already granted, oldest first
	hats: { string }, -- ids of the hats bought (the default hat is not listed)
	hat: string, -- id of the hat being worn
	daily: { day: number, streak: number }, -- last daily reward: its UTC day, and the run
	flags: { [string]: boolean }, -- one-time things already done ("tutorial", "group")
	buffs: { string }, -- ids of the gameplay perks won on the spinner (shared Buffs)
	equipped: { string }, -- ...and those switched on: owned, once each, at most Buffs.SLOTS
	spinDay: number, -- UTC day of the last free spin (0 = never)
	donated: number, -- Robux given at the donation stand, in all
}

-- One change to make to a stored wallet. `apply` is handed the wallet as it is stored
-- (plus anything earned since) and reports what it did through its return value.
export type Op = { apply: (wallet: Wallet) -> any, result: any }

local function whole(value: unknown, max: number): number
	if typeof(value) ~= "number" or value ~= value then
		return 0
	end
	return math.clamp(math.floor(value), 0, max)
end

function Ledger.new(): Wallet
	return {
		coins = 0,
		boosts = {},
		receipts = {},
		hats = {},
		hat = Perks.DEFAULT_HAT,
		daily = { day = 0, streak = 0 },
		flags = {},
		buffs = {},
		equipped = {},
		spinDay = 0,
		donated = 0,
	}
end

-- A well-formed wallet from whatever is stored (nothing at all, for a new chef).
function Ledger.read(stored: unknown): Wallet
	local wallet = Ledger.new()
	if typeof(stored) ~= "table" then
		return wallet
	end
	local doc = stored :: { [string]: unknown }
	wallet.coins = whole(doc.coins, Ledger.MAX_COINS)
	if typeof(doc.boosts) == "table" then
		for id, count in doc.boosts :: { [unknown]: unknown } do
			-- boosts this build does not know are kept: a newer server may have sold them
			if typeof(id) == "string" and #id <= 32 then
				local have = whole(count, Ledger.MAX_BOOSTS)
				if have > 0 then
					wallet.boosts[id] = have
				end
			end
		end
	end
	if typeof(doc.receipts) == "table" then
		for _, id in doc.receipts :: { unknown } do
			if typeof(id) == "string" then
				table.insert(wallet.receipts, id)
			end
		end
		while #wallet.receipts > Ledger.MAX_RECEIPTS do
			table.remove(wallet.receipts, 1)
		end
	end
	-- Everything below was added after the first wallets were stored: all of it may be
	-- missing. Hats and flags this build does not know are kept, like the boosts.
	if typeof(doc.hats) == "table" then
		for _, id in doc.hats :: { unknown } do
			if
				typeof(id) == "string"
				and #id >= 1
				and #id <= 32
				and id ~= Perks.DEFAULT_HAT
				and #wallet.hats < Ledger.MAX_HATS
				and not table.find(wallet.hats, id)
			then
				table.insert(wallet.hats, id)
			end
		end
	end
	if typeof(doc.hat) == "string" and #doc.hat >= 1 and #doc.hat <= 32 then
		wallet.hat = doc.hat
	end
	if typeof(doc.daily) == "table" then
		local daily = doc.daily :: { [string]: unknown }
		wallet.daily.day = whole(daily.day, Ledger.MAX_DAY)
		wallet.daily.streak = whole(daily.streak, Ledger.MAX_DAY)
	end
	if typeof(doc.flags) == "table" then
		for name, value in doc.flags :: { [unknown]: unknown } do
			if typeof(name) == "string" and #name <= 32 and value == true then
				wallet.flags[name] = true
			end
		end
	end
	-- Gameplay perks: the ones owned (ids this build does not know are kept, like hats),
	-- the ones equipped (only ever owned ones, once each, as many as there are slots) and
	-- the day of the last free spin.
	if typeof(doc.buffs) == "table" then
		for _, id in doc.buffs :: { unknown } do
			if
				typeof(id) == "string"
				and #id >= 1
				and #id <= 32
				and #wallet.buffs < Ledger.MAX_BUFFS
				and not table.find(wallet.buffs, id)
			then
				table.insert(wallet.buffs, id)
			end
		end
	end
	if typeof(doc.equipped) == "table" then
		for _, id in doc.equipped :: { unknown } do
			if
				typeof(id) == "string"
				and table.find(wallet.buffs, id)
				and #wallet.equipped < Buffs.SLOTS
				and not table.find(wallet.equipped, id)
			then
				table.insert(wallet.equipped, id)
			end
		end
	end
	wallet.spinDay = whole(doc.spin_day, Ledger.MAX_DAY)
	wallet.donated = whole(doc.donated, Ledger.MAX_DONATED)
	return wallet
end

-- The stored form of a wallet. Fields of `stored` this build does not know are kept.
function Ledger.write(wallet: Wallet, stored: unknown): { [string]: any }
	local doc: { [string]: any } = {}
	if typeof(stored) == "table" then
		for key, value in stored :: { [unknown]: unknown } do
			if typeof(key) == "string" then
				doc[key] = value
			end
		end
	end
	-- never stamped back down: an older server may be writing a newer build's wallet
	local version = if typeof(doc.version) == "number" and doc.version == doc.version
		then doc.version
		else 0
	doc.version = math.max(version, Ledger.VERSION)
	doc.coins = wallet.coins
	doc.boosts = table.clone(wallet.boosts)
	doc.receipts = table.clone(wallet.receipts)
	-- (written only once there is something to say, so a wallet that has none of these
	-- is stored exactly as it was before they existed)
	-- (a wallet put together by hand before these fields existed may lack them: then
	-- whatever is stored stays as it is)
	local hats: { string }? = wallet.hats
	local hat: string? = wallet.hat
	local daily: { day: number, streak: number }? = wallet.daily
	local flags: { [string]: boolean }? = wallet.flags
	if hats and #hats > 0 then
		doc.hats = table.clone(hats)
	end
	if hat and (hat ~= Perks.DEFAULT_HAT or doc.hat ~= nil) then
		doc.hat = hat
	end
	if daily and daily.day > 0 then
		doc.daily = { day = daily.day, streak = daily.streak }
	end
	if flags and next(flags) ~= nil then
		doc.flags = table.clone(flags)
	end
	local buffs: { string }? = wallet.buffs
	local equipped: { string }? = wallet.equipped
	local spinDay: number? = wallet.spinDay
	if buffs and #buffs > 0 then
		doc.buffs = table.clone(buffs)
	end
	-- (an empty list is written once there has been one: taking the last perk off must
	-- not leave the old list in storage)
	if equipped and (#equipped > 0 or doc.equipped ~= nil) then
		doc.equipped = table.clone(equipped)
	end
	if spinDay and spinDay > 0 then
		doc.spin_day = spinDay
	end
	local donated: number? = wallet.donated
	if donated and donated > 0 then
		doc.donated = donated
	end
	return doc
end

function Ledger.earn(wallet: Wallet, coins: number)
	wallet.coins = math.min(Ledger.MAX_COINS, wallet.coins + whole(coins, Ledger.MAX_COINS))
end

local function addBoost(wallet: Wallet, id: string, count: number)
	wallet.boosts[id] = math.min(Ledger.MAX_BOOSTS, (wallet.boosts[id] or 0) + count)
end

function Ledger.count(wallet: Wallet, boostId: string): number
	return wallet.boosts[boostId] or 0
end

function Ledger.hasReceipt(wallet: Wallet, purchaseId: string): boolean
	return table.find(wallet.receipts, purchaseId) ~= nil
end

-- Grants a Robux purchase, once. Returns false if this very purchase was granted before
-- (Roblox delivers a receipt again whenever it is not sure the last answer arrived).
-- A donation grants nothing: it only adds what was paid (`spent`, else the listed price)
-- to the wallet's donated total. No other purchase touches that total.
function Ledger.grant(
	wallet: Wallet,
	purchaseId: string,
	product: Store.Product,
	spent: number?
): boolean
	if Ledger.hasReceipt(wallet, purchaseId) then
		return false
	end
	if product.donation then
		local paid = if spent
				and spent == spent
				and spent > 0
			then math.floor(spent)
			else product.price
		wallet.donated = math.clamp((wallet.donated or 0) + paid, 0, Ledger.MAX_DONATED)
	end
	Ledger.earn(wallet, product.coins)
	for id, count in product.boosts do
		addBoost(wallet, id, count)
	end
	table.insert(wallet.receipts, purchaseId)
	while #wallet.receipts > Ledger.MAX_RECEIPTS do
		table.remove(wallet.receipts, 1)
	end
	return true
end

-- Buys one boost with coins. Returns false (and changes nothing) if it cannot be paid for.
function Ledger.buyBoost(wallet: Wallet, boost: Store.Boost): boolean
	if wallet.coins < boost.cost or Ledger.count(wallet, boost.id) >= Ledger.MAX_BOOSTS then
		return false
	end
	wallet.coins -= boost.cost
	addBoost(wallet, boost.id, 1)
	return true
end

-- Uses up one of each boost named, wherever the wallet has one. Returns those it used.
function Ledger.useBoosts(wallet: Wallet, ids: { string }): { string }
	local used: { string } = {}
	for _, id in ids do
		local have = Ledger.count(wallet, id)
		if have > 0 and not table.find(used, id) then
			wallet.boosts[id] = if have > 1 then have - 1 else nil
			table.insert(used, id)
		end
	end
	return used
end

-- Hands boosts back (a round that never started).
function Ledger.refund(wallet: Wallet, ids: { string })
	for _, id in ids do
		addBoost(wallet, id, 1)
	end
end

-- Hats, the daily reward and one-time rewards -----------------------------------------

function Ledger.ownsHat(wallet: Wallet, hatId: string): boolean
	return hatId == Perks.DEFAULT_HAT or table.find(wallet.hats, hatId) ~= nil
end

-- Buys a hat with coins: "ok", or what stopped it ("owned", "poor") with nothing changed.
function Ledger.buyHat(wallet: Wallet, hat: Perks.Hat): string
	if Ledger.ownsHat(wallet, hat.id) or not Perks.forCoins(hat) then
		return "owned"
	end
	if wallet.coins < hat.price or #wallet.hats >= Ledger.MAX_HATS then
		return "poor"
	end
	wallet.coins -= hat.price
	table.insert(wallet.hats, hat.id)
	return "ok"
end

-- Gives a chef a hat that came with a game pass. True if it was added (not had already);
-- a new hat goes straight on.
function Ledger.grantHat(wallet: Wallet, hat: Perks.Hat): boolean
	if Ledger.ownsHat(wallet, hat.id) or hat.pass == nil or #wallet.hats >= Ledger.MAX_HATS then
		return false
	end
	table.insert(wallet.hats, hat.id)
	wallet.hat = hat.id
	return true
end

-- Puts on a hat the chef owns (the default one is everybody's). False if it is not theirs.
function Ledger.wearHat(wallet: Wallet, hatId: string): boolean
	if not Ledger.ownsHat(wallet, hatId) then
		return false
	end
	wallet.hat = hatId
	return true
end

-- What claiming on `day` would do, without doing it: the streak it would reach and the
-- coins it would pay, or nil if that day (or a later one) has been claimed already.
function Ledger.dailyOffer(wallet: Wallet, day: number): (number?, number?)
	if day ~= day or day ~= math.floor(day) or day < 1 or day > Ledger.MAX_DAY then
		return nil, nil
	end
	local daily = wallet.daily
	if daily.day >= day then
		return nil, nil
	end
	local streak = if daily.day == day - 1 then math.min(daily.streak + 1, Ledger.MAX_DAY) else 1
	return streak, Perks.dailyReward(streak)
end

-- Claims the daily reward for `day` - a UTC day number handed in by the caller, never
-- read from a clock in here (this runs inside a write, perhaps more than once). Pays once
-- per day; a claim the day after the last one carries the streak on, a later one starts
-- again at day 1. Returns the coins paid, or nil if there was nothing to claim.
function Ledger.claimDaily(wallet: Wallet, day: number): number?
	local streak, reward = Ledger.dailyOffer(wallet, day)
	if not streak or not reward then
		return nil
	end
	wallet.daily = { day = day, streak = streak }
	Ledger.earn(wallet, reward)
	return reward
end

function Ledger.flag(wallet: Wallet, name: string): boolean
	return wallet.flags[name] == true
end

-- Remembers a one-time thing without paying for it. False if it was known already.
function Ledger.setFlag(wallet: Wallet, name: string): boolean
	if wallet.flags[name] then
		return false
	end
	wallet.flags[name] = true
	return true
end

-- Pays a one-time reward: true the first time `name` is claimed, false ever after.
function Ledger.claimOnce(wallet: Wallet, name: string, coins: number): boolean
	if not Ledger.setFlag(wallet, name) then
		return false
	end
	Ledger.earn(wallet, coins)
	return true
end

-- Gameplay perks ------------------------------------------------------------------------

function Ledger.ownsBuff(wallet: Wallet, buffId: string): boolean
	return table.find(wallet.buffs, buffId) ~= nil
end

-- Has this chef still got today's free spin? `day` is a UTC day number.
function Ledger.freeSpin(wallet: Wallet, day: number): boolean
	if day ~= day or day ~= math.floor(day) or day < 1 or day > Ledger.MAX_DAY then
		return false
	end
	return wallet.spinDay < day
end

-- One spin of the perk spinner, landing on `buffId` - which the server drew before the
-- write, never in here (this runs inside a write, perhaps more than once, and has to do
-- the same thing every time). A paid spin (`day` nil) costs Buffs.SPIN_COST coins; a free
-- one uses up the free spin of UTC day `day`; with `bought` it uses one of the spins
-- bought with Robux (counted like a boost, under Ledger.SPIN_CREDIT). A perk the chef already owns pays
-- Buffs.DUPLICATE_REFUND coins back instead.
--
-- Returns { buffId, duplicate, refund } when the spin happened, or what stopped it with
-- nothing changed: "poor" (not enough coins), "wait" (today's free spin is gone) or
-- "full" (no room for another perk).
function Ledger.spin(wallet: Wallet, buffId: string, day: number?, bought: boolean?): any
	if #buffId < 1 or #buffId > 32 then
		return "full"
	end
	local duplicate = Ledger.ownsBuff(wallet, buffId)
	if not duplicate and #wallet.buffs >= Ledger.MAX_BUFFS then
		return "full"
	end
	if bought then
		local have = Ledger.count(wallet, Ledger.SPIN_CREDIT)
		if have < 1 then
			return "none"
		end
		wallet.boosts[Ledger.SPIN_CREDIT] = if have > 1 then have - 1 else nil
	elseif day ~= nil then
		if not Ledger.freeSpin(wallet, day) then
			return "wait"
		end
		wallet.spinDay = day
	else
		if wallet.coins < Buffs.SPIN_COST then
			return "poor"
		end
		wallet.coins -= Buffs.SPIN_COST
	end
	if duplicate then
		Ledger.earn(wallet, Buffs.DUPLICATE_REFUND)
		return { buffId, true, Buffs.DUPLICATE_REFUND } :: { any }
	end
	table.insert(wallet.buffs, buffId)
	return { buffId, false, 0 } :: { any }
end

-- Switches a perk the chef owns on or off. Returns "ok", or what stopped it with nothing
-- changed: "missing" (not theirs), "full" (every slot is taken) or "same" (it already is).
function Ledger.equipBuff(wallet: Wallet, buffId: string, on: boolean): string
	local at = table.find(wallet.equipped, buffId)
	if not on then
		if not at then
			return "same"
		end
		table.remove(wallet.equipped, at)
		return "ok"
	end
	if not Ledger.ownsBuff(wallet, buffId) then
		return "missing"
	elseif at then
		return "same"
	elseif #wallet.equipped >= Buffs.SLOTS then
		return "full"
	end
	table.insert(wallet.equipped, buffId)
	return "ok"
end

type Written = { id: string, r: { any } }

-- The writes the stored wallet remembers: each one's id, and what its operations answered.
local function pastWrites(stored: unknown): { Written }
	local list: { Written } = {}
	if typeof(stored) ~= "table" then
		return list
	end
	local writes = (stored :: { [string]: unknown }).writes
	if typeof(writes) ~= "table" then
		return list
	end
	for _, entry in writes :: { unknown } do
		if typeof(entry) == "table" then
			local record = entry :: { [string]: unknown }
			if typeof(record.id) == "string" and typeof(record.r) == "table" then
				table.insert(list, { id = record.id :: string, r = record.r :: { any } })
			end
		end
	end
	return list
end

-- An operation's answer in a form that can be stored: a boolean, a number, a string, or a
-- list of those. Anything else is not remembered.
local function storable(result: unknown): any
	local kind = typeof(result)
	if kind == "boolean" or kind == "string" then
		return result
	elseif kind == "number" then
		return if result == result then result else nil
	elseif kind == "table" then
		local list: { any } = {}
		for index, value in result :: { unknown } do
			local inner = typeof(value)
			if
				typeof(index) ~= "number"
				or (inner ~= "boolean" and inner ~= "string" and inner ~= "number")
			then
				return nil
			end
			list[index] = value
		end
		return list
	end
	return nil
end

-- What one write does to the stored wallet: add the coins earned since the last write,
-- then run each operation against the result. This is the UpdateAsync transform, so it
-- may run more than once for one write and depends on nothing but its arguments.
--
-- `id` names the write. A wallet remembers the last few ids written to it, with what the
-- operations answered. Roblox can save a write and still report an error (the answer
-- gets lost on the way back); when the same write is then sent again, it is recognised,
-- nothing is applied a second time, and the operations get their first answers back.
function Ledger.commit(stored: unknown, earned: number, ops: { Op }, id: string?): { [string]: any }
	local writes = pastWrites(stored)
	if id ~= nil then
		for _, written in writes do
			if written.id == id then
				for index, op in ops do
					local kept = written.r[index]
					op.result = if typeof(kept) == "table" then kept.v else nil
				end
				return stored :: { [string]: any }
			end
		end
	end
	local wallet = Ledger.read(stored)
	Ledger.earn(wallet, earned)
	local results: { any } = {}
	for index, op in ops do
		op.result = op.apply(wallet)
		results[index] = { v = storable(op.result) }
	end
	local doc = Ledger.write(wallet, stored)
	if id ~= nil then
		table.insert(writes, { id = id, r = results })
		while #writes > Ledger.MAX_WRITES do
			table.remove(writes, 1)
		end
		doc.writes = writes
	end
	return doc
end

-- How a chef's passes multiply the coins they take home.
function Ledger.multiplier(passes: { [string]: boolean }): number
	local multiplier = 1
	if passes.vip then
		multiplier *= Config.VIP_COINS
	end
	if passes.double_coins then
		multiplier *= Config.DOUBLE_COINS
	end
	return multiplier
end

-- Coins a chef takes home from a round.
function Ledger.payout(score: number, stars: number, multiplier: number): number
	if score ~= score or stars ~= stars or multiplier ~= multiplier then
		return 0
	end
	local base = math.floor(math.max(0, score) / Config.COINS_SCORE_DIVISOR)
		+ Config.COINS_PER_STAR * math.clamp(math.floor(stars), 0, Config.MAX_STARS)
	return math.floor(base * math.clamp(multiplier, 1, 10) + 0.5)
end

return Ledger
